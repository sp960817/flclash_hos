import { ConcordCore, Params } from '../../services/ConcordCore';
import { RequestsApi, requestsErrorText } from '../../services/RequestsApi';
import { Strings, K } from '../../services/Strings';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

interface MatchResult {
  mode: string;
  rule: string;
  payload?: string;
  index?: number;
  chains: string[];
  ip?: string;
  unknown?: Object[];
}

@Component
export struct LookupPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @State target: string = '';
  @State route: string = '';
  @State dns: string = '';
  private run: number = 0;

  private async resolve(host: string, type: string): Promise<string> {
    try {
      const answer = await RequestsApi.dnsQuery(host, type);
      if (!answer) {
        return '—';
      }
      const addresses: string[] = [];
      for (const record of answer.answers) {
        if (record.rtype === 1 || record.rtype === 28) {
          addresses.push(record.data);
        }
      }
      return addresses.join(', ') || answer.rcodeName || '—';
    } catch (err) {
      return requestsErrorText(err);
    }
  }

  private async lookup(): Promise<void> {
    const seq = ++this.run;
    const input = this.target.trim();
    const parts = /^(?:https?:\/\/)?(\[[0-9a-f:]+\]|[^\s\/:?#@]+)(?::(\d+))?(?:[\/?#].*)?$/i.exec(input);
    const ipv6 = /^[a-f0-9:]+$/i.test(input) && input.includes(':');
    const rawHost = ipv6 ? input : parts ? parts[1].replace(/[\[\]]/g, '') : '';
    const host = rawHost.replace(/[.。．｡]$/, '');
    const port = parts && parts[2] ? Number(parts[2]) : /^http:/i.test(input) ? 80 : 443;
    this.dns = '';
    if (!host || /\s/.test(input) || port > 65535 || (parts && parts[2] && port === 0)) {
      this.route = Strings.current() === 'zh' ? '请输入域名、IP 或网址，可带端口' : 'Enter a domain, IP or URL with an optional port';
      return;
    }
    this.route = '…';
    if (!host.includes(':') && !/^\d+\.\d+\.\d+\.\d+$/.test(host)) {
      this.dns = '…';
      Promise.all([this.resolve(host, 'A'), this.resolve(host, 'AAAA')]).then((rows: string[]) => {
        if (seq === this.run) {
          this.dns = 'A    ' + rows[0] + '\nAAAA    ' + rows[1];
        }
      });
    }
    const p = new Params().set('host', host);
    if (port) {
      p.set('port', port);
    }
    try {
      const match = await ConcordCore.get().request('rule.match', p.build()) as MatchResult;
      if (seq === this.run) {
        this.route = [match.mode, match.rule + ' ' + (match.payload ?? ''), match.chains.join(' → '),
          match.ip ?? '', match.unknown?.length ? JSON.stringify(match.unknown) : ''].join('\n').trim();
      }
    } catch (err) {
      if (seq === this.run) {
        this.route = requestsErrorText(err);
      }
    }
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        TextInput({ text: this.target, placeholder: 'example.com:443 / IPv4 / IPv6' })
          .onChange((value: string) => { this.target = value; })
          .onSubmit(() => { this.lookup(); })
        Button(Strings.t(K.search)).enabled(this.target.trim() !== '').onClick(() => { this.lookup(); })
        if (this.route !== '') {
          Text(Strings.current() === 'zh' ? '匹配规则与出口' : 'Rule and outbound').fontColor(this.theme.colors.primary)
          Text(this.route).copyOption(CopyOptions.LocalDevice).fontColor(this.theme.colors.onSurface)
        }
        if (this.dns !== '') {
          Text('DNS').fontColor(this.theme.colors.primary)
          Text(this.dns).copyOption(CopyOptions.LocalDevice).fontColor(this.theme.colors.onSurface)
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(18)
    }.width('100%').align(Alignment.Top)
  }
}
