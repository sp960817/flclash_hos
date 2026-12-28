/**
 * WS3 sub-page registrations (called by the integration thread from
 * pages/SubPages.ets: `registerWs3Pages();`).
 *
 * Routes:
 *   profile_edit      (param: profile id)  → ProfileEditPage
 *   profile_preview   (param: profile id)  → ProfilePreviewPage
 *   profile_override  (param: profile id)  → ProfileExtendPage (script + override)
 *   profile_resources (param: '')          → ProfileResourcesPage
 *   resources         (shell More entry)   → ProfileResourcesPage (replaces the
 *                                            built-in placeholder, FlClash parity)
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { ProfilesState } from '../../services/state/ProfilesState';
import { ProfileEditPage } from './ProfileEditPage';
import { ProfilePreviewPage } from './ProfilePreviewPage';
import { ProfileExtendPage } from './ProfileExtendPage';
import { ProfileResourcesPage } from './ProfileResourcesPage';

@Builder
export function profileEditPageBuilder(arg: SubPageArg) {
  ProfileEditPage({ profileId: arg.param })
}

@Builder
export function profilePreviewPageBuilder(arg: SubPageArg) {
  ProfilePreviewPage({ profileId: arg.param })
}

@Builder
export function profileExtendPageBuilder(arg: SubPageArg) {
  ProfileExtendPage({ profileId: arg.param })
}

@Builder
export function profileResourcesPageBuilder(arg: SubPageArg) {
  ProfileResourcesPage({ param: arg.param })
}

/** Registers WS3 routes + the profiles feature state (idempotent). */
export function registerWs3Pages(): void {
  ProfilesState.ensure();
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('profile_edit', K.edit, wrapBuilder(profileEditPageBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('profile_preview', K.preview, wrapBuilder(profilePreviewPageBuilder), $r('app.media.ic_search'));
  reg.registerRoute('profile_override', K.extend, wrapBuilder(profileExtendPageBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('profile_resources', K.profileResources, wrapBuilder(profileResourcesPageBuilder),
    $r('app.media.ic_resources'));
  reg.registerRoute('resources', K.resources, wrapBuilder(profileResourcesPageBuilder), $r('app.media.ic_resources'));
}
