/**
 * App entry page: hosts the FlClash-style shell (bottom tabs + More sheet +
 * sub-page stack). Sub-pages are registered in services/SubPageRegistry.ets;
 * built-in routes live in components/SubPageBuilders.ets, later workstreams
 * append theirs from pages/SubPages.ets (integration).
 */
import { Shell, ShellBack } from '../components/Shell';

@Entry
@Component
struct Index {
  onBackPress(): boolean {
    return ShellBack.dispatch();
  }

  build() {
    Column() {
      Shell()
    }
    .width('100%')
    .height('100%')
  }
}
