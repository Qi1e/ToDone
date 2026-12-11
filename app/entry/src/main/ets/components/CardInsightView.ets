import { Colors, TABULAR_NUMS, TypeWeight } from '../common/Theme';
import { CardInsight, InsightBlock, InsightGlyph, InsightRow, InsightTone } from '../domain/CardInsight';

function insightToneColor(tone: InsightTone): ResourceColor {
  switch (tone) {
    case 'near':
      return $r('app.color.cluster_kerria');
    case 'urgent':
      return Colors.red;
    case 'done':
      return $r('app.color.cluster_pine');
    case 'muted':
      return Colors.inkMuted;
    case 'normal':
    default:
      return Colors.ink;
  }
}

function barFillColor(block: InsightBlock): ResourceColor {
  if (block.kind === 'elapsed') {
    return $r('app.color.cluster_indigo');
  }
  if (block.tone === 'near') return $r('app.color.cluster_kerria');
  if (block.tone === 'urgent') return Colors.red;
  if (block.tone === 'done') return $r('app.color.cluster_pine');
  return Colors.ink;
}

function glyphPath(glyph: InsightGlyph): string {
  switch (glyph) {
    case 'bell':
      return 'M6 16.5 V10.5 A6 6 0 0 1 18 10.5 V16.5 L19.5 18.5 H4.5 Z M9.5 21 H14.5';
    case 'repeat':
      return 'M4.5 10.5 A6 6 0 0 1 15 6.5 L18 9 M19.5 13.5 A6 6 0 0 1 9 17.5 L6 15 M18 4.5 V9 H13.5 M6 19.5 V15 H10.5';
    case 'clip':
      return 'M15.8 6.8 L8.7 13.9 A2.2 2.2 0 0 0 11.8 17 L19.3 9.5 A4.5 4.5 0 0 0 12.9 3.1 L5.4 10.6 A6.8 6.8 0 0 0 15 20.2 L20.1 15.1';
    case 'link':
      return 'M10 14 L18 6 M13 6 H18 V11 M16 14 V18.5 H5.5 V8 H10';
    default:
      return '';
  }
}

function useCompactMetricSize(value: string): boolean {
  if (value.length >= 3) return true;
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code > 127) return true;
  }
  return false;
}

function barSeriesMax(series: number[]): number {
  let maxVal = 0;
  for (let i = 0; i < series.length; i++) {
    if (series[i] > maxVal) maxVal = series[i];
  }
  return maxVal;
}

function segmentIndices(total: number): number[] {
  const count = Math.min(12, Math.max(0, total));
  const indices: number[] = [];
  for (let i = 0; i < count; i++) indices.push(i);
  return indices;
}

function insightAccessibilityLabel(blocks: InsightBlock[], footnote: string): string {
  const parts: string[] = [];
  for (let i = 0; i < blocks.length; i++) {
    const b = blocks[i];
    if (b.kind === 'note') {
      if (b.text.length > 0) parts.push(b.text);
    } else {
      const seg = `${b.caption}${b.value}${b.unit}${b.line.length > 0 ? '，' + b.line : ''}`;
      if (seg.length > 0) parts.push(seg);
    }
  }
  if (footnote.length > 0) parts.push(footnote);
  return parts.join('；');
}

@Component
export struct CardInsightPanel {
  @Prop insight: CardInsight = { blocks: [], footnote: '', blockFootnotes: [] };
  @Prop tier: number = 0;
  onMeasureBlock1?: (height: number) => void;
  onMeasureBlock2?: (height: number) => void;
  onMeasureFootnote?: (height: number) => void;

  private displayedBlocks(): InsightBlock[] {
    if (this.tier >= 2 && this.insight.blocks.length > 1) {
      return [this.insight.blocks[0]];
    }
    return this.insight.blocks;
  }

  private displayedFootnote(): string {
    if (this.tier === 1) {
      return '';
    }
    if (this.tier >= 2 && this.insight.blocks.length > 1) {
      const extra: string[] = [];
      const folded = this.insight.blockFootnotes[1] ?? '';
      if (folded.length > 0) extra.push(folded);
      if (this.insight.footnote.length > 0) extra.push(this.insight.footnote);
      return extra.join(' · ');
    }
    return this.insight.footnote;
  }

