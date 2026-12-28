/**
 * ProbeApi (WS6) — the core probes the dashboard + IP-quality sheet read:
 *
 *   probe.outboundIp   {proxy, urls[], timeout, reuse?} → OutboundIp
 *   probe.services     {proxy, names[], timeout}        → {items: ServiceItem[]}
 *   mitm.certificate   {}                               → {certificate: MitmCertificateInfo | null}
 *   mitm.moduleStatus  {}                               → {modules: MitmModuleStatus[]}
 *   mesh.status        {network}                        → MeshStatus
 *
 * plus the IP-quality HTTP lookups (FlClash common/ip_quality.dart): six public
 * sources queried in two waves (scoring: ipLocate, ipQuery, proxyCheck;
 * fallbacks: identMe, ipApiCom, ipApiIs), every reply of a wave awaited so an
 * address scores the same whichever source answers fastest.
 *
 * All RPC goes through ConcordCore.get().request() (docs/ARCHITECTURE.md §6.1).
 */
import { http } from '@kit.NetworkKit';
import { ConcordCore, Params } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import { CoreStats, parseCoreStats, RpcError } from './models/CoreModels';
import {
  IP_INFO_URLS,
  IP_QUALITY_FALLBACKS,
  IP_QUALITY_SCORING,
  IpQuality,
  IpQualityAnswer,
  IpQualityFailure,
  IpQualityLookup,
  IpQualitySourceDef,
  IpQualitySourceId,
  MitmCertificateInfo,
  MitmModuleSummary,
  OutboundIpResult,
  parseIpQualityAnswer,
  parseMitmCertificate,
  parseMitmModules,
  parseOutboundIpResult,
  parseServiceList,
  ServiceCheck,
  mergeIpQuality,
  ipQualityUrl
} from './models/DashboardModels';

/** FlClash `outboundIpTimeoutDuration` (6 s). */
export const OUTBOUND_IP_TIMEOUT_MS: number = 6000;
/** FlClash probeTimeoutDuration. */
export const SERVICES_TIMEOUT_MS: number = 6000;
/** FlClash IP quality source timeout (8 s). */
export const IP_QUALITY_TIMEOUT_MS: number = 8000;

/** FlClash `directOutbound` / `routedOutbound` (proxy name sent to the probes). */
export const PROBE_DIRECT: string = 'DIRECT';
export const PROBE_ROUTED: string = '';

export interface HttpReply {
  status: number;
  body: string;
  error: string;
}

const IP_QUALITY_ORDER: string[] = ['identMe', 'ipApiCom', 'ipQuery', 'ipLocate', 'proxyCheck', 'ipApiIs'];

function errorKind(err: Object): string {
  if (err instanceof RpcError) {
    return (err as RpcError).kind !== '' ? (err as RpcError).kind : 'internal';
  }
  if (err instanceof Error) {
    return 'unavailable';
  }
  return 'failed';
}

export class ProbeApi {
  private core: ConcordCore;

  constructor(core?: ConcordCore) {
    this.core = core !== undefined ? core : ConcordCore.get();
  }

  /** RPC error kind for display/degrade ('' on success). */
  static kindOf(err: Object): string {
    return errorKind(err);
  }

  /**
   * probe.outboundIp. `proxy` = '' lets the core route by rules; 'DIRECT'
   * measures the direct route. `reuse` is an earlier `route` stamp.
   */
  async outboundIp(proxy: string, timeoutMs: number = OUTBOUND_IP_TIMEOUT_MS,
    reuse: string = ''): Promise<OutboundIpResult | null> {
    const p = new Params()
      .set('proxy', proxy)
      .set('urls', IP_INFO_URLS)
      .set('timeout', timeoutMs);
    if (reuse !== '') {
      p.set('reuse', reuse);
    }
    const result = await this.core.request('probe.outboundIp', p.build(), timeoutMs + 5000);
    return parseOutboundIpResult(result);
  }

  /** probe.services {proxy, names[], timeout} → ServiceCheck[] (empty names = every service). */
  async services(proxy: string, names: string[], timeoutMs: number = SERVICES_TIMEOUT_MS): Promise<ServiceCheck[]> {
    const params: RpcParams = new Params()
      .set('proxy', proxy)
      .set('names', names)
      .set('timeout', timeoutMs)
      .build();
    const result = await this.core.request('probe.services', params, timeoutMs + 10000);
    return parseServiceList(result);
  }

