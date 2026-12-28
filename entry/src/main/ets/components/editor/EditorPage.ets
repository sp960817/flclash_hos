/**
 * Code / YAML text editor page (FlClash `pages/editor.dart` + `editor_view.dart`
 * + `editor_find_panel.dart`, rebuilt on ArkUI primitives).
 *
 * Matched vs FlClash (pragmatic port — no Flutter / Rust code_forge dependency):
 *  - text editing in a monospace multiline TextArea
 *  - line-number gutter (approximate vertical sync: the TextArea grows with its
 *    content inside the page Scroll, so gutter rows stay aligned)
 *  - caret-aware Clash YAML and JavaScript completion strip
 *  - undo / redo via a text snapshot history (cap 100), dirty tracking
 *  - find panel: find next / previous (case-insensitive, selection of the
 *    current match via TextAreaController.setTextSelection), replace current,
 *    replace all
 *  - read-only mode, save / cancel callbacks via EditorSession, discard confirm
 *  - FIX-D: syntax colouring via an "Aa" toggle — the editable body stays a
 *    plain TextArea, the toggle switches to a read-only preview rendered with
 *    a StyledString from services/EditorSyntax.tokenize() (yaml / js / json;
 *    colours adapt to the theme)
 *  - FIX-D: validation — yaml that looks like a full Clash config is checked
 *    with config.validate on a temp file under filesDir before Save (and on
 *    the Validate button), json is checked with JSON.parse; local yaml lint
 *    (tab indentation, duplicate top-level keys) always runs. Issues show in
 *    an inline panel; "Save anyway" is offered, and an offline core skips
 *    validation with a hint and still saves.
 * Simplified vs FlClash: no in-place highlight while typing, no tree-sitter
 * parsing, no per-keystroke highlight of ALL matches,
 * no auto-indent/auto-close brackets, no relaxed-YAML rewrite (only the core
 * validator + the local lint above); the current match is shown via selection
 * + "n / m" in the find bar.
 */
import { FrameCallback } from '@kit.ArkUI';
import { completionEdit, editorCompletions, EditorSuggestion, MAX_COMPLETION_LENGTH } from '../../services/EditorCompletion';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import { EditorLanguage, EditorRequest } from '../../services/models/EditorModels';
import { EditorSession } from '../../services/state/EditorState';
import { ConfigApi } from '../../services/ConfigApi';
import { AppStore } from '../../services/AppStore';
import {
  jsonErrorMessage,
  lintYamlText,
  looksLikeClashConfig,
  SyntaxToken,
  TK_ANCHOR,
  TK_BOOLEAN,
  TK_COMMENT,
  TK_DIRECTIVE,
  TK_KEY,
  TK_KEYWORD,
  TK_NUMBER,
  TK_OPERATOR,
  TK_PLAIN,
  TK_PUNCT,
  TK_STRING,
  tokenize
} from '../../services/EditorSyntax';
import { ShellBack } from '../Shell';
import { Card } from '../common/Card';
import { AppDialog } from '../common/Dialog';

const MAX_HISTORY: number = 100;

// Move the caret only after the controlled TextArea has received its new text.
class CompletionFrame extends FrameCallback {
  private move: () => void;

  constructor(move: () => void) {
    super();
    this.move = move;
  }