  @Builder
  private SubGlyph(glyph: InsightGlyph, tint: ResourceColor = Colors.inkMuted) {
    Shape() {
      Path().commands(glyphPath(glyph))
    }
    .width(11)
    .height(11)
    .viewPort({ x: 0, y: 0, width: '24px', height: '24px' })
    .fill(Color.Transparent)
    .stroke(tint)
    .strokeWidth('2px')
    .strokeLineCap(LineCapStyle.Round)
    .strokeLineJoin(LineJoinStyle.Round)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no');
  }

  @Builder
  private SubRow(block: InsightBlock) {
    if (block.subTexts.length > 0) {
      Row({ space: 8 }) {
        ForEach(block.subTexts, (text: string, idx: number) => {
          Row({ space: 3 }) {
            if ((block.subGlyphs[idx] ?? '') !== '') {
              this.SubGlyph(block.subGlyphs[idx])
            }
            Text(text)
              .fontSize(11)
              .fontColor(Colors.inkMuted)
              .fontFeature(TABULAR_NUMS)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
          }
          .alignItems(VerticalAlign.Center);
        }, (text: string, idx: number) => `${idx}:${text}`);
      }
      .width('100%')
      .margin({ top: 5 })
      .alignItems(VerticalAlign.Center);
    }
  }

