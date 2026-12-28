/**
 * Installed-app enumeration for the access-control picker.
 *
 * On HarmonyOS NEXT a normal app cannot list every installed bundle: the
 * SDK 26 enumerator `bundleManager.getInstalledBundleList` is gated by
 * `ohos.permission.ENTERPRISE_GET_INSTALLED_BUNDLE_LIST` (and the legacy
 * `bundle.getAllBundleInfo` by `ohos.permission.GET_BUNDLE_INFO_PRIVILEGED`).
 * So `AppList.load()` tries the enumerator, reports `permissionDenied` when
 * the system answers 201, and the picker falls back to manual bundle-name
 * entry (validated bundle names, resolved to a label via `bundleManager.getBundleInfo`
 * when `ohos.permission.GET_BUNDLE_INFO` is granted).
 *
 * App icons of other bundles need the target app's resource manager and are
 * not fetched (the UI uses initial avatars with a stable tint).
 */
import { bundleManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppEntry, AppListResult } from './models/ToolsModels';

const DOMAIN: number = 0x0000;
const TAG: string = 'AppList';

const LIST_FLAGS: number = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
  | bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT;
const INFO_FLAGS: number = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
  | bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT;

export class AppList {
  private static cached: AppListResult | null = null;

  /**
   * Lists installed apps. `force` re-queries the system. On failure the
   * returned result has `permissionDenied`/`message` set and an empty list.
   */
  static async load(force: boolean = false): Promise<AppListResult> {
    if (!force && AppList.cached !== null) {
      return AppList.cached;
    }
    const result: AppListResult = new AppListResult();
    try {
      const infos: bundleManager.BundleInfo[] = await bundleManager.getInstalledBundleList(LIST_FLAGS);
      const apps: AppEntry[] = [];
      for (let i = 0; i < infos.length; i++) {
        const info: bundleManager.BundleInfo = infos[i];
        const label: string = info.appInfo !== undefined && info.appInfo.label !== ''
          ? info.appInfo.label
          : info.name;
        const sys: boolean = info.appInfo !== undefined ? info.appInfo.systemApp === true : false;
        apps.push(new AppEntry(info.name, label, sys));
      }
      apps.sort((a: AppEntry, b: AppEntry) => {
        return a.label.toLowerCase() < b.label.toLowerCase() ? -1 : (a.label.toLowerCase() > b.label.toLowerCase() ? 1 : 0);
      });
      result.apps = apps;
    } catch (err) {
      const e = err as BusinessError;
      result.permissionDenied = e.code === 201;
      result.message = e.code !== undefined ? `${e.code}: ${e.message}` : String(e.message);
      // Raw system error stays in the log — the UI shows a friendly permission hint.
      hilog.warn(DOMAIN, TAG, 'getInstalledBundleList failed: %{public}s', result.message);
    }
    AppList.cached = result;
    return result;
  }

  /** Resolves a single bundle name to an entry (label + systemApp), or null when unknown/denied. */
  static async resolve(bundleName: string): Promise<AppEntry | null> {
    try {
      const info: bundleManager.BundleInfo = await bundleManager.getBundleInfo(bundleName, INFO_FLAGS, 0);
      const label: string = info.appInfo !== undefined && info.appInfo.label !== '' ? info.appInfo.label : info.name;
      const sys: boolean = info.appInfo !== undefined ? info.appInfo.systemApp === true : false;
      return new AppEntry(info.name, label, sys);
    } catch (err) {
      return null;
    }
  }

  /** Resolves a list of bundle names; keeps the original name when lookup fails. */
  static async resolveAll(names: string[]): Promise<AppEntry[]> {
    const out: AppEntry[] = [];
    for (let i = 0; i < names.length; i++) {
      const resolved: AppEntry | null = await AppList.resolve(names[i]);
      out.push(resolved !== null ? resolved : new AppEntry(names[i], names[i], false));
    }
    return out;
  }

  static clearCache(): void {
    AppList.cached = null;
  }
}
