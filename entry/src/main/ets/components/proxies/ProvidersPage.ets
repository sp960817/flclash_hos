/**
 * Providers sub-page (route id `proxies_providers`, registered by
 * components/proxies/register.ets). The shell already draws the back bar and
 * the localized title; the body is the same ProvidersPanel the Proxies page
 * opens in a sheet.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { ProvidersPanel } from './ProvidersPanel';

@Component
export struct ProvidersPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();

  build() {
    Scroll() {
      Column() {
        ProvidersPanel()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(this.theme.colors.background)
  }
}
