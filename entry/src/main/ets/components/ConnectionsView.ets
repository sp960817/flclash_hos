/**
 * Legacy tab entry (SubPageBuilders.requestsPageBuilder → ConnectionsView).
 * WS5 replaced the old connection list with the FlClash v0.9.7 Requests view
 * (Connections / HTTP / DNS segments); this file only renders it so old
 * references keep compiling.
 */
import { RequestsView } from './requests/RequestsView';

@Component
export struct ConnectionsView {
  build() {
    Column() {
      RequestsView()
    }
    .width('100%')
    .height('100%')
  }
}
