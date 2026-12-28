/**
 * First-run disclaimer consent (FlClash `views/disclaimer.dart` +
 * `acceptedDisclaimerVersion` pref).
 *
 * The pref lives in SettingsStore (filesDir/prefs.json) as a number:
 *   0 / absent → never accepted, DISCLAIMER_VERSION (1) → accepted.
 * Bump DISCLAIMER_VERSION in models/ToolsModels.ets to re-ask after a terms
 * change.
 *
 * First-run gate (integration): render `DisclaimerPage({ requireConsent: true,
 * onExit: ..., onAccepted: ... })` while `DisclaimerStore.needsConsent()`.
 */
import { SettingsStore } from './SettingsStore';
import { DISCLAIMER_VERSION, PREF_ACCEPTED_DISCLAIMER } from './models/ToolsModels';

export class DisclaimerStore {
  /** Version accepted by the user (0 = never). */
  static acceptedVersion(): number {
    return SettingsStore.get().getNumber(PREF_ACCEPTED_DISCLAIMER, 0);
  }

  static isAccepted(): boolean {
    return DisclaimerStore.acceptedVersion() >= DISCLAIMER_VERSION;
  }

  /** True until the user agrees to the current disclaimer version. */
  static needsConsent(): boolean {
    return !DisclaimerStore.isAccepted();
  }

  static accept(): void {
    SettingsStore.get().setNumber(PREF_ACCEPTED_DISCLAIMER, DISCLAIMER_VERSION);
  }

  /** Developer helper: forget the acceptance (re-shows the first-run gate). */
  static reset(): void {
    SettingsStore.get().remove(PREF_ACCEPTED_DISCLAIMER);
  }
}
