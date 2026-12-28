/**
 * Update check against GitHub releases (FlClash `common/app_update.dart`).
 *
 * GET https://api.github.com/repos/concord-net/FlClash/releases/latest
 *   → { tag_name, name, body, html_url, published_at, prerelease }
 * channel 'pre' uses /releases?per_page=1 (newest release including
 * prereleases). The installed version is compared as semver against the tag.
 * Nothing is downloaded or installed here — the UI shows the release notes
 * and opens html_url in the browser.
 */
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  APP_VERSION,
  GitHubRelease,
  UPSTREAM_REPO,
  UpdateCheckResult,
  isNewerVersion
} from './models/ToolsModels';

export const GITHUB_RELEASES_LATEST: string = `https://api.github.com/repos/${UPSTREAM_REPO}/releases/latest`;
export const GITHUB_RELEASES_LIST: string = `https://api.github.com/repos/${UPSTREAM_REPO}/releases?per_page=1`;

export class UpdateApi {
  private static releaseFromJson(obj: Record<string, Object>): GitHubRelease {
    const r: GitHubRelease = new GitHubRelease();
    const tag: Object | undefined = obj['tag_name'];
    const name: Object | undefined = obj['name'];
    const body: Object | undefined = obj['body'];
    const html: Object | undefined = obj['html_url'];
    const published: Object | undefined = obj['published_at'];
    const pre: Object | undefined = obj['prerelease'];
    r.tagName = typeof tag === 'string' ? tag : '';
    r.name = typeof name === 'string' ? name : '';
    r.body = typeof body === 'string' ? body : '';
    r.htmlUrl = typeof html === 'string' ? html : '';
    r.publishedAt = typeof published === 'string' ? published : '';
    r.prerelease = pre === true;
    return r;
  }

  /** Checks the latest GitHub release; never throws (errors land in result.error). */
  static async checkForUpdate(currentVersion: string = APP_VERSION, channel: string = 'stable'): Promise<UpdateCheckResult> {
    const result: UpdateCheckResult = new UpdateCheckResult();
    result.currentVersion = currentVersion;
    const url: string = channel === 'pre' ? GITHUB_RELEASES_LIST : GITHUB_RELEASES_LATEST;
    const request = http.createHttp();
    try {
      const response: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        header: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'FlClash-HarmonyOS/' + currentVersion
        },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 15000
      });
      const code: number = response.responseCode as number;
      if (code !== 200) {
        result.error = `HTTP ${code}`;
        return result;
      }
      const text: string = typeof response.result === 'string' ? response.result as string : '';
      const parsed = JSON.parse(text) as Object;
      let releaseObj: Record<string, Object> | null = null;
      if (Array.isArray(parsed)) {
        const list: Object[] = parsed as Object[];
        if (list.length > 0 && list[0] !== null && typeof list[0] === 'object') {
          releaseObj = list[0] as Record<string, Object>;
        }
      } else if (parsed !== null && typeof parsed === 'object') {
        releaseObj = parsed as Record<string, Object>;
      }
      if (releaseObj === null) {
        result.error = 'no release';
        return result;
      }
      const release: GitHubRelease = UpdateApi.releaseFromJson(releaseObj);
      if (release.tagName === '') {
        result.error = 'no tag';
        return result;
      }
      result.ok = true;
      result.release = release;
      result.latestVersion = release.tagName;
      result.hasUpdate = isNewerVersion(release.tagName, currentVersion);
    } catch (err) {
      const e = err as BusinessError;
      result.error = e.message !== undefined ? `${e.code}: ${e.message}` : 'network error';
    } finally {
      request.destroy();
    }
    return result;
  }
}