  onIdle(timeLeftInNano: number): void {
    this.move();
  }
}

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
  // FIX-D — syntax highlight preview + validation panel
  @State highlightMode: boolean = false;
  @State validating: boolean = false;
  @State issueOpen: boolean = false;
  @State issueTitle: string = '';
  @State issueSummary: string = '';
  @State issueLines: string[] = [];
  @State issueOk: boolean = false;
  @State issueCanForce: boolean = false;

  @State suggestions: EditorSuggestion[] = [];
  private completionTimer: number = -1;
  private editorFocused: boolean = false;
  private selectionCollapsed: boolean = true;
  private revision: number = 0;

  private onSaveCb: ((text: string) => void) | null = null;
  private onCancelCb: (() => void) | null = null;
  private controller: TextAreaController = new TextAreaController();
  private hlController: TextController = new TextController();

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

  aboutToDisappear(): void {
    this.editorFocused = false;
    this.dismissSuggestions();
  }

  private dismissSuggestions(): void {
    if (this.completionTimer >= 0) {
      clearTimeout(this.completionTimer);
      this.completionTimer = -1;
    }
    if (this.suggestions.length > 0) {
      this.suggestions = [];
    }
  }

  private canComplete(): boolean {
    return this.editorFocused && this.selectionCollapsed && !this.readOnly && !this.highlightMode &&
      !this.findOpen && !this.showDiscard && !this.issueOpen && !this.validating &&
      (this.language === 'yaml' || this.language === 'javascript') && this.text.length <= MAX_COMPLETION_LENGTH;
  }

  private queueSuggestions(): void {
    this.dismissSuggestions();
    if (!this.canComplete()) {
      return;
    }
    // onChange and selection events may arrive in either order. Read the
    // controller after both have settled, including caret-only movement.
    this.completionTimer = setTimeout(() => {
      this.completionTimer = -1;
      if (this.canComplete()) {
        const pos = this.controller.getCaretOffset().index;
        this.suggestions = editorCompletions(this.text, this.language, pos, pos);
      }
    }, 110);
  }

  private acceptSuggestion(item: EditorSuggestion): void {
    if (!this.canComplete() || this.controller.getCaretOffset().index !== item.end ||
      !this.suggestions.some((current: EditorSuggestion) => current.label === item.label &&
        current.start === item.start && current.end === item.end && current.insert === item.insert)) {
      this.dismissSuggestions();
      return;
    }
    const edit = completionEdit(this.text, item);
    this.applyEdit(edit.text);
    const revision = this.revision;
    this.getUIContext().postFrameCallback(new CompletionFrame(() => {
      if (this.canComplete() && this.revision === revision) {
        this.controller.caretPosition(edit.caret);
        this.dismissSuggestions();
      }
    }));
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
    this.dismissSuggestions();
    this.revision++;
    this.historyIndex = this.historyIndex - 1;
    this.text = this.history[this.historyIndex];
    this.recomputeMatches();
  }

  private redo(): void {
    if (!this.canRedo()) {
      return;
    }
    this.dismissSuggestions();
    this.revision++;
    this.historyIndex = this.historyIndex + 1;
    this.text = this.history[this.historyIndex];
    this.recomputeMatches();
  }

  private handleChange(value: string): void {
    if (value === this.text) {
      return;
    }
    this.dismissSuggestions();
    this.revision++;
    this.text = value;
    this.pushHistory(value);
    this.recomputeMatches();
    this.queueSuggestions();
  }

  private applyEdit(newText: string): void {
    this.dismissSuggestions();
    this.revision++;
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

  // ---- syntax highlight (read-only preview) ---------------------------------

  private colorFor(kind: string): string {
    const dark: boolean = this.theme.isDark;
    if (kind === TK_COMMENT) {
      return this.theme.colors.outline;
    }
    if (kind === TK_KEY) {
      return dark ? '#82AAFF' : '#0550AE';
    }
    if (kind === TK_STRING) {
      return dark ? '#A5D6A7' : '#0A7B35';
    }
    if (kind === TK_NUMBER) {
      return dark ? '#FFA657' : '#B35900';
    }
    if (kind === TK_BOOLEAN || kind === TK_KEYWORD) {
      return dark ? '#D2A8FF' : '#8250DF';
    }
    if (kind === TK_ANCHOR) {
      return dark ? '#FF7B72' : '#CF222E';
    }
    if (kind === TK_DIRECTIVE) {
      return dark ? '#79C0FF' : '#0969DA';
    }
    if (kind === TK_OPERATOR || kind === TK_PUNCT) {
      return this.theme.colors.onSurfaceVariant;
    }
    return this.theme.colors.onSurface;
  }

  /** Builds the StyledString for the current text and hands it to the preview Text. */
  private applyHighlight(): void {
    try {
      if (this.text.length > 200000) {
        // too large to style token by token — show the text uncoloured
        this.hlController.setStyledString(new StyledString(this.text));
        return;
      }
      const tokens: SyntaxToken[] = tokenize(this.text, this.language);
      const styles: StyleOptions[] = [];
      for (let i = 0; i < tokens.length; i++) {
        const tok: SyntaxToken = tokens[i];
        if (tok.kind === TK_PLAIN) {
          continue;
        }
        const opt: StyleOptions = {
          start: tok.start,
          length: tok.len,
          styledKey: StyledStringKey.FONT,
          styledValue: new TextStyle({ fontColor: this.colorFor(tok.kind) })
        };
        styles.push(opt);
      }
      this.hlController.setStyledString(new StyledString(this.text, styles));
    } catch (err) {
      this.message = 'Highlight unavailable';
    }
  }

  // ---- validation -----------------------------------------------------------

  private showIssues(title: string, summary: string, lines: string[], allGood: boolean,
    canForce: boolean): void {
    this.issueTitle = title;
    this.issueSummary = summary;
    this.issueLines = lines;
    this.issueOk = allGood;
    this.issueCanForce = canForce;
    this.issueOpen = true;
  }

  private closeIssues(): void {
    this.issueOpen = false;
    this.issueLines = [];
    this.issueCanForce = false;
  }

  private finishSave(): void {
    if (this.onSaveCb !== null) {
      this.onSaveCb(this.text);
    }
    EditorSession.close();
    ShellBack.dispatch();
  }

  /**
   * Runs config.validate on a temp file holding the current text (inside
   * filesDir — the core home). `fromSave` continues to save when there are no
   * issues; when the core is offline the validation is skipped with a hint
   * and the save still goes through. Never throws.
   */
  private async runConfigValidate(fromSave: boolean): Promise<void> {
    if (this.validating) {
      return;
    }
    this.validating = true;
    this.message = '';
    const local: string[] = lintYamlText(this.text);
    const coreIssues: string[] = [];
    let skipped: string = '';
    const store: AppStore = AppStore.get();
    if (store.filesDir === '' || !store.core.isConnected()) {
      skipped = 'Core offline — validation skipped';
    } else {
      const tmp: string = store.filesDir + '/editor_validate.yaml';
      let wrote: boolean = false;
      try {
        const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
        fs.writeSync(file.fd, this.text);
        fs.closeSync(file);
        wrote = true;
      } catch (err) {
        wrote = false;
      }
      if (!wrote) {
        skipped = 'Could not write the temp file — validation skipped';
      } else {
        try {
          const issues = await ConfigApi.validate(tmp);
          for (let i = 0; i < issues.length; i++) {
            const issue = issues[i];
            let line: string = '';
            if (issue.path !== '') {
              line += issue.path + ': ';
            } else if (issue.line >= 0) {
              line += 'line ' + (issue.line + 1).toString() + ': ';
            }
            coreIssues.push(line + issue.message);
          }
        } catch (err) {
          if (ConfigApi.isUnavailable(err)) {
            skipped = 'Core offline — validation skipped';
          } else {
            skipped = 'Validation skipped: ' + ConfigApi.describeError(err);
          }
        }
        try {
          fs.unlinkSync(tmp);
        } catch (err) {
          // best-effort temp cleanup
        }
      }
    }
    this.validating = false;
    const lines: string[] = local.concat(coreIssues);
    const summary: string = skipped !== '' ? skipped : lines.length.toString() + ' issue(s)';
    if (fromSave) {
      if (lines.length === 0) {
        if (skipped !== '') {
          this.message = skipped;
        }
        this.finishSave();
        return;
      }
      this.showIssues(Strings.t(K.configWarnings), summary, lines, false, true);
    } else if (lines.length === 0 && skipped === '') {
      this.showIssues(Strings.t(K.configWarnings), 'config.validate: no issues found', [], true, false);
    } else {
      this.showIssues(Strings.t(K.configWarnings), summary, lines, false, false);
    }
  }

  /** The explicit "Validate" toolbar action (never saves). */
  private runExplicitValidate(): void {
    if (this.validating) {
      return;
    }
    if (this.language === 'json') {
      const err: string = jsonErrorMessage(this.text);
      if (err === '') {
        this.showIssues('JSON', 'JSON is valid', [], true, false);
      } else {
        this.showIssues('JSON syntax', '1 issue(s)', [err], false, false);
      }
      return;
    }
    if (this.language === 'yaml') {
      if (looksLikeClashConfig(this.text)) {
        this.runConfigValidate(false);
        return;
      }
      const local: string[] = lintYamlText(this.text);
      const note: string = 'Local checks only (not a full Clash config)';
      if (local.length === 0) {
        this.showIssues(Strings.t(K.configWarnings), note, [], true, false);
      } else {
        this.showIssues(Strings.t(K.configWarnings), note, local, false, false);
      }
    }
  }

  // ---- save / cancel --------------------------------------------------------

  private doSave(): void {
    if (this.readOnly || this.validating) {
      return;
    }
    if (this.language === 'json') {
      const err: string = jsonErrorMessage(this.text);
      if (err !== '') {
        this.showIssues('JSON syntax', 'Invalid JSON — fix it or save anyway', [err], false, true);
        return;
      }
    } else if (this.language === 'yaml' && looksLikeClashConfig(this.text)) {
      this.runConfigValidate(true);
      return;
    }
    this.finishSave();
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
    let s: string = this.language.toUpperCase() + '  ' + Strings.t(K.list) + ': ' +
      this.lineCount().toString() + (this.isDirty() ? '  (modified)' : '');
    if (this.highlightMode) {
      s += '  (highlight preview)';
    }
    if (this.validating) {
      s += '  validating…';
    }
    return s;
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
                this.dismissSuggestions();
                this.findOpen = !this.findOpen;
              })
              this.toolButton('Aa', true, this.highlightMode, () => {
                this.dismissSuggestions();
                this.highlightMode = !this.highlightMode;
              })
              if (this.language === 'yaml' || this.language === 'json') {
                this.toolButton('Validate', !this.validating, false, () => {
                  this.runExplicitValidate();
                })
              }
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

        // validation result panel (FIX-D)
        if (this.issueOpen) {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text(this.issueTitle)
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.issueOk ? this.theme.colors.success : this.theme.colors.error)
                .layoutWeight(1)
              Text('✕')
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .padding(6)
                .onClick(() => {
                  this.closeIssues();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.issueSummary !== '') {
              Text(this.issueSummary)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .width('100%')
            }
            if (this.issueLines.length > 0) {
              Scroll() {
                Column({ space: 4 }) {
                  ForEach(this.issueLines, (line: string, index: number) => {
                    Text('• ' + line)
                      .fontSize(this.theme.scaled(12))
                      .fontColor(this.theme.colors.onSurface)
                      .width('100%')
                  }, (line: string, index: number) => index.toString() + ':' + line)
                }
                .width('100%')
              }
              .width('100%')
              .scrollBar(BarState.Auto)
              .constraintSize({ maxHeight: 140 })
            }
            if (this.issueCanForce) {
              Row({ space: 8 }) {
                this.toolButton(Strings.t(K.cancel), true, false, () => {
                  this.closeIssues();
                })
                this.toolButton('Save anyway', true, true, () => {
                  this.issueOpen = false;
                  this.finishSave();
                })
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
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
            if (this.highlightMode) {
              // read-only syntax-highlighted preview (StyledString)
              Text(undefined, { controller: this.hlController })
                .fontSize(14)
                .fontFamily('monospace')
                .lineHeight(20)
                .fontColor(this.theme.colors.onSurface)
                .backgroundColor(this.theme.colors.surfaceContainer)
                .padding({ left: 10, right: 10, top: 10, bottom: 10 })
                .layoutWeight(1)
                .constraintSize({ minHeight: 320 })
                .copyOption(CopyOptions.LocalDevice)
                .onAppear(() => {
                  this.applyHighlight();
                })
            } else {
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
                .onFocus(() => {
                  this.editorFocused = true;
                  this.queueSuggestions();
                })
                .onBlur(() => {
                  this.editorFocused = false;
                  this.dismissSuggestions();
                })
                .onTextSelectionChange((start: number, end: number) => {
                  this.selectionCollapsed = start === end;
                  this.queueSuggestions();
                })
                .onChange((value: string) => {
                  this.handleChange(value);
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
        .padding({ left: 12, right: 12 })

        if (this.suggestions.length > 0 && !this.readOnly && !this.highlightMode && !this.findOpen &&
          !this.validating && !this.issueOpen && !this.showDiscard) {
          Row({ space: 6 }) {
            Scroll() {
              Row({ space: 6 }) {
                ForEach(this.suggestions, (item: EditorSuggestion) => {
                  Row({ space: 8 }) {
                    Text(item.label)
                      .fontFamily('monospace')
                      .fontSize(this.theme.scaled(14))
                      .fontColor(this.theme.colors.primary)
                    if (item.detail !== '') {
                      Text(item.detail)
                        .fontSize(this.theme.scaled(12))
                        .fontColor(this.theme.colors.onSurfaceVariant)
                        .maxLines(1)
                        .constraintSize({ maxWidth: 150 })
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .backgroundColor(this.theme.colors.surfaceContainerHigh)
                  .borderRadius(10)
                  .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                  .focusable(false)
                  .onClick(() => {
                    this.acceptSuggestion(item);
                  })
                }, (item: EditorSuggestion) => JSON.stringify(item))
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .layoutWeight(1)
            Text('✕')
              .fontColor(this.theme.colors.onSurfaceVariant)
              .padding(10)
              .focusable(false)
              .onClick(() => {
                this.dismissSuggestions();
              })
          }
          .width('100%')
          .padding({ left: 12, right: 8, top: 4 })
        }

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
