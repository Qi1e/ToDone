import { matterErrorMessage } from '../domain/MatterSnapshot';
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { MatterServices } from '../application/MatterServices';
import { Colors, Radius, Space, TypeSize, TypeWeight } from '../common/Theme';
import { SingleMatterCardView, SummaryCardView } from '../components/Cards';
import { CardFormConfig, Matter } from '../model/Types';
import { MatterStore } from '../store/MatterStore';

@Entry
@Component
struct WidgetPreview {
  @State private savingMatter: boolean = false;
  private store: MatterStore = MatterStore.getInstance();
  @State matters: Matter[] = [];
  @State private cardConfigs: CardFormConfig[] = [];
  @State private selectedFormId: string = '';
  @State private readError: string = '';
  private unsubscribe?: () => void;

  aboutToAppear(): void {
    this.unsubscribe = this.store.subscribe(() => this.loadState());
    this.load();
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
  }

  private async load(): Promise<void> {
    try {
      await this.store.init(getContext(this) as common.UIAbilityContext);
      this.readError = '';
      this.loadState();
      MatterServices.requestCardRefresh();
    } catch (error) {
      this.readError = matterErrorMessage(error as Error);
    }
  }

  private loadState(): void {
    this.matters = this.store.activeMatters();
    this.cardConfigs = this.store.cardFormConfigs();
    if (!this.cardConfigs.some((config: CardFormConfig) => config.formId === this.selectedFormId)) {
      this.selectedFormId = this.cardConfigs.length > 0 ? this.cardConfigs[0].formId : '';
    }
  }

  private singleMatterForPreview(): Matter {
    return {
      id: '',
      title: '事项',
      createdAt: 0,
      updatedAt: 0,
      archived: false,
      orderIndex: 0,
      enabledModules: []
    };
  }

  private selectedConfig(): CardFormConfig | undefined {
    return this.cardConfigs.find((config: CardFormConfig) => config.formId === this.selectedFormId);
  }

  private hasSelectedConfig(): boolean {
    return this.selectedConfig() !== undefined;
  }

  private selectedIsSummary(): boolean {
    const config = this.selectedConfig();
    return config ? config.formName === 'summary_card' : false;
  }

  private selectedIsCompact(): boolean {
    const config = this.selectedConfig();
    return config ? config.dimension === '2*2' : false;
  }

  private selectedIsWide(): boolean {
    const config = this.selectedConfig();
    return config ? config.dimension === '4*4' : false;
  }

  private dimensionLabel(dimension: string): string {
    if (dimension === '2*2') {
      return '2×2';
    }
    if (dimension === '2*4') {
      return '2×4';
    }
    if (dimension === '4*4') {
      return '4×4';
    }
    return '未知尺寸';
  }

  private selectedDimensionLabel(): string {
    const config = this.selectedConfig();
    return config ? this.dimensionLabel(config.dimension) : '';
  }

  private cardTypeLabel(config: CardFormConfig): string {
    return config.formName === 'summary_card' ? '汇总卡' : '单事项卡';
  }

  private matterTitle(id: string): string {
    const matter = this.matters.find((entry: Matter) => entry.id === id);
    return matter ? matter.title : '未选择';
  }

  private cardSelectionSummary(config: CardFormConfig): string {
    if (config.formName === 'summary_card') {
      const ids = this.store.cardSummaryMatterIds(config.formId);
      const titles = ids.map((id: string) => this.matterTitle(id))
        .filter((title: string) => title !== '未选择');
      return titles.length > 0 ? titles.join(' / ') : '未选择';
    }
    return this.matterTitle(this.store.cardSingleMatterId(config.formId));
  }

  private isConfigSingleSelected(config: CardFormConfig, id: string): boolean {
    return this.store.cardSingleMatterId(config.formId) === id;
  }

  private isConfigSummarySelected(config: CardFormConfig, id: string): boolean {
    return this.store.cardSummaryMatterIds(config.formId).includes(id);
  }

  private cardSummaryCount(config: CardFormConfig): number {
    return this.store.cardSummaryMatterIds(config.formId).length;
  }

  private cardConfigKey(config: CardFormConfig): string {
    const single = config.formName === 'summary_card' ? '' : this.store.cardSingleMatterId(config.formId);
    const summary = config.formName === 'summary_card'
      ? this.store.cardSummaryMatterIds(config.formId).join(',')
      : '';
    return config.formId + ':' + config.formName + ':' + single + ':' + summary;
  }

  private selectedSingleMatter(): Matter | undefined {
    const config = this.selectedConfig();
    return config ? this.store.cardSingleMatter(config.formId) : undefined;
  }

  private selectedSingleMatterForPreview(): Matter {
    const matter = this.selectedSingleMatter();
    return matter ? matter : this.singleMatterForPreview();
  }

  private selectedSummaryMatters(): Matter[] {
    const config = this.selectedConfig();
    return config ? this.store.cardSummaryMatters(config.formId) : [];
  }

