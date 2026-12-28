/**
 * Core memory / statistics detail (FlClash views/dashboard/widgets/memory_detail.dart,
 * PLAN row C9): polls `core.stats {view:'detail'}` and lists every section of
 * the concord CoreStats result (process, connections, dns, rules, mitm,
 * scripts, tun, runtime, tailscale, shared idle).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { formatBytes } from '../../services/Models';
import { CoreStats } from '../../services/models/CoreModels';
import { RequestsApi, requestsErrorText } from '../../services/RequestsApi';
import { Glyph } from '../common/Glyph';
import { budgetText } from './Format';

@Component
export struct MemoryDetailPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** True when shown as an overlay inside RequestsView (adds its own back bar). */
  @Prop showHeader: boolean = false;
  onClose: () => void = () => {
  };
  @State stats: CoreStats | null = null;
  @State errorText: string = '';
  /** Bumped on every poll so the body re-renders with the new CoreStats snapshot. */
  @State tick: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.poll();
    this.timer = setInterval(() => {
      this.poll();
    }, 2000);
  }

  aboutToDisappear(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private async poll(): Promise<void> {
    try {
      const s = await RequestsApi.statsDetail();
      if (s !== null) {
        this.stats = s;
        this.tick++;
        this.errorText = '';
      } else if (this.stats === null) {
        this.errorText = 'unavailable';
      }
    } catch (err) {
      if (this.stats === null) {
        this.errorText = requestsErrorText(err as Object);
      }
    }
  }

  private num(v: number | undefined): string {
    return v === undefined ? '-' : v.toString();
  }

  @Builder
  kv(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Text(value)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  @Builder
  sectionTitle(title: string) {
    Text(title)
      .fontSize(this.theme.scaled(13))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.primary)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ top: 14, bottom: 4 })
  }

  @Builder
  body(s: CoreStats) {
    Column() {
      this.sectionTitle(Strings.t(K.core))
      this.kv('RSS', formatBytes(s.rss))
      if (s.sharedIdleBytes !== undefined) {
        this.kv('Shared idle', formatBytes(s.sharedIdleBytes))
      }

      if (s.process !== undefined) {
        this.sectionTitle(Strings.t(K.process))
        if (s.process.rssAnonBytes !== undefined) {
          this.kv('RSS anon', formatBytes(s.process.rssAnonBytes))
        }
        if (s.process.rssFileBytes !== undefined) {
          this.kv('RSS file', formatBytes(s.process.rssFileBytes))
        }
        if (s.process.rssShmemBytes !== undefined) {
          this.kv('RSS shmem', formatBytes(s.process.rssShmemBytes))
        }
        if (s.process.physicalFootprintBytes !== undefined) {
          this.kv('Physical footprint', formatBytes(s.process.physicalFootprintBytes))
        }
        if (s.process.privateCommitBytes !== undefined) {
          this.kv('Private commit', formatBytes(s.process.privateCommitBytes))
        }
        if (s.process.nativeHeapInUseBytes !== undefined) {
          this.kv('Native heap in use', formatBytes(s.process.nativeHeapInUseBytes))
        }
        if (s.process.nativeHeapReservedBytes !== undefined) {
          this.kv('Native heap reserved', formatBytes(s.process.nativeHeapReservedBytes))
        }
      }

      if (s.connections !== undefined) {
        this.sectionTitle(Strings.t(K.connectionStats))
        this.kv('Open', s.connections.open.toString())
        this.kv('UDP flows', s.connections.udpFlows.toString())
        this.kv('NAT slots', s.connections.natSlots.toString())
        if (s.connections.recordEstimatedBytes !== undefined) {
          this.kv('Records', formatBytes(s.connections.recordEstimatedBytes))
        }
        if (s.connections.udpStateEstimatedBytes !== undefined) {
          this.kv('UDP state', formatBytes(s.connections.udpStateEstimatedBytes))
        }
      }

      if (s.dns !== undefined) {
        this.sectionTitle('DNS')
        if (s.dns.mainCache !== undefined) {
          this.kv('Main cache', budgetText(s.dns.mainCache.used, s.dns.mainCache.limit))
        }
        if (s.dns.cacheEntries !== undefined) {
          this.kv('Cache entries', s.dns.cacheEntries.toString())
        }
        if (s.dns.cacheStorageEstimatedBytes !== undefined) {
          this.kv('Cache storage', formatBytes(s.dns.cacheStorageEstimatedBytes))
        }
        if (s.dns.fakeIpV4 !== undefined) {
          this.kv('Fake-IP v4', budgetText(s.dns.fakeIpV4.used, s.dns.fakeIpV4.limit))
        }
        if (s.dns.fakeIpV6 !== undefined) {
          this.kv('Fake-IP v6', budgetText(s.dns.fakeIpV6.used, s.dns.fakeIpV6.limit))
        }
        if (s.dns.fakeIpStorageEstimatedBytes !== undefined) {
          this.kv('Fake-IP storage', formatBytes(s.dns.fakeIpStorageEstimatedBytes))
        }
      }

      if (s.rules !== undefined) {
        this.sectionTitle(Strings.t(K.rules))
        this.kv('Main table', formatBytes(s.rules.mainTableBytes))
        if (s.rules.mainCount !== undefined) {
          this.kv('Main count', s.rules.mainCount.toString())
        }
        if (s.rules.programEstimatedBytes !== undefined) {
          this.kv('Program', formatBytes(s.rules.programEstimatedBytes))
        }
        if (s.rules.providerEstimatedBytes !== undefined) {
          this.kv('Providers', formatBytes(s.rules.providerEstimatedBytes))
        }
        if (s.rules.providerCount !== undefined) {
          this.kv('Provider count', s.rules.providerCount.toString())
        }
      }

      if (s.mitm !== undefined) {
        this.sectionTitle(Strings.t(K.mitm))
        if (s.mitm.captureBytes !== undefined) {
          this.kv('Capture', budgetText(s.mitm.captureBytes.used, s.mitm.captureBytes.limit))
        }
        if (s.mitm.bodyBytes !== undefined) {
          this.kv('Bodies', budgetText(s.mitm.bodyBytes.used, s.mitm.bodyBytes.limit))
        }
        if (s.mitm.cachedLeafCount !== undefined) {
          this.kv('Cached leaves', s.mitm.cachedLeafCount.toString())
        }
        if (s.mitm.cachedLeafDerBytes !== undefined) {
          this.kv('Leaf DER', formatBytes(s.mitm.cachedLeafDerBytes))
        }
      }

      if (s.scripts !== undefined) {
        this.sectionTitle('Scripts')
        if (s.scripts.quickJsSlots !== undefined) {
          this.kv('QuickJS slots', budgetText(s.scripts.quickJsSlots.used, s.scripts.quickJsSlots.limit))
        }
        if (s.scripts.quickJsBytes !== undefined) {
          this.kv('QuickJS bytes', budgetText(s.scripts.quickJsBytes.used, s.scripts.quickJsBytes.limit))
        }
        if (s.scripts.jqSlots !== undefined) {
          this.kv('jq slots', budgetText(s.scripts.jqSlots.used, s.scripts.jqSlots.limit))
        }
        if (s.scripts.jqTreeBytes !== undefined) {
          this.kv('jq tree bytes', budgetText(s.scripts.jqTreeBytes.used, s.scripts.jqTreeBytes.limit))
        }
      }

      if (s.tun !== undefined) {
        this.sectionTitle('TUN')
        this.kv('RX packets', s.tun.rxPackets.toString())
        this.kv('RX dropped', s.tun.rxDropped.toString())
        this.kv('TX errors', s.tun.txErrors.toString())
        this.kv('TCP accepted', s.tun.tcpAccepted.toString())
        this.kv('TCP refused', s.tun.tcpRefused.toString())
        this.kv('TCP active', s.tun.tcpActive.toString())
        this.kv('UDP packets', s.tun.udpPackets.toString())
        this.kv('UDP replies', s.tun.udpReplies.toString())
        this.kv('UDP oversize', s.tun.udpOversize.toString())
        this.kv('UDP sessions', s.tun.udpSessions.toString())
        this.kv('DNS hijacked', s.tun.dnsHijacked.toString())
        this.kv('ICMP echo', s.tun.icmpEcho.toString())
      }

      if (s.runtime !== undefined) {
        this.sectionTitle('Runtime')
        this.kv('Workers', s.runtime.workers.toString())
        this.kv('Alive tasks', s.runtime.aliveTasks.toString())
        this.kv('Global queue', s.runtime.globalQueueDepth.toString())
      }

      if (s.tailscale !== undefined) {
        this.sectionTitle('Tailscale')
        this.kv('Go heap', formatBytes(s.tailscale.goBytes))
      }

      if (s.geo !== undefined) {
        this.sectionTitle('Geo')
        if (s.geo.ipSourceBytes !== undefined) {
          this.kv('IP source', formatBytes(s.geo.ipSourceBytes))
        }
        if (s.geo.asnSourceBytes !== undefined) {
          this.kv('ASN source', formatBytes(s.geo.asnSourceBytes))
        }
        if (s.geo.siteEstimatedBytes !== undefined) {
          this.kv('Sites', formatBytes(s.geo.siteEstimatedBytes))
        }
        if (s.geo.siteCount !== undefined) {
          this.kv('Site count', s.geo.siteCount.toString())
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.showHeader) {
        Row({ space: 6 }) {
          Row() {
            Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(20)
          .onClick(() => {
            this.onClose();
          })
          Text(Strings.t(K.memoryInfo))
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 8, right: 14, top: 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
      }

      Scroll() {
        Column() {
          if (this.stats !== null) {
            ForEach([this.tick], (t: number) => {
              this.body(this.stats as CoreStats)
            }, (t: number) => 'mem-' + t.toString())
          } else {
            Text(this.errorText !== '' ? this.errorText : '…')
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .padding({ top: 24, bottom: 24 })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .alignItems(HorizontalAlign.Start)
  }
}
