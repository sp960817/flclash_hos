/**
 * Code / YAML text editor page (FlClash `pages/editor.dart` + `editor_view.dart`
 * + `editor_find_panel.dart`, rebuilt on ArkUI primitives).
 *
 * Matched vs FlClash (pragmatic port — no Flutter / Rust code_forge dependency):
 *  - text editing in a monospace multiline TextArea
 *  - line-number gutter (approximate vertical sync: the TextArea grows with its
 *    content inside the page Scroll, so gutter rows stay aligned)
 *  - undo / redo via a text snapshot history (cap 100), dirty tracking
 *  - find panel: find next / previous (case-insensitive, selection of the
 *    current match via TextAreaController.setTextSelection), replace current,
 *    replace all
 *  - read-only mode, save / cancel callbacks via EditorSession, discard confirm
 * Simplified vs FlClash: syntax highlighting, tree-sitter parsing, completion
 * popups, relaxed-YAML schema checks, per-keystroke highlight of ALL matches
 * and auto-indent/auto-close brackets are not implemented; the current match
 * is shown via selection + "n / m" in the find bar.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import { EditorLanguage, EditorRequest } from '../../services/models/EditorModels';
import { EditorSession } from '../../services/state/EditorState';
import { ShellBack } from '../Shell';
import { Card } from '../common/Card';
import { AppDialog } from '../common/Dialog';

const MAX_HISTORY: number = 100;

@Component
export struct EditorPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  @State loaded: boolean = false;
  @State title: string = '';
  @State language: EditorLanguage = 'yaml';
  @State readOnly: boolean = false;
  @State allowLineNumbers: boolean = true;
  @State text: string = '';
  @State originalText: string = '';
  @State showLineNumbers: boolean = true;
  @State history: string[] = [];
  @State historyIndex: number = 0;
  @State findOpen: boolean = false;
  @State findQuery: string = '';
  @State replaceQuery: string = '';
  @State matchCount: number = 0;
  @State matchOrdinal: number = 0;
  @State matches: number[] = [];
  @State message: string = '';
  @State showDiscard: boolean = false;

  private onSaveCb: ((text: string) => void) | null = null;
  private onCancelCb: (() => void) | null = null;
  private controller: TextAreaController = new TextAreaController();

  aboutToAppear(): void {
    const req: EditorRequest | null = EditorSession.take();
    if (req === null) {
      this.message = Strings.t(K.editorUnavailable);
      return;
    }
    this.loaded = true;
    this.title = req.title;
    this.language = req.language;
    this.readOnly = req.readOnly;
    this.allowLineNumbers = req.lineNumbers;
    this.showLineNumbers = req.lineNumbers;
    this.text = req.text;
    this.originalText = req.text;
    this.history = [req.text];
    this.historyIndex = 0;
    this.onSaveCb = req.onSave;
    this.onCancelCb = req.onCancel;
  }

  // ---- history --------------------------------------------------------------

  private pushHistory(value: string): void {
    if (this.history.length === 0) {
      this.history = [value];
      this.historyIndex = 0;
      return;
    }
    if (this.history[this.historyIndex] === value) {
      return;
    }
    let next: string[] = this.history.slice(0, this.historyIndex + 1);
    next.push(value);
    if (next.length > MAX_HISTORY) {
      next = next.slice(next.length - MAX_HISTORY);
    }
    this.history = next;
    this.historyIndex = next.length - 1;
  }

  private canUndo(): boolean {
    return this.historyIndex > 0;
  }

  private canRedo(): boolean {
    return this.historyIndex < this.history.length - 1;
  }

  private undo(): void {
    if (!this.canUndo()) {
      return;
    }
    this.historyIndex = this.historyIndex - 1;
    this.text = this.history[this.historyIndex];
    this.recomputeMatches();
  }

  private redo(): void {
    if (!this.canRedo()) {
      return;
    }
    this.historyIndex = this.historyIndex + 1;
    this.text = this.history[this.historyIndex];
    this.recomputeMatches();
  }

  private handleChange(value: string): void {
    if (value === this.text) {
      return;
    }
    this.text = value;
    this.pushHistory(value);
    this.recomputeMatches();
  }

  private applyEdit(newText: string): void {
    this.text = newText;
    this.pushHistory(newText);
    this.recomputeMatches();
  }

  private isDirty(): boolean {
    return this.text !== this.originalText;
  }

  // ---- find / replace -------------------------------------------------------

  private recomputeMatches(): void {
    const query: string = this.findQuery;
    if (query === '') {
      this.matches = [];
      this.matchCount = 0;
      this.matchOrdinal = 0;
      return;
    }
    const hay: string = this.text.toLowerCase();
    const needle: string = query.toLowerCase();
    const found: number[] = [];
    let from: number = 0;
    while (from + needle.length <= hay.length) {
      const idx: number = hay.indexOf(needle, from);
      if (idx < 0) {
        break;
      }
      found.push(idx);
      from = idx + Math.max(1, needle.length);
    }
    this.matches = found;
    this.matchCount = found.length;
    if (found.length === 0) {
      this.matchOrdinal = 0;
    } else if (this.matchOrdinal < 1 || this.matchOrdinal > found.length) {
      this.matchOrdinal = 1;
    }
  }

  private selectCurrentMatch(): void {
    if (this.matchCount === 0) {
      return;
    }
    const idx: number = this.matches[this.matchOrdinal - 1];
    try {
      this.controller.setTextSelection(idx, idx + this.findQuery.length);
    } catch (err) {
      // selection is best-effort
    }
  }

  private findNext(): void {
    if (this.matchCount === 0) {
      return;
    }
    this.matchOrdinal = this.matchOrdinal >= this.matchCount ? 1 : this.matchOrdinal + 1;
    this.selectCurrentMatch();
  }

  private findPrev(): void {
    if (this.matchCount === 0) {
      return;
    }
    this.matchOrdinal = this.matchOrdinal <= 1 ? this.matchCount : this.matchOrdinal - 1;
    this.selectCurrentMatch();
  }

  private replaceCurrent(): void {
    if (this.matchCount === 0 || this.readOnly) {
      return;
    }
    const idx: number = this.matches[this.matchOrdinal - 1];
    const newText: string = this.text.slice(0, idx) + this.replaceQuery +
      this.text.slice(idx + this.findQuery.length);
    this.applyEdit(newText);
    if (this.matchCount > 0 && this.matchOrdinal > this.matchCount) {
      this.matchOrdinal = this.matchCount;
    }
    this.selectCurrentMatch();
  }

  private replaceAll(): void {
    if (this.matchCount === 0 || this.readOnly) {
      return;
    }
    let out: string = '';
    let cursor: number = 0;
    for (let i = 0; i < this.matches.length; i++) {
      const idx: number = this.matches[i];
      out += this.text.slice(cursor, idx) + this.replaceQuery;
      cursor = idx + this.findQuery.length;
    }
    out += this.text.slice(cursor);
    this.applyEdit(out);
    this.selectCurrentMatch();
  }

  // ---- save / cancel --------------------------------------------------------

  private doSave(): void {
    if (this.readOnly) {
      return;
    }
    if (this.onSaveCb !== null) {
      this.onSaveCb(this.text);
    }
    EditorSession.close();
    ShellBack.dispatch();
  }

  private doCancel(): void {
    if (this.onCancelCb !== null) {
      this.onCancelCb();
    }
    EditorSession.close();
    ShellBack.dispatch();
  }

  private requestCancel(): void {
    if (this.isDirty() && !this.readOnly) {
      this.showDiscard = true;
      return;
    }
    this.doCancel();
  }

  // ---- layout helpers -------------------------------------------------------

  private lineCount(): number {
    let n: number = 1;
    for (let i = 0; i < this.text.length; i++) {
      if (this.text.charCodeAt(i) === 10) {
        n++;
      }
    }
    return n;
  }

  private gutterText(): string {
    const n: number = this.lineCount();
    const parts: string[] = [];
    for (let i = 1; i <= n; i++) {
      parts.push(i.toString());
    }
    return parts.join('\n');
  }

  private editorHeight(): number {
    const h: number = this.lineCount() * 20 + 40;
    return h < 320 ? 320 : h;
  }

  private statusText(): string {
    return this.language.toUpperCase() + '  ' + Strings.t(K.list) + ': ' +
      this.lineCount().toString() + (this.isDirty() ? '  (modified)' : '');
  }

  @Builder
  toolButton(label: string, enabled: boolean, active: boolean, onTap: () => void) {
    Text(label)
      .fontSize(this.theme.scaled(13))
      .fontWeight(active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(enabled ? (active ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
        : this.theme.colors.outline)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(10)
      .backgroundColor(active ? this.theme.colors.primary : this.theme.colors.surfaceContainerHigh)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
  }

  build() {
    Column() {
      if (!this.loaded) {
        Column() {
          Text(this.message === '' ? Strings.t(K.editorUnavailable) : this.message)
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        // title + toolbar
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.title === '' ? Strings.t(K.edit) : this.title)
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Row({ space: 6 }) {
              this.toolButton(Strings.t(K.undo), !this.readOnly && this.canUndo(), false, () => {
                this.undo();
              })
              this.toolButton(Strings.t(K.redo), !this.readOnly && this.canRedo(), false, () => {
                this.redo();
              })
              this.toolButton(Strings.t(K.search), true, this.findOpen, () => {
                this.findOpen = !this.findOpen;
              })
              if (this.allowLineNumbers) {
                this.toolButton('#', true, this.showLineNumbers, () => {
                  this.showLineNumbers = !this.showLineNumbers;
                })
              }
              if (!this.readOnly) {
                this.toolButton(Strings.t(K.save), true, true, () => {
                  this.doSave();
                })
              }
              this.toolButton(Strings.t(K.cancel), true, false, () => {
                this.requestCancel();
              })
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 6 })

        // find / replace panel
        if (this.findOpen) {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              TextInput({ text: this.findQuery, placeholder: Strings.t(K.search) })
                .height(38)
                .layoutWeight(1)
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurface)
                .placeholderColor(this.theme.colors.outline)
                .backgroundColor(this.theme.colors.surfaceContainer)
                .borderRadius(10)
                .onChange((value: string) => {
                  this.findQuery = value;
                  this.matchOrdinal = 1;
                  this.recomputeMatches();
                  this.selectCurrentMatch();
                })
              Text(this.matchCount === 0 ? '0/0' : this.matchOrdinal.toString() + '/' + this.matchCount.toString())
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .width(44)
                .textAlign(TextAlign.Center)
              this.toolButton('‹', this.matchCount > 0, false, () => {
                this.findPrev();
              })
              this.toolButton('›', this.matchCount > 0, false, () => {
                this.findNext();
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (!this.readOnly) {
              Row({ space: 8 }) {
                TextInput({ text: this.replaceQuery, placeholder: Strings.t(K.replace) })
                  .height(38)
                  .layoutWeight(1)
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurface)
                  .placeholderColor(this.theme.colors.outline)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .borderRadius(10)
                  .onChange((value: string) => {
                    this.replaceQuery = value;
                  })
                this.toolButton(Strings.t(K.replace), this.matchCount > 0, false, () => {
                  this.replaceCurrent();
                })
                this.toolButton(Strings.t(K.replaceAll), this.matchCount > 0, false, () => {
                  this.replaceAll();
                })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 6, bottom: 8 })
          .backgroundColor(this.theme.colors.surfaceContainerHigh)
        }

        // editor body
        Scroll() {
          Row() {
            if (this.showLineNumbers) {
              Text(this.gutterText())
                .fontSize(14)
                .fontFamily('monospace')
                .lineHeight(20)
                .fontColor(this.theme.colors.outline)
                .textAlign(TextAlign.End)
                .width(42)
                .padding({ top: 10, right: 6, bottom: 10 })
                .backgroundColor(this.theme.colors.surfaceContainerHigh)
            }
            TextArea({ text: this.text, placeholder: '', controller: this.controller })
              .fontSize(14)
              .fontFamily('monospace')
              .fontColor(this.theme.colors.onSurface)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .borderRadius(0)
              .padding({ left: 10, right: 10, top: 10, bottom: 10 })
              .layoutWeight(1)
              .height(this.editorHeight())
              .enabled(!this.readOnly)
              .onChange((value: string) => {
                this.handleChange(value);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
        .padding({ left: 12, right: 12 })

        // status bar
        Row({ space: 8 }) {
          Text(this.statusText())
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .layoutWeight(1)
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.error)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 10 })
      }

      AppDialog({
        show: $showDiscard,
        title: Strings.t(K.cancel),
        message: Strings.t(K.saveChanges),
        confirmText: Strings.t(K.confirm),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          this.doCancel();
        },
        onCancel: () => {
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
