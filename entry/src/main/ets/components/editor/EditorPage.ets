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
import { AppDialog } from '../common/Dialog';

const MAX_HISTORY: number = 100;
// FlClash `EditorFontSize.standard` (16) — the editor's own size setting is
// independent of the app text scale; gutter numbers are 12px (editor_view.dart).
const EDITOR_FONT_SIZE: number = 16;
const EDITOR_LINE_HEIGHT: number = 24;
const GUTTER_FONT_SIZE: number = 12;
const EDITOR_PADDING: number = 12;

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
  @State lineTotal: number = 1;
  @State originalText: string = '';
  @State showLineNumbers: boolean = true;
  @State history: string[] = [];
  @State historyIndex: number = 0;
  @State findOpen: boolean = false;
  @State replaceOpen: boolean = false;
  @State findQuery: string = '';
  @State replaceQuery: string = '';
  @State caseSensitive: boolean = false;
  @State regexMode: boolean = false;
  @State matchCount: number = 0;
  @State matchOrdinal: number = 0;
  private matches: number[] = [];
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
  private matchLens: number[] = [];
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
    this.updateText(req.text);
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
        const items: EditorSuggestion[] = editorCompletions(this.text, this.language, pos, pos);
        if (items.length > 0) {
          this.suggestions = items;
        }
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
    this.updateText(this.history[this.historyIndex]);
  }

  private redo(): void {
    if (!this.canRedo()) {
      return;
    }
    this.dismissSuggestions();
    this.revision++;
    this.historyIndex = this.historyIndex + 1;
    this.updateText(this.history[this.historyIndex]);
  }

  private handleChange(value: string): void {
    if (value === this.text) {
      return;
    }
    this.applyEdit(value);
    this.queueSuggestions();
  }

  private applyEdit(newText: string): void {
    this.dismissSuggestions();
    this.revision++;
    this.updateText(newText);
    this.pushHistory(newText);
  }

  private isDirty(): boolean {
    return this.text !== this.originalText;
  }

  // ---- find / replace -------------------------------------------------------

  private recomputeMatches(): void {
    const query: string = this.findQuery;
    if (query === '') {
      this.matches = [];
      this.matchLens = [];
      this.matchCount = 0;
      this.matchOrdinal = 0;
      return;
    }
    const found: number[] = [];
    const lens: number[] = [];
    if (this.regexMode) {
      // FlClash's regex find option: an invalid pattern simply has no matches.
      try {
        const re: RegExp = new RegExp(query, this.caseSensitive ? 'g' : 'gi');
        let guard: number = 0;
        let m: RegExpExecArray | null = re.exec(this.text);
        while (m !== null && guard < 100000) {
          found.push(m.index);
          lens.push(m[0].length);
          if (m[0].length === 0) {
            re.lastIndex = m.index + 1;
            if (m.index >= this.text.length) {
              break;
            }
          }
          m = re.exec(this.text);
          guard++;
        }
      } catch (err) {
        // invalid regular expression: zero matches
      }
    } else {
      const hay: string = this.caseSensitive ? this.text : this.text.toLowerCase();
      const needle: string = this.caseSensitive ? query : query.toLowerCase();
      let from: number = 0;
      while (from + needle.length <= hay.length) {
        const idx: number = hay.indexOf(needle, from);
        if (idx < 0) {
          break;
        }
        found.push(idx);
        lens.push(needle.length);
        from = idx + Math.max(1, needle.length);
      }
    }
    this.matches = found;
    this.matchLens = lens;
    this.matchCount = found.length;
    if (found.length === 0) {
      this.matchOrdinal = 0;
    } else if (this.matchOrdinal < 1 || this.matchOrdinal > found.length) {
      this.matchOrdinal = 1;
    }
  }

  private currentMatchLength(): number {
    const i: number = this.matchOrdinal - 1;
    if (i >= 0 && i < this.matchLens.length) {
      return this.matchLens[i];
    }
    return this.findQuery.length;
  }

  private selectCurrentMatch(): void {
    if (this.matchCount === 0) {
      return;
    }
    const idx: number = this.matches[this.matchOrdinal - 1];
    try {
      this.controller.setTextSelection(idx, idx + this.currentMatchLength());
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
      this.text.slice(idx + this.currentMatchLength());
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
      const len: number = i < this.matchLens.length ? this.matchLens[i] : this.findQuery.length;
      if (idx < cursor) {
        continue;
      }
      out += this.text.slice(cursor, idx) + this.replaceQuery;
      cursor = idx + len;
    }
    out += this.text.slice(cursor);
    this.applyEdit(out);
    this.selectCurrentMatch();
  }

  // ---- syntax highlight (read-only preview) ---------------------------------

  /**
   * Atom One Dark / Light token palette — the same highlight themes FlClash
   * uses in `editor_view.dart` (`atomOneDarkTheme` / `atomOneLightTheme`).
   */
  private colorFor(kind: string): string {
    const dark: boolean = this.theme.isDark;
    if (kind === TK_COMMENT) {
      return dark ? '#5C6370' : '#A0A1A6';
    }
    if (kind === TK_KEY) {
      return dark ? '#D19A66' : '#986801';
    }
    if (kind === TK_STRING) {
      return dark ? '#98C379' : '#50A14F';
    }
    if (kind === TK_NUMBER) {
      return dark ? '#D19A66' : '#986801';
    }
    if (kind === TK_BOOLEAN || kind === TK_KEYWORD) {
      return dark ? '#C678DD' : '#A626A4';
    }
    if (kind === TK_ANCHOR) {
      return dark ? '#E06C75' : '#E45649';
    }
    if (kind === TK_DIRECTIVE) {
      return dark ? '#56B6C2' : '#0184BC';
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

  // All mutations, including undo and replace, share a single line scan.
  private updateText(value: string): void {
    this.text = value;
    let lines: number = 1;
    let offset: number = value.indexOf('\n');
    while (offset >= 0) {
      lines++;
      offset = value.indexOf('\n', offset + 1);
    }
    if (lines !== this.lineTotal) {
      this.lineTotal = lines;
    }
    if (this.findOpen && this.findQuery !== '') {
      this.recomputeMatches();
    }
  }

  private gutterText(): string {
    const parts: string[] = [];
    for (let i = 1; i <= this.lineTotal; i++) {
      parts.push(i.toString());
    }
    return parts.join('\n');
  }

  private editorHeight(): number {
    const h: number = this.lineTotal * EDITOR_LINE_HEIGHT + EDITOR_PADDING * 2;
    return h < 320 ? 320 : h;
  }

  /**
   * Top clearance the floating find panel needs over the editor text, so the
   * first line stays below it (FlClash `_updateInnerPadding`).
   */
  private findPanelClearance(): number {
    if (!this.findOpen) {
      return 0;
    }
    return this.replaceOpen && !this.readOnly ? 180 : 136;
  }

  /** Inner (floating) find panel surface, lighter than the page in both modes. */
  private findPanelBg(): string {
    return this.theme.isDark ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surface;
  }

  /** Tonal chip/button background inside the find panel and form cards. */
  private tonalBg(): string {
    return this.theme.colors.surfaceContainer;
  }

  private toggleFind(): void {
    this.dismissSuggestions();
    this.findOpen = !this.findOpen;
    if (this.findOpen) {
      this.recomputeMatches();
    } else {
      this.matches = [];
      this.matchLens = [];
      this.matchCount = 0;
      this.replaceOpen = false;
    }
  }

  private setFindOption(caseSensitive: boolean, regexMode: boolean): void {
    this.caseSensitive = caseSensitive;
    this.regexMode = regexMode;
    this.matchOrdinal = 1;
    this.recomputeMatches();
    this.selectCurrentMatch();
  }

  private statusText(): string {
    let s: string = (this.title !== '' ? this.title + '  ·  ' : '') + this.language.toUpperCase() +
      '  ' + Strings.t(K.list) + ': ' + this.lineTotal.toString() +
      (this.isDirty() ? '  (modified)' : '');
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
    Button(label, { type: ButtonType.Normal })
      .fontSize(this.theme.scaled(13))
      .fontWeight(active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(enabled ? (active ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
        : this.theme.colors.outline)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(12)
      .backgroundColor(active ? this.theme.colors.primary : this.theme.colors.surfaceContainerHigh)
      .enabled(enabled)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
  }

  @Builder
  glyphButton(icon: Resource, active: boolean, enabled: boolean, label: string, onTap: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([active ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant])
    }
    .width(38)
    .height(38)
    .padding(0)
    .borderRadius(19)
    .backgroundColor(active ? this.theme.colors.primary : this.theme.colors.surfaceContainerHigh)
    .enabled(enabled)
    .accessibilityText(label)
    .bindTips(label)
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  @Builder
  panelToggle(label: string, active: boolean, a11yLabel: string, onTap: () => void) {
    Button(label, { type: ButtonType.Normal })
      .fontSize(this.theme.scaled(12))
      .fontWeight(active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(active ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .padding(0)
      .width(30)
      .height(30)
      .borderRadius(15)
      .backgroundColor(active ? this.theme.colors.primary : '#00000000')
      .accessibilityText(a11yLabel)
      .bindTips(a11yLabel)
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  navButton(icon: Resource, enabled: boolean, leading: boolean, label: string,
    onTap: () => void) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(icon).fontSize(18).fontColor([this.theme.colors.onSurface])
    }
    .width(36)
    .height(36)
    .padding(0)
    .borderRadius({
      topLeft: leading ? 10 : 0,
      bottomLeft: leading ? 10 : 0,
      topRight: leading ? 0 : 10,
      bottomRight: leading ? 0 : 10
    })
    .backgroundColor(this.theme.colors.surfaceContainer)
    .enabled(enabled)
    .accessibilityText(label)
    .bindTips(label)
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  @Builder
  smallAction(label: string, enabled: boolean, filled: boolean, onTap: () => void) {
    Button(label, { type: ButtonType.Normal })
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(enabled ? (filled ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
        : this.theme.colors.outline)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(10)
      .backgroundColor(filled ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .enabled(enabled)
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
          SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(40).fontColor([this.theme.colors.outline])
          Text(this.message === '' ? Strings.t(K.editorUnavailable) : this.message)
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .margin({ top: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        // The Shell / RouteHost header already shows the route title; this row
        // only carries the editor actions (search + confirm, FlClash scaffold).
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Blank()
            this.glyphButton($r('sys.symbol.magnifyingglass'), this.findOpen, true, Strings.t(K.search), () => {
              this.toggleFind();
            })
            if (!this.readOnly) {
              this.glyphButton($r('sys.symbol.checkmark'), this.isDirty(),
                this.isDirty() && !this.validating, Strings.t(K.save), () => {
                  this.doSave();
                })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 6, bottom: 2 })
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Row({ space: 6 }) {
              this.toolButton(Strings.t(K.undo), !this.readOnly && this.canUndo(), false, () => {
                this.undo();
              })
              this.toolButton(Strings.t(K.redo), !this.readOnly && this.canRedo(), false, () => {
                this.redo();
              })
              if (this.language === 'yaml' || this.language === 'json') {
                this.toolButton('Validate', !this.validating, false, () => {
                  this.runExplicitValidate();
                })
              }
              this.toolButton('Aa', true, this.highlightMode, () => {
                this.dismissSuggestions();
                this.highlightMode = !this.highlightMode;
              })
              if (this.allowLineNumbers) {
                this.toolButton('#', true, this.showLineNumbers, () => {
                  this.showLineNumbers = !this.showLineNumbers;
                })
              }
              this.toolButton(Strings.t(K.cancel), true, false, () => {
                this.requestCancel();
              })
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
        .padding({ bottom: 4 })

        // validation result panel (FIX-D) — ErrorBanner style card
        if (this.issueOpen) {
          Column() {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(this.issueOk ? '✓' : '!')
                  .fontSize(this.theme.scaled(14))
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.issueOk ? this.theme.colors.success : this.theme.colors.error)
                Text(this.issueTitle)
                  .fontSize(this.theme.scaled(14))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.issueOk ? this.theme.colors.success : this.theme.colors.error)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Button({ type: ButtonType.Normal }) {
                  SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([this.theme.colors.onSurfaceVariant])
                }
                .width(30)
                .height(30)
                .padding(0)
                .backgroundColor(Color.Transparent)
                .borderRadius(15)
                .accessibilityText(Strings.t(K.close))
                .bindTips(Strings.t(K.close))
                .onClick(() => {
                  this.closeIssues();
                })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if (this.issueSummary !== '') {
                Text(this.issueSummary)
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
              }
              if (this.issueLines.length > 0) {
                Scroll() {
                  Column({ space: 4 }) {
                    ForEach(this.issueLines, (line: string, index: number) => {
                      Text('• ' + line)
                        .fontSize(this.theme.scaled(12))
                        .fontColor(this.theme.colors.onSurface)
                        .fontFamily('monospace')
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
                  this.smallAction(Strings.t(K.cancel), true, false, () => {
                    this.closeIssues();
                  })
                  this.smallAction('Save anyway', true, true, () => {
                    this.issueOpen = false;
                    this.finishSave();
                  })
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(16)
            .backgroundColor(this.theme.colors.surfaceContainerHigh)
            .border({
              width: 1,
              color: this.issueOk ? this.theme.colors.success : this.theme.colors.error
            })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 8 })
        }

        // editor body — full-bleed surface, JetBrains-Mono-like monospace 16/24;
        // the find panel floats over its top (FlClash FindPanel)
        Stack({ alignContent: Alignment.Top }) {
          Scroll() {
            Row() {
              if (this.showLineNumbers) {
                Text(this.gutterText())
                  .fontSize(GUTTER_FONT_SIZE)
                  .fontFamily(this.theme.fontFamily !== '' ? this.theme.fontFamily : 'sans-serif')
                  .lineHeight(EDITOR_LINE_HEIGHT)
                  .fontColor(this.theme.colors.outline)
                  .textAlign(TextAlign.End)
                  .width(48)
                  .padding({ top: EDITOR_PADDING, right: 10, bottom: EDITOR_PADDING })
              }
              if (this.highlightMode) {
                // read-only syntax-highlighted preview (StyledString)
                Text(undefined, { controller: this.hlController })
                  .fontSize(EDITOR_FONT_SIZE)
                  .fontFamily('monospace')
                  .lineHeight(EDITOR_LINE_HEIGHT)
                  .fontColor(this.theme.colors.onSurface)
                  .padding({
                    left: EDITOR_PADDING,
                    right: EDITOR_PADDING,
                    top: EDITOR_PADDING,
                    bottom: EDITOR_PADDING
                  })
                  .layoutWeight(1)
                  .constraintSize({ minHeight: 320 })
                  .copyOption(CopyOptions.LocalDevice)
                  .onAppear(() => {
                    this.applyHighlight();
                  })
              } else {
                TextArea({ text: this.text, placeholder: '', controller: this.controller })
                  .fontSize(EDITOR_FONT_SIZE)
                  .fontFamily('monospace')
                  .lineHeight(EDITOR_LINE_HEIGHT)
                  .fontColor(this.theme.colors.onSurface)
                  .caretColor(this.theme.colors.primary)
                  .selectedBackgroundColor(this.theme.colors.primaryContainer)
                  .backgroundColor('#00000000')
                  .borderRadius(0)
                  .padding({
                    left: EDITOR_PADDING,
                    right: EDITOR_PADDING,
                    top: EDITOR_PADDING,
                    bottom: EDITOR_PADDING
                  })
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
            .padding({ top: this.findPanelClearance() })
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)
          .backgroundColor(this.theme.colors.surface)

          if (this.findOpen) {
            // The find panel floats over the top of the editor (raised card on a
            // surface-level band); the editor text keeps top clearance for it.
            Column() {
              Column({ space: 8 }) {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.magnifyingglass'))
                    .fontSize(18)
                    .fontColor([this.theme.colors.onSurfaceVariant])
                  TextInput({ text: this.findQuery, placeholder: Strings.t(K.search) })
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(this.theme.scaled(15))
                    .fontColor(this.theme.colors.onSurface)
                    .placeholderColor(this.theme.colors.outline)
                    .backgroundColor('#00000000')
                    .padding(0)
                    .caretColor(this.theme.colors.primary)
                    .onChange((value: string) => {
                      this.findQuery = value;
                      this.matchOrdinal = 1;
                      this.recomputeMatches();
                      this.selectCurrentMatch();
                    })
                    .onSubmit(() => {
                      this.findNext();
                    })
                  if (this.findQuery !== '') {
                    Text(this.matchCount === 0 ? Strings.t(K.none) :
                    this.matchOrdinal.toString() + '/' + this.matchCount.toString())
                      .fontSize(this.theme.scaled(13))
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .fontFamily(this.theme.fontFamily)
                      .margin({ right: 2 })
                  }
                  this.panelToggle('Aa', this.caseSensitive, Strings.t(K.matchCase), () => {
                    this.setFindOption(!this.caseSensitive, this.regexMode);
                  })
                  this.panelToggle('.*', this.regexMode, Strings.t(K.regex), () => {
                    this.setFindOption(this.caseSensitive, !this.regexMode);
                  })
                }
                .width('100%')
                .height(40)
                .padding({ left: 12, right: 4 })
                .borderRadius(20)
                .backgroundColor(this.tonalBg())
                .alignItems(VerticalAlign.Center)

                Row() {
                  Row() {
                    this.navButton($r('sys.symbol.chevron_up'), this.matchCount > 0, true,
                      Strings.t(K.previousMatch), () => {
                        this.findPrev();
                      })
                    this.navButton($r('sys.symbol.chevron_down'), this.matchCount > 0, false,
                      Strings.t(K.nextMatch), () => {
                        this.findNext();
                      })
                  }

                  if (!this.readOnly) {
                    Button({ type: ButtonType.Normal }) {
                      SymbolGlyph($r('sys.symbol.arrow_left_arrow_right'))
                        .fontSize(18)
                        .fontColor([this.replaceOpen ? this.theme.colors.onPrimary : this.theme.colors.onSurface])
                    }
                    .padding(0)
                    .width(36)
                    .height(36)
                    .borderRadius(10)
                    .backgroundColor(this.replaceOpen ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
                    .margin({ left: 8 })
                    .accessibilityText(Strings.t(K.replace))
                    .bindTips(Strings.t(K.replace))
                    .onClick(() => {
                      this.replaceOpen = !this.replaceOpen;
                    })
                  }

                  Blank()

                  Button({ type: ButtonType.Normal }) {
                    SymbolGlyph($r('sys.symbol.xmark')).fontSize(18).fontColor([this.theme.colors.onSurface])
                  }
                  .width(36)
                  .height(36)
                  .padding(0)
                  .borderRadius(10)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .accessibilityText(Strings.t(K.close))
                  .bindTips(Strings.t(K.close))
                  .onClick(() => {
                    this.toggleFind();
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (this.replaceOpen && !this.readOnly) {
                  Row({ space: 6 }) {
                    TextInput({ text: this.replaceQuery, placeholder: Strings.t(K.replace) })
                      .height(36)
                      .layoutWeight(1)
                      .fontSize(this.theme.scaled(14))
                      .fontColor(this.theme.colors.onSurface)
                      .placeholderColor(this.theme.colors.outline)
                      .backgroundColor(this.tonalBg())
                      .borderRadius(12)
                      .padding({ left: 12, right: 12 })
                      .caretColor(this.theme.colors.primary)
                      .onChange((value: string) => {
                        this.replaceQuery = value;
                      })
                    this.smallAction(Strings.t(K.replace), this.matchCount > 0, true, () => {
                      this.replaceCurrent();
                    })
                    this.smallAction(Strings.t(K.replaceAll), this.matchCount > 0, false, () => {
                      this.replaceAll();
                    })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
              }
              .width('100%')
              .padding(10)
              .borderRadius(16)
              .backgroundColor(this.findPanelBg())
              .border({ width: 1, color: this.theme.colors.outlineVariant })
              .shadow({ radius: 16, color: '#26000000', offsetY: 4 })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 8 })
            .backgroundColor(this.theme.colors.surfaceContainer)
          }
        }
        .layoutWeight(1)
        .width('100%')

        // completion popup — floating card (FlClash EditorCompletionPopup)
        if (this.suggestions.length > 0 && !this.readOnly && !this.highlightMode && !this.findOpen &&
          !this.validating && !this.issueOpen && !this.showDiscard) {
          Column() {
            Row({ space: 4 }) {
              Scroll() {
                Row({ space: 4 }) {
                  ForEach(this.suggestions, (item: EditorSuggestion) => {
                    Row({ space: 8 }) {
                      Text(item.label)
                        .fontFamily('monospace')
                        .fontSize(this.theme.scaled(15))
                        .fontColor(this.theme.colors.onSurface)
                      if (item.detail !== '') {
                        Text(item.detail)
                          .fontSize(this.theme.scaled(12))
                          .fontColor(this.theme.colors.onSurfaceVariant)
                          .fontFamily(this.theme.fontFamily)
                          .maxLines(1)
                          .constraintSize({ maxWidth: 150 })
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .backgroundColor(this.tonalBg())
                    .borderRadius(10)
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .focusable(false)
                    .onClick(() => {
                      this.acceptSuggestion(item);
                    })
                  }, (item: EditorSuggestion) => JSON.stringify(item))
                }
                .padding(6)
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .layoutWeight(1)

              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([this.theme.colors.onSurfaceVariant])
              }
              .width(32)
              .height(32)
              .padding(0)
              .backgroundColor(Color.Transparent)
              .borderRadius(16)
              .focusable(false)
              .accessibilityText(Strings.t(K.close))
              .bindTips(Strings.t(K.close))
              .onClick(() => {
                this.dismissSuggestions();
              })
            }
            .width('100%')
            .padding({ left: 4, right: 6, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor(this.findPanelBg())
            .border({ width: 1, color: this.theme.colors.outlineVariant })
            .shadow({ radius: 14, color: '#1F000000', offsetY: 2 })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        }

        // status bar
        Row({ space: 8 }) {
          Text(this.statusText())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 10 })
        .alignItems(VerticalAlign.Center)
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
