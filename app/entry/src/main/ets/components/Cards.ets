import {
  Colors,
  Radius,
  Space,
  TABULAR_NUMS,
  TypeSize,
  TypeWeight,
  resolveClusterColor
} from '../common/Theme';
import { Matter } from '../model/Types';

@Component
export struct SingleMatterCardView {
  @Prop matter: Matter = {
    id: '',
    title: '事项',
    createdAt: 0,
    updatedAt: 0,
    archived: false,
    orderIndex: 0,
    enabledModules: []
  };
  @Prop primaryText: string = '';
  @Prop secondaryText: string = '';
  @Prop quickActionLabel: string = '打开';
  @Prop clusterColor: string = '';
  @Prop compact: boolean = false;

  build() {
    Column({ space: this.compact ? Space.sm : Space.md }) {
      Row({ space: Space.sm }) {
        if (resolveClusterColor(this.clusterColor)) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(resolveClusterColor(this.clusterColor) ?? Colors.ink);
        }
        Text(this.matter.title)
          .fontSize(TypeSize.body)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1);
      }
      .width('100%')
      .alignItems(VerticalAlign.Center);

      Text(this.primaryText)
        .fontSize(this.compact ? TypeSize.title : TypeSize.figure)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
        .fontFeature(TABULAR_NUMS)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%');

      if (this.secondaryText.length > 0) {
        Text(this.secondaryText)
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%');
      }

      if (this.compact) {
        Button(this.quickActionLabel)
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 36 })
          .fontSize(TypeSize.bodySmall)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.card)
          .width('100%');
      } else {
        Row({ space: Space.sm }) {
          Button('打开')
            .type(ButtonType.Normal)
            .constraintSize({ minHeight: 40 })
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.inkSoft)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.card)
            .layoutWeight(1);

          Button(this.quickActionLabel)
            .type(ButtonType.Normal)
            .constraintSize({ minHeight: 40 })
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .backgroundColor(Colors.wash)
            .borderRadius(Radius.card)
            .layoutWeight(1);
        }
        .width('100%');
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.compact ? Space.md : Space.lg)
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({
      width: 1,
      color: Colors.hairline
    });
  }
}

@Component
export struct SummaryCardView {
  @Prop matters: Matter[] = [];
  @Prop primaryTexts: string[] = [];
  @Prop clusterColors: string[] = [];
  @Prop wide: boolean = false;

  build() {
    Column({ space: 0 }) {
      Row() {
        Text('事项汇总')
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted)
          .layoutWeight(1);
        Text(this.matters.length > 0 ? `${this.matters.length} 个显示事项` : '暂无事项')
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS);
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ bottom: Space.sm });

      if (this.matters.length === 0) {
        Text('暂无事项')
          .fontSize(TypeSize.body)
          .fontColor(Colors.inkMuted)
          .width('100%')
          .layoutWeight(1);
      } else {
        Column({ space: 0 }) {
          ForEach(this.matters.slice(0, 3), (matter: Matter, index: number) => {
            Row({ space: Space.sm }) {
              if (resolveClusterColor(this.clusterColors[index])) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(resolveClusterColor(this.clusterColors[index]) ?? Colors.ink);
              }
              Text(matter.title)
                .fontSize(TypeSize.bodySmall)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.ink)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1);
              Text(this.primaryTexts[index] ?? '')
                .fontSize(TypeSize.meta)
                .fontWeight(TypeWeight.regular)
                .fontColor(Colors.inkMuted)
                .fontFeature(TABULAR_NUMS)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis });
              Text('›')
                .fontSize(16)
                .fontColor(Colors.inkMuted);
            }
            .width('100%')
            .constraintSize({ minHeight: this.wide ? 32 : 28 })
            .alignItems(VerticalAlign.Center)
            .border({ width: { top: index === 0 ? 0 : 1 }, color: Colors.hairline });
          }, (matter: Matter) => matter.id)
        }
        .width('100%')
        .layoutWeight(1);
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.wide ? Space.md : Space.lg)
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({
      width: 1,
      color: Colors.hairline
    });
  }
}
