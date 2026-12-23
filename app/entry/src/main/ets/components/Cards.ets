import { Colors, Radius, resolveClusterColor, TABULAR_NUMS } from '../common/Theme';
import {
  CompactLayout, compactPageLayout, DesktopAction, DesktopCheck, DesktopListView, DesktopMetric, DesktopModel,
  DesktopPage, DesktopRow
} from '../domain/DesktopCard';

function metricText(metric: DesktopMetric): string {
  return (metric.caption + ' ' + metric.value + ' ' + metric.unit).trim();
}

function compactMetric(metric: DesktopMetric): string {
  if (metric.field === 'time' && metric.value.includes('–')) return metric.detail + ' ' + metric.value;
  return metricText(metric);
}

function shortValue(metric: DesktopMetric): string {
  if (metric.field === 'count' || metric.field === 'list' && metric.ratio >= 0) {
    return metric.value + metric.unit.replace(' ', '');
  }
  return compactMetric(metric);
}

function shortSummary(page: DesktopPage, metric: DesktopMetric, item: number): string {
  if (metric.field === 'list' && page.checks.length) {
    return page.checks[item % page.checks.length].title + ' · ' + metric.value + ' ' + metric.unit;
  }
  return metricText(metric) + (metric.detail ? ' · ' + metric.detail : '');
}

function trendHeight(series: number[], value: number): number {
  const max = Math.max(...series);
  return value > 0 && max > 0 ? Math.max(4, Math.round(20 * value / max)) : 2;
}

@Builder
function SettingsButton(open: (id: string) => void) {
  Text('设置').minFontSize('12vp').maxFontSize(12).maxLines(1).fontColor(Colors.inkMuted)
    .width(40).height(40).textAlign(TextAlign.End).accessibilityText('配置此卡片')
    .onClick(() => open(''))
}

@Component
struct CheckButton {
  @Prop item: DesktopCheck;
  @Prop short: boolean;
  @Prop pending: string;
  @Prop queued: string[];
  @Prop retry: boolean;
  send: (command: string, repeatable: boolean) => void = () => {};

  private status(): string {
    if (this.pending === this.item.command) return this.retry ? '重试' : '···';
    if (this.queued.includes(this.item.command)) return '··';
    return this.item.done ? '✓' : '';
  }

  build() {
    Row({ space: 8 }) {
      Text(this.status())
        .width(this.pending === this.item.command && this.retry ? 36 : 20).height(20)
        .fontSize(12).fontWeight(600).fontColor(this.item.done ? Colors.card : Colors.ink)
        .textAlign(TextAlign.Center).borderRadius(Radius.chip)
        .border({ width: 1, color: this.item.done ? Colors.ink : Colors.line })
        .backgroundColor(this.item.done ? Colors.ink : Color.Transparent)
      if (!this.short) {
        Text(this.item.title).minFontSize('13vp').maxFontSize(13).maxLines(2).constraintSize({ maxHeight: 36 })
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          .fontColor(this.item.done ? Colors.inkMuted : Colors.ink)
          .decoration({ type: this.item.done ? TextDecorationType.LineThrough : TextDecorationType.None })
      }
    }.height(40).justifyContent(FlexAlign.Center).width(this.short ? 40 : '100%')
    .accessibilityText((this.item.done ? '取消勾选 ' : '完成 ') + this.item.title)
    .enabled(!this.retry || this.pending === this.item.command)
    .onClick(() => this.send(this.item.command, false))
  }
}

@Component
struct CardRowView {
  @Prop row: DesktopRow;
  @Prop @Watch('resetPosition') refresh: number;
  @Prop summary: boolean;
  @Prop large: boolean;
  @Prop rowCount: number;
  @Prop compact: boolean;
  @Prop weekdays: string;
  @Prop pending: string;
  @Prop retry: boolean;
  @Prop queued: string[];
  @State private pageIndex: number = 0;
  @State private checkIndex: number = 0;
  open: (id: string) => void = () => {};
  browse: (id: string, group: number) => void = () => {};
  send: (command: string, repeatable: boolean) => void = () => {};