  /** core.stats {view?: 'summary'|'detail'} → typed CoreStats (memory widget). */
  async stats(view?: string): Promise<CoreStats> {
    let params: RpcParams | null = null;
    if (view !== undefined && view !== '') {
      params = new Params().set('view', view).build();
    }
    return parseCoreStats(await this.core.request('core.stats', params, 10000));
  }

  /** mitm.certificate → certificate info (null when the core has no CA yet). */
  async mitmCertificate(): Promise<MitmCertificateInfo | null> {
    const result = await this.core.request('mitm.certificate', new Params().build());
    return parseMitmCertificate(result);
  }

  /** mitm.moduleStatus → module summaries. */
  async mitmModules(): Promise<MitmModuleSummary[]> {
    const result = await this.core.request('mitm.moduleStatus', new Params().build());
    return parseMitmModules(result);
  }

  /** mesh.status {network:'tailscale'} → raw MeshStatus object (null when unsupported). */
  async meshStatus(): Promise<Object | null> {
    return await this.core.request('mesh.status', new Params().set('network', 'tailscale').build(), 8000);
  }

  // ---- IP quality (plain HTTP, not the core) --------------------------------

  private async get(url: string, timeoutMs: number): Promise<HttpReply> {
    let request: http.HttpRequest | null = null;
    try {
      request = http.createHttp();
      const headers: Record<string, string> = {};
      headers['Accept'] = '*/*';
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        header: headers
      });
      const body: string = typeof response.result === 'string' ? response.result as string : '';
      const reply: HttpReply = { status: response.responseCode, body: body, error: '' };
      return reply;
    } catch (err) {
      const reply: HttpReply = { status: 0, body: '', error: err instanceof Error ? err.message : 'failed' };
      return reply;
    } finally {
      if (request !== null) {
        request.destroy();
      }
    }
  }

  private async querySource(def: IpQualitySourceDef, ip: string, timeoutMs: number): Promise<IpQualityAnswer> {
    const url: string = ipQualityUrl(def.id, ip);
    const reply: HttpReply = await this.get(url, timeoutMs);
    if (reply.status === 0) {
      return parseIpQualityAnswerWithFailure(def.id, ip, 0, '');
    }
    return parseIpQualityAnswer(def.id, ip, reply.status, reply.body);
  }

  /**
   * Look up the IP quality of `ip` (from probe.outboundIp). Two waves; the first
   * wave that names a type wins. `failures` lists why the other sources failed.
   */
  async lookupIpQuality(ip: string, timeoutMs: number = IP_QUALITY_TIMEOUT_MS): Promise<IpQualityLookup> {
    const answers: IpQualityAnswer[] = [];
    const wave1: IpQualityAnswer[] = await Promise.all(
      IP_QUALITY_SCORING.map((d: IpQualitySourceDef): Promise<IpQualityAnswer> => this.querySource(d, ip, timeoutMs)));
    for (const a of wave1) {
      answers.push(a);
    }
    let quality: IpQuality | null = mergeIpQuality(ip, answers);
    if (quality === null) {
      const wave2: IpQualityAnswer[] = await Promise.all(
        IP_QUALITY_FALLBACKS.map((d: IpQualitySourceDef): Promise<IpQualityAnswer> => this.querySource(d, ip, timeoutMs)));
      for (const a of wave2) {
        answers.push(a);
      }
      quality = mergeIpQuality(ip, answers);
    }
    const failures: IpQualityFailure[] = [];
    for (const a of answers) {
      if (a.failure !== '') {
        failures.push({ source: a.source, status: a.failure });
      }
    }
    failures.sort((a: IpQualityFailure, b: IpQualityFailure) => {
      return IP_QUALITY_ORDER.indexOf(a.source) - IP_QUALITY_ORDER.indexOf(b.source);
    });
    return { quality: quality, failures: failures };
  }
}

/** Status 0 (transport failure) → timeout or failed, without parsing the body. */
function parseIpQualityAnswerWithFailure(source: string, ip: string, status: number, body: string): IpQualityAnswer {
  if (status === 0) {
    return {
      source: source,
      report: null,
      type: '',
      assumesResidential: false,
      organization: '',
      asn: 0,
      failure: 'timeout'
    };
  }
  return parseIpQualityAnswer(source as IpQualitySourceId, ip, status, body);
}

let sharedProbeApi: ProbeApi | null = null;

export function probeApi(): ProbeApi {
  if (sharedProbeApi === null) {
    sharedProbeApi = new ProbeApi();
  }
  return sharedProbeApi;
}
