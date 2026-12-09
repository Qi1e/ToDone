let summaryCardStorage = new LocalStorage();

function resolveSummaryClusterDot(raw: string): Resource | undefined {
  const normalized = raw.trim().toUpperCase();
  if (normalized.length === 0 || normalized === '#D8DEE8') {
    return undefined;
  }
  if (normalized === 'CLUSTER.PINE' || normalized === '#2F7BFF' || normalized === '#2E6E62' || normalized === '#8BBFAF') {
    return $r('app.color.cluster_pine');
  }
  if (normalized === 'CLUSTER.WISTERIA' || normalized === '#00A88B' || normalized === '#6A5C8C' || normalized === '#B3A2D4') {
    return $r('app.color.cluster_wisteria');
  }
  if (normalized === 'CLUSTER.KERRIA' || normalized === '#FF8A3D' || normalized === '#B9822C' || normalized === '#DDB26A') {
    return $r('app.color.cluster_kerria');
  }
  if (normalized === 'CLUSTER.INDIGO' || normalized === '#9B6CFF' || normalized === '#3B5F86' || normalized === '#93AFCF') {
    return $r('app.color.cluster_indigo');
  }
  if (normalized === 'CLUSTER.INK' || normalized === '#E5486D' || normalized === '#23211C' || normalized === '#EFE9DC') {
    return $r('app.color.cluster_ink');
  }
  return $r('app.color.cluster_pine');
}

@Entry(summaryCardStorage)
@Component
struct SummaryCard {
  @LocalStorageProp('summaryTitle') title: string = '事项汇总';
  @LocalStorageProp('summaryPrimary') primary: string = '打开 App 查看';
  @LocalStorageProp('firstTitle') firstTitle: string = '未设置';
  @LocalStorageProp('firstPrimary') firstPrimary: string = '打开 App 管理';
  @LocalStorageProp('firstColor') firstColor: string = '';
  @LocalStorageProp('secondTitle') secondTitle: string = '未设置';
  @LocalStorageProp('secondPrimary') secondPrimary: string = '打开 App 管理';
  @LocalStorageProp('secondColor') secondColor: string = '';
  @LocalStorageProp('thirdTitle') thirdTitle: string = '未设置';
  @LocalStorageProp('thirdPrimary') thirdPrimary: string = '打开 App 管理';
  @LocalStorageProp('thirdColor') thirdColor: string = '';
  @LocalStorageProp('formDimension') formDimension: string = '';

  private readonly ABILITY_NAME: string = 'EntryAbility';

  build() {
    Column({ space: this.isWide() ? 4 : 6 }) {
      Row() {
        Text(this.title.length > 0 ? this.title : '事项汇总')
          .fontSize(14)
          .fontWeight(600)
          .fontColor($r('app.color.paper_ink'))
          .layoutWeight(1);
        Text(this.primary)
          .fontSize(12)
          .fontWeight(400)
          .fontColor($r('app.color.paper_ink_muted'))
          .fontFeature('"tnum" 1');
      }
      .width('100%')
      .alignItems(VerticalAlign.Center);

      Column({ space: 0 }) {
        Row({ space: 8 }) {
          if (resolveSummaryClusterDot(this.firstColor)) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(resolveSummaryClusterDot(this.firstColor) ?? $r('app.color.paper_ink'));
          }
          Text(this.firstTitle.length > 0 ? this.firstTitle : '暂无事项')
            .fontSize(13)
            .fontWeight(600)
            .fontColor($r('app.color.paper_ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1);
          Text(this.firstPrimary.length > 0 ? this.firstPrimary : '打开应用')
            .fontSize(12)
            .fontWeight(400)
            .fontColor($r('app.color.paper_ink_muted'))
            .fontFeature('"tnum" 1')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text('›')
            .fontSize(14)
            .fontColor($r('app.color.paper_ink_muted'));
        }
        .width('100%')
        .constraintSize({ minHeight: this.isWide() ? 32 : 28 })
        .alignItems(VerticalAlign.Center);

        Row({ space: 8 }) {
          if (resolveSummaryClusterDot(this.secondColor)) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(resolveSummaryClusterDot(this.secondColor) ?? $r('app.color.paper_ink'));
          }
          Text(this.secondTitle.length > 0 ? this.secondTitle : '暂无事项')
            .fontSize(13)
            .fontWeight(600)
            .fontColor($r('app.color.paper_ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1);
          Text(this.secondPrimary.length > 0 ? this.secondPrimary : '打开应用')
            .fontSize(12)
            .fontWeight(400)
            .fontColor($r('app.color.paper_ink_muted'))
            .fontFeature('"tnum" 1')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text('›')
            .fontSize(14)
            .fontColor($r('app.color.paper_ink_muted'));
        }
        .width('100%')
        .constraintSize({ minHeight: this.isWide() ? 32 : 28 })
        .alignItems(VerticalAlign.Center)
        .border({ width: { top: 1 }, color: $r('app.color.paper_hairline') });

        Row({ space: 8 }) {
          if (resolveSummaryClusterDot(this.thirdColor)) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(resolveSummaryClusterDot(this.thirdColor) ?? $r('app.color.paper_ink'));
          }
          Text(this.thirdTitle.length > 0 ? this.thirdTitle : '暂无事项')
            .fontSize(13)
            .fontWeight(600)
            .fontColor($r('app.color.paper_ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1);
          Text(this.thirdPrimary.length > 0 ? this.thirdPrimary : '打开应用')
            .fontSize(12)
            .fontWeight(400)
            .fontColor($r('app.color.paper_ink_muted'))
            .fontFeature('"tnum" 1')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text('›')
            .fontSize(14)
            .fontColor($r('app.color.paper_ink_muted'));
        }
        .width('100%')
        .constraintSize({ minHeight: this.isWide() ? 32 : 28 })
        .alignItems(VerticalAlign.Center)
        .border({ width: { top: 1 }, color: $r('app.color.paper_hairline') });
      }
      .width('100%')
      .layoutWeight(1);
    }
    .width('100%')
    .height('100%')
    .padding(this.isWide() ? 12 : 14)
    .backgroundColor($r('app.color.paper_card'))
    .onClick(() => {
      this.openApp();
    });
  }

  private isWide(): boolean {
    return this.formDimension === '4*4';
  }

  private openApp(): void {
    postCardAction(this, {
      action: 'router',
      abilityName: this.ABILITY_NAME,
      params: {
        message: 'open'
      }
    });
  }
}
