import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { formProvider } from '@kit.FormKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { CardServices } from '../application/CardServices';
import { MatterServices } from '../application/MatterServices';
import { openPrivacyStatement } from '../application/PrivacyService';
import { Colors, Radius, Space, TABULAR_NUMS, TypeSize } from '../common/Theme';
import { DesktopFace } from '../components/Cards';
import {
  CardConfig, CardField, CardInstance, CardPreference, FieldPlacement, cardPreference, moveField,
  toggleMatterId, withPreference, withSelection
} from '../domain/CardConfig';
import { DesktopModel, desktopFields, desktopListView, desktopMatters, desktopModel } from '../domain/DesktopCard';
import { MatterDataError, matterErrorMessage } from '../domain/MatterSnapshot';
import { MatterState } from '../domain/MatterState';
import { Matter } from '../model/Types';
import { MatterStore } from '../store/MatterStore';

interface WidgetParams {
  formId?: string;
}

@Entry
@Component
struct WidgetPreview {
  private store: MatterStore = MatterStore.getInstance();
  private state: MatterState = new MatterState(this.store.readState());
  private initialForm: string = '';
  private galleryWindow?: window.Window;
  private galleryTimer: number = -1;
  private beforeAdd: string[] = [];
  @State private cards: CardInstance[] = [];
  @State private selectedId: string = '';
  @State private summary: boolean = false;
  @State private config: CardConfig = {};
  @State private matters: Matter[] = [];
  @State private preview: DesktopModel = desktopModel(this.state, {}, false);
  @State private version: number = 0;
  @State private listView: string = '';
  @State private readError: string = '';
  @State private saving: boolean = false;
  @State private loading: boolean = true;
  @State private pickerOpen: boolean = false;
  @State private pickingCards: boolean = false;
  @State private query: string = '';
  @State private selection: string[] = [];
  @State private openingPrivacy: boolean = false;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as WidgetParams | undefined;
    this.initialForm = params?.formId ?? '';
    this.selectedId = this.initialForm;
  }

  onPageShow(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.stopWatchingGallery();
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async load(afterAdd: boolean = false): Promise<void> {
    try {
      const services = CardServices.get(this.context());
      await this.store.init(this.context());
      await services.init();
      this.cards = await services.list();
      this.state = new MatterState(this.store.readState());
      this.matters = this.state.activeMatters();
      this.readError = '';
      if (afterAdd) {
        const added = this.cards.filter((card: CardInstance) => !this.beforeAdd.includes(card.formId));
        if (added.length === 1) {
          this.initialForm = added[0].formId;
          this.selectedId = this.initialForm;
        }
      }
      const selected = this.current();
      if (this.initialForm && !selected) {
        this.readError = '未找到这张卡片，请确认它仍在桌面上';
        this.initialForm = '';
        return;
      }
      const card = selected ?? this.cards[0];
      if (card) {
        this.select(card);
        if (this.initialForm && !this.chosen().length && this.matters.length) this.openPicker(false);
      }
      this.initialForm = '';
    } catch (error) {
      this.readError = matterErrorMessage(error as Error);
    } finally {
      this.loading = false;
    }
  }

  private current(): CardInstance | undefined {
    return this.cards.find((card: CardInstance) => card.formId === this.selectedId);
  }

  private select(card: CardInstance): void {
    this.selectedId = card.formId;
    this.summary = card.cardType === 'summary';
    this.config = card.config;
    this.renderPreview();
  }

  private renderPreview(): void {
    this.preview = desktopModel(this.state, this.config, this.summary);
    this.listView = '';
    this.version++;
  }

  private chosen(): Matter[] {
    return desktopMatters(this.state, this.config, this.summary);
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 1800 });
    } catch (error) {
      console.warn('ToDone 卡片设置提示已过期');
    }
  }

  private async viewPrivacyStatement(): Promise<void> {
    if (this.openingPrivacy) return;
    this.openingPrivacy = true;
    try {
      const message = await openPrivacyStatement(this.context());
      if (message) this.toast(message);
    } finally {
      this.openingPrivacy = false;
    }
  }

  private onGalleryWindowEvent = (event: window.WindowEventType): void => {
    if (event !== window.WindowEventType.WINDOW_ACTIVE) return;
    // 卡片库关闭后，桌面还需片刻将新增的卡片登记到系统清单。
    this.stopWatchingGallery();
    this.galleryTimer = setTimeout(() => { this.load(true); }, 450);
  };

  private stopWatchingGallery(): void {
    if (this.galleryTimer >= 0) clearTimeout(this.galleryTimer);
    this.galleryTimer = -1;
    try {
      this.galleryWindow?.off('windowEvent', this.onGalleryWindowEvent);
    } catch (error) {
      console.warn('ToDone 卡片库窗口已关闭');
    }
    this.galleryWindow = undefined;
  }

  private addForm(): void {
    try {
      if (deviceInfo.sdkApiVersion >= 18) {
        this.stopWatchingGallery();
        this.beforeAdd = this.cards.map((card: CardInstance) => card.formId);
        try {
          this.galleryWindow = this.context().windowStage.getMainWindowSync();
          this.galleryWindow.on('windowEvent', this.onGalleryWindowEvent);
        } catch (error) {
          console.warn('ToDone 无法监听卡片库关闭，可点新卡设置');
        }
        formProvider.openFormManager({ bundleName: this.context().abilityInfo.bundleName });
        return;
      }
    } catch (error) {
      this.stopWatchingGallery();
      console.warn('ToDone 无法打开系统卡片管理');
    }
    this.toast('请长按桌面 ToDone 图标，选择卡片');
  }

  private async save(config: CardConfig): Promise<void> {
    const card = this.current();
    if (this.saving || !card) return;
    this.saving = true;
    try {
      const service = CardServices.get(this.context());
      await service.updateConfig(card, config);
      card.config = config;
      card.revision++;
      this.config = config;
      this.pickerOpen = false;
      this.renderPreview();
      try {
        const result = await service.refresh(this.store, [card.formId]);
        if (result.succeeded !== 1) this.toast('已保存，桌面刷新待重试');
      } catch (error) {
        this.toast('已保存，桌面刷新待重试');
      }
    } catch (error) {
      this.toast(matterErrorMessage(error as Error));
      if (error instanceof MatterDataError && error.code === 'MAT-CARD') {
        this.pickerOpen = false;
        await this.load();
      }
    } finally {
      this.saving = false;
    }
  }

  private openPicker(cards: boolean): void {
    if (this.saving) return;
    this.query = '';
    this.pickingCards = cards;
    this.selection = this.chosen().map((matter: Matter) => matter.id);
    this.pickerOpen = true;
  }

  private choose(id: string): void {
    if (!this.summary) {
      this.save(withSelection(this.config, [id], false));
      return;
    }
    if (!this.selection.includes(id) && this.selection.length >= 3) {
      this.toast('最多三个事项，请先取消一项');
      return;
    }
    this.selection = toggleMatterId(this.selection, id);
  }

  private candidates(): Matter[] {
    const search = this.query.trim().toLowerCase();
    if (!search) return this.matters;
    return this.matters.filter((matter: Matter) =>
      (matter.title + ' ' + (matter.description ?? '')).toLowerCase().includes(search));
  }

  private preference(matter: Matter): CardPreference {
    return cardPreference(this.config, matter.id, desktopFields(this.state, matter), this.summary);
  }

  private changeField(matter: Matter, field: CardField, mode: FieldPlacement): void {
    if (this.mode(matter, field) === mode) return;
    const next = moveField(this.preference(matter), field, mode, this.summary);
    if (!next) {
      this.toast(this.summary ? '主页最多显示三项，请先移出一项' : '最多显示两项，请先隐藏一项');
      return;
    }
    this.save(withPreference(this.config, matter.id, next));
  }

  private mode(matter: Matter, field: CardField): FieldPlacement {
    const pref = this.preference(matter);
    return pref.primary.includes(field) ? 'primary' : pref.secondary.includes(field) ? 'secondary' : 'hidden';
  }

  private fieldName(matter: Matter, field: CardField): string {
    if (field === 'count') {
      const mode = this.state.activeCounterMode(matter.id);
      return mode === 'daily_once' ? '每日打卡' : mode === 'amount' ? '计量' : '计次';
    }
    if (field === 'list') return '列表';
    if (field === 'time') return '时间';
    return '备注';
  }

  private label(card: CardInstance, index: number): string {
    const kind = card.cardType === 'summary' ? '汇总' : card.cardType === 'single' ? '单事项' : '兼容卡';
    return '第 ' + (index + 1) + ' 张  ·  ' + kind + '  ' + (card.config.dimension ?? '');
  }

  private activeLabel(): string {
    const index = this.cards.findIndex((card: CardInstance) => card.formId === this.selectedId);
    return index >= 0 ? this.label(this.cards[index], index) : '';
  }

  private contentLabel(card: CardInstance): string {
    const matters = desktopMatters(this.state, card.config, card.cardType === 'summary');
    return matters.map((matter: Matter) => matter.title).join('、') || '待配置';
  }

  @Builder
  private ButtonLabel(label: string, selected: boolean, tap: () => void) {
    Button(label).type(ButtonType.Normal).height(40).borderRadius(Radius.card)
      .fontSize(13).fontWeight(selected ? 600 : 400)
      .backgroundColor(selected ? Colors.wash : Color.Transparent)
      .fontColor(selected ? Colors.ink : Colors.inkSoft)
      .padding({ left: 12, right: 12 }).enabled(!this.saving).onClick(tap)
  }

  @Builder
  private SelectionRow(title: string, subtitle: string, order: number, tap: () => void) {
    Row({ space: 12 }) {
      Text(order > 0 ? this.summary && !this.pickingCards ? String(order) : '✓' : '')
        .width(20).height(20).textAlign(TextAlign.Center).fontWeight(600).fontSize(13)
        .fontColor(Colors.card).backgroundColor(order > 0 ? Colors.ink : Color.Transparent)
        .borderRadius(Radius.chip).border({ width: 1, color: order > 0 ? Colors.ink : Colors.line })
      Column({ space: 4 }) {
        Text(title).fontSize(15).fontWeight(order > 0 ? 600 : 400).fontColor(Colors.ink)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (subtitle) {
          Text(subtitle).fontSize(13).fontColor(Colors.inkMuted).fontFeature(TABULAR_NUMS)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ top: 12, bottom: 12 })
    .border({ width: { bottom: 1 }, color: Colors.hairline }).enabled(!this.saving).onClick(tap)
  }

  @Builder
  private Picker() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.pickingCards ? '切换卡片' : '选择事项').fontSize(16).fontWeight(600).fontColor(Colors.ink)
        if (!this.pickingCards && this.summary) {
          Text('按选择顺序排列  ' + this.selection.length + '/3').fontSize(12).fontColor(Colors.inkMuted)
        }
        Blank()
        if (!this.pickingCards && this.summary) {
          this.ButtonLabel('完成', true, () => this.save(withSelection(this.config, this.selection, true)))
        } else {
          if (!this.pickingCards && this.selection.length) {
            this.ButtonLabel('清空', false, () => this.save(withSelection(this.config, [], false)))
          }
          this.ButtonLabel('取消', false, () => { this.pickerOpen = false; })
        }
      }.width('100%')
      if (this.pickingCards) {
        List() {
          ForEach(this.cards, (card: CardInstance, index: number) => {
            ListItem() {
              this.SelectionRow(this.contentLabel(card), this.label(card, index),
                card.formId === this.selectedId ? 1 : 0, () => {
                  this.select(card);
                  this.pickerOpen = false;
                })
            }
          }, (card: CardInstance) => card.formId)
        }.layoutWeight(1).width('100%')
      } else {
        TextInput({ text: this.query, placeholder: '搜索事项标题或说明' }).height(44).width('100%')
          .fontSize(14).fontColor(Colors.ink).placeholderColor(Colors.inkMuted).caretColor(Colors.red)
          .backgroundColor(Colors.wash).borderRadius(Radius.card).onChange((value: string) => { this.query = value; })
        if (this.candidates().length === 0) {
          Text(this.matters.length ? '没有找到匹配的事项' : '先创建一个事项，就能在这里选择它')
            .fontColor(Colors.inkMuted).fontSize(14).layoutWeight(1)
        } else {
          List() {
            ForEach(this.candidates(), (matter: Matter) => {
              ListItem() {
                this.SelectionRow(matter.title, matter.description || this.state.cardCompactSummary(matter),
                  this.selection.indexOf(matter.id) + 1, () => this.choose(matter.id))
              }
            }, (matter: Matter) => matter.id + ':' + this.selection.indexOf(matter.id))
          }.layoutWeight(1).width('100%')
        }
      }
    }.width('100%').height('100%').padding({ left: 20, right: 20, bottom: 20 })
  }

  @Builder
  private Fields(matter: Matter) {
    Column({ space: 4 }) {
      Row() {
        Text(matter.title).fontSize(16).fontWeight(600).fontColor(Colors.ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.config.preferences?.some((item: CardPreference) => item.matterId === matter.id)) {
          this.ButtonLabel('恢复自动', false, () => this.save(withPreference(this.config, matter.id)))
        } else {
          Text('自动').fontSize(12).fontColor(Colors.inkMuted)
        }
      }.width('100%').height(40)
      ForEach(desktopFields(this.state, matter), (field: CardField) => {
        Row({ space: 4 }) {
          Text(this.fieldName(matter, field)).fontSize(14).fontColor(Colors.inkSoft).layoutWeight(1)
          this.ButtonLabel(this.summary ? '主页' : '显示', this.mode(matter, field) === 'primary',
            () => this.changeField(matter, field, 'primary'))
          if (this.summary) {
            this.ButtonLabel('副页', this.mode(matter, field) === 'secondary',
              () => this.changeField(matter, field, 'secondary'))
          }
          this.ButtonLabel('隐藏', this.mode(matter, field) === 'hidden', () => this.changeField(matter, field, 'hidden'))
        }.width('100%')
      }, (field: CardField) => field)
    }.width('100%').padding(12).borderRadius(Radius.card).backgroundColor(Colors.card)
  }

  @Builder
  private Editor() {
    Row({ space: 8 }) {
      Text(this.activeLabel()).fontSize(14).fontFeature(TABULAR_NUMS).fontColor(Colors.inkSoft).layoutWeight(1)
      if (this.cards.length > 1) {
        Text('切换  ›').fontSize(14).fontWeight(600).fontColor(Colors.ink)
      }
    }.width('100%').height(44).enabled(this.cards.length > 1).onClick(() => this.openPicker(true))
    if (this.current()?.cardType === 'legacy') {
      Row({ space: 8 }) {
        this.ButtonLabel('单事项', !this.summary, () => { this.summary = false; this.renderPreview(); })
        this.ButtonLabel('汇总', this.summary, () => { this.summary = true; this.renderPreview(); })
      }
    }
    Column() {
      DesktopFace({ model: this.preview, summary: this.summary, refresh: this.version, listView: this.listView,
        browse: (id: string, group: number) => {
          const view = desktopListView(this.state, this.config, this.summary, id, group, this.version);
          if (view) this.listView = JSON.stringify(view);
        },
        open: () => this.openPicker(false), send: () => this.toast('预览不会修改事项') })
    }.width(this.config.dimension === '2×2' ? 158 : '100%')
    .height(this.config.dimension === '4×4' ? 356 : 158).borderRadius(Radius.card).clip(true)
    .border({ width: 1, color: Colors.hairline }).alignSelf(ItemAlign.Center)
    Row({ space: 8 }) {
      Text(this.summary ? '显示事项  ' + this.chosen().length + '/3' : '显示事项')
        .fontSize(14).fontColor(Colors.ink).fontWeight(600)
      Blank()
      Text(this.chosen().length ? '更换  ›' : '选择  ›').fontSize(14).fontWeight(600).fontColor(Colors.ink)
    }.width('100%').height(48).onClick(() => this.openPicker(false))
    if (this.chosen().length > 0) {
      Text(this.summary ? '横滑一行查看副页。主页最多显示三项。' : '最多显示两项，先选的排在前面。')
        .fontSize(13).fontColor(Colors.inkMuted)
    }
    ForEach(this.chosen(), (matter: Matter) => {
      if (desktopFields(this.state, matter).length > 0) {
        this.Fields(matter)
      }
    }, (matter: Matter) => matter.id + ':' + this.version)
    Button('刷新桌面卡片').type(ButtonType.Normal).height(44).width('100%').borderRadius(Radius.card)
      .fontSize(14).fontColor(Colors.ink).backgroundColor(Colors.wash).enabled(!this.saving)
      .onClick(async () => {
        await this.load();
        this.toast((await MatterServices.requestCardRefresh()).message);
      })
  }

  build() {
    Column() {
      Row() {
        Button('返回').type(ButtonType.Normal).height(40).padding({ left: 0, right: 12 })
          .fontSize(14).backgroundColor(Color.Transparent).fontColor(Colors.ink)
          .onClick(() => this.getUIContext().getRouter().back())
        Blank()
        this.ButtonLabel('添加卡片', true, () => this.addForm())
      }.width('100%').padding({ left: Space.page, right: Space.page, top: Space.page })
      Scroll() {
        Column({ space: Space.md }) {
          Text('卡片设置').fontSize(TypeSize.display).fontWeight(600).fontColor(Colors.ink)
          if (this.readError) {
            Text(this.readError).fontColor(Colors.red).fontSize(14)
            this.ButtonLabel('重新读取', true, () => { this.load(); })
          } else if (this.cards.length) {
            this.Editor()
          } else if (this.loading) {
            Text('正在读取桌面卡片…').fontSize(14).fontColor(Colors.inkMuted)
          } else {
            Text('先添加一张桌面卡片，再点卡片选择要显示的事项。')
              .fontSize(14).lineHeight(23).fontColor(Colors.inkSoft)
            this.ButtonLabel('重新读取', true, () => { this.load(); })
          }
          Column() {
            Row({ space: 8 }) {
              Text('隐私声明').fontSize(14).fontColor(Colors.inkSoft).layoutWeight(1)
              Text('查看  ›').fontSize(13).fontColor(Colors.inkMuted)
            }.width('100%').constraintSize({ minHeight: 48 }).enabled(!this.openingPrivacy)
            .onClick(() => { this.viewPrivacyStatement(); })
          }.width('100%').margin({ top: Space.md }).padding({ top: Space.sm })
          .border({ width: { top: 1 }, color: Colors.hairline })
        }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: Space.page, right: Space.page, top: Space.md, bottom: Space.page })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off).clip(true)
    }.width('100%').height('100%').backgroundColor(Colors.bg)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet($$this.pickerOpen, this.Picker(), {
      height: SheetSize.MEDIUM, showClose: false, dragBar: true, backgroundColor: Colors.card, maskColor: '#59191714'
    })
  }
}