  @Builder
  private LineText(block: InsightBlock) {
    if (block.line.length > 0) {
      if (block.lineHighlight.length > 0 && block.line.indexOf(block.lineHighlight) >= 0) {
        Text() {
          Span(block.line.slice(0, block.line.indexOf(block.lineHighlight)))
            .fontColor(Colors.ink);
          Span(block.lineHighlight)
            .fontColor($r('app.color.cluster_kerria'))
            .fontWeight(TypeWeight.semibold);
          Span(block.line.slice(block.line.indexOf(block.lineHighlight) + block.lineHighlight.length))
            .fontColor(Colors.ink);
        }
        .width('100%')
        .fontSize(13)
        .fontFeature(TABULAR_NUMS)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis });
      } else {
        Text(block.line)
          .width('100%')
          .fontSize(13)
          .fontColor(block.tone === 'muted' ? Colors.inkMuted : Colors.ink)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
    }
  }

  @Builder
  private ProgressBarGraphic(block: InsightBlock) {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(5)
        .borderRadius(3)
        .backgroundColor(Colors.track);
      Row()
        .width(`${Math.max(2, Math.min(100, Math.round(block.ratio * 100)))}%`)
        .height(5)
        .borderRadius(3)
        .backgroundColor(barFillColor(block));
      if (block.markRatio >= 0) {
        Row()
          .width(1)
          .height(11)
          .backgroundColor(Colors.inkMuted)
          .position({ x: `${Math.round(block.markRatio * 100)}%`, y: 0 });
      }
    }
    .width('100%')
    .height(block.markRatio >= 0 ? 11 : 5)
    .margin({ top: block.markRatio >= 0 ? 4 : 6 });
  }

  @Builder
  private TimeAxisGraphic(block: InsightBlock) {
    Column({ space: 2 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Row()
          .width('100%')
          .height(4)
          .borderRadius(2)
          .backgroundColor(Colors.track)
          .position({ x: 0, y: 4 });
        Row()
          .width(`${Math.max(3, Math.min(100, Math.round((block.rangeEnd - block.rangeStart) * 100)))}%`)
          .height(8)
          .borderRadius(3)
          .backgroundColor(block.rangeColor.length > 0 ? block.rangeColor : $r('app.color.cluster_indigo'))
          .position({ x: `${Math.max(0, Math.min(97, Math.round(block.rangeStart * 100)))}%`, y: 2 });
        if (block.markRatio >= 0) {
          Row()
            .width(2)
            .height(12)
            .borderRadius(1)
            .backgroundColor(Colors.red)
            .position({ x: `${Math.max(0, Math.min(99, Math.round(block.markRatio * 100)))}%`, y: 0 });
        }
      }
      .width('100%')
      .height(12);

      Row() {
        Text('0').fontSize(9).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS);
        Text('6').fontSize(9).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS);
        Text('12').fontSize(9).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS);
        Text('18').fontSize(9).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS);
        Text('24').fontSize(9).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS);
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween);
    }
    .width('100%')
    .height(22)
    .margin({ top: 5 });
  }

  @Builder
  private DailyDotsGraphic(block: InsightBlock) {
    Row({ space: 4 }) {
      ForEach(block.series, (val: number, idx: number) => {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(9)
            .height(9)
            .borderRadius(5)
            .backgroundColor(val > 0 ? $r('app.color.cluster_pine') : Color.Transparent)
            .border({
              width: 1.5,
              color: val > 0 ? $r('app.color.cluster_pine') : (idx === block.series.length - 1 ? Colors.ink : $r('app.color.cluster_pine'))
            });
        }
        .width(idx === block.series.length - 1 ? 13 : 9)
        .height(idx === block.series.length - 1 ? 13 : 9)
        .borderRadius(7)
        .border(idx === block.series.length - 1 ? { width: 1, color: Colors.ink } : { width: 0 });
      }, (val: number, idx: number) => `dot:${idx}:${val}`);
    }
    .width('100%')
    .height(14)
    .alignItems(VerticalAlign.Center)
    .margin({ top: 5 });
  }

  @Builder
  private RecordTicksGraphic(block: InsightBlock) {
    Row({ space: 3 }) {
      ForEach(block.series, (val: number, idx: number) => {
        Column()
          .layoutWeight(1)
          .height(val > 0 ? 12 : 4)
          .borderRadius(1)
          .backgroundColor(val > 0 ? $r('app.color.cluster_indigo') : Colors.track);
      }, (val: number, idx: number) => `tick:${idx}:${val}`);
    }
    .width('100%')
    .height(12)
    .alignItems(VerticalAlign.Bottom)
    .margin({ top: 5 });
  }

  @Builder
  private TallyBarsGraphic(block: InsightBlock) {
    Row({ space: 5 }) {
      ForEach(block.series, (val: number, idx: number) => {
        Column({ space: 2 }) {
          Column()
            .width('100%')
            .height(barSeriesMax(block.series) > 0 && val > 0
              ? Math.max(3, Math.round(val / barSeriesMax(block.series) * 18))
              : 2)
            .borderRadius({ topLeft: 2, topRight: 2 })
            .backgroundColor(barSeriesMax(block.series) <= 0
              ? Colors.track
              : (idx === block.series.length - 1 ? $r('app.color.cluster_indigo') : Colors.line))
            .opacity(barSeriesMax(block.series) > 0 && idx !== block.series.length - 1 ? 0.45 : 1);
          Text(block.seriesLabels[idx] ?? '')
            .fontSize(8)
            .fontColor(idx === block.series.length - 1 ? Colors.ink : Colors.inkMuted);
        }
        .layoutWeight(1)
        .height(29)
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center);
      }, (val: number, idx: number) => `bar:${idx}:${val}`);
    }
    .width('100%')
    .height(29)
    .margin({ top: 2 });
  }

  @Builder
  private ListGraphic(block: InsightBlock) {
    Column({ space: 4 }) {
      if (block.total > 0) {
        if (block.total <= 12) {
          Row({ space: 3 }) {
            ForEach(segmentIndices(block.total), (segIdx: number) => {
              Column()
                .layoutWeight(1)
                .height(5)
                .borderRadius(2)
                .backgroundColor(segIdx < block.done ? $r('app.color.cluster_pine') : Colors.track);
            }, (segIdx: number) => `seg:${segIdx}:${block.done}`);
          }
          .width('100%')
          .height(5);
        } else {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(5).borderRadius(3).backgroundColor(Colors.track);
            Row()
              .width(`${Math.max(2, Math.min(100, Math.round(block.ratio * 100)))}%`)
              .height(5)
              .borderRadius(3)
              .backgroundColor($r('app.color.cluster_pine'));
          }
          .width('100%')
          .height(5);
        }
      }

      Column({ space: 3 }) {
        ForEach(block.rows, (row: InsightRow, idx: number) => {
          Row({ space: 6 }) {
            if (row.isLink) {
              this.SubGlyph('link', $r('app.color.cluster_indigo'))
            } else {
              Column()
                .width(11)
                .height(11)
                .borderRadius(2)
                .backgroundColor(row.completed ? $r('app.color.cluster_pine') : Color.Transparent)
                .border({
                  width: 1.5,
                  color: row.completed ? $r('app.color.cluster_pine') : Colors.inkMuted
                });
            }
            Text(row.title)
              .layoutWeight(1)
              .fontSize(12.5)
              .fontColor(row.isLink ? $r('app.color.cluster_indigo') : (row.completed ? Colors.inkMuted : Colors.ink))
              .decoration(row.completed ? { type: TextDecorationType.LineThrough, color: Colors.inkMuted } : { type: TextDecorationType.None })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
          }
          .width('100%')
          .alignItems(VerticalAlign.Center);
        }, (row: InsightRow, idx: number) => `row:${idx}:${row.title}:${row.completed}:${row.isLink}`);
      }
      .width('100%')
      .margin({ top: 2 });

      if (block.moreLabel.length > 0) {
        Text(block.moreLabel)
          .width('100%')
          .fontSize(11)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
    }
    .width('100%');
  }

  @Builder
  private MetricColumn(block: InsightBlock) {
    Column() {
      Row({ space: 2 }) {
        Text(block.value)
          .fontSize(useCompactMetricSize(block.value) ? 18 : 24)
          .fontWeight(TypeWeight.semibold)
          .fontColor(insightToneColor(block.tone))
          .fontFeature(TABULAR_NUMS)
          .maxLines(1);
        if (block.unit.length > 0) {
          Text(block.unit)
            .fontSize(12)
            .fontWeight(TypeWeight.semibold)
            .fontColor(insightToneColor(block.tone))
            .fontFeature(TABULAR_NUMS)
            .maxLines(1);
        }
      }
      .alignItems(VerticalAlign.Bottom);

      if (block.caption.length > 0) {
        Text(block.caption)
          .fontSize(11)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 3 });
      }
    }
    .width(66)
    .alignItems(HorizontalAlign.Start);
  }

  @Builder
  private BlockContent(block: InsightBlock) {
    if (block.kind === 'note') {
      Column() {
        if (block.text.length > 0) {
          Text(block.text)
            .width('100%')
            .fontSize(12.5)
            .lineHeight(18)
            .fontColor(Colors.inkSoft)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        this.SubRow(block)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 8, bottom: 8 })
      .border({ width: { top: 1 }, color: Colors.dash, style: BorderStyle.Dashed });
    } else {
      Row({ space: 12 }) {
        this.MetricColumn(block)
        Column() {
          if (block.kind === 'list') {
            this.ListGraphic(block)
          } else {
            this.LineText(block)
            if (block.kind === 'range') {
              this.TimeAxisGraphic(block)
            } else if (block.kind === 'daily') {
              this.DailyDotsGraphic(block)
            } else if (block.kind === 'record') {
              this.RecordTicksGraphic(block)
            } else if (block.kind === 'tally') {
              this.TallyBarsGraphic(block)
            } else if (block.ratio >= 0) {
              this.ProgressBarGraphic(block)
            }
            if ((block.kind === 'daily' || block.kind === 'tally' || block.kind === 'record') && block.ratio >= 0) {
              this.ProgressBarGraphic(block)
            }
            this.SubRow(block)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 8, bottom: 8 })
      .border({ width: { top: 1 }, color: Colors.dash, style: BorderStyle.Dashed });
    }
  }

  build() {
    Column() {
      ForEach(this.displayedBlocks(), (block: InsightBlock, idx: number) => {
        Column() {
          this.BlockContent(block)
        }
        .width('100%')
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          const h = Math.ceil(Number(size.height));
          if (h <= 0) return;
          if (idx === 0 && this.onMeasureBlock1) {
            this.onMeasureBlock1(h);
          } else if (idx === 1 && this.onMeasureBlock2) {
            this.onMeasureBlock2(h);
          }
        });
      }, (block: InsightBlock, idx: number) => `blk:${idx}:${block.kind}:${block.value}:${block.line}:${block.rows.length}`);

      if (this.displayedFootnote().length > 0) {
        Text(this.displayedFootnote())
          .width('100%')
          .fontSize(11)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ top: 6 })
          .border({ width: { top: 1 }, color: Colors.dash, style: BorderStyle.Dashed })
          .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
            const h = Math.ceil(Number(size.height));
            if (h > 0 && this.onMeasureFootnote) {
              this.onMeasureFootnote(h);
            }
          });
      }
    }
    .width('100%')
    .padding({ top: 4 })
    .alignItems(HorizontalAlign.Start)
    .accessibilityText(insightAccessibilityLabel(this.displayedBlocks(), this.displayedFootnote()));
  }
}
