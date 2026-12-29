/**
 * Core memory / statistics detail (FlClash views/dashboard/widgets/memory_detail.dart,
 * PLAN row C9): polls `core.stats {view:'detail'}` and lists every section of
 * the concord CoreStats result (process, connections, dns, rules, mitm,
 * scripts, tun, runtime, tailscale, shared idle).
 *
 * Visual layout follows FlClash v0.9.7: back header and SectionCard groups of
 * tabular DetailRows.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { formatBytes } from '../../services/Models';
import { CoreStats } from '../../services/models/CoreModels';
import { RequestsApi, requestsErrorText } from '../../services/RequestsApi';
import { LoadingRow } from '../common/LoadingRow';
import { budgetText } from './Format';
import { DetailRowView, EmptyHint, SectionCard } from './RecordsUi';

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
  @StorageProp('appForeground') @Watch('syncPolling') foreground: boolean = true;
  private timer: number = -1;
  private active: boolean = false;
  private generation: number = 0;
  private polling: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.syncPolling();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.syncPolling();
  }

  private syncPolling(): void {
    this.generation++;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    if (this.active && this.foreground && !this.polling) {
      this.poll();
    }
  }

  private async poll(): Promise<void> {
    const generation = this.generation;
    this.polling = true;
    try {
      const s = await RequestsApi.statsDetail();
      if (generation !== this.generation) {
        return;
      }
      if (s !== null) {
        this.stats = s;
        this.tick++;
        this.errorText = '';
      } else if (this.stats === null) {
        this.errorText = 'unavailable';
      }
    } catch (err) {
      if (generation === this.generation && this.stats === null) {
        this.errorText = requestsErrorText(err as Object);
      }
    } finally {
      this.polling = false;
      if (this.active && this.foreground) {
        this.timer = setTimeout(() => {
          this.timer = -1;
          this.poll();
        }, generation === this.generation ? 2000 : 0);
      }
    }
  }

  @Builder
  body(s: CoreStats) {
    Column({ space: 12 }) {
      SectionCard({ title: Strings.t(K.core) }) {
        Column() {
          DetailRowView({ label: 'RSS', value: formatBytes(s.rss) })
          if (s.sharedIdleBytes !== undefined) {
            DetailRowView({ label: 'Shared idle', value: formatBytes(s.sharedIdleBytes) })
          }
        }
        .width('100%')
      }

      if (s.process !== undefined) {
        SectionCard({ title: Strings.t(K.process) }) {
          Column() {
            if (s.process.rssAnonBytes !== undefined) {
              DetailRowView({ label: 'RSS anon', value: formatBytes(s.process.rssAnonBytes) })
            }
            if (s.process.rssFileBytes !== undefined) {
              DetailRowView({ label: 'RSS file', value: formatBytes(s.process.rssFileBytes) })
            }
            if (s.process.rssShmemBytes !== undefined) {
              DetailRowView({ label: 'RSS shmem', value: formatBytes(s.process.rssShmemBytes) })
            }
            if (s.process.physicalFootprintBytes !== undefined) {
              DetailRowView({ label: 'Physical footprint', value: formatBytes(s.process.physicalFootprintBytes) })
            }
            if (s.process.privateCommitBytes !== undefined) {
              DetailRowView({ label: 'Private commit', value: formatBytes(s.process.privateCommitBytes) })
            }
            if (s.process.nativeHeapInUseBytes !== undefined) {
              DetailRowView({ label: 'Native heap in use', value: formatBytes(s.process.nativeHeapInUseBytes) })
            }
            if (s.process.nativeHeapReservedBytes !== undefined) {
              DetailRowView({ label: 'Native heap reserved', value: formatBytes(s.process.nativeHeapReservedBytes) })
            }
          }
          .width('100%')
        }
      }

      if (s.connections !== undefined) {
        SectionCard({ title: Strings.t(K.connectionStats) }) {
          Column() {
            DetailRowView({ label: 'Open', value: s.connections.open.toString() })
            DetailRowView({ label: 'UDP flows', value: s.connections.udpFlows.toString() })
            DetailRowView({ label: 'NAT slots', value: s.connections.natSlots.toString() })
            if (s.connections.recordEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Records', value: formatBytes(s.connections.recordEstimatedBytes) })
            }
            if (s.connections.udpStateEstimatedBytes !== undefined) {
              DetailRowView({ label: 'UDP state', value: formatBytes(s.connections.udpStateEstimatedBytes) })
            }
          }
          .width('100%')
        }
      }

      if (s.dns !== undefined) {
        SectionCard({ title: 'DNS' }) {
          Column() {
            if (s.dns.mainCache !== undefined) {
              DetailRowView({
                label: 'Main cache',
                value: budgetText(s.dns.mainCache.used, s.dns.mainCache.limit)
              })
            }
            if (s.dns.cacheEntries !== undefined) {
              DetailRowView({ label: 'Cache entries', value: s.dns.cacheEntries.toString() })
            }
            if (s.dns.cacheStorageEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Cache storage', value: formatBytes(s.dns.cacheStorageEstimatedBytes) })
            }
            if (s.dns.fakeIpV4 !== undefined) {
              DetailRowView({
                label: 'Fake-IP v4',
                value: budgetText(s.dns.fakeIpV4.used, s.dns.fakeIpV4.limit)
              })
            }
            if (s.dns.fakeIpV6 !== undefined) {
              DetailRowView({
                label: 'Fake-IP v6',
                value: budgetText(s.dns.fakeIpV6.used, s.dns.fakeIpV6.limit)
              })
            }
            if (s.dns.fakeIpStorageEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Fake-IP storage', value: formatBytes(s.dns.fakeIpStorageEstimatedBytes) })
            }
          }
          .width('100%')
        }
      }

      if (s.rules !== undefined) {
        SectionCard({ title: Strings.t(K.rules) }) {
          Column() {
            DetailRowView({ label: 'Main table', value: formatBytes(s.rules.mainTableBytes) })
            if (s.rules.mainCount !== undefined) {
              DetailRowView({ label: 'Main count', value: s.rules.mainCount.toString() })
            }
            if (s.rules.programEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Program', value: formatBytes(s.rules.programEstimatedBytes) })
            }
            if (s.rules.providerEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Providers', value: formatBytes(s.rules.providerEstimatedBytes) })
            }
            if (s.rules.providerCount !== undefined) {
              DetailRowView({ label: 'Provider count', value: s.rules.providerCount.toString() })
            }
          }
          .width('100%')
        }
      }

      if (s.mitm !== undefined) {
        SectionCard({ title: Strings.t(K.mitm) }) {
          Column() {
            if (s.mitm.captureBytes !== undefined) {
              DetailRowView({
                label: 'Capture',
                value: budgetText(s.mitm.captureBytes.used, s.mitm.captureBytes.limit)
              })
            }
            if (s.mitm.bodyBytes !== undefined) {
              DetailRowView({
                label: 'Bodies',
                value: budgetText(s.mitm.bodyBytes.used, s.mitm.bodyBytes.limit)
              })
            }
            if (s.mitm.cachedLeafCount !== undefined) {
              DetailRowView({ label: 'Cached leaves', value: s.mitm.cachedLeafCount.toString() })
            }
            if (s.mitm.cachedLeafDerBytes !== undefined) {
              DetailRowView({ label: 'Leaf DER', value: formatBytes(s.mitm.cachedLeafDerBytes) })
            }
          }
          .width('100%')
        }
      }

      if (s.scripts !== undefined) {
        SectionCard({ title: 'Scripts' }) {
          Column() {
            if (s.scripts.quickJsSlots !== undefined) {
              DetailRowView({
                label: 'QuickJS slots',
                value: budgetText(s.scripts.quickJsSlots.used, s.scripts.quickJsSlots.limit)
              })
            }
            if (s.scripts.quickJsBytes !== undefined) {
              DetailRowView({
                label: 'QuickJS bytes',
                value: budgetText(s.scripts.quickJsBytes.used, s.scripts.quickJsBytes.limit)
              })
            }
            if (s.scripts.jqSlots !== undefined) {
              DetailRowView({
                label: 'jq slots',
                value: budgetText(s.scripts.jqSlots.used, s.scripts.jqSlots.limit)
              })
            }
            if (s.scripts.jqTreeBytes !== undefined) {
              DetailRowView({
                label: 'jq tree bytes',
                value: budgetText(s.scripts.jqTreeBytes.used, s.scripts.jqTreeBytes.limit)
              })
            }
          }
          .width('100%')
        }
      }

      if (s.tun !== undefined) {
        SectionCard({ title: 'TUN' }) {
          Column() {
            DetailRowView({ label: 'RX packets', value: s.tun.rxPackets.toString() })
            DetailRowView({ label: 'RX dropped', value: s.tun.rxDropped.toString() })
            DetailRowView({ label: 'TX errors', value: s.tun.txErrors.toString() })
            DetailRowView({ label: 'TCP accepted', value: s.tun.tcpAccepted.toString() })
            DetailRowView({ label: 'TCP refused', value: s.tun.tcpRefused.toString() })
            DetailRowView({ label: 'TCP active', value: s.tun.tcpActive.toString() })
            DetailRowView({ label: 'UDP packets', value: s.tun.udpPackets.toString() })
            DetailRowView({ label: 'UDP replies', value: s.tun.udpReplies.toString() })
            DetailRowView({ label: 'UDP oversize', value: s.tun.udpOversize.toString() })
            DetailRowView({ label: 'UDP sessions', value: s.tun.udpSessions.toString() })
            DetailRowView({ label: 'DNS hijacked', value: s.tun.dnsHijacked.toString() })
            DetailRowView({ label: 'ICMP echo', value: s.tun.icmpEcho.toString() })
          }
          .width('100%')
        }
      }

      if (s.runtime !== undefined) {
        SectionCard({ title: 'Runtime' }) {
          Column() {
            DetailRowView({ label: 'Workers', value: s.runtime.workers.toString() })
            DetailRowView({ label: 'Alive tasks', value: s.runtime.aliveTasks.toString() })
            DetailRowView({ label: 'Global queue', value: s.runtime.globalQueueDepth.toString() })
          }
          .width('100%')
        }
      }

      if (s.tailscale !== undefined) {
        SectionCard({ title: 'Tailscale' }) {
          Column() {
            DetailRowView({ label: 'Go heap', value: formatBytes(s.tailscale.goBytes) })
          }
          .width('100%')
        }
      }

      if (s.geo !== undefined) {
        SectionCard({ title: 'Geo' }) {
          Column() {
            if (s.geo.ipSourceBytes !== undefined) {
              DetailRowView({ label: 'IP source', value: formatBytes(s.geo.ipSourceBytes) })
            }
            if (s.geo.asnSourceBytes !== undefined) {
              DetailRowView({ label: 'ASN source', value: formatBytes(s.geo.asnSourceBytes) })
            }
            if (s.geo.siteEstimatedBytes !== undefined) {
              DetailRowView({ label: 'Sites', value: formatBytes(s.geo.siteEstimatedBytes) })
            }
            if (s.geo.siteCount !== undefined) {
              DetailRowView({ label: 'Site count', value: s.geo.siteCount.toString() })
            }
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.showHeader) {
        Row({ space: 10 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(22)
              .fontColor([this.theme.colors.onSurface])
          }
          .accessibilityText(Strings.t(K.close))
          .padding(0)
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor(this.theme.colors.surface)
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
        .padding({ left: 14, right: 14, top: 10, bottom: 8 })
        .alignItems(VerticalAlign.Center)
      }

      Scroll() {
        Column() {
          if (this.stats !== null) {
            ForEach([this.tick], (t: number) => {
              this.body(this.stats as CoreStats)
            }, (t: number) => 'mem-' + t.toString())
          } else if (this.errorText !== '') {
            EmptyHint({ title: this.errorText, description: '' })
          } else {
            LoadingRow({ label: '' })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 24 })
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
