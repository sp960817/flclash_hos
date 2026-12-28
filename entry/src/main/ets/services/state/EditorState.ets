/**
 * WS3b — session singletons for the editor page and the rule / filter forms.
 *
 * A page cannot take constructor parameters through the SubPageRegistry
 * (`WrappedBuilder<[SubPageArg]>`), so callers hand work over like this:
 *
 *   EditorSession.open({
 *     title: 'Override', language: 'yaml', text: yaml,
 *     onSave: (text: string) => { ... }
 *   });
 *   // then push route 'editor' from your page's onOpen callback:
 *   //   params.onOpen('editor')  /  Shell.push('editor')
 *
 * The page consumes the pending request (`take()`), edits it and invokes the
 * callback. If the caller does not supply `title`, the page shows the
 * localized route title from the SubPageRegistry.
 *
 *   RuleFormSession.open({ rules, targets, onSave });
 *   // push 'rule_form'
 *
 *   FilterFormSession.open({ filters, onSave });
 *   // push 'filter_form'
 *
 * CustomProfileSession keeps the custom profile draft across visits; the
 * 'custom_profile' route is self-contained (no pending request required).
 */
import {
  CustomProfileDraft,
  EditorOpenOptions,
  EditorRequest,
  FilterDef,
  FilterFormOpenOptions,
  FilterFormRequest,
  RuleDef,
  RuleFormOpenOptions,
  RuleFormRequest,
  RULE_TARGET_NAMES
} from '../models/EditorModels';

export type SessionListener = () => void;

let sessionSeq: number = 0;

/** Unique id for rules / proxies created in this session. */
export function nextEditorId(prefix: string): string {
  sessionSeq++;
  return prefix + '-' + Date.now().toString() + '-' + sessionSeq.toString();
}

