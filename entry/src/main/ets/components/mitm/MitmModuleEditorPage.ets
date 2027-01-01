import { fetchSubscription } from '../../services/ProfileApi';
/**
 * MITM module editor (WS7) — FlClash `features/mitm/module_editor.dart` +
 * `views/config/mitm_module_detail.dart` in a simpler form: one multiline
 * TextArea under components/mitm/ (self-contained; does not depend on any
 * other WS's editor component).
 *
 * Flow (mirrors FlClash MitmModulesAction._save):
 *   - new module: template `#!name=<name>\n#!desc=\n\n[URL Rewrite]\n\n[MITM]\nhostname = %APPEND%`
 *   - edit: reads `<filesDir>/mitm/<spec.path>` (MitmStore.readModule)
 *   - Validate: mitm.readModule {text, arguments:{}, attachments:{}, language}
 *     -> format, meta, arguments, rule/view/issue counts, ignored lines
 *   - Save: MitmState.saveModule(name, text) -> file + `modules` spec in the
 *     `mitm` section, applied via compose recipe
 *   - Run script: mitm.runScript {name} (cron / event / generic lines)
 *   - Delete: removes the spec + module file
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SubPageArg } from '../../services/SubPageRegistry';
import { MitmState, ensureMitmState } from '../../services/state/MitmState';
import { MitmApi, MitmStore } from '../../services/MitmApi';
import {
  MitmModuleArgument,
  MitmModuleView,
  MitmScriptOutput
} from '../../services/models/MitmModels';
import { ActionButton } from '../common/ActionButton';
import { AppDialog } from '../common/Dialog';
import { Glyph } from '../common/Glyph';
import { NoticeBanner, ToneLabel } from '../requests/RecordsUi';

function moduleTemplate(name: string): string {
  return '#!name=' + name + '\n#!desc=\n\n[URL Rewrite]\n\n[MITM]\nhostname = %APPEND%\n';
}

function languageTag(): string {
  const loc: string = Strings.current();
  if (loc.indexOf('zh') === 0) {
    return 'zh-Hans';
  }
  return 'en';
}

@Component
export struct MitmModuleEditorView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  /** Spec name when editing an installed module; '' for a new module. */
  @Prop moduleName: string = '';
  onBack: () => void = () => {
  };

  @State name: string = '';
  @State text: string = '';
  @State moduleUrl: string = '';
  @State remoteText: string = '';

  private async previewLink(): Promise<void> {
    const url = this.moduleUrl.trim();
    if (!/^https?:\/\//i.test(url) || this.busy) {
      return;
    }
    this.busy = true;
    this.remoteText = '';
    try {
      const response = await fetchSubscription(url);
      if (url !== this.moduleUrl.trim()) {
        return;
      }
      if (response.ok) {
        this.remoteText = response.content;
        this.setNote('', false);
      } else {
        this.setNote(response.error, true);
      }
    } finally {
      this.busy = false;
    }
  }
  @State existing: boolean = false;
  @State loaded: boolean = false;
  @State busy: boolean = false;
  @State note: string = '';
  @State noteError: boolean = false;

  // parsed module view (mitm.readModule)
  @State parsed: boolean = false;
  @State format: string = '';
  @State metaName: string = '';
  @State metaDesc: string = '';
  @State args: MitmModuleArgument[] = [];
  @State viewCount: number = 0;
  @State issueLines: string[] = [];
  @State ruleCount: number = 0;
  @State ignoredCount: number = 0;
  @State declaredScripts: number = 0;
  @State asksConsent: boolean = false;
  @State offReason: string = '';

  @State scriptName: string = '';
  @State runOutput: string = '';
  @State showOutputDialog: boolean = false;
  @State showDeleteDialog: boolean = false;

  private mitm: MitmState | null = null;

  aboutToAppear(): void {
    this.mitm = ensureMitmState();
    this.loadModule();
  }

  private loadModule(): void {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    if (this.moduleName === '') {
      this.name = '';
      this.existing = false;
      this.text = moduleTemplate(Strings.t(K.mitmModule));
      this.loaded = true;
      return;
    }
    this.name = this.moduleName;
    this.existing = true;
    let path: string = '';
    for (const spec of m.prefs.modules) {
      if (spec.name === this.moduleName) {
        path = spec.path;
        break;
      }
    }
    const content: string = MitmStore.readModule(m.filesDir, path);
    if (content === '') {
      this.text = moduleTemplate(this.moduleName);
      this.setNote(Strings.t(K.mitmModuleFileMissing), true);
    } else {
      this.text = content;
      this.setNote('', false);
    }
    this.loaded = true;
    void this.validate();
  }

  private setNote(text: string, isError: boolean): void {
    this.note = text;
    this.noteError = isError;
  }

  /** mitm.readModule on the editor text. */
  private async validate(): Promise<void> {
    if (this.text.trim() === '') {
      this.setNote(Strings.t(K.mitmModuleInvalid), true);
      return;
    }
    this.busy = true;
    try {
      const view: MitmModuleView = await MitmApi.readModule(this.text, {}, {}, languageTag());
      this.format = view.format;
      this.metaName = view.meta.name;
      this.metaDesc = view.meta.desc;
      this.args = view.arguments.slice();
      this.viewCount = view.totalViews();
      this.ruleCount = view.rules.length;
      this.ignoredCount = view.ignored.length;
      this.declaredScripts = view.declaredScripts;
      this.asksConsent = view.asksConsent;
      this.offReason = view.off;
      const issues: string[] = [];
      for (const group of view.issues) {
        for (const issue of group.issues) {
          issues.push(group.list + ' #' + issue.index.toString() + ' [' + issue.kind + '] ' + issue.message);
        }
      }
      this.issueLines = issues;
      this.parsed = true;
      this.setNote(this.mitmModuleOk(view), !this.mitmModuleOk(view));
    } catch (err) {
      this.parsed = false;
      const msg: string = err instanceof Error ? (err as Error).message : String(err);
      this.setNote(Strings.t(K.mitmModuleReadFailed, [msg]), true);
    } finally {
      this.busy = false;
    }
  }

  private mitmModuleOk(view: MitmModuleView): string {
    const hasContent: boolean = view.rules.length > 0 || view.totalViews() > 0 || view.arguments.length > 0 ||
    view.resources.length > 0 || view.totalIssues() > 0;
    if (!hasContent) {
      return Strings.t(K.mitmModuleInvalid);
    }
    return '';
  }

  /** MitmState.saveModule(name, text). */
  private async save(): Promise<void> {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    const modName: string = this.name.trim();
    if (modName === '') {
      this.setNote(Strings.t(K.mitmModuleInvalid), true);
      return;
    }
    this.busy = true;
    const ok: boolean = await m.saveModule(modName, this.text);
    this.busy = false;
    if (ok) {
      this.existing = true;
      this.setNote(Strings.t(K.save) + ' ✓', false);
    } else {
      this.setNote(m.message !== '' ? m.message : Strings.t(K.mitmModuleInvalid), true);
    }
  }

  private async remove(): Promise<void> {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    this.busy = true;
    await m.deleteModule(this.moduleName);
    this.busy = false;
    this.existing = false;
    this.onBack();
  }

  private async runScript(): Promise<void> {
    const m: MitmState | null = this.mitm;
    const script: string = this.scriptName.trim();
    if (m === null || script === '') {
      return;
    }
    this.busy = true;
    const ok: boolean = await m.runScript(script);
    this.busy = false;
    if (!ok) {
      this.setNote(m.message !== '' ? m.message : Strings.t(K.mitmScriptNoOutput), true);
      return;
    }
    const out: MitmScriptOutput | null = m.lastScriptOutput;
    let text: string = '';
    if (out !== null) {
      if (out.error !== '') {
        text += out.error;
      }
      if (out.result !== '') {
        text += (text !== '' ? '\n' : '') + out.result;
      }
      for (const log of out.logs) {
        text += (text !== '' ? '\n' : '') + log;
      }
    }
    this.runOutput = text !== '' ? text : Strings.t(K.mitmScriptNoOutput);
    this.showOutputDialog = true;
  }

  @Builder
  headerRow() {
    Row({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.theme.colors.surface)
      .onClick(() => {
        this.onBack();
      })
      Text(Strings.t(this.existing ? K.mitmModule : K.mitmNewModule))
        .fontSize(this.theme.scaled(18))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.existing) {
        Text(Strings.t(K.delete))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.surface)
          .opacity(this.busy ? 0.45 : 1)
          .onClick(() => {
            if (!this.busy) {
              this.showDeleteDialog = true;
            }
          })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack() {
      Column({ space: 8 }) {
        this.headerRow()

        if (!this.existing) {
          Row({ space: 8 }) {
            TextInput({ text: this.moduleUrl, placeholder: 'https://…/module' })
              .layoutWeight(1).onChange((url: string) => {
                this.moduleUrl = url;
                this.remoteText = '';
              })
            Button(Strings.current() === 'zh' ? '预览' : 'Preview').enabled(!this.busy)
              .onClick(() => { this.previewLink(); })
          }.padding({ left: 14, right: 14 })
          if (this.remoteText !== '') {
            TextArea({ text: this.remoteText }).height(140).enableKeyboardOnFocus(false)
              .onChange((value: string) => { this.remoteText = value; })
            Button(Strings.current() === 'zh' ? '替换编辑器内容' : 'Replace editor text')
              .onClick(() => {
                this.text = this.remoteText;
                this.remoteText = '';
                this.parsed = false;
                this.validate();
              })
          }
          Row({ space: 8 }) {
            TextInput({ text: this.name, placeholder: Strings.t(K.nameKey) })
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurface)
              .placeholderColor(this.theme.colors.outline)
              .backgroundColor(this.theme.colors.surface)
              .borderRadius(14)
              .height(44)
              .layoutWeight(1)
              .onChange((value: string) => {
                this.name = value;
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
        }

        Row({ space: 8 }) {
          ActionButton({
            label: Strings.t(K.save),
            variant: 'filled',
            isEnabled: !this.busy && this.text.trim() !== '' && (this.existing || this.name.trim() !== ''),
            onTap: () => {
              void this.save();
            }
          })
          ActionButton({
            label: Strings.t(K.status),
            variant: 'tonal',
            isEnabled: !this.busy && this.text.trim() !== '',
            onTap: () => {
              void this.validate();
            }
          })
          ActionButton({
            label: Strings.t(K.delete),
            variant: 'destructive',
            isEnabled: this.existing && !this.busy,
            onTap: () => {
              this.showDeleteDialog = true;
            }
          })
        }
        .width('100%')
        .padding({ left: 14, right: 14 })

        if (this.note !== '') {
          Row() {
            NoticeBanner({ text: this.note, tone: this.noteError ? 'error' : 'success' })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
        }

        TextArea({ text: this.text, placeholder: moduleTemplate('name') })
          .fontSize(this.theme.scaled(13))
          .fontFamily('monospace')
          .fontColor(this.theme.colors.onSurface)
          .backgroundColor(this.theme.colors.surface)
          .borderRadius(16)
          .padding(12)
          .margin({ left: 14, right: 14, top: 2 })
          .layoutWeight(1)
          .onChange((value: string) => {
            this.text = value;
          })

        if (this.parsed) {
          Row() {
            Scroll() {
              Column({ space: 6 }) {
                Flex({ wrap: FlexWrap.Wrap }) {
                  Row() {
                    ToneLabel({ label: this.format, tone: 'neutral' })
                  }
                  .margin({ right: 6, bottom: 6 })
                  Row() {
                    ToneLabel({ label: 'views ' + this.viewCount.toString(), tone: 'neutral' })
                  }
                  .margin({ right: 6, bottom: 6 })
                  Row() {
                    ToneLabel({ label: 'rules ' + this.ruleCount.toString(), tone: 'neutral' })
                  }
                  .margin({ right: 6, bottom: 6 })
                  Row() {
                    ToneLabel({ label: 'ignored ' + this.ignoredCount.toString(), tone: 'neutral' })
                  }
                  .margin({ right: 6, bottom: 6 })
                  Row() {
                    ToneLabel({ label: 'scripts ' + this.declaredScripts.toString(), tone: 'neutral' })
                  }
                  .margin({ right: 6, bottom: 6 })
                }
                .width('100%')
                if (this.metaName !== '') {
                  Text('#!name=' + this.metaName + (this.metaDesc !== '' ? ' — ' + this.metaDesc : ''))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .width('100%')
                }
                if (this.offReason !== '') {
                  Row() {
                    NoticeBanner({ text: 'off: ' + this.offReason, tone: 'warning' })
                  }
                  .width('100%')
                }
                if (this.asksConsent) {
                  Row() {
                    NoticeBanner({ text: Strings.t(K.mitmModuleRiskTitle), tone: 'warning' })
                  }
                  .width('100%')
                }
                ForEach(this.args, (arg: MitmModuleArgument) => {
                  Text('arg ' + arg.name + ' [' + arg.kind + '] = ' + arg.defaultValue +
                    (arg.label !== '' ? '  (' + arg.label + ')' : '') + '  #L' + arg.line.toString())
                    .fontSize(this.theme.scaled(11))
                    .fontFamily('monospace')
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .width('100%')
                }, (arg: MitmModuleArgument) => arg.name + arg.defaultValue + arg.line.toString())
                ForEach(this.issueLines, (line: string, idx: number) => {
                  Text(line)
                    .fontSize(this.theme.scaled(11))
                    .fontFamily('monospace')
                    .fontColor(this.theme.colors.error)
                    .width('100%')
                }, (line: string, idx: number) => idx.toString() + line)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .height(140)
            .scrollBar(BarState.Off)
            .padding(12)
            .borderRadius(16)
            .backgroundColor(this.theme.colors.surface)
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
        }

        Row({ space: 8 }) {
          TextInput({ text: this.scriptName, placeholder: Strings.t(K.mitmRunScript) })
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.outline)
            .backgroundColor(this.theme.colors.surface)
            .borderRadius(14)
            .height(44)
            .layoutWeight(1)
            .onChange((value: string) => {
              this.scriptName = value;
            })
          ActionButton({
            label: Strings.t(K.mitmRunScript),
            variant: 'tonal',
            isEnabled: !this.busy && this.scriptName.trim() !== '',
            onTap: () => {
              void this.runScript();
            }
          })
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 12 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('100%')

      AppDialog({
        show: $showDeleteDialog,
        title: Strings.t(K.delete),
        message: this.moduleName + ' — ' + Strings.t(K.deleteTip, [Strings.t(K.mitmModule)]),
        confirmText: Strings.t(K.delete),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          void this.remove();
        }
      })

      AppDialog({
        show: $showOutputDialog,
        title: this.scriptName,
        message: this.runOutput,
        confirmText: Strings.t(K.copy),
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}

@Builder
export function mitmModuleEditorPageBuilder(arg: SubPageArg) {
  MitmModuleEditorView({ moduleName: arg.param })
}
