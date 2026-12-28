/**
 * Script library page (T6 — FlClash v0.9.7 `views/config/scripts.dart`):
 * list scripts (local file or remote URL + cached file), add from URL / file /
 * scratch, edit in the 'editor' route (via EditorSession, when that route is
 * registered), change URL, sync, reorder and delete. A script is bound to a
 * profile on the Extend page (`profile_override`) and its cached file path is
 * written to the Recipe `script` field.
 */
import { common } from '@kit.AbilityKit';
import { AppStore } from '../../services/AppStore';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { ScriptEntry, defaultLabelForUrl, formatDateTime, isHttpUrl } from '../../services/models/ProfileModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { EditorSession } from '../../services/state/EditorState';
import { SubPageRegistry } from '../../services/SubPageRegistry';
import {
  FetchResult,
  PickedFile,
  fetchSubscription,
  fileNameOf,
  pickAnyTextFile
} from '../../services/ProfileApi';
import { Card } from '../common/Card';
import { ActionButton } from '../common/ActionButton';
import { EmptyState } from '../common/EmptyState';
import { FormRow } from '../common/FormRow';
import { SectionHeader } from '../common/SectionHeader';
import { Glyph } from '../common/Glyph';
import { RouteHost } from './RouteHost';
import { PROFILE_CARD_RADIUS } from './ProfileTheme';

const SCRIPT_TEMPLATE: string = 'const main = (config) => {\n  return config;\n}';

