/**
 * WS7 route registration — MITM page, module editor, exchanges view.
 *
 * INTEGRATION (pages/SubPages.ets, append-only, owned by the integration thread):
 *
 *   import { registerWs7Pages } from '../components/mitm/register';
 *   ...
 *   export function registerAppSubPages(): void {
 *     ...
 *     registerWs7Pages();   // WS7: 'mitm' | 'mitm_module_editor' | 'mitm_exchanges'
 *   }
 *
 * Routes:
 *   'mitm'               MitmPage             (title K.mitm)
 *   'mitm_module_editor' MitmModuleEditorView (title K.mitmModule; SubPageArg.param = spec name, '' = new)
 *   'mitm_exchanges'     MitmExchangesView    (title K.httpRequests; SubPageArg.param = connection id or '')
 *
 * MitmPage also embeds the editor and exchanges views as in-page sub views
 * (Shell has no sub-page -> sub-page push API), so the routes are only needed
 * when something outside pushes them (e.g. the Tools hub entry 'mitm').
 */
import { SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { mitmPageBuilder } from './MitmPage';
import { mitmModuleEditorPageBuilder } from './MitmModuleEditorPage';
import { mitmExchangesPageBuilder } from './MitmExchangesPage';

export function registerWs7Pages(): void {
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('mitm', K.mitm, wrapBuilder(mitmPageBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('mitm_module_editor', K.mitmModule, wrapBuilder(mitmModuleEditorPageBuilder), null);
  reg.registerRoute('mitm_exchanges', K.httpRequests, wrapBuilder(mitmExchangesPageBuilder), $r('app.media.ic_requests'));
}