/** Built-in rule targets followed by caller-provided extra targets (deduped). */
export function mergeRuleTargets(extra: string[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < RULE_TARGET_NAMES.length; i++) {
    out.push(RULE_TARGET_NAMES[i]);
  }
  for (let i = 0; i < extra.length; i++) {
    const t: string = extra[i].trim();
    if (t !== '' && out.indexOf(t) < 0) {
      out.push(t);
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// EditorSession
// ---------------------------------------------------------------------------

export class EditorSession {
  private static request: EditorRequest | null = null;
  private static listeners: SessionListener[] = [];

  /** Opens a new editor session (replaces any pending one). Pair with push('editor'). */
  static open(options: EditorOpenOptions): EditorRequest {
    const req: EditorRequest = new EditorRequest();
    req.title = options.title !== undefined ? options.title : '';
    req.language = options.language !== undefined ? options.language : 'yaml';
    req.text = options.text;
    req.readOnly = options.readOnly !== undefined ? options.readOnly : false;
    req.lineNumbers = options.lineNumbers !== undefined ? options.lineNumbers : true;
    req.onSave = options.onSave !== undefined ? options.onSave : null;
    req.onCancel = options.onCancel !== undefined ? options.onCancel : null;
    EditorSession.request = req;
    EditorSession.notify();
    return req;
  }

  /** Returns the pending request and clears it (the page keeps its own copy). */
  static take(): EditorRequest | null {
    const req: EditorRequest | null = EditorSession.request;
    EditorSession.request = null;
    EditorSession.notify();
    return req;
  }

  static peek(): EditorRequest | null {
    return EditorSession.request;
  }

  static close(): void {
    EditorSession.request = null;
    EditorSession.notify();
  }

  static hasPending(): boolean {
    return EditorSession.request !== null;
  }

  static subscribe(listener: SessionListener): () => void {
    EditorSession.listeners.push(listener);
    return () => {
      EditorSession.removeListener(listener);
    };
  }

  private static removeListener(listener: SessionListener): void {
    const idx: number = EditorSession.listeners.indexOf(listener);
    if (idx >= 0) {
      EditorSession.listeners.splice(idx, 1);
    }
  }

  private static notify(): void {
    const copy: SessionListener[] = EditorSession.listeners.slice();
    for (let i = 0; i < copy.length; i++) {
      copy[i]();
    }
  }
}

// ---------------------------------------------------------------------------
// RuleFormSession
// ---------------------------------------------------------------------------

export class RuleFormSession {
  private static request: RuleFormRequest | null = null;
  private static listeners: SessionListener[] = [];

  static open(options: RuleFormOpenOptions): RuleFormRequest {
    const req: RuleFormRequest = new RuleFormRequest();
    req.title = options.title !== undefined ? options.title : '';
    req.rules = [];
    if (options.rules !== undefined) {
      for (let i = 0; i < options.rules.length; i++) {
        req.rules.push(options.rules[i].clone());
      }
    }
    req.targets = options.targets !== undefined ? options.targets.slice() : [];
    req.onSave = options.onSave !== undefined ? options.onSave : null;
    RuleFormSession.request = req;
    RuleFormSession.notify();
    return req;
  }

  static take(): RuleFormRequest | null {
    const req: RuleFormRequest | null = RuleFormSession.request;
    RuleFormSession.request = null;
    RuleFormSession.notify();
    return req;
  }

  static peek(): RuleFormRequest | null {
    return RuleFormSession.request;
  }

  static close(): void {
    RuleFormSession.request = null;
    RuleFormSession.notify();
  }

  static subscribe(listener: SessionListener): () => void {
    RuleFormSession.listeners.push(listener);
    return () => {
      const idx: number = RuleFormSession.listeners.indexOf(listener);
      if (idx >= 0) {
        RuleFormSession.listeners.splice(idx, 1);
      }
    };
  }

  private static notify(): void {
    const copy: SessionListener[] = RuleFormSession.listeners.slice();
    for (let i = 0; i < copy.length; i++) {
      copy[i]();
    }
  }
}

// ---------------------------------------------------------------------------
// FilterFormSession
// ---------------------------------------------------------------------------

export class FilterFormSession {
  private static request: FilterFormRequest | null = null;
  private static listeners: SessionListener[] = [];

  static open(options: FilterFormOpenOptions): FilterFormRequest {
    const req: FilterFormRequest = new FilterFormRequest();
    req.title = options.title !== undefined ? options.title : '';
    req.filters = [];
    if (options.filters !== undefined) {
      for (let i = 0; i < options.filters.length; i++) {
        req.filters.push(options.filters[i].clone());
      }
    }
    req.onSave = options.onSave !== undefined ? options.onSave : null;
    FilterFormSession.request = req;
    FilterFormSession.notify();
    return req;
  }

  static take(): FilterFormRequest | null {
    const req: FilterFormRequest | null = FilterFormSession.request;
    FilterFormSession.request = null;
    FilterFormSession.notify();
    return req;
  }

  static peek(): FilterFormRequest | null {
    return FilterFormSession.request;
  }

  static close(): void {
    FilterFormSession.request = null;
    FilterFormSession.notify();
  }

  static subscribe(listener: SessionListener): () => void {
    FilterFormSession.listeners.push(listener);
    return () => {
      const idx: number = FilterFormSession.listeners.indexOf(listener);
      if (idx >= 0) {
        FilterFormSession.listeners.splice(idx, 1);
      }
    };
  }

  private static notify(): void {
    const copy: SessionListener[] = FilterFormSession.listeners.slice();
    for (let i = 0; i < copy.length; i++) {
      copy[i]();
    }
  }
}

// ---------------------------------------------------------------------------
// CustomProfileSession — draft kept across visits to the 'custom_profile' route
// ---------------------------------------------------------------------------

export class CustomProfileSession {
  private static draft: CustomProfileDraft | null = null;
  private static listeners: SessionListener[] = [];

  /** Starts a fresh draft (when `reset` or no draft exists yet). */
  static ensureDraft(reset: boolean = false): CustomProfileDraft {
    if (reset || CustomProfileSession.draft === null) {
      CustomProfileSession.draft = new CustomProfileDraft();
      CustomProfileSession.notify();
    }
    return CustomProfileSession.draft;
  }

  static peek(): CustomProfileDraft | null {
    return CustomProfileSession.draft;
  }

  static setDraft(draft: CustomProfileDraft): void {
    CustomProfileSession.draft = draft;
    CustomProfileSession.notify();
  }

  static clear(): void {
    CustomProfileSession.draft = null;
    CustomProfileSession.notify();
  }

  static subscribe(listener: SessionListener): () => void {
    CustomProfileSession.listeners.push(listener);
    return () => {
      const idx: number = CustomProfileSession.listeners.indexOf(listener);
      if (idx >= 0) {
        CustomProfileSession.listeners.splice(idx, 1);
      }
    };
  }

  private static notify(): void {
    const copy: SessionListener[] = CustomProfileSession.listeners.slice();
    for (let i = 0; i < copy.length; i++) {
      copy[i]();
    }
  }
}