@Component
export struct ScriptsPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State scripts: ScriptEntry[] = [];
  @State mode: string = '';
  @State urlInput: string = '';
  @State nameInput: string = '';
  @State renameInput: string = '';
  @State urlEdit: string = '';
  @State expandedId: string = '';
  @State status: string = '';
  @State busy: boolean = false;
  @State subRoute: string = '';
  @State subParam: string = '';
  private store: AppStore = AppStore.get();
  private state: ProfilesState = ProfilesState.ensure();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.state = ProfilesState.ensure();
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    this.scripts = this.state.scripts.slice();
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private editorAvailable(): boolean {
    return SubPageRegistry.get().has('editor');
  }

  /** Opens the 'editor' route in this page's RouteHost (dynamic: only when registered). */
  private openEditor(script: ScriptEntry): void {
    if (!this.editorAvailable()) {
      this.status = Strings.t(K.serviceComingSoon) + ' (editor)';
      return;
    }
    const content: string = this.state.scriptContent(script.id);
    const id: string = script.id;
    EditorSession.open({
      title: script.name,
      language: 'javascript',
      text: content !== '' ? content : SCRIPT_TEMPLATE,
      onSave: (text: string) => {
        const ok: boolean = this.state.updateScriptContent(id, text);
        this.status = ok ? (script.name + ': ' + Strings.t(K.save)) : 'save failed';
        this.sync();
      }
    });
    this.subRoute = 'editor';
    this.subParam = '';
  }

  private addNew(): void {
    const entry: ScriptEntry | null = this.state.addScript(Strings.t(K.script), SCRIPT_TEMPLATE, '');
    if (entry === null) {
      this.status = 'save failed';
      return;
    }
    this.status = '';
    this.sync();
    this.openEditor(entry);
  }

  private async addFromUrl(): Promise<void> {
    if (this.busy) {
      return;
    }
    const url: string = this.urlInput.trim();
    if (!isHttpUrl(url)) {
      this.status = 'Invalid URL';
      return;
    }
    this.busy = true;
    this.status = Strings.t(K.importUrl) + '…';
    try {
      const fetched: FetchResult = await fetchSubscription(url);
      if (!fetched.ok) {
        this.status = fetched.error !== '' ? fetched.error : 'download failed';
        return;
      }
      const base: string = this.nameInput.trim() !== '' ? this.nameInput.trim() : defaultLabelForUrl(url);
      const entry: ScriptEntry | null = this.state.addScript(base, fetched.content, url);
      if (entry === null) {
        this.status = 'save failed';
        return;
      }
      this.urlInput = '';
      this.nameInput = '';
      this.mode = '';
      this.status = entry.name;
      this.sync();
    } finally {
      this.busy = false;
    }
  }

  private async addFromFile(): Promise<void> {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx === undefined) {
      return;
    }
    const picked: PickedFile | null = await pickAnyTextFile(ctx, ['Scripts|.js,.ts,.mjs,.txt']);
    if (picked === null) {
      return;
    }
    const stem: string = picked.name.replace(new RegExp('\\.[A-Za-z0-9]+$'), '');
    const entry: ScriptEntry | null = this.state.addScript(stem !== '' ? stem : Strings.t(K.script),
      picked.content, '');
    if (entry === null) {
      this.status = 'save failed';
      return;
    }
    this.status = entry.name;
    this.sync();
  }

  private async syncScript(script: ScriptEntry): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.status = script.name + ': ' + Strings.t(K.sync) + '…';
    try {
      const ok: boolean = await this.state.syncScript(script.id);
      this.status = ok ? (script.name + ': ' + Strings.t(K.sync) + ' OK')
        : (this.state.message !== '' ? this.state.message : Strings.t(K.updateFailed));
      this.sync();
    } finally {
      this.busy = false;
    }
  }

  @Builder
  addPanel() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        ActionButton({
          label: Strings.t(K.startFromScratch),
          variant: 'tonal',
          isEnabled: !this.busy && this.editorAvailable(),
          onTap: () => {
            this.addNew();
          }
        })
        ActionButton({
          label: Strings.t(K.importUrl),
          variant: this.mode === 'url' ? 'filled' : 'tonal',
          isEnabled: !this.busy,
          onTap: () => {
            this.mode = this.mode === 'url' ? '' : 'url';
            this.status = '';
          }
        })
      }
      .width('100%')
      Row({ space: 8 }) {
        ActionButton({
          label: Strings.t(K.importFile),
          variant: 'tonal',
          isEnabled: !this.busy,
          onTap: () => {
            this.addFromFile();
          }
        })
      }
      .width('100%')

      if (this.mode === 'url') {
        Card({ inset: 8, cornerRadius: PROFILE_CARD_RADIUS, fill: 'container' }) {
          Column({ space: 6 }) {
            FormRow({
              label: Strings.t(K.url),
              text: this.urlInput,
              placeholder: 'https://…/script.js',
              onTextChange: (value: string) => {
                this.urlInput = value;
              }
            })
            FormRow({
              label: Strings.t(K.nameKey),
              text: this.nameInput,
              placeholder: Strings.t(K.options),
              onTextChange: (value: string) => {
                this.nameInput = value;
              }
            })
            Row() {
              ActionButton({
                label: this.busy ? Strings.t(K.updatingProfiles) : Strings.t(K.import),
                variant: 'filled',
                isEnabled: !this.busy,
                onTap: () => {
                  this.addFromUrl();
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .padding({ left: 4, right: 4, top: 4, bottom: 4 })
          }
          .width('100%')
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  scriptCard(script: ScriptEntry, index: number) {
    Column() {
      if (index > 0) {
        Divider()
          .color(this.theme.colors.outlineVariant)
          .strokeWidth(0.5)
          .opacity(0.6)
          .margin({ left: 12, right: 12 })
      }
      Column({ space: 8 }) {
        Row({ space: 12 }) {
          Row() {
            Glyph({ icon: $r('app.media.ic_edit'), iconSize: 20, tint: this.theme.colors.primary })
          }
          .width(36)
          .height(36)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.theme.colors.primaryContainer)

          Column({ space: 2 }) {
            Text(script.name)
              .fontSize(this.theme.scaled(16))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text((script.isRemote() ? Strings.t(K.remote) : Strings.t(K.local))
              + (script.lastUpdateMs > 0 ? ' · ' + formatDateTime(script.lastUpdateMs) : ''))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Image($r('app.media.ic_chevron_right'))
            .width(20)
            .height(20)
            .fillColor(this.theme.colors.outline)
            .objectFit(ImageFit.Contain)
            .rotate({ angle: this.expandedId === script.id ? 90 : 0 })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 12, bottom: 12 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          if (this.expandedId === script.id) {
            this.expandedId = '';
          } else {
            this.expandedId = script.id;
            this.renameInput = script.name;
            this.urlEdit = script.url;
          }
        })

        if (this.expandedId === script.id) {
          Column({ space: 8 }) {
            if (script.path !== '') {
              Text(fileNameOf(script.path))
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurfaceVariant)
                .width('100%')
            }
            FormRow({
              label: Strings.t(K.nameKey),
              text: this.renameInput,
              placeholder: script.name,
              onTextChange: (value: string) => {
                this.renameInput = value;
              }
            })
            FormRow({
              label: Strings.t(K.url),
              text: this.urlEdit,
              placeholder: 'https://…/script.js',
              onTextChange: (value: string) => {
                this.urlEdit = value;
              }
            })
            Row({ space: 8 }) {
              if (this.editorAvailable()) {
                ActionButton({
                  label: Strings.t(K.edit),
                  variant: 'tonal',
                  isEnabled: !this.busy,
                  onTap: () => {
                    this.openEditor(script);
                  }
                })
              }
              ActionButton({
                label: Strings.t(K.save),
                variant: 'tonal',
                isEnabled: this.renameInput.trim() !== '' || this.urlEdit.trim() !== script.url,
                onTap: () => {
                  if (this.renameInput.trim() !== '') {
                    this.state.renameScript(script.id, this.renameInput);
                  }
                  if (this.urlEdit.trim() !== script.url) {
                    this.state.setScriptUrl(script.id, this.urlEdit);
                  }
                  this.status = '';
                  this.sync();
                }
              })
            }
            .width('100%')
            if (script.isRemote()) {
              Row({ space: 8 }) {
                ActionButton({
                  label: Strings.t(K.sync),
                  variant: 'tonal',
                  isEnabled: !this.busy,
                  onTap: () => {
                    this.syncScript(script);
                  }
                })
              }
              .width('100%')
            }
            Row({ space: 8 }) {
              ActionButton({
                label: '↑',
                variant: 'tonal',
                isEnabled: !this.busy,
                onTap: () => {
                  this.state.moveScript(script.id, -1);
                  this.sync();
                }
              })
              ActionButton({
                label: '↓',
                variant: 'tonal',
                isEnabled: !this.busy,
                onTap: () => {
                  this.state.moveScript(script.id, 1);
                  this.sync();
                }
              })
              ActionButton({
                label: Strings.t(K.delete),
                variant: 'text',
                isEnabled: !this.busy,
                onTap: () => {
                  this.state.removeScript(script.id);
                  if (this.expandedId === script.id) {
                    this.expandedId = '';
                  }
                  this.sync();
                }
              })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 10, right: 10, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
  }

  @Builder
  list() {
    Scroll() {
      Column({ space: 12 }) {
        SectionHeader({ title: Strings.t(K.script), inset: 4 })
        Text(Strings.t(K.goToConfigureScript))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ left: 4, right: 4 })
        this.addPanel()
        if (this.status !== '') {
          Text(this.status)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        if (this.scripts.length === 0) {
          EmptyState({
            title: Strings.t(K.nullTip, [Strings.t(K.script)]),
            description: Strings.t(K.startFromScratch),
            icon: $r('app.media.ic_edit')
          })
        } else {
          Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column() {
              ForEach(this.scripts, (script: ScriptEntry, index: number) => {
                this.scriptCard(script, index)
              }, (script: ScriptEntry, index: number) => script.id + '|' + script.name + '|' + script.url + '|'
                + script.lastUpdateMs.toString() + '|' + index.toString() + '|'
                + (this.expandedId === script.id ? '1' : '0')
                + '|' + this.renameInput + '|' + this.urlEdit)
            }
            .width('100%')
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 32 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
  }

  build() {
    Stack() {
      if (this.subRoute !== '') {
        RouteHost({
          route: this.subRoute,
          param: this.subParam,
          onBack: () => {
            this.subRoute = '';
            this.subParam = '';
            this.sync();
          }
        })
      } else {
        this.list()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