  private resetPosition(): void {
    this.pageIndex = 0;
    this.checkIndex = 0;
  }

  aboutToAppear(): void {
    if (this.row.checkGroup === undefined) return;
    const list = this.row.pages.findIndex((page: DesktopPage) => page.checks.length > 0);
    if (list >= 0) this.pageIndex = list;
  }

  @Builder
  private Title(page?: DesktopPage) {
    Row({ space: 8 }) {
      if (this.row.color && this.row.color !== '#D8DEE8') {
        Column().width(8).height(8).borderRadius(4)
          .backgroundColor(this.row.color.startsWith('#') ? this.row.color : resolveClusterColor(this.row.color) ?? Colors.ink)
      }
      Text(this.row.title).minFontSize('13vp').maxFontSize(this.large || !this.compact && !this.summary ? 16 : 14)
        .constraintSize({ maxHeight: this.compact ? 38 : 26 })
        .fontWeight(600).fontColor(Colors.ink).maxLines(this.compact ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (page && this.titleMetric(page)) {
        Text(this.titleMetric(page)).minFontSize('12vp').maxFontSize(12).fontWeight(600).fontColor(Colors.ink)
          .fontFeature(TABULAR_NUMS).constraintSize({ maxWidth: '48%' }).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%')
  }

  private label(action: DesktopAction): string {
    const current = this.pending === action.command;
    if (current && this.retry) return '重试';
    const waiting = this.queued.filter((command: string) => command === action.command).length + (current ? 1 : 0);
    if (!waiting) return action.label;
    return waiting > 1 ? '×' + waiting : '···';
  }

  @Builder
  private Action(action: DesktopAction, full: boolean, daily: boolean) {
    if (!action.command) {
      Text(action.label).height(40).minFontSize('12vp').maxFontSize(13).maxLines(1)
        .constraintSize({ maxWidth: full ? '100%' : this.compact ? 42 : 56 })
        .fontWeight(600).fontColor($r('app.color.cluster_pine'))
        .width(full ? '100%' : undefined).textAlign(TextAlign.Center)
    } else {
      Button(this.label(action)).type(ButtonType.Normal).fontSize(14).fontWeight(600).fontColor(Colors.ink)
        .backgroundColor(Colors.wash).borderRadius(Radius.card).height(40)
        .width(full ? '100%' : undefined).constraintSize({ minWidth: 52, maxWidth: full ? '100%' : this.compact ? 64 : 92 })
        .padding({ left: 8, right: 8 })
        .enabled(!this.retry || this.pending === action.command)
        .accessibilityText(this.row.title + ' ' + action.label)
        .onClick(() => this.send(action.command, !daily))
    }
  }

  @Builder
  private Check(page: DesktopPage, short: boolean, offset: number = 0) {
    CheckButton({ item: page.checks[(this.checkIndex + offset) % page.checks.length], short,
      pending: this.pending, queued: this.queued, retry: this.retry, send: this.send })
  }

  @Builder
  private NextCheck(page: DesktopPage, visible: number = 1) {
    if (page.checks.length > visible || page.nextGroup !== undefined) {
      Text(visible > 1 ? '换一组' : '换一项').height(40).width(44)
        .minFontSize('12vp').maxFontSize(12).maxLines(1).fontColor(Colors.inkSoft).textAlign(TextAlign.Center)
        .accessibilityText(this.row.title + (visible > 1 ? '，下一组列表项' : '，下一条列表项')).enabled(!this.pending)
        .onClick(() => {
          const next = this.checkIndex + visible;
          if (next < page.checks.length) this.checkIndex = next;
          else if (page.nextGroup !== undefined) this.browse(this.row.id, page.nextGroup);
          else this.checkIndex = 0;
        })
    }
  }

  @Builder
  private ListLine(page: DesktopPage) {
    Row() {
      Column() {
        this.Check(page, false)
      }.layoutWeight(1)
      if (!this.compact) {
        this.NextCheck(page)
      }
    }.width('100%').border({ width: { top: 1 }, color: Colors.hairline })
  }

  // @Builder 的入参是构建时的值。计数操作完成后，直接从当前行读取新的数值和趋势。
  private currentMetric(metric: DesktopMetric): DesktopMetric {
    for (const page of this.row.pages) {
      const found = page.metrics.find((item: DesktopMetric) => item.field === metric.field);
      if (found) return found;
    }
    return metric;
  }

  private currentSeries(): number[] {
    return this.row.pages.find((page: DesktopPage) => page.actions.length > 0)?.series ?? [];
  }

  @Builder
  private Trend(page: DesktopPage) {
    Row({ space: 4 }) {
      ForEach(this.currentSeries(), (value: number, i: number) => {
        Column({ space: 4 }) {
          if (page.daily) {
            Row().width(9).height(9).borderRadius(5)
              .backgroundColor(value > 0 ? $r('app.color.cluster_pine') : Color.Transparent)
              .border({ width: 1, color: value > 0 ? $r('app.color.cluster_pine') : Colors.line })
          } else {
            Row().width('100%').height(trendHeight(this.currentSeries(), value)).borderRadius(1)
              .backgroundColor(value <= 0 ? Colors.hairline : i === 6 ? $r('app.color.cluster_indigo') : Colors.inkMuted)
          }
          Text(this.weekdays.charAt(i)).fontSize(12).fontWeight(i === 6 ? 600 : 400)
            .fontColor(i === 6 ? Colors.ink : Colors.inkMuted)
        }.layoutWeight(1).justifyContent(FlexAlign.End)
      }, (value: number, i: number) => i + ':' + value + ':' + Math.max(...this.currentSeries()) + ':' + this.weekdays)
    }.width('100%').height(40).alignItems(VerticalAlign.Bottom)
  }

  @Builder
  private Progress(metric: DesktopMetric) {
    Stack({ alignContent: Alignment.Start }) {
      Row().height(4).width('100%').borderRadius(2).backgroundColor(Colors.track)
      if (metric.ratio > 0) {
        Row().height(4).width(Math.round(metric.ratio * 100) + '%').borderRadius(2)
          .backgroundColor(metric.field === 'list' ? $r('app.color.cluster_pine') : Colors.inkMuted)
      }
    }.width('100%').height(4)
  }

  @Builder
  private Metric(metric: DesktopMetric, lines: number, detail: boolean = true) {
    Text(metricText(this.currentMetric(metric))).fontWeight(metric.field === 'note' ? 400 : 600)
      .fontFeature(TABULAR_NUMS).fontColor(metric.urgent ? Colors.red : Colors.ink)
      .maxLines(metric.field === 'note' ? lines : 1)
      .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      .minFontSize('14vp').maxFontSize(metric.field === 'note' ? 15 : this.summary ? 19 : 24)
    if (metric.detail && detail) {
      Text(this.currentMetric(metric).detail).fontColor(Colors.inkMuted).minFontSize('12vp').maxFontSize(12).fontFeature(TABULAR_NUMS)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
    }
  }

  @Builder
  private Caption(metric: DesktopMetric) {
    Text(compactMetric(this.currentMetric(metric))).minFontSize('12vp').maxFontSize(13).fontWeight(metric.urgent ? 600 : 400)
      .fontColor(metric.urgent ? Colors.red : Colors.inkSoft).fontFeature(TABULAR_NUMS)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
  }

  @Builder
  private CompactMetric(metric: DesktopMetric, layout: CompactLayout) {
    Text(layout.showDetail ? metricText(this.currentMetric(metric)) : compactMetric(this.currentMetric(metric)))
      .fontWeight(metric.field === 'note' ? 400 : 600)
      .fontFeature(TABULAR_NUMS).fontColor(metric.urgent ? Colors.red : Colors.ink)
      .maxLines(metric.field === 'note' ? layout.primaryLines : 1)
      .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      .minFontSize(metric.field === 'note' && layout.tightDual ? '13vp' : '14vp')
      .maxFontSize(layout.primaryMaxFont)
      .constraintSize({ maxHeight: layout.primaryMaxHeight })
    if (metric.detail && layout.showDetail) {
      Text(this.currentMetric(metric).detail).fontColor(Colors.inkMuted).minFontSize('12vp').maxFontSize(12)
        .fontFeature(TABULAR_NUMS).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        .constraintSize({ maxHeight: 18 })
    }
  }

  @Builder
  private CompactCaption(metric: DesktopMetric, layout: CompactLayout) {
    Text(compactMetric(this.currentMetric(metric))).minFontSize('12vp').maxFontSize(layout.captionMaxFont)
      .fontWeight(metric.urgent ? 600 : 400)
      .fontColor(metric.urgent ? Colors.red : Colors.inkSoft).fontFeature(TABULAR_NUMS)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      .constraintSize({ maxHeight: layout.captionMaxHeight })
  }

  @Builder
  private Compact(page: DesktopPage) {
    this.CompactBody(page, compactPageLayout(page))
  }

  @Builder
  private CompactBody(page: DesktopPage, layout: CompactLayout) {
    Row({ space: 4 }) {
      Column({ space: layout.columnSpace }) {
        if (layout.dualInteractive) {
          this.CompactMetric(page.metrics[0].field === 'count' ? page.metrics[0] : page.metrics[1], layout)
          Text('清单 ' + shortValue(page.metrics[0].field === 'list' ? page.metrics[0] : page.metrics[1]))
            .minFontSize('12vp').maxFontSize(layout.captionMaxFont).fontFeature(TABULAR_NUMS)
            .fontColor(Colors.inkSoft).maxLines(1).constraintSize({ maxHeight: layout.captionMaxHeight })
            .width('100%').textOverflow({ overflow: TextOverflow.Ellipsis })
        } else if (page.metrics.length > 0) {
          this.CompactMetric(page.metrics[0], layout)
          if (layout.showProgress) {
            this.Progress(page.metrics[0])
          }
        }
        if (page.metrics.length > 1 && !layout.dualInteractive) {
          this.CompactCaption(page.metrics[1], layout)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (layout.dualInteractive) {
        this.Action(page.actions[0], false, page.daily)
      }
    }.width('100%').layoutWeight(1).clip(true)
    if (page.checks.length > 0) {
      this.ListLine(page)
    } else if (page.actions.length > 0) {
      this.Action(page.actions[0], true, page.daily)
    }
  }

  @Builder
  private ActionGroup(page: DesktopPage) {
    Row({ space: 8 }) {
      ForEach(page.actions, (action: DesktopAction) => {
        Column() { this.Action(action, true, page.daily) }.layoutWeight(1)
      }, (action: DesktopAction) => action.command)
    }.width('100%')
  }

  @Builder
  private Wide(page: DesktopPage) {
    Row({ space: 16 }) {
      Column({ space: 6 }) {
        this.Metric(page.metrics[0], page.checks.length && page.actions.length ? 1 : 3,
          !(page.checks.length && page.actions.length))
        if (page.metrics[0].ratio >= 0 && (page.metrics[0].ratio < 1 || page.metrics[0].field === 'list')) {
          this.Progress(page.metrics[0])
        }
        if (page.metrics.length > 2) {
          this.OtherFields(page)
        } else if (page.metrics.length > 1 && (page.actions.length > 0 || page.checks.length > 0)) {
          this.Caption(page.metrics[1])
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (page.actions.length > 0) {
        Column({ space: 8 }) {
          if (!page.checks.length) {
            this.Trend(page)
          }
          this.ActionGroup(page)
        }.width('43%')
      } else if (page.checks.length > 0) {
        Column() {
          this.Check(page, false)
          if (this.checkIndex + 1 < page.checks.length) {
            this.Check(page, false, 1)
          }
        }.width('50%')
      } else if (page.metrics.length > 1) {
        Column({ space: 6 }) {
          this.Metric(page.metrics[1], 3)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        .padding({ left: 8 }).border({ width: { left: 1 }, color: Colors.hairline })
      }
    }.width('100%').layoutWeight(1)
    if (page.checks.length > 0 && page.actions.length > 0) {
      this.ListLine(page)
    }
  }

  @Builder
  private Single(page: DesktopPage) {
    Column() {
      Row() {
        Column() { this.Title() }.layoutWeight(1)
        if (this.compact && (page.checks.length > 1 || page.nextGroup !== undefined)) {
          this.NextCheck(page)
        } else {
          if (!this.compact && !page.actions.length) {
            this.NextCheck(page, 2)
          }
          SettingsButton(this.open)
        }
      }.width('100%').height(40)
      if (page.metrics.length > 0) {
        if (this.compact) {
          this.Compact(page)
        } else {
          this.Wide(page)
        }
      } else {
        Text('查看详情  ›').fontSize(14).fontColor(Colors.inkSoft).layoutWeight(1).width('100%')
      }
    }.width('100%').height('100%').onClick(() => this.open(this.row.id))
  }

  @Builder
  private OtherFields(page: DesktopPage) {
    Row({ space: 6 }) {
      ForEach(page.metrics.slice(1), (metric: DesktopMetric) => {
        Text(shortValue(this.currentMetric(metric))).fontSize(12).fontColor(metric.urgent ? Colors.red : Colors.inkSoft)
          .fontFeature(TABULAR_NUMS).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(metric.field === 'note' ? 2 : 1)
      }, (metric: DesktopMetric) => JSON.stringify(metric))
    }.width('100%')
  }

  @Builder
  private ReadingPage(page: DesktopPage) {
    Column({ space: 12 }) {
      ForEach(page.metrics, (metric: DesktopMetric) => {
        if (metric.field === 'note') {
          Text(metric.value).fontSize(16).lineHeight(23).fontColor(Colors.inkSoft)
            .maxLines(page.metrics.length === 1 ? 9 : page.metrics.length > 2 ? 1 : page.actions.length ? 2 : 5)
            .width('100%').textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Text(metricText(this.currentMetric(metric))).fontWeight(600).fontFeature(TABULAR_NUMS)
            .maxLines(1).minFontSize(16).maxFontSize(page.metrics.length > 2 ? 20 : 28)
            .width('100%').textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(metric.urgent ? Colors.red : Colors.ink)
        }
        if (metric.detail) {
          Text(this.currentMetric(metric).detail).fontSize(13).fontFeature(TABULAR_NUMS).fontColor(Colors.inkMuted)
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (metric.ratio >= 0 && metric.ratio < 1 && page.metrics.length <= 2) {
          this.Progress(metric)
        }
      }, (metric: DesktopMetric) => JSON.stringify(metric))
    }.width('100%').layoutWeight(1).padding({ top: 8 })
      .justifyContent(page.actions.length ? FlexAlign.Center : FlexAlign.Start)
    if (page.actions.length) {
      Column({ space: 12 }) {
        this.Trend(page)
        this.ActionGroup(page)
      }.width('100%')
    }
  }

  @Builder
  private Expanded(page: DesktopPage) {
    Column() {
      Row({ space: 4 }) {
        Column() { this.Title() }.layoutWeight(1)
        if (this.rowCount === 1 || !page.actions.length) {
          this.NextCheck(page, this.rowCount === 1 ? 4 : 2)
        }
        if (this.row.pages.length > 1) {
          this.PageHint()
        }
      }.width('100%').height(40)
      if (this.rowCount === 1 && !page.checks.length && page.metrics.length) {
        this.ReadingPage(page)
      } else if (this.rowCount === 1 && page.checks.length) {
        Row({ space: 16 }) {
          Column({ space: 6 }) {
            ForEach(page.metrics, (metric: DesktopMetric) => {
              if (metric.field === 'note' && page.metrics.length > 1) {
                this.Caption(metric)
              } else {
                this.Metric(metric, 9, page.metrics.length < 3 && page.checks.length < 4)
              }
              if (metric.field === 'list' && metric.ratio >= 0) {
                this.Progress(metric)
              }
            }, (metric: DesktopMetric) => JSON.stringify(metric))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          if (page.actions.length) {
            Column({ space: 8 }) {
              this.Trend(page)
              this.ActionGroup(page)
            }.width('43%')
          }
        }.width('100%').layoutWeight(1)
        ForEach(page.checks.slice(0, 4), (item: DesktopCheck, index: number) => {
          if (this.checkIndex + index < page.checks.length) {
            Column() { this.Check(page, false, index) }.width('100%')
              .border({ width: { top: 1 }, color: Colors.hairline })
          }
        }, (item: DesktopCheck) => item.command)
      } else if (page.metrics.length) {
        this.Wide(page)
      }
    }.width('100%').height('100%').onClick(() => this.open(this.row.id))
  }

  @Builder
  private SummaryPage(page: DesktopPage) {
    if (this.large && this.rowCount <= 2) {
      this.Expanded(page)
    } else {
      this.Overview(page)
    }
  }

  private titleMetric(page: DesktopPage): string {
    if (this.large || this.rowCount === 1 || page.metrics.length < 3) return '';
    const count = page.metrics.find((metric: DesktopMetric) => metric.field === 'count');
    return count ? compactMetric(this.currentMetric(count)) : '';
  }

  private inlineFields(page: DesktopPage): DesktopMetric[] {
    const fields = page.metrics.filter((metric: DesktopMetric) => page.metrics.length < 3 || metric.field !== 'count');
    if (!page.checks.length) return fields;
    // 文字项始终紧邻右侧勾选框，避免把同一行的备注当成待办。
    return fields.filter((metric: DesktopMetric) => metric.field !== 'list')
      .concat(fields.filter((metric: DesktopMetric) => metric.field === 'list'));
  }

  @Builder
  private Overview(page: DesktopPage) {
    Column() {
      Row({ space: 4 }) {
        Column({ space: this.large ? 4 : 1 }) {
          this.Title(page)
          if ((this.large || this.rowCount === 1) && page.metrics.length) {
            if (page.checks.length && page.metrics.length > 1) {
              Row({ space: 6 }) {
                ForEach(page.metrics.filter((metric: DesktopMetric) => metric.field !== 'list'), (metric: DesktopMetric) => {
                  Text(compactMetric(this.currentMetric(metric))).fontFeature(TABULAR_NUMS)
                    .fontSize(metric.field === 'note' ? 13 : page.metrics.length > 2 ? 14 : 18)
                    .fontWeight(metric.field === 'note' ? 400 : 600)
                    .fontColor(metric.urgent ? Colors.red : metric.field === 'note' ? Colors.inkSoft : Colors.ink)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                }, (metric: DesktopMetric) => JSON.stringify(metric))
              }.width('100%')
            } else {
              this.Metric(page.metrics[0], page.metrics.length > 1 ? 1 : 2, page.metrics.length === 1)
              if (page.metrics.length > 2) {
                this.OtherFields(page)
              } else if (page.metrics.length > 1) {
                this.Caption(page.metrics[1])
              }
            }
          } else if (page.metrics.length > 1) {
            Row({ space: 5 }) {
              ForEach(this.inlineFields(page), (metric: DesktopMetric) => {
                Text(metric.field === 'list' && page.checks.length ?
                  page.checks[this.checkIndex % page.checks.length].title :
                  metric.field === 'count' ? compactMetric(this.currentMetric(metric)) : shortValue(metric))
                  .minFontSize('12vp').maxFontSize(12).fontFeature(TABULAR_NUMS)
                  .fontColor(metric.urgent ? Colors.red : Colors.inkSoft)
                  .decoration({ type: metric.field === 'list' && page.checks.length &&
                    page.checks[this.checkIndex % page.checks.length].done ?
                    TextDecorationType.LineThrough : TextDecorationType.None })
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .textAlign(metric.field === 'list' && page.checks.length ? TextAlign.End : TextAlign.Start)
                  .layoutWeight(metric.field === 'list' ? 4 : 3)
              }, (metric: DesktopMetric) => JSON.stringify(metric))
            }.width('100%')
          } else if (page.metrics.length) {
            Text(shortSummary(page, this.currentMetric(page.metrics[0]), this.checkIndex)).minFontSize('12vp').maxFontSize(12).fontFeature(TABULAR_NUMS)
              .fontWeight(page.metrics[0].urgent ? 600 : 400)
              .fontColor(page.metrics[0].urgent ? Colors.red : Colors.inkSoft)
              .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (!this.large && this.rowCount > 1 && page.checks.length) {
          this.Check(page, true)
          this.NextCheck(page)
        }
        if (page.actions.length) {
          this.Action(page.actions[0], false, page.daily)
        }
      }.width('100%').layoutWeight(1)
      if ((this.large || this.rowCount === 1) && page.checks.length) {
        Row() {
          Column() { this.Check(page, false) }.layoutWeight(1)
          this.NextCheck(page)
        }.width('100%')
      }
    }.height('100%').width('100%').onClick(() => this.open(this.row.id))
  }

  @Builder
  private PageHint() {
    Row({ space: 4 }) {
      ForEach(this.row.pages, (page: DesktopPage, index: number) => {
        Column().width(index === this.pageIndex ? 10 : 4).height(4).borderRadius(2)
          .backgroundColor(index === this.pageIndex ? Colors.ink : Colors.dash)
      }, (page: DesktopPage, index: number) => String(index))
    }.width(40).height('100%').justifyContent(FlexAlign.End)
    .accessibilityText(this.row.title + '，第' + (this.pageIndex + 1) + '页，点击查看下一页')
    .onClick(() => { this.pageIndex = (this.pageIndex + 1) % this.row.pages.length; })
  }

  build() {
    Row() {
      if (!this.summary) {
        this.Single(this.row.pages[0])
      } else if (this.row.pages.length > 1) {
        Swiper() {
          ForEach(this.row.pages, (page: DesktopPage, index: number) => {
            this.SummaryPage(this.row.pages[index] ?? page)
          }, (page: DesktopPage, index: number) => String(index))
        }.indicator(false).loop(true).layoutWeight(1).height('100%').index(this.pageIndex)
        .onChange((index: number) => { this.pageIndex = index; })
        if (!this.large || this.rowCount === 3) {
          this.PageHint()
        }
      } else {
        this.SummaryPage(this.row.pages[0])
      }
    }.width('100%').height('100%')
  }
}

// 预览与桌面共用卡面，只有桌面入口提供实际的消息与路由回调。
@Component
export struct DesktopFace {
  @Prop model: DesktopModel;
  @Prop summary: boolean;
  @Prop @Watch('resetLists') refresh: number;
  @Prop @Watch('receiveList') listView: string = '';
  @State private extraRows: DesktopRow[] = [];
  @State private visit: number = 0;
  @Prop pending: string = '';
  @Prop retry: boolean = false;
  @Prop queued: string[] = [];
  @Prop error: string = '';
  open: (id: string) => void = () => {};
  browse: (id: string, group: number) => void = () => {};
  send: (command: string, repeatable: boolean) => void = () => {};

  private enter(id: string): void {
    // 普通应用收不到卡片可见性回调，在离开卡面时为下次查看恢复主页。
    this.extraRows = [];
    this.visit++;
    this.open(id);
  }

  private resetLists(): void {
    this.extraRows = [];
  }

  private receiveList(): void {
    if (!this.listView) return;
    try {
      const view = JSON.parse(this.listView) as DesktopListView;
      if (view.refresh !== this.refresh) return;
      this.extraRows = this.extraRows.filter((row: DesktopRow) => row.id !== view.row.id).concat([view.row]);
    } catch (error) {
      console.warn('ToDone 未读取到后续列表内容');
    }
  }

  private rows(): DesktopRow[] {
    if (!this.extraRows.length) return this.model.rows;
    return this.model.rows.map((row: DesktopRow) =>
      this.extraRows.find((item: DesktopRow) => item.id === row.id) ?? row);
  }

  private rowKey(row: DesktopRow, index: number): string {
    // 计数回执只替换读数，保留按下中的按钮。列表项或页面结构变化时再重建对应行。
    const pages = row.pages.map((page: DesktopPage) => [
      page.metrics.map((metric: DesktopMetric) => metric.field === 'count' ? metric.field : JSON.stringify(metric)),
      page.actions.map((action: DesktopAction) => action.command), page.checks, page.nextGroup
    ]);
    return JSON.stringify([this.visit, index, row.id, this.model.dimension, this.model.rows.length, row.checkGroup, pages]);
  }

  private header(): boolean {
    return this.summary && (this.model.dimension === '4×4' || this.model.rows.length < 3);
  }

  build() {
    Column() {
      if (!this.model.rows.length) {
        Column({ space: 8 }) {
          Text(this.model.empty).fontSize(16).fontWeight(600).fontColor(Colors.ink)
          if (this.model.weekdays) {
            Text(this.summary ? '最多 3 个事项，横滑单行翻页' : '计数、打卡或勾选列表')
              .fontSize(12).fontColor(Colors.inkSoft).textAlign(TextAlign.Center)
            Text('配置卡片  ›').height(40).padding({ left: 16, right: 16 })
              .fontSize(13).fontWeight(600).fontColor(Colors.ink).borderRadius(Radius.card)
              .backgroundColor(Colors.wash)
          }
        }.justifyContent(FlexAlign.Center).height('100%').width('100%').onClick(() => this.enter(''))
      } else {
        if (this.header()) {
          Row({ space: 8 }) {
            Text('事项汇总').fontSize(14).fontWeight(600).fontColor(Colors.ink)
            Text(this.model.date).fontSize(12).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS)
            Blank()
            SettingsButton((id: string) => this.enter(id))
          }.height(40).width('100%').onClick(() => this.enter(''))
        }
        ForEach(this.rows(), (row: DesktopRow, index: number) => {
          Column() {
            CardRowView({ row: this.rows()[index] ?? row, refresh: this.refresh,
              summary: this.summary, pending: this.pending, retry: this.retry,
              queued: this.queued, weekdays: this.model.weekdays, open: (id: string) => this.enter(id), send: this.send, browse: this.browse,
              large: this.model.dimension === '4×4', rowCount: this.model.rows.length,
              compact: this.model.dimension === '2×2' })
          }.layoutWeight(1).width('100%')
          .border({ width: { top: index > 0 || this.header() ? 1 : 0 }, color: Colors.hairline })
        }, (row: DesktopRow, index: number) => this.rowKey(row, index))
      }
      if (this.pending && this.retry) {
        Text('保存未确认，点此重试').height(22).width('100%')
          .minFontSize('11vp').maxFontSize(12).fontWeight(600).fontColor(Colors.red).maxLines(1)
          .accessibilityText(this.error || '重试刚才的操作')
          .onClick(() => this.send(this.pending, false))
      } else if (this.error) {
        Text(this.error).width('100%').minFontSize('11vp').maxFontSize(12).fontWeight(600).fontColor(Colors.red).maxLines(1)
      }
    }.width('100%').height('100%').backgroundColor(Colors.card)
    .padding({
      left: 16,
      right: 16,
      top: this.model.dimension === '2×2' ? 6 : 8,
      bottom: this.summary ? 8 : this.model.dimension === '2×2' ? 10 : 12
    })
    .onClick(() => {
      if (this.model.rows.length === 1) this.enter(this.model.rows[0].id);
      else if (!this.model.rows.length) this.enter('');
    })
  }
}
