/**
 * "More" bottom sheet of the mobile shell: Requests / Resources / Logs / Usage
 * (FlClash v0.9.7 `NavigationItemMode.more` destinations).
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { BottomSheet } from './common/Sheet';
import { ListRow } from './common/ListRow';
import { Card } from './common/Card';

export class MoreEntry {
  route: string = '';
  label: string = '';
  icon: Resource | null = null;

  constructor(route: string, label: string, icon: Resource | null) {
    this.route = route;
    this.label = label;
    this.icon = icon;
  }
}

@Component
export struct MoreSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link visible: boolean;
  /** Called with a SubPageRegistry route id after the sheet closes. */
  onSelect: (route: string) => void = () => {
  };

  private entries(): MoreEntry[] {
    return [
      new MoreEntry('requests', Strings.t(K.requests), $r('app.media.ic_requests')),
      new MoreEntry('resources', Strings.t(K.resources), $r('app.media.ic_resources')),
      new MoreEntry('logs', Strings.t(K.logs), $r('app.media.ic_logs')),
      new MoreEntry('usage', Strings.t(K.trafficUsage), $r('app.media.ic_usage'))
    ];
  }

  private pick(route: string): void {
    this.getUIContext().animateTo({ duration: 160, curve: Curve.EaseIn }, () => {
      this.visible = false;
    });
    this.onSelect(route);
  }

  private toneOf(route: string): string {
    if (route === 'resources' || route === 'usage') {
      return 'data';
    }
    if (route === 'logs') {
      return 'system';
    }
    return 'connection';
  }

  build() {
    BottomSheet({ visible: $visible, title: Strings.t(K.more), maxHeightRatio: 0.72 }) {
      Card({ inset: 12 }) {
        Column() {
          ForEach(this.entries(), (entry: MoreEntry) => {
            ListRow({
              title: entry.label,
              icon: entry.icon,
              tone: this.toneOf(entry.route),
              onTap: () => {
                this.pick(entry.route);
              }
            })
          }, (entry: MoreEntry) => entry.route)
        }
        .width('100%')
      }
      .width('100%')
    }
  }
}
