/**
 * DNS query detail (FlClash features/connection/dns_query_detail.dart):
 * the dns.watch entry (record type, initiator, upstream, cache, rcode, error,
 * answers, delay) plus a live lookup through `dns.query {name, qtype?}` →
 * DnsQueryResult (rcode, questions, answers, authorities, additionals).
 *
 * All data lives in RequestsState (rev-driven); the whole body is rebuilt
 * from `rev` via ForEach([rev]) so every field reflects the latest state.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { DnsEntry } from '../../services/models/CoreModels';
import {
  DnsQueryResult,
  DnsQuestion,
  DnsRecord,
  dnsEntryFailed,
  dnsRcodeName,
  dnsTypeName
} from '../../services/models/RequestsModels';
import { RequestsState } from '../../services/state/RequestsState';
import { Glyph } from '../common/Glyph';
import { clockHms, formatDuration } from './Format';

@Component
export struct DnsDetail {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;
  @Prop entryId: number = -1;
  /** Domain of a manual lookup (when there is no dns.watch entry for it). */
  @Prop domain: string = '';
  onClose: () => void = () => {
  };
  private state: RequestsState = RequestsState.get();

  aboutToAppear(): void {
    this.state.runDnsQuery(this.entryDomain(), this.entryType()).catch(() => {
      // dnsQueryError is set by the state
    });
  }

  private entry(): DnsEntry | null {
    return this.state.dnsEntryById(this.entryId);
  }

  private entryDomain(): string {
    const e = this.entry();
    if (e !== null) {
      return e.domain;
    }
    return this.domain;
  }

  private entryType(): string {
    const e = this.entry();
    return e !== null ? e.type : '';
  }

  private entryOrEmpty(): DnsEntry {
    const e = this.entry();
    if (e !== null) {
      return e;
    }
    const empty: DnsEntry = {
      id: 0,
      domain: this.domain,
      type: '',
      initiator: '',
      upstream: '',
      cached: false,
      answers: [],
      rcode: '',
      error: '',
      delay: 0,
      time: 0
    };
    return empty;
  }

  private failureTitle(e: DnsEntry): string {
    if (e.upstream.indexOf('rcode://') === 0) {
      return Strings.t(K.dnsBlockedByRule);
    }
    if (e.error.indexOf('i/o timeout') >= 0 || e.error.indexOf('deadline exceeded') >= 0) {
      return Strings.t(K.dnsTimedOut);
    }
    const rc = e.rcode.toUpperCase();
    if (rc === 'NXDOMAIN') {
      return Strings.t(K.dnsNoSuchDomain);
    }
    if (rc === 'SERVFAIL') {
      return Strings.t(K.dnsServerFailure);
    }
    if (rc === 'REFUSED') {
      return Strings.t(K.dnsRefused);
    }
    return Strings.t(K.failureDns);
  }

  @Builder
  row(label: string, value: string, danger: boolean) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width(108)
      Text(value === '' ? '-' : value)
        .fontSize(this.theme.scaled(13))
        .fontColor(danger ? this.theme.colors.error : this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .copyOption(CopyOptions.LocalDevice)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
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
      .padding({ top: 12, bottom: 4 })
  }

  @Builder
  recordLine(rec: DnsRecord) {
    Row({ space: 8 }) {
      Text(dnsTypeName(rec.rtype))
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onPrimary)
        .backgroundColor(this.theme.colors.primary)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(6)
        .width(56)
        .textAlign(TextAlign.Center)
      Text(rec.data)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .copyOption(CopyOptions.LocalDevice)
        .layoutWeight(1)
      Text('TTL ' + rec.ttl.toString())
        .fontSize(11)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  queryBody(r: DnsQueryResult) {
    Column() {
      this.row(Strings.t(K.responseCode), dnsRcodeName(r.rcode) + ' (' + r.rcode.toString() + ')', r.rcode !== 0)
      ForEach(r.questions, (q: DnsQuestion, index: number) => {
        this.row(dnsTypeName(q.qtype), q.name, false)
      }, (q: DnsQuestion, index: number) => 'q' + index.toString() + q.name)
      if (r.answers.length > 0) {
        this.sectionTitle(Strings.t(K.answers))
        ForEach(r.answers, (rec: DnsRecord) => {
          this.recordLine(rec)
        }, (rec: DnsRecord, index: number) => 'a' + index.toString() + rec.data)
      }
      if (r.authorities.length > 0) {
        ForEach(r.authorities, (rec: DnsRecord) => {
          this.recordLine(rec)
        }, (rec: DnsRecord, index: number) => 'au' + index.toString() + rec.data)
      }
      if (r.additionals.length > 0) {
        ForEach(r.additionals, (rec: DnsRecord) => {
          this.recordLine(rec)
        }, (rec: DnsRecord, index: number) => 'ad' + index.toString() + rec.data)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  entryBody(e: DnsEntry) {
    Column() {
      this.sectionTitle('DNS')
      this.row(Strings.t(K.recordType), e.type, false)
      this.row(Strings.t(K.initiator), e.initiator, false)
      if (e.upstream !== '') {
        this.row(Strings.t(K.upstream), e.upstream, false)
      }
      this.row(Strings.t(K.cache), e.cached ? Strings.t(K.yes) : Strings.t(K.no), false)
      if (e.rcode !== '') {
        this.row(Strings.t(K.responseCode), e.rcode, dnsEntryFailed(e))
      }
      this.row(Strings.t(K.time), clockHms(e.time), false)
      this.row(Strings.t(K.delay), formatDuration(e.delay), false)

      if (dnsEntryFailed(e)) {
        this.sectionTitle(Strings.t(K.error))
        this.row(this.failureTitle(e), e.error !== '' ? e.error : e.rcode, true)
      }

      if (e.answers.length > 0) {
        this.sectionTitle(Strings.t(K.answers))
        ForEach(e.answers, (ans: string, index: number) => {
          Text(ans)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
            .padding({ top: 4, bottom: 4 })
        }, (ans: string, index: number) => index.toString() + ':' + ans)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  lookupBody() {
    Column() {
      this.sectionTitle(Strings.t(K.dnsQueryFields))
      Row({ space: 8 }) {
        Text('A')
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.runDnsQuery(this.entryDomain(), 'A').catch(() => {
              // dnsQueryError is set by the state
            });
          })
        Text('AAAA')
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.runDnsQuery(this.entryDomain(), 'AAAA').catch(() => {
              // dnsQueryError is set by the state
            });
          })
        Text('TXT')
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.runDnsQuery(this.entryDomain(), 'TXT').catch(() => {
              // dnsQueryError is set by the state
            });
          })
        Blank()
        if (this.state.dnsQueryLoading) {
          Text('…')
            .fontSize(13)
            .fontColor(this.theme.colors.onSurfaceVariant)
        }
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.state.dnsQueryError !== '') {
        this.row(Strings.t(K.error), this.state.dnsQueryError, true)
      }
      if (this.state.dnsQueryResult !== null) {
        this.queryBody(this.state.dnsQueryResult as DnsQueryResult)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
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
        Column({ space: 2 }) {
          Text(this.entryDomain() === '' ? 'DNS' : this.entryDomain())
            .fontSize(this.theme.scaled(16))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(Strings.t(K.details) + ' · DNS' + (this.entryType() !== '' ? ' · ' + this.entryType() : ''))
            .fontSize(11)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 8, right: 14, top: 6, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          ForEach([this.rev], (rv: number) => {
            if (this.entry() !== null || this.domain !== '') {
              this.entryBody(this.entryOrEmpty())
              this.lookupBody()
            } else {
              Text(Strings.t(K.noData))
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .padding({ top: 24, bottom: 24 })
            }
          }, (rv: number) => 'dns-detail-' + rv.toString())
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