  private selectedSummaryPrimaryTexts(): string[] {
    return this.selectedSummaryMatters().map((matter: Matter) => this.store.cardPrimaryText(matter));
  }

  private selectedSummaryClusterColors(): string[] {
    return this.selectedSummaryMatters().map((matter: Matter) => this.store.clusterColor(matter.clusterId));
  }

  private refreshDesktopCards(action?: string): void {
    const result = MatterServices.requestCardRefresh(action);
    this.getUIContext().getPromptAction().showToast({ message: result.message, duration: 1500 });
  }

  private async perform(write: () => Promise<void>): Promise<void> {
    if (this.savingMatter) return;
    this.savingMatter = true;
    try {
      await write();
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: matterErrorMessage(error as Error), duration: 3000 });
    } finally {
      this.savingMatter = false;
    }
  }

  build() {
    Navigation() {
      Scroll() {
        Column({ space: Space.lg }) {
          Column({ space: Space.sm }) {
            Row() {
              Button('返回')
                .type(ButtonType.Normal)
                .constraintSize({ minHeight: 40 })
                .fontSize(TypeSize.body)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.ink)
                .backgroundColor(Color.Transparent)
                .borderRadius(Radius.card)
                .padding({ left: 0, right: Space.md })
                .onClick(() => router.back());
            }
            .width('100%');

            Text('卡片设置')
              .fontSize(TypeSize.display)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.ink)
              .width('100%');
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start);

          if (this.readError) {
            Column({ space: Space.sm }) {
              Text(this.readError)
                .fontSize(TypeSize.bodySmall)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.red);
              Button('重新读取')
                .type(ButtonType.Normal)
                .constraintSize({ minHeight: 40 })
                .fontSize(TypeSize.body)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.ink)
                .backgroundColor(Colors.wash)
                .borderRadius(Radius.card)
                .padding({ left: Space.lg, right: Space.lg })
                .onClick(() => this.load());
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start);
          } else {
            this.CardSettingsPanel();
            this.SelectedCardPreview();
          }
        }
        .width('100%')
        .padding({
          left: Space.page,
          right: Space.page,
          top: Space.lg,
          bottom: Space.xl
        });
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .backgroundColor(Colors.bg);
    }
    .hideTitleBar(true)
    .mode(NavigationMode.Stack);
  }

  @Builder
  private CardSettingsPanel() {
    Column({ space: Space.md }) {
      Text('已添加的卡片')
        .fontSize(TypeSize.title)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
        .width('100%');

      Text('每张卡片独立选择显示的事项，预览跟随正在编辑的卡片。')
        .fontSize(TypeSize.bodySmall)
        .fontColor(Colors.inkMuted)
        .width('100%');

      if (this.cardConfigs.length === 0) {
        Text('还没有添加桌面卡片。从桌面长按添加卡片后，可在这里为每张卡片选择事项。')
          .fontSize(TypeSize.bodySmall)
          .fontColor(Colors.inkMuted)
          .width('100%');
      } else {
        ForEach(this.cardConfigs, (config: CardFormConfig) => {
          Column({ space: Space.sm }) {
            Row() {
              Column({ space: Space.xs }) {
                Text(this.cardTypeLabel(config) + ' · ' + this.dimensionLabel(config.dimension))
                  .fontSize(TypeSize.body)
                  .fontWeight(TypeWeight.semibold)
                  .fontColor(Colors.ink)
                  .width('100%');
                Text(this.cardSelectionSummary(config))
                  .fontSize(TypeSize.meta)
                  .fontColor(Colors.inkMuted)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%');
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start);

              Button(this.selectedFormId === config.formId ? '收起' : '编辑')
                .type(ButtonType.Normal)
                .constraintSize({ minHeight: 36 })
                .fontSize(TypeSize.bodySmall)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.ink)
                .backgroundColor(Colors.card)
                .borderRadius(Radius.card)
                .padding({ left: Space.md, right: Space.md })
                .onClick(() => {
                  this.selectedFormId = this.selectedFormId === config.formId ? '' : config.formId;
                });
            }
            .width('100%')
            .alignItems(VerticalAlign.Center);

            if (this.selectedFormId === config.formId) {
              if (config.formName === 'summary_card') {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.matters, (matter: Matter) => {
                    Button(matter.title)
                      .type(ButtonType.Normal)
                      .constraintSize({ minHeight: 40 })
                      .fontSize(TypeSize.body)
                      .fontWeight(this.isConfigSummarySelected(config, matter.id) ? TypeWeight.semibold : TypeWeight.regular)
                      .fontColor(this.isConfigSummarySelected(config, matter.id) ? Colors.bg : Colors.inkSoft)
                      .backgroundColor(this.isConfigSummarySelected(config, matter.id) ? Colors.ink : Colors.wash)
                      .borderRadius(Radius.card)
                      .padding({ left: Space.md, right: Space.md })
                      .margin({ right: Space.sm, bottom: Space.sm })
                      .onClick(() => {
                        this.perform(async (): Promise<void> => {
                          await this.store.toggleCardSummaryMatter(config.formId, matter.id);
                          this.loadState();
                          this.refreshDesktopCards('已更新汇总卡片');
                        });
                      });
                  }, (matter: Matter) => config.formId + ':' + matter.id);
                }
                Text('已选 ' + this.cardSummaryCount(config) + ' / 3')
                  .fontSize(TypeSize.meta)
                  .fontColor(Colors.inkMuted)
                  .width('100%');
              } else {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.matters, (matter: Matter) => {
                    Button(matter.title)
                      .type(ButtonType.Normal)
                      .constraintSize({ minHeight: 40 })
                      .fontSize(TypeSize.body)
                      .fontWeight(this.isConfigSingleSelected(config, matter.id) ? TypeWeight.semibold : TypeWeight.regular)
                      .fontColor(this.isConfigSingleSelected(config, matter.id) ? Colors.bg : Colors.inkSoft)
                      .backgroundColor(this.isConfigSingleSelected(config, matter.id) ? Colors.ink : Colors.wash)
                      .borderRadius(Radius.card)
                      .padding({ left: Space.md, right: Space.md })
                      .margin({ right: Space.sm, bottom: Space.sm })
                      .onClick(() => {
                        this.perform(async (): Promise<void> => {
                          await this.store.setCardSingleMatter(config.formId, matter.id);
                          this.loadState();
                          this.refreshDesktopCards('已更新单事项卡片');
                        });
                      });
                  }, (matter: Matter) => config.formId + ':' + matter.id);
                }
              }
            }
          }
          .width('100%')
          .padding(Space.md)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.card)
          .border({ width: 1, color: Colors.hairline });
        }, (config: CardFormConfig) => this.cardConfigKey(config));
      }

      Button('刷新桌面卡片')
        .type(ButtonType.Normal)
        .constraintSize({ minHeight: 44 })
        .fontSize(TypeSize.body)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.onRed)
        .backgroundColor(Colors.red)
        .borderRadius(Radius.card)
        .width('100%')
        .onClick(() => {
          this.refreshDesktopCards();
        });
    }
    .width('100%')
    .padding(Space.lg)
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({ width: 1, color: Colors.hairline });
  }

  @Builder
  private SelectedCardPreview() {
    Text('选中卡片预览')
      .fontSize(TypeSize.title)
      .fontWeight(TypeWeight.semibold)
      .fontColor(Colors.ink)
      .width('100%');

    if (!this.hasSelectedConfig()) {
      Text('在上方选择一张卡片查看预览')
        .fontSize(TypeSize.bodySmall)
        .fontColor(Colors.inkMuted)
        .width('100%');
    } else if (this.selectedIsSummary()) {
      Text('汇总卡 · ' + this.selectedDimensionLabel())
        .fontSize(TypeSize.meta)
        .fontColor(Colors.inkMuted)
        .width('100%');
      if (this.selectedIsWide()) {
        Column() {
          SummaryCardView({
            matters: this.selectedSummaryMatters(),
            primaryTexts: this.selectedSummaryPrimaryTexts(),
            clusterColors: this.selectedSummaryClusterColors(),
            wide: true
          });
        }
        .width('100%')
        .height(320);
      } else {
        Column() {
          SummaryCardView({
            matters: this.selectedSummaryMatters(),
            primaryTexts: this.selectedSummaryPrimaryTexts(),
            clusterColors: this.selectedSummaryClusterColors(),
            wide: false
          });
        }
        .width('100%')
        .height(200);
      }
    } else {
      Text('单事项卡 · ' + this.selectedDimensionLabel())
        .fontSize(TypeSize.meta)
        .fontColor(Colors.inkMuted)
        .width('100%');
      if (this.selectedIsCompact()) {
        Column() {
          SingleMatterCardView({
            matter: this.selectedSingleMatterForPreview(),
            primaryText: this.store.cardPrimaryText(this.selectedSingleMatterForPreview()),
            secondaryText: this.store.cardSecondaryText(this.selectedSingleMatterForPreview()),
            quickActionLabel: this.store.cardQuickActionLabel(this.selectedSingleMatterForPreview()),
            clusterColor: this.store.clusterColor(this.selectedSingleMatterForPreview().clusterId),
            compact: true
          });
        }
        .width(160)
        .height(160);
      } else {
        Column() {
          SingleMatterCardView({
            matter: this.selectedSingleMatterForPreview(),
            primaryText: this.store.cardPrimaryText(this.selectedSingleMatterForPreview()),
            secondaryText: this.store.cardSecondaryText(this.selectedSingleMatterForPreview()),
            quickActionLabel: this.store.cardQuickActionLabel(this.selectedSingleMatterForPreview()),
            clusterColor: this.store.clusterColor(this.selectedSingleMatterForPreview().clusterId),
            compact: false
          });
        }
        .width('100%')
        .height(200);
      }
    }
  }
}
