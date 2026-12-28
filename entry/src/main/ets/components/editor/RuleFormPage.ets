/**
 * Rule builder — port of FlClash v0.9.7 `features/form/rule.dart`,
 * `features/form/rule_preset.dart` and `views/config/rules.dart` (added rules).
 *
 * `RuleEditor` is the per-rule form (action picker, content, target picker
 * with targets from proxy groups / rule providers / built-ins, custom exit
 * name, no-resolve / src switches). `RuleFormPage` is the list + presets page
 * pushed as route 'rule_form', driven by RuleFormSession.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import {
  customExitsOf,
  isBuiltinRuleTarget,
  RuleDef,
  RULE_ADDED_ACTIONS,
  RULE_PRESETS,
  RuleFormRequest,
  RulePresetDef,
  ruleHasParams
} from '../../services/models/EditorModels';
import { mergeRuleTargets, nextEditorId, RuleFormSession } from '../../services/state/EditorState';
import { ShellBack } from '../Shell';
import { AppStore } from '../../services/AppStore';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';
import { BottomSheet } from '../common/Sheet';
import { SwitchRow } from '../common/SwitchRow';
import { SectionHeader } from '../common/SectionHeader';
import { EmptyState } from '../common/EmptyState';
import { Glyph } from '../common/Glyph';

// ---------------------------------------------------------------------------
// RuleEditor — single rule form (add or edit)
// ---------------------------------------------------------------------------

@Component
export struct RuleEditor {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop targets: string[] = [];
  initial: RuleDef | null = null;
  onCommit: (rule: RuleDef) => void = () => {
  };
  onCancel: () => void = () => {
  };

  @State action: string = 'DOMAIN';
  @State content: string = '';
  @State target: string = 'DIRECT';
  @State useCustomExit: boolean = false;
  @State customExitName: string = '';
  @State noResolve: boolean = false;
  @State src: boolean = false;
  @State attempted: boolean = false;
  @State errorMsg: string = '';
  @State actionSheet: boolean = false;
  @State targetSheet: boolean = false;
  private editId: string = '';

  aboutToAppear(): void {
    const r: RuleDef | null = this.initial;
    if (r === null) {
      return;
    }
    this.editId = r.id;
    this.action = r.action;
    this.content = r.content;
    this.target = r.target;
    this.useCustomExit = r.customExit;
    this.customExitName = r.customExit ? r.target : '';
    this.noResolve = r.noResolve;
    this.src = r.src;
  }

  private allTargets(): string[] {
    return mergeRuleTargets(this.targets);
  }

  private payloadMessage(code: string): string {
    if (code === 'network') {
      return 'NETWORK expects tcp or udp';
    }
    if (code === 'numberRange') {
      return 'Invalid port / number range';
    }
    if (code === 'dscpRange') {
      return 'DSCP must be between 0 and 63';
    }
    return '';
  }

  private validate(): string {
    if (this.content.trim() === '') {
      return Strings.t(K.emptyTip, [Strings.t(K.content)]);
    }
    const probe: RuleDef = RuleDef.create('probe');
    probe.action = this.action;
    probe.content = this.content;
    const payloadErr: string = probe.payloadError();
    if (payloadErr !== '') {
      return this.payloadMessage(payloadErr);
    }
    if (this.useCustomExit) {
      const name: string = this.customExitName.trim();
      if (name === '') {
        return Strings.t(K.emptyTip, [Strings.t(K.nameKey)]);
      }
      if (this.allTargets().indexOf(name) >= 0) {
        return Strings.t(K.existsTip, [Strings.t(K.nameKey)]);
      }
    } else {
      if (this.target.trim() === '') {
        return Strings.t(K.splitStrategyNotEmpty);
      }
      if (this.allTargets().indexOf(this.target) < 0) {
        return Strings.t(K.invalidPolicy, [this.target]);
      }
    }
    return '';
  }

  private submit(): void {
    this.attempted = true;
    const msg: string = this.validate();
    this.errorMsg = msg;
    if (msg !== '') {
      return;
    }
    const out: RuleDef = this.initial !== null ? this.initial.clone()
      : RuleDef.create(this.editId !== '' ? this.editId : nextEditorId('rule'));
    out.action = this.action;
    out.content = this.content.trim();
    out.customExit = this.useCustomExit;
    out.target = this.useCustomExit ? this.customExitName.trim() : this.target;
    out.noResolve = this.noResolve;
    out.src = this.src;
    this.onCommit(out);
  }

  private targetLabel(): string {
    return this.useCustomExit ? Strings.t(K.customExit) + (this.customExitName.trim() !== '' ?
      ': ' + this.customExitName.trim() : '') : this.target;
  }

  private actionOptions(): string[] {
    if (RULE_ADDED_ACTIONS.indexOf(this.action) >= 0) {
      return RULE_ADDED_ACTIONS;
    }
    const out: string[] = [this.action];
    for (let i = 0; i < RULE_ADDED_ACTIONS.length; i++) {
      out.push(RULE_ADDED_ACTIONS[i]);
    }
    return out;
  }

  private targetOptions(): string[] {
    const out: string[] = this.allTargets();
    if (!this.useCustomExit && out.indexOf(this.target) < 0 && this.target !== '') {
      out.unshift(this.target);
    }
    return out;
  }

  @Builder
  errorBanner() {
    Row({ space: 8 }) {
      Text('!')
        .fontSize(this.theme.scaled(14))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.error)
      Text(this.errorMsg)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.error)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
    }
    .width('100%')
    .padding(12)
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surfaceContainerHigh)
    .margin({ top: 4, bottom: 2 })
  }

  @Builder
  selectRow(label: string, value: string, onTap: () => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text(value)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '48%' })
        .textAlign(TextAlign.End)
      Glyph({ icon: $r('app.media.ic_chevron_right'), iconSize: 18, tint: this.theme.colors.outline })
    }
    .width('100%')
    .padding({ top: 13, bottom: 13 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      onTap();
    })
  }

  /** FormRow + FormRowTextField: label on the left, bare right-aligned input. */
  @Builder
  inputRow(label: string, value: string, placeholder: string, onChange: (v: string) => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .constraintSize({ maxWidth: '50%' })
      TextInput({ text: value, placeholder: placeholder })
        .layoutWeight(1)
        .height(44)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor('#00000000')
        .padding(0)
        .textAlign(TextAlign.End)
        .caretColor(this.theme.colors.primary)
        .onChange((v: string) => {
          onChange(v);
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  actionPicker() {
    Scroll() {
      Column() {
        ForEach(this.actionOptions(), (item: string) => {
          Row({ space: 8 }) {
            Text(item)
              .fontSize(this.theme.scaled(14))
              .fontColor(item === this.action ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface)
              .fontFamily('monospace')
              .layoutWeight(1)
            if (item === this.action) {
              Glyph({ icon: $r('app.media.ic_check'), iconSize: 18, tint: this.theme.colors.primary })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(10)
          .backgroundColor(item === this.action ? this.theme.colors.primaryContainer : '#00000000')
          .onClick(() => {
            this.action = item;
            this.errorMsg = this.validate();
            this.actionSheet = false;
          })
        }, (item: string) => item)
      }
      .width('100%')
      .padding(4)
    }
    .width('100%')
    .scrollBar(BarState.Off)
    .constraintSize({ maxHeight: 220 })
    .backgroundColor(this.theme.colors.surfaceContainer)
    .borderRadius(12)
    .margin({ bottom: 8 })
  }

  @Builder
  targetPicker() {
    Scroll() {
      Column() {
        ForEach(this.targetOptions(), (item: string) => {
          Row({ space: 8 }) {
            Text(item)
              .fontSize(this.theme.scaled(14))
              .fontColor(!this.useCustomExit && item === this.target ?
              this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            if (isBuiltinRuleTarget(item)) {
              Text('built-in')
                .fontSize(this.theme.scaled(10))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor(this.theme.colors.surfaceContainerHigh)
            }
            if (!this.useCustomExit && item === this.target) {
              Glyph({ icon: $r('app.media.ic_check'), iconSize: 18, tint: this.theme.colors.primary })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(10)
          .backgroundColor(!this.useCustomExit && item === this.target ?
          this.theme.colors.primaryContainer : '#00000000')
          .onClick(() => {
            this.useCustomExit = false;
            this.target = item;
            this.errorMsg = this.validate();
            this.targetSheet = false;
          })
        }, (item: string) => item)
        Row({ space: 8 }) {
          Text(Strings.t(K.customExit))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.useCustomExit ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          if (this.useCustomExit) {
            Glyph({ icon: $r('app.media.ic_check'), iconSize: 18, tint: this.theme.colors.primary })
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .borderRadius(10)
        .backgroundColor(this.useCustomExit ? this.theme.colors.primaryContainer : '#00000000')
        .onClick(() => {
          this.useCustomExit = true;
          this.targetSheet = false;
        })
      }
      .width('100%')
      .padding(4)
    }
    .width('100%')
    .scrollBar(BarState.Off)
    .constraintSize({ maxHeight: 220 })
    .backgroundColor(this.theme.colors.surfaceContainer)
    .borderRadius(12)
    .margin({ bottom: 8 })
  }

  build() {
    Column() {
      SectionHeader({ title: Strings.t(K.basicInfo) })
      Card({ inset: 14 }) {
        Column() {
          this.selectRow(Strings.t(K.proxyType), this.action, () => {
            this.actionSheet = !this.actionSheet;
            this.targetSheet = false;
          })
          if (this.actionSheet) {
            this.actionPicker()
          }
          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
          this.inputRow(Strings.t(K.content), this.content, Strings.t(K.inputRuleContent),
            (value: string) => {
              this.content = value;
              if (this.attempted) {
                this.errorMsg = this.validate();
              }
            })
          if (ruleHasParams(this.action)) {
            Text('Optional parameters: src, no-resolve')
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ bottom: 8 })
          }
          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
          this.selectRow(Strings.t(K.splitStrategy), this.targetLabel(), () => {
            this.targetSheet = !this.targetSheet;
            this.actionSheet = false;
          })
          if (this.targetSheet) {
            this.targetPicker()
          }
          if (this.useCustomExit) {
            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
            this.inputRow(Strings.t(K.nameKey), this.customExitName, Strings.t(K.inputExitName),
              (value: string) => {
                this.customExitName = value;
                if (this.attempted) {
                  this.errorMsg = this.validate();
                }
              })
          }
        }
        .width('100%')
      }

      if (ruleHasParams(this.action)) {
        SectionHeader({ title: Strings.t(K.additionalParameters) })
        Card({ inset: 12 }) {
          Column() {
            SwitchRow({
              title: Strings.t(K.noResolveHostname),
              isOn: this.noResolve,
              onToggle: (value: boolean) => {
                this.noResolve = value;
              }
            })
            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
            SwitchRow({
              title: Strings.t(K.matchSourceIp),
              isOn: this.src,
              onToggle: (value: boolean) => {
                this.src = value;
              }
            })
          }
          .width('100%')
        }
      }

      if (this.attempted && this.errorMsg !== '') {
        this.errorBanner()
      }

      // ActionButton `stretch` is width('100%'); inside a multi-button Row it pushes
      // every sibling off-screen, so stretch is dropped and each button is centered
      // in its own weighted cell (same fix as DisclaimerPage consent bar).
      Row({ space: 10 }) {
        Row() {
          ActionButton({
            label: Strings.t(K.cancel),
            variant: 'tonal',
            onTap: () => {
              this.onCancel();
            }
          })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        Row() {
          ActionButton({
            label: Strings.t(K.save),
            variant: 'filled',
            onTap: () => {
              this.submit();
            }
          })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .margin({ top: 16 })
    }
    .width('100%')
  }
}

// ---------------------------------------------------------------------------
// RuleFormPage — added rules list + presets + editor
// ---------------------------------------------------------------------------

@Component
export struct RuleFormPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  @State loaded: boolean = false;
  @State title: string = '';
  @State targets: string[] = [];
  @State rules: RuleDef[] = [];
  @State editing: boolean = false;
  @State editIndex: number = -1;
  @State editInitial: RuleDef | null = null;
  @State presetsOpen: boolean = false;
  @State presetSelected: string[] = [];
  @State message: string = '';

  private onSaveCb: ((rules: RuleDef[]) => void) | null = null;

  aboutToAppear(): void {
    const req: RuleFormRequest | null = RuleFormSession.take();
    if (req === null) {
      this.message = Strings.t(K.editorUnavailable);
      return;
    }
    this.loaded = true;
    this.title = req.title;
    this.targets = req.targets.length > 0 ? req.targets.slice() : this.collectCoreTargets();
    this.rules = req.rules.slice();
    this.onSaveCb = req.onSave;
  }

  /** Fallback when the caller passed no targets: current groups + rule.list targets. */
  private collectCoreTargets(): string[] {
    const out: string[] = [];
    const store: AppStore = AppStore.get();
    for (let i = 0; i < store.groups.length; i++) {
      const name: string = store.groups[i].name;
      if (name !== '' && out.indexOf(name) < 0) {
        out.push(name);
      }
    }
    for (let i = 0; i < store.rules.length; i++) {
      const t: string = store.rules[i].proxy;
      if (t !== '' && !isBuiltinRuleTarget(t) && out.indexOf(t) < 0) {
        out.push(t);
      }
    }
    return out;
  }

  private knownTargets(): string[] {
    const known: string[] = mergeRuleTargets(this.targets);
    const exits: string[] = customExitsOf(this.rules);
    for (let i = 0; i < exits.length; i++) {
      if (known.indexOf(exits[i]) < 0) {
        known.push(exits[i]);
      }
    }
    return known;
  }

  private invalidMessage(rule: RuleDef): string {
    if (rule.customExit) {
      return '';
    }
    const target: string = rule.realTarget();
    if (target === '') {
      return Strings.t(K.splitStrategyNotEmpty);
    }
    if (this.knownTargets().indexOf(target) >= 0) {
      return '';
    }
    if (rule.action === 'SUB-RULE') {
      return Strings.t(K.invalidSubRule, [target]);
    }
    return Strings.t(K.invalidPolicy, [target]);
  }

  private startAdd(): void {
    this.editIndex = -1;
    this.editInitial = null;
    this.editing = true;
  }

  private startEdit(index: number): void {
    this.editIndex = index;
    this.editInitial = this.rules[index].clone();
    this.editing = true;
  }

  private commitRule(rule: RuleDef): void {
    const next: RuleDef[] = this.rules.slice();
    if (this.editIndex >= 0 && this.editIndex < next.length) {
      next[this.editIndex] = rule;
    } else {
      next.push(rule);
    }
    this.rules = next;
    this.editing = false;
    this.editInitial = null;
    this.editIndex = -1;
  }

  private deleteRule(index: number): void {
    const next: RuleDef[] = this.rules.slice();
    next.splice(index, 1);
    this.rules = next;
  }

  private togglePreset(key: string): void {
    const next: string[] = this.presetSelected.slice();
    const idx: number = next.indexOf(key);
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(key);
    }
    this.presetSelected = next;
  }

  private confirmPresets(): void {
    const next: RuleDef[] = this.rules.slice();
    for (let i = 0; i < RULE_PRESETS.length; i++) {
      const preset: RulePresetDef = RULE_PRESETS[i];
      if (this.presetSelected.indexOf(preset.key) < 0) {
        continue;
      }
      for (let j = 0; j < preset.rawRules.length; j++) {
        next.push(RuleDef.parse(preset.rawRules[j], nextEditorId('rule')));
      }
    }
    this.rules = next;
    this.presetSelected = [];
    this.presetsOpen = false;
  }

  private save(): void {
    if (this.onSaveCb !== null) {
      const out: RuleDef[] = [];
      for (let i = 0; i < this.rules.length; i++) {
        out.push(this.rules[i].clone());
      }
      this.onSaveCb(out);
    }
    RuleFormSession.close();
    ShellBack.dispatch();
  }

  private cancel(): void {
    RuleFormSession.close();
    ShellBack.dispatch();
  }

  private isValidColor(rule: RuleDef): string {
    const target: string = rule.realTarget();
    if (rule.customExit) {
      return this.theme.colors.primary;
    }
    if (target === 'DIRECT' || target === 'COMPATIBLE') {
      return this.theme.colors.success;
    }
    if (target === 'REJECT' || target === 'REJECT-DROP') {
      return this.theme.colors.warning;
    }
    if (target === 'PASS' || target === 'PASS-RULE' || target === 'GLOBAL') {
      return this.theme.colors.primary;
    }
    return this.theme.colors.onSurface;
  }

  build() {
    Column() {
      if (!this.loaded) {
        Column() {
          Text(this.message === '' ? Strings.t(K.editorUnavailable) : this.message)
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.editing) {
        Column() {
          Row({ space: 8 }) {
            Text(this.editIndex >= 0 ? Strings.t(K.editRule) : Strings.t(K.addRule))
              .fontSize(this.theme.scaled(20))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 4 })

          Scroll() {
            Column() {
              RuleEditor({
                targets: this.knownTargets(),
                initial: this.editInitial,
                onCommit: (rule: RuleDef) => {
                  this.commitRule(rule);
                },
                onCancel: () => {
                  this.editing = false;
                  this.editInitial = null;
                  this.editIndex = -1;
                }
              })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .layoutWeight(1)
      } else {
        Scroll() {
          Column() {
            Row({ space: 8 }) {
              Text(this.title !== '' ? this.title : Strings.t(K.addedRules))
                .fontSize(this.theme.scaled(20))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
              Text(Strings.t(K.quickActions))
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(this.theme.colors.surfaceContainerHigh)
                .onClick(() => {
                  this.presetsOpen = true;
                })
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
            .alignItems(VerticalAlign.Center)

            if (this.rules.length === 0) {
              EmptyState({
                icon: $r('app.media.ic_edit'),
                title: Strings.t(K.nullTip, [Strings.t(K.addedRules)])
              })
            } else {
              Card({ inset: 0 }) {
                Column() {
                  ForEach(this.rules, (rule: RuleDef, index: number) => {
                    Column() {
                      Row({ space: 8 }) {
                        Column({ space: 2 }) {
                          Text(rule.action)
                            .fontSize(this.theme.scaled(15))
                            .fontFamily('monospace')
                            .fontColor(this.theme.colors.onSurface)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          if (rule.realContent() !== '') {
                            Text(rule.realContent())
                              .fontSize(this.theme.scaled(13))
                              .fontFamily('monospace')
                              .fontColor(this.theme.colors.onSurfaceVariant)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                          }
                          if (this.invalidMessage(rule) !== '') {
                            Text(this.invalidMessage(rule))
                              .fontSize(this.theme.scaled(11))
                              .fontFamily(this.theme.fontFamily)
                              .fontColor(this.theme.colors.error)
                              .maxLines(2)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                          }
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)
                        .onClick(() => {
                          this.startEdit(index);
                        })

                        Text(rule.realTarget())
                          .fontSize(this.theme.scaled(13))
                          .fontFamily('monospace')
                          .fontColor(this.isValidColor(rule))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .constraintSize({ maxWidth: '30%' })
                          .textAlign(TextAlign.End)

                        Row() {
                          Glyph({
                            icon: $r('app.media.ic_edit'),
                            iconSize: 18,
                            tint: this.theme.colors.primary
                          })
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .onClick(() => {
                          this.startEdit(index);
                        })

                        Row() {
                          Glyph({
                            icon: $r('app.media.ic_delete'),
                            iconSize: 18,
                            tint: this.theme.colors.error
                          })
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .onClick(() => {
                          this.deleteRule(index);
                        })
                      }
                      .width('100%')
                      .padding({ left: 16, right: 8, top: 10, bottom: 10 })
                      .alignItems(VerticalAlign.Center)

                      if (index < this.rules.length - 1) {
                        Divider()
                          .color(this.theme.colors.outlineVariant)
                          .strokeWidth(0.5)
                      }
                    }
                  }, (rule: RuleDef, index: number) => rule.id + ':' + index.toString() + ':' + rule.rawValue())
                }
                .width('100%')
              }
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 24 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        Row({ space: 10 }) {
          Row() {
            ActionButton({
              label: Strings.t(K.cancel),
              variant: 'tonal',
              onTap: () => {
                this.cancel();
              }
            })
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          Row() {
            ActionButton({
              label: Strings.t(K.addRule),
              variant: 'tonal',
              onTap: () => {
                this.startAdd();
              }
            })
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          Row() {
            ActionButton({
              label: Strings.t(K.save),
              variant: 'filled',
              onTap: () => {
                this.save();
              }
            })
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 14 })
      }

      // presets sheet (rule_preset.dart RulePresetSheet)
      BottomSheet({ visible: $presetsOpen, title: Strings.t(K.quickActions), maxHeightRatio: 0.8 }) {
        Column() {
          Scroll() {
            Card({ inset: 0 }) {
              Column() {
                ForEach(RULE_PRESETS, (preset: RulePresetDef, index: number) => {
                  Column() {
                    Row({ space: 10 }) {
                      Column({ space: 3 }) {
                        Text(Strings.t(preset.labelKey))
                          .fontSize(this.theme.scaled(16))
                          .fontColor(this.theme.colors.onSurface)
                          .fontFamily(this.theme.fontFamily)
                          .width('100%')
                        ForEach(preset.rawRules, (raw: string) => {
                          Text(raw)
                            .fontSize(this.theme.scaled(12))
                            .fontFamily('monospace')
                            .fontColor(this.theme.colors.onSurfaceVariant)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                        }, (raw: string) => raw)
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      if (this.presetSelected.indexOf(preset.key) >= 0) {
                        Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
                      }
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                    .alignItems(VerticalAlign.Center)
                    .onClick(() => {
                      this.togglePreset(preset.key);
                    })

                    if (index < RULE_PRESETS.length - 1) {
                      Divider()
                        .color(this.theme.colors.outlineVariant)
                        .strokeWidth(0.5)
                    }
                  }
                }, (preset: RulePresetDef) => preset.key)
              }
              .width('100%')
            }
          }
          .width('100%')
          .scrollBar(BarState.Off)
          .constraintSize({ maxHeight: 440 })

          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.presetsOpen = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.confirm),
                variant: 'filled',
                isEnabled: this.presetSelected.length > 0,
                onTap: () => {
                  this.confirmPresets();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .padding({ top: 12, bottom: 8 })
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
