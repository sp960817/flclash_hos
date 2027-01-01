/**
 * DNS query detail (FlClash features/connection/dns_query_detail.dart):
 * the dns.watch entry (record type, initiator, upstream, cache, rcode, error,
 * answers, delay) plus a live lookup through `dns.query {name, qtype?}` →
 * DnsQueryResult (rcode, questions, answers, authorities, additionals).
 *
 * All data lives in RequestsState (rev-driven); the whole body is rebuilt
 * from `rev` via ForEach([rev]) so every field reflects the latest state.
 *
 * Visual layout follows FlClash v0.9.7: DetailHeader (type LabelWell, domain,
 * tonal labels), then SectionCard groups for error / answers / fields / lookup.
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
import { LoadingRow } from '../common/LoadingRow';
import { clockHms, formatDuration } from './Format';
import {
  DetailRowView,
  RecordWell,
  SectionCard,
  ToneLabel
} from './RecordsUi';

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
  @State lookupType: string = '';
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

  private askedByText(e: DnsEntry): string {
    if (e.initiator === '') {
      return '';
    }
    return Strings.t(K.dnsQueryAskedBy, [e.initiator]);
  }

  private recordTypeLabel(): string {
    if (this.lookupType !== '') {
      return this.lookupType;
    }
    return this.entryType() !== '' ? this.entryType() : 'A';
  }

  private runLookup(type: string): void {
    this.lookupType = type;
    this.state.runDnsQuery(this.entryDomain(), type).catch(() => {
      // dnsQueryError is set by the state
    });
  }

  // ---- builders ------------------------------------------------------------

  @Builder
  lookupTypeChip(type: string) {
    Text(type)
      .fontSize(this.theme.scaled(12))
      .fontWeight(this.recordTypeLabel() === type ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.recordTypeLabel() === type ? this.theme.colors.onPrimary : this.theme.colors.primary)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(16)
      .backgroundColor(this.recordTypeLabel() === type ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .onClick(() => {
        this.runLookup(type);
      })
  }

  @Builder
  answerRow(text: string) {
    Row() {
      Text(text)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily('monospace')
        .copyOption(CopyOptions.LocalDevice)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 9, bottom: 9 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  recordLine(rec: DnsRecord) {
    Row({ space: 10 }) {
      RecordWell({ label: dnsTypeName(rec.rtype), wellSize: 34 })
      Column({ space: 2 }) {
        Text(rec.data)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily('monospace')
          .copyOption(CopyOptions.LocalDevice)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text('TTL ' + rec.ttl.toString())
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 7, bottom: 7 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  recordGroup(title: string, records: DnsRecord[]) {
    Column() {
      Text(title)
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      ForEach(records, (rec: DnsRecord, index: number) => {
        this.recordLine(rec)
      }, (rec: DnsRecord, index: number) => title + index.toString() + rec.data)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  queryBody(r: DnsQueryResult) {
    Column() {
      DetailRowView({
        label: Strings.t(K.responseCode),
        value: dnsRcodeName(r.rcode) + ' (' + r.rcode.toString() + ')',
        danger: r.rcode !== 0
      })
      ForEach(r.questions, (q: DnsQuestion, index: number) => {
        DetailRowView({ label: dnsTypeName(q.qtype), value: q.name })
      }, (q: DnsQuestion, index: number) => 'q' + index.toString() + q.name)
      if (r.answers.length > 0) {
        this.recordGroup(Strings.t(K.answers), r.answers)
      }
      if (r.authorities.length > 0) {
        this.recordGroup('Authority', r.authorities)
      }
      if (r.additionals.length > 0) {
        this.recordGroup('Additional', r.additionals)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  entryBody(e: DnsEntry) {
    Column({ space: 12 }) {
      if (dnsEntryFailed(e)) {
        SectionCard({ title: Strings.t(K.error) }) {
          Column() {
            DetailRowView({
              label: this.failureTitle(e),
              value: e.timedOut ? Strings.t(K.timeout) : e.error !== '' ? e.error : e.rcode,
              danger: true,
              stacked: true
            })
          }
          .width('100%')
        }
      }

      if (e.answers.length > 0) {
        SectionCard({
          title: Strings.t(K.answers) + ' ' + e.answers.length.toString()
        }) {
          Column() {
            ForEach(e.answers, (ans: string, index: number) => {
              this.answerRow(ans)
            }, (ans: string, index: number) => 'ans' + index.toString() + ':' + ans)
          }
          .width('100%')
        }
      }

      SectionCard({ title: Strings.t(K.dnsQueryFields) }) {
        Column() {
          DetailRowView({ label: Strings.t(K.recordType), value: e.type })
          if (e.initiator !== '') {
            DetailRowView({ label: Strings.t(K.initiator), value: e.initiator })
          }
          if (e.upstream !== '') {
            DetailRowView({ label: Strings.t(K.upstream), value: e.upstream })
          }
          DetailRowView({
            label: Strings.t(K.cache),
            value: e.cached ? Strings.t(K.yes) : Strings.t(K.no)
          })
          if (e.rcode !== '') {
            DetailRowView({
              label: Strings.t(K.responseCode),
              value: e.rcode,
              danger: dnsEntryFailed(e)
            })
          }
          DetailRowView({ label: Strings.t(K.time), value: clockHms(e.time) })
          DetailRowView({ label: Strings.t(K.delay), value: formatDuration(e.delay) })
        }
        .width('100%')
      }

      SectionCard({ title: 'DNS' }) {
        Column() {
          Row({ space: 8 }) {
            this.lookupTypeChip('A')
            this.lookupTypeChip('AAAA')
            this.lookupTypeChip('TXT')
            Blank()
            if (this.state.dnsQueryLoading) {
              Text('…')
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          if (this.state.dnsQueryError !== '') {
            DetailRowView({
              label: Strings.t(K.error),
              value: this.state.dnsQueryError,
              danger: true,
              stacked: true
            })
          }
          if (this.state.dnsQueryLoading) {
            LoadingRow({ label: '' })
          }
          if (this.state.dnsQueryResult !== null) {
            this.queryBody(this.state.dnsQueryResult as DnsQueryResult)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)
        .onClick(() => {
          this.onClose();
        })

        RecordWell({
          label: this.entryOrEmpty().type !== '' ? this.entryOrEmpty().type : 'DNS',
          wellSize: 44
        })

        Column({ space: 4 }) {
          Text(this.entryDomain() === '' ? 'DNS' : this.entryDomain())
            .fontSize(this.theme.scaled(17))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 6 }) {
            if (this.askedByText(this.entryOrEmpty()) !== '') {
              ToneLabel({ label: this.askedByText(this.entryOrEmpty()), tone: 'neutral' })
            }
            if (this.entryOrEmpty().time > 0) {
              ToneLabel({ label: clockHms(this.entryOrEmpty().time), tone: 'neutral' })
            }
            if (this.entryOrEmpty().delay > 0) {
              ToneLabel({ label: formatDuration(this.entryOrEmpty().delay), tone: 'neutral' })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 8 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          ForEach([this.rev], (rv: number) => {
            if (this.entry() !== null || this.domain !== '') {
              this.entryBody(this.entryOrEmpty())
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
        .padding({ left: 14, right: 14, top: 8, bottom: 24 })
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
