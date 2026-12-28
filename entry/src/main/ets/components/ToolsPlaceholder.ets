/**
 * Tools tab stand-in (4th bottom tab).
 *
 * WS1 ships this small version so the shell is complete; WS9 replaces the
 * body with the full Tools hub (core / MITM / settings / other sections of
 * FlClash `views/tools.dart`). Keep the component name `ToolsPlaceholder` and
 * the `ToolsPlaceholder` @Builder export when replacing it.
 *
 * Localized labels are supplied by the caller through params so the builder
 * re-renders on language / theme changes without holding its own state.
 */
import { Card } from './common/Card';
import { SectionHeader } from './common/SectionHeader';
import { ListRow } from './common/ListRow';
import { Glyph } from './common/Glyph';

export class ToolsPlaceholderParams {
  title: string = '';
  moreTitle: string = '';
  requestsLabel: string = '';
  resourcesLabel: string = '';
  logsLabel: string = '';
  usageLabel: string = '';
  settingsTitle: string = '';
  themeLabel: string = '';
  languageLabel: string = '';
  settingsLabel: string = '';
  otherTitle: string = '';
  rulesLabel: string = '';
  /** Opens the More sheet (Requests / Resources / Logs / Usage). */
  onOpenMore: () => void = () => {
  };
  /** Pushes a sub-page route from the SubPageRegistry. */
  onOpen: (route: string) => void = () => {
  };
}

@Builder
export function ToolsPlaceholder(params: ToolsPlaceholderParams) {
  Scroll() {
    Column() {
      // Title + "More" sheet entry
      Row() {
        Text(params.title)
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.primary_text'))
          .layoutWeight(1)
        Row({ space: 4 }) {
          Glyph({ icon: $r('app.media.ic_more'), iconSize: 20, tint: $r('app.color.accent') })
          Text(params.moreTitle)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent'))
        }
        .height(36)
        .padding({ left: 12, right: 14 })
        .borderRadius(18)
        .backgroundColor($r('app.color.accent_surface'))
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          params.onOpenMore();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 14, top: 14, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      // FlClash tools page: the "more" navigation items
      SectionHeader({ title: params.moreTitle, inset: 18 })
      Column() {
        Card({ inset: 12 }) {
          Column() {
            ListRow({
              title: params.requestsLabel,
              icon: $r('app.media.ic_requests'),
              onTap: () => {
                params.onOpen('requests');
              }
            })
            ListRow({
              title: params.resourcesLabel,
              icon: $r('app.media.ic_resources'),
              onTap: () => {
                params.onOpen('resources');
              }
            })
            ListRow({
              title: params.logsLabel,
              icon: $r('app.media.ic_logs'),
              onTap: () => {
                params.onOpen('logs');
              }
            })
            ListRow({
              title: params.usageLabel,
              icon: $r('app.media.ic_usage'),
              onTap: () => {
                params.onOpen('usage');
              }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      SectionHeader({ title: params.settingsTitle, inset: 18 })
      Column() {
        Card({ inset: 12 }) {
          Column() {
            ListRow({
              title: params.themeLabel,
              icon: $r('app.media.ic_theme'),
              onTap: () => {
                params.onOpen('theme');
              }
            })
            ListRow({
              title: params.languageLabel,
              icon: $r('app.media.ic_language'),
              onTap: () => {
                params.onOpen('language');
              }
            })
            ListRow({
              title: params.settingsLabel,
              icon: $r('app.media.ic_settings'),
              onTap: () => {
                params.onOpen('settings');
              }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      SectionHeader({ title: params.otherTitle, inset: 18 })
      Column() {
        Card({ inset: 12 }) {
          Column() {
            ListRow({
              title: params.rulesLabel,
              icon: $r('app.media.ic_logs'),
              onTap: () => {
                params.onOpen('rules');
              }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 24 })
    }
    .width('100%')
  }
  .width('100%')
  .height('100%')
  .scrollBar(BarState.Off)
  .align(Alignment.Top)
  .backgroundColor($r('app.color.window_background'))
}
