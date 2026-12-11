import { common } from '@kit.AbilityKit';
import { EditorDraftStorage } from '../store/EditorDraftStorage';
import { MatterService } from '../contracts/MatterService';
import { router } from '@kit.ArkUI';
import { MatterServices } from '../application/MatterServices';
import { MatterDateEditor } from '../components/MatterDateEditor';
import { ModuleIcon } from '../components/ModuleIcon';
import { dateModeLabel, dateSummary, daysUntil, formatDate } from '../common/DateFormat';
import { Colors, Radius, Space, TABULAR_NUMS, TypeSize, TypeWeight, resolveClusterColor } from '../common/Theme';
import { EditorDraft, EditorItem, invalidEditorField } from '../domain/MatterEditor';
import { createId, MODULE_OPTIONS, moduleLabel } from '../model/Defaults';
import { DateMode, DeadlineConfig, Matter, ModuleOption, ModuleType } from '../model/Types';
import { matterErrorMessage } from '../domain/MatterSnapshot';

interface EditorRoute {
  matterId?: string;
  ownerMatterId?: string;
}

@Entry
@Component
struct CreateMatter {
  private service: MatterService = MatterServices.getService();
  private scroller: Scroller = new Scroller();
  private storage?: EditorDraftStorage;
  private draftKey: string = '';
  private ownerId: string = '';
  private ready: boolean = false;
  private timer: number = -1;
  private original: string = '';
  @State compactWidth: boolean = false;
  @State resumed: boolean = false;
  @State draft: EditorDraft = new EditorDraft();
  @State @Watch('dateChanged') date: Date = new Date();
  @State @Watch('dateChanged') mode: DateMode = 'deadline';
  @State @Watch('dateChanged') hasTime: boolean = false;
  @State expanded: string = '';
  @State invalid: string = '';
  @State feedback: string = '';
  @State busy: boolean = false;
  @State unavailable: boolean = false;
  @State picking: boolean = false;
  @State candidates: Matter[] = [];
  @State linkQuery: string = '';
  @State linkedIds: string[] = [];
  @State linkOptionCount: number = 0;
  @State editingItemId: string = '';
  @State titleFocused: boolean = false;
  @State confirmExit: boolean = false;

  aboutToAppear(): void {
    this.initialize();
  }

  private async initialize(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.busy = true;
    try {
      await MatterServices.initialize(context);
      this.unavailable = false;
    } catch (error) {
      this.unavailable = true;
      this.feedback = matterErrorMessage(error as Error);
      return;
    } finally {
      this.busy = false;
    }
    const route = router.getParams() as EditorRoute | undefined;
    const id = route?.matterId ?? '';
    this.ownerId = route?.ownerMatterId ?? '';
    this.draftKey = id ? 'edit_' + id : this.ownerId ? 'owner_' + this.ownerId : 'new';
    const initial = this.service.loadEditor(id);
    if (!initial) {
      this.unavailable = true;
      this.feedback = '原事项已删除';
      return;
    }
    this.original = JSON.stringify(initial);
    this.draft = initial;
    try {
      if (!MatterServices.isPreview()) {
        this.storage = new EditorDraftStorage(context, this.draftKey);
        const saved = this.storage.read();
        if (saved) {
          this.draft = JSON.parse(saved) as EditorDraft;
          this.resumed = true;
        }
      }
    } catch (error) { this.feedback = '无法读取草稿'; }
    this.date = new Date(this.draft.timestamp);
    this.mode = this.draft.mode;
    this.hasTime = this.draft.hasTime;
    this.syncLinkMeta();
    this.ready = true;
  }

  private dateChanged(): void {
    if (!this.ready) return;
    this.draft.timestamp = this.date.getTime();
    this.draft.mode = this.mode;
    this.draft.hasTime = this.hasTime;
    this.changed();
  }

  private changed(): void {
    this.invalid = '';
    this.feedback = '';
    clearTimeout(this.timer);
    this.timer = setTimeout(() => { this.writeDraft(); }, 180);
  }

  private async writeDraft(): Promise<boolean> {
    clearTimeout(this.timer);
    try {
      if (!this.storage && !MatterServices.isPreview()) throw new Error('storage');
      await this.storage?.write(JSON.stringify(this.draft));
      return true;
    } catch (error) {
      this.feedback = '草稿写入失败，请重试';
      return false;
    }
  }

  private async leave(discard: boolean): Promise<void> {
    clearTimeout(this.timer);
    if (discard) {
      try {
        await this.storage?.write('');
      } catch (error) {
        this.feedback = '清除草稿失败，请重试';
        return;
      }
    } else if (!await this.writeDraft()) return;
    this.ready = false;
    router.back();
  }

  onPageHide(): void {
    if (this.ready && this.original !== JSON.stringify(this.draft)) this.writeDraft();
  }

  onBackPress(): boolean {
    if (this.busy) return true;
    if (this.picking) {
      this.closeLinkPicker();
      return true;
    }
    if (this.confirmExit) {
      this.confirmExit = false;
      return true;
    }
    if (this.unavailable || this.original === JSON.stringify(this.draft)) return false;
    this.confirmExit = true;
    return true;
  }

  private restartDraft(): void {
    this.draft = JSON.parse(this.original) as EditorDraft;
    this.date = new Date(this.draft.timestamp);
    this.mode = this.draft.mode;
    this.hasTime = this.draft.hasTime;
    this.expanded = '';
    this.invalid = '';
    this.feedback = '';
    this.picking = false;
    this.linkQuery = '';
    this.editingItemId = '';
    this.resumed = false;
    this.syncLinkMeta();
    this.changed();
  }

  private toggleExpand(type: ModuleType): void {
    if (this.busy || this.draft.token) return;
    if (this.expanded === type) {
      this.expanded = '';
      return;
    }
    this.expanded = type;
    if (type === ModuleType.Checklist) {
      this.syncLinkMeta();
    }
    this.scrollToModule(type);
  }

  private activate(type: ModuleType): void {
    if (!this.draft.types.includes(type)) {
      this.draft.types = this.draft.types.concat(type);
      this.changed();
    }
    this.expanded = type;
    this.picking = false;
    this.linkQuery = '';
    if (type === ModuleType.Checklist) {
      this.syncLinkMeta();
    }
    this.scrollToModule(type);
  }

  private disable(type: ModuleType): void {
    this.draft.types = this.draft.types.filter((item: ModuleType) => item !== type);
    if (this.expanded === type) this.expanded = '';
    if (type === ModuleType.Checklist && this.picking) this.closeLinkPicker();
    this.changed();
  }

  private buildLinkPool(): Matter[] {
    if (this.ownerId) return [];
    const seen: Set<string> = new Set();
    const pool: Matter[] = [];
    for (const item of this.draft.items) {
      if (!item.targetId || seen.has(item.targetId)) continue;
      const linked = this.service.findMatter(item.targetId);
      if (linked) {
        seen.add(linked.id);
        pool.push(linked);
      }
    }
    for (const matter of this.service.linkCandidates(this.draft, this.ownerId)) {
      if (seen.has(matter.id)) continue;
      seen.add(matter.id);
      pool.push(matter);
    }
    return pool;
  }

  private syncLinkMeta(): void {
    const ids: string[] = [];
    for (const item of this.draft.items) {
      if (item.targetId && !ids.includes(item.targetId)) {
        ids.push(item.targetId);
      }
    }
    this.linkedIds = ids;
    this.linkOptionCount = this.ownerId ? 0 : this.buildLinkPool().length;
  }

  private openLinkPicker(): void {
    if (this.busy || this.draft.token || this.ownerId) return;
    this.linkQuery = '';
    this.candidates = this.buildLinkPool();
    this.syncLinkMeta();
    this.picking = true;
  }

  private closeLinkPicker(): void {
    this.picking = false;
    this.linkQuery = '';
  }

  private isMatterLinked(matterId: string): boolean {
    return this.linkedIds.includes(matterId);
  }

  private toggleLinkedMatter(matter: Matter): void {
    if (this.isMatterLinked(matter.id)) {
      this.draft.items = this.draft.items.filter((item: EditorItem) => item.targetId !== matter.id);
    } else {
      this.draft.items = this.draft.items.concat({
        id: createId('link'),
        title: matter.title,
        targetId: matter.id
      });
    }
    this.syncLinkMeta();
    this.changed();
  }

  private filteredCandidates(): Matter[] {
    const keyword = this.linkQuery.trim().toLowerCase();
    if (keyword.length === 0) {
      return this.candidates;
    }
    return this.candidates.filter((matter: Matter) => {
      const titleMatch = matter.title.toLowerCase().includes(keyword);
      const descMatch = (matter.description ?? '').toLowerCase().includes(keyword);
      const subMatch = this.candidateSubtitle(matter).toLowerCase().includes(keyword);
      return titleMatch || descMatch || subMatch;
    });
  }

  private candidateSubtitle(matter: Matter): string {
    const parts: string[] = [];
    const desc = (matter.description ?? '').trim();
    if (desc.length > 0) {
      parts.push(desc);
    }
    const moduleLabels: string[] = [];
    for (const module of matter.enabledModules) {
      if (module.moduleType === ModuleType.Countdown || module.moduleType === ModuleType.Progress) {
        continue;
      }
      if (module.moduleType === ModuleType.Deadline) {
        try {
          const config = JSON.parse(module.configJson) as DeadlineConfig;
          if (Number.isFinite(config.timestamp)) {
            parts.push(dateSummary(config));
            continue;
          }
        } catch (error) {
          // 配置异常时回退显示模块名称。
        }
      }
      const label = moduleLabel(module.moduleType);
      if (!moduleLabels.includes(label)) {
        moduleLabels.push(label);
      }
    }
    if (moduleLabels.length > 0) {
      parts.push(moduleLabels.join(' · '));
    }
    return parts.length > 0 ? parts.join(' · ') : '暂无说明';
  }

  private candidateClusterColor(matter: Matter): Resource | undefined {
    if (!matter.clusterId) {
      return undefined;
    }
    return resolveClusterColor(MatterServices.clusterColor(matter.clusterId));
  }

  private linkTriggerStatusText(): string {
    if (this.ownerId) {
      return '不可嵌套关联';
    }
    if (this.linkOptionCount === 0 && this.linkedIds.length === 0) {
      return '暂无可关联事项';
    }
    if (this.linkedIds.length > 0) {
      return `已关联 ${this.linkedIds.length} / 可选 ${this.linkOptionCount}`;
    }
    return `可选 ${this.linkOptionCount} 项`;
  }

  private moduleStartIndex(): number {
    return this.resumed ? 4 : 3;
  }

  private scrollToModule(type: ModuleType): void {
    const offset = this.draft.types.indexOf(type);
    if (offset < 0) return;
    const index = this.moduleStartIndex() + offset;
    setTimeout(() => { this.scroller.scrollToIndex(index, false, ScrollAlign.START); }, 0);
  }

  private scrollToTitle(): void {
    setTimeout(() => {
      this.scroller.scrollToIndex(this.resumed ? 2 : 1, false, ScrollAlign.START);
    }, 0);
  }

  private async save(): Promise<void> {
    if (this.busy) return;
    this.invalid = invalidEditorField(this.draft);
    if (this.invalid) {
      if (this.invalid === 'title') {
        this.feedback = '请填写事项名称';
        this.scrollToTitle();
      } else {
        if (this.invalid === ModuleType.Deadline) this.feedback = '正数日的起始日期不能晚于今天';
        if (this.invalid === ModuleType.Note) this.feedback = '请填写备注内容';
        if (this.invalid === ModuleType.Counter) this.feedback = '初始数值须非负，每次增加须大于零';
        if (this.invalid === ModuleType.Checklist) this.feedback = '请填写或移除空列表项';
        this.expanded = this.invalid;
        this.scrollToModule(this.invalid as ModuleType);
      }
      return;
    }
    this.busy = true;
    try {
      if (!this.draft.token) this.draft.token = createId('save');
      if (!await this.writeDraft()) {
        this.draft.token = '';
        return;
      }
      const result = await this.service.saveEditor(this.draft, this.ownerId);
      if (!result.success) {
        if (!result.matterId) {
          this.draft.token = '';
          await this.writeDraft();
        }
        this.feedback = result.message;
        return;
      }
      MatterServices.requestCardRefresh();
      await this.leave(true);
    } catch (error) { this.feedback = '保存未完成，请重试'; }
    finally { this.busy = false; }
  }

  private moduleTitle(type: ModuleType): string {
    let name = '';
    if (type === ModuleType.Deadline) name = this.draft.dateName;
    if (type === ModuleType.Counter) name = this.draft.counterName;
    if (type === ModuleType.EventRecord) name = this.draft.recordName;
    const label = type === ModuleType.Deadline ? dateModeLabel(this.mode) : moduleLabel(type);
    return name ? label + ' · ' + name : label;
  }

  private hasResult(type: ModuleType): boolean {
    if (type === ModuleType.Deadline) {
      return !(this.mode === 'elapsed' && daysUntil(this.draft.timestamp) > 0);
    }
    if (type === ModuleType.Counter) {
      const initial = Number(this.draft.initial);
      const step = Number(this.draft.step);
      return this.draft.initial.trim().length > 0 && Number.isFinite(initial) && initial >= 0 &&
        this.draft.step.trim().length > 0 && Number.isFinite(step) && step > 0;
    }
    if (type === ModuleType.Checklist) return this.draft.items.length > 0;
    if (type === ModuleType.EventRecord) return this.draft.recordName.trim().length > 0;
    if (type === ModuleType.Note) return this.draft.note.trim().length > 0;
    return false;
  }

  private summary(type: ModuleType): string {
    if (!this.hasResult(type)) return '';
    if (type === ModuleType.Deadline) {
      const result = dateSummary({ timestamp: this.draft.timestamp, mode: this.mode, hasTime: this.hasTime });
      return this.mode === 'deadline' ? result : formatDate(this.draft.timestamp) + ' · ' + result;
    }
    if (type === ModuleType.Counter) {
      return `${this.draft.initial || '0'} · 每次增加 ${this.draft.step || '1'}`;
    }
    if (type === ModuleType.Checklist) {
      return `共 ${this.draft.items.length} 项 · ` + this.draft.items.slice(0, 3).map((item: EditorItem) =>
        (item.targetId ? '事项：' : '文字：') + item.title).join('、');
    }
    if (type === ModuleType.EventRecord) return '点击「记录一次」，留下发生的时间';
    return this.draft.note;
  }

  private resultText(type: ModuleType): string {
    if (type === ModuleType.Deadline) return this.summary(type);
    if (type === ModuleType.Counter) {
      return `当前为 ${this.draft.initial || '0'}，每次点击增加 ${this.draft.step || '0'}`;
    }
    if (type === ModuleType.Checklist) {
      return `列表包含 ${this.draft.items.length} 项，移除关联不会删除原事项`;
    }
    if (type === ModuleType.EventRecord) return '保留每次发生的时间，方便以后回看';
    return this.draft.note ? '这段文字将保存在事项中' : '填写的文字会随事项一起保存';
  }

  private availableOptions(): ModuleOption[] {
    const order: ModuleType[] = [ModuleType.Deadline, ModuleType.Counter, ModuleType.Checklist,
      ModuleType.EventRecord, ModuleType.Note];
    const result: ModuleOption[] = [];
    for (const type of order) {
      if (this.draft.types.includes(type)) continue;
      const option = MODULE_OPTIONS.find((item: ModuleOption) => item.type === type);
      if (option) result.push(option);
    }
    return result;
  }

  private optionHelp(type: ModuleType): string {
    if (type === ModuleType.Deadline) return '倒数、累计天数或截止';
    if (type === ModuleType.Counter) return '累计次数或数量';
    if (type === ModuleType.Checklist) return '整理内容或关联事项';
    if (type === ModuleType.EventRecord) return '记下每次发生的时间';
    return '补充文字说明';
  }

  private cardBorder(type: ModuleType): BorderOptions {
    if (this.invalid === type) {
      return {
        width: { left: 1, top: 1, right: 1, bottom: 2 },
        color: { left: Colors.hairline, top: Colors.hairline, right: Colors.hairline, bottom: Colors.red },
        radius: Radius.card
      };
    }
    return {
      width: 1,
      color: Colors.hairline,
      radius: Radius.card
    };
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        if (this.unavailable) {
          this.Header();
          Text(this.feedback)
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft)
            .margin({ top: Space.lg });
        } else {
          List({ scroller: this.scroller, space: Space.md }) {
            ListItem() {
              this.Header();
            }.margin({ bottom: Space.xs })

            if (this.resumed) {
              ListItem() {
                this.DraftBanner();
              }
            }

            ListItem() {
              this.TitleCard();
            }

            ListItem() {
              this.SectionHeading();
            }

            ForEach(this.draft.types, (type: ModuleType) => {
              ListItem() {
                this.ModuleCard(type);
              }
            }, (type: ModuleType) => type)

            if (this.availableOptions().length > 0) {
              ListItem() {
                this.AvailableTray();
              }.margin({ top: Space.xs })
            }

            ListItem() {
              this.SubmitArea();
            }.margin({ top: Space.sm })
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .enabled(!this.busy && !this.draft.token)
        }
      }
      .width('100%')
      .height('100%')
      .padding({
        left: Space.page,
        right: Space.page,
        top: Space.lg,
        bottom: Space.lg
      })
      .backgroundColor(Colors.bg)

      if (this.confirmExit) {
        this.ExitConfirmOverlay();
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.picking, this.LinkPickerSheet(), {
      height: SheetSize.MEDIUM,
      showClose: false,
      dragBar: true,
      backgroundColor: Colors.card,
      maskColor: '#59191714',
      onWillDismiss: (action: DismissSheetAction) => {
        this.linkQuery = '';
        action.dismiss();
      }
    })
  }

  @Builder
  private ExitConfirmOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#59191714')
        .onClick(() => {
          this.confirmExit = false;
        });

      Column({ space: Space.md }) {
        Column({ space: Space.xs }) {
          Text('退出编辑？')
            .fontSize(TypeSize.title)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .width('100%');
          Text('当前修改尚未保存，可保留草稿以便下次继续。')
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft)
            .width('100%');
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start);

        Column({ space: Space.xs }) {
          Button('保留草稿')
            .type(ButtonType.Normal)
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.bg)
            .backgroundColor(Colors.ink)
            .borderRadius(Radius.card)
            .onClick(() => {
              this.confirmExit = false;
              this.leave(false);
            });
          Button('放弃')
            .type(ButtonType.Normal)
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.red)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.card)
            .onClick(() => {
              this.confirmExit = false;
              this.leave(true);
            });
          Divider().color(Colors.hairline);
          Button('继续编辑')
            .type(ButtonType.Normal)
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.card)
            .onClick(() => {
              this.confirmExit = false;
            });
        }
        .width('100%');
      }
      .width('84%')
      .constraintSize({ maxWidth: 320 })
      .padding(Space.page)
      .backgroundColor(Colors.card)
      .borderRadius(Radius.card)
      .border({ width: 1, color: Colors.hairline });
    }
    .width('100%')
    .height('100%');
  }

  @Builder
  private Header() {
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
          .enabled(!this.busy)
          .opacity(this.busy ? 0.4 : 1)
          .onClick(() => { if (!this.onBackPress()) router.back(); });
      }
      .width('100%');

      Text(this.draft.editing ? '编辑事项' : this.ownerId ? '创建并加入列表' : '新建事项')
        .fontSize(TypeSize.display)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
        .maxLines(2)
        .width('100%');
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start);
  }

  @Builder
  private DraftBanner() {
    Row({ space: Space.sm }) {
      Text('已恢复未完成的草稿')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft)
        .layoutWeight(1);
      Button('重新开始')
        .type(ButtonType.Normal)
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
        .backgroundColor(Color.Transparent)
        .borderRadius(Radius.card)
        .padding({ left: Space.sm, right: Space.sm })
        .onClick(() => this.restartDraft());
    }
    .width('100%')
    .padding({
      left: Space.md,
      right: Space.sm,
      top: Space.xs,
      bottom: Space.xs
    })
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({ width: 1, color: Colors.hairline });
  }

  @Builder
  private TitleCard() {
    Column({ space: Space.md }) {
      Text('事项名称')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.inkSoft);
      Column() {
        TextInput({ placeholder: '写下这件事的名称', text: this.draft.title })
          .width('100%')
          .constraintSize({ minHeight: 50 })
          .fontSize(TypeSize.heading)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .placeholderColor(Colors.inkMuted)
          .caretColor(Colors.red)
          .backgroundColor(Color.Transparent)
          .padding({ left: Space.md, right: Space.md })
          .maxLength(80)
          .onFocus(() => { this.titleFocused = true; })
          .onBlur(() => { this.titleFocused = false; })
          .onChange((value: string) => { this.draft.title = value; this.changed(); });
        Column()
          .width('100%')
          .height(2)
          .backgroundColor(this.invalid === 'title'
            ? Colors.red
            : this.titleFocused ? Colors.ink : Color.Transparent);
      }
      .width('100%')
      .backgroundColor(Colors.wash)
      .borderRadius(Radius.card)
      .clip(true);

      Text('说明（可选）')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ placeholder: '补充背景或提示', text: this.draft.description })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .onChange((value: string) => { this.draft.description = value; this.changed(); });
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(Space.lg)
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({ width: 1, color: Colors.hairline });
  }

  @Builder
  private SectionHeading() {
    Row() {
      Text('事项信息')
        .fontSize(TypeSize.title)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink);
      Blank();
      Text(this.draft.types.length > 0 ? `已启用 ${this.draft.types.length} 项` : '可选')
        .fontSize(TypeSize.meta)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkMuted)
        .fontFeature(TABULAR_NUMS);
    }
    .width('100%')
    .margin({ top: Space.xs });
  }

  @Builder
  private ModuleCard(type: ModuleType) {
    Column() {
      Row({ space: Space.md }) {
        Column() {
          ModuleIcon({ moduleType: type, ink: Colors.ink, iconSize: 20 });
        }
        .width(36)
        .height(36)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.chip);

        Column({ space: Space.xs }) {
          Text(this.moduleTitle(type))
            .fontSize(TypeSize.title)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink);
          if (this.hasResult(type)) {
            Text(this.summary(type))
              .fontSize(TypeSize.bodySmall)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.inkSoft)
              .fontFeature(TABULAR_NUMS)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
          } else {
            Text('已启用 · 点击配置')
              .fontSize(TypeSize.meta)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.inkMuted);
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1);

        Text(this.expanded === type ? '⌃' : '⌄')
          .fontSize(18)
          .fontColor(Colors.inkMuted);
        Button({ type: ButtonType.Normal }) {
          Row() {
            Column()
              .width(16)
              .height(16)
              .borderRadius(2)
              .backgroundColor(Colors.card);
          }
          .width(40)
          .height(22)
          .padding({ left: 3, right: 3 })
          .justifyContent(FlexAlign.End)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(Colors.ink)
          .borderRadius(Radius.chip);
        }
        .width(48)
        .height(44)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .borderRadius(Radius.card)
        .accessibilityText('关闭' + this.moduleTitle(type))
        .onClick(() => {
          this.disable(type);
        });
      }
      .width('100%')
      .constraintSize({ minHeight: 76 })
      .padding({ top: Space.md, bottom: Space.md })
      .onClick(() => this.toggleExpand(type));

      if (this.expanded === type) {
        Column({ space: Space.md }) {
          this.config(type);
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: Space.lg, bottom: Space.lg })
        .border({ width: { top: 1 }, color: Colors.hairline });

        if (this.hasResult(type)) {
          Column({ space: Space.xs }) {
            Text('设置结果')
              .fontSize(TypeSize.meta)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.inkMuted);
            Text(this.resultText(type))
              .fontSize(TypeSize.body)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.ink)
              .fontFeature(TABULAR_NUMS);
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(Space.md)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.card);
        }

        Row() {
          Text('修改自动保留')
            .fontSize(TypeSize.meta)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkMuted);
          Blank();
          Button('收起设置 ⌃')
            .type(ButtonType.Normal)
            .constraintSize({ minHeight: 40 })
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.card)
            .padding({ left: Space.sm, right: 0 })
            .onClick(() => { this.expanded = ''; });
        }
        .width('100%')
        .padding({ top: Space.sm, bottom: Space.xs })
        .margin({ top: Space.md })
        .border({ width: { top: 1 }, color: Colors.hairline });
      }
    }
    .width('100%')
    .padding({ left: Space.lg, right: Space.lg })
    .backgroundColor(Colors.card)
    .border(this.cardBorder(type));
  }

  @Builder
  private AvailableTray() {
    Column({ space: Space.sm }) {
      Row() {
        Text(this.draft.types.length > 0 ? '还可以启用' : '选择需要的信息')
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted);
        Blank();
        Text('可多选')
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted);
      }
      .width('100%')
      .padding({ left: Space.xs, right: Space.xs, bottom: Space.xs });

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach(this.availableOptions(), (option: ModuleOption) => {
          Row({ space: Space.sm }) {
            ModuleIcon({ moduleType: option.type, ink: Colors.inkSoft, iconSize: 18 });
            Column({ space: 2 }) {
              Text(option.label)
                .fontSize(TypeSize.body)
                .fontWeight(TypeWeight.semibold)
                .fontColor(Colors.ink);
              Text(this.optionHelp(option.type))
                .fontSize(TypeSize.meta)
                .fontWeight(TypeWeight.regular)
                .fontColor(Colors.inkSoft)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis });
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1);

            Text('+')
              .fontSize(16)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.inkMuted);
          }
          .width(this.compactWidth ? '100%' : '48%')
          .constraintSize({ minHeight: 60 })
          .padding({ left: Space.md, right: Space.md, top: Space.sm, bottom: Space.sm })
          .margin({ bottom: Space.sm })
          .backgroundColor(Colors.card)
          .borderRadius(Radius.card)
          .border({ width: 1, color: Colors.hairline })
          .onClick(() => this.activate(option.type));
        }, (option: ModuleOption) => option.type);
      }
      .width('100%')
      .onAreaChange((oldArea: Area, area: Area) => {
        const scale = (getContext(this) as common.UIAbilityContext).config.fontSizeScale ?? 1;
        this.compactWidth = Number(area.width) < 300 || scale >= 1.5;
      });
    }
    .width('100%')
    .padding({ top: Space.xs });
  }

  @Builder
  private SubmitArea() {
    Column({ space: Space.sm }) {
      Button(this.busy ? '正在保存' : this.draft.token ? '重试保存' :
        this.draft.editing ? '保存修改' : '创建事项')
        .type(ButtonType.Normal)
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .fontSize(TypeSize.body)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.onRed)
        .backgroundColor(Colors.red)
        .borderRadius(Radius.card)
        .enabled(!this.busy)
        .opacity(this.busy ? 0.4 : 1)
        .onClick(() => { this.save(); });
      if (this.feedback) {
        Text(this.feedback)
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.red)
          .width('100%');
      }
    }
    .width('100%');
  }

  @Builder
  private config(type: ModuleType) {
    if (type === ModuleType.Deadline) {
      MatterDateEditor({ date: $date, mode: $mode, hasTime: $hasTime });

      Text('日期名称（可选）')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.dateName })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .maxLength(30)
        .onChange((value: string) => { this.draft.dateName = value; this.changed(); });

      Text('地点（可选）')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.location })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .onChange((value: string) => { this.draft.location = value; this.changed(); });
    } else if (type === ModuleType.Counter) {
      Text('计数名称（可选）')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.counterName })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .maxLength(30)
        .onChange((value: string) => { this.draft.counterName = value; this.changed(); });

      Text('初始数值')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.initial })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .type(InputType.NUMBER_DECIMAL)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .onChange((value: string) => { this.draft.initial = value; this.changed(); });

      Text('每次增加')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.step })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .type(InputType.NUMBER_DECIMAL)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .onChange((value: string) => { this.draft.step = value; this.changed(); });
    } else if (type === ModuleType.Note) {
      Text('备注内容')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextArea({ text: this.draft.note })
        .width('100%')
        .height(120)
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding(Space.md)
        .onChange((value: string) => { this.draft.note = value; this.changed(); });
    } else if (type === ModuleType.EventRecord) {
      Text('记录名称（可选）')
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkSoft);
      TextInput({ text: this.draft.recordName })
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .maxLength(30)
        .onChange((value: string) => { this.draft.recordName = value; this.changed(); });
    } else if (type === ModuleType.Checklist) {
      this.listEditor();
    }
  }

  @Builder
  private listEditor() {
    Row({ space: Space.sm }) {
      TextInput({ placeholder: '输入列表项', text: this.draft.pending })
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontColor(Colors.ink)
        .placeholderColor(Colors.inkMuted)
        .caretColor(Colors.red)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.md, right: Space.md })
        .layoutWeight(1)
        .onChange((value: string) => { this.draft.pending = value; this.changed(); });
      Button('添加')
        .type(ButtonType.Normal)
        .constraintSize({ minHeight: 40 })
        .fontSize(TypeSize.body)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .padding({ left: Space.lg, right: Space.lg })
        .onClick(() => {
          if (this.draft.pending.trim()) {
            this.draft.items = this.draft.items.concat({ id: createId('check'), title: this.draft.pending.trim() });
            this.draft.pending = '';
            this.changed();
          }
        });
    }
    .width('100%');

    Button({ type: ButtonType.Normal }) {
      Row({ space: Space.sm }) {
        Text('↗ 关联已有事项')
          .fontSize(TypeSize.body)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .layoutWeight(1);
        Text(this.linkTriggerStatusText())
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkSoft)
          .fontFeature(TABULAR_NUMS);
        if (!this.ownerId) {
          Text('▾')
            .fontSize(TypeSize.meta)
            .fontColor(Colors.inkMuted);
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center);
    }
    .width('100%')
    .constraintSize({ minHeight: 42 })
    .backgroundColor(Colors.wash)
    .borderRadius(Radius.card)
    .padding({ left: Space.md, right: Space.md })
    .enabled(!this.ownerId)
    .opacity(this.ownerId ? 0.4 : 1)
    .accessibilityText('关联已有事项，' + this.linkTriggerStatusText())
    .onClick(() => {
      this.openLinkPicker();
    });

    ForEach(this.draft.items, (item: EditorItem) => {
      Row({ space: Space.sm }) {
        Column({ space: Space.xs }) {
          if (!item.targetId && this.editingItemId === item.id) {
            TextInput({ text: item.title })
              .width('100%')
              .constraintSize({ minHeight: 40 })
              .fontSize(TypeSize.body)
              .fontColor(Colors.ink)
              .caretColor(Colors.red)
              .backgroundColor(Colors.wash)
              .borderRadius(Radius.card)
              .padding({ left: Space.sm, right: Space.sm })
              .onChange((value: string) => {
                item.title = value;
                this.changed();
              });
          } else {
            Text(item.targetId ? (this.service.findMatter(item.targetId)?.title ?? item.title) : item.title)
              .fontSize(TypeSize.body)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.ink)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
            Text(item.targetId ? '关联事项' : '文字项')
              .fontSize(TypeSize.meta)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.inkMuted);
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1);

        if (!item.targetId) {
          Button(this.editingItemId === item.id ? '完成' : '修改')
            .type(ButtonType.Normal)
            .constraintSize({ minHeight: 40 })
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.card)
            .padding({ left: Space.sm, right: Space.sm })
            .onClick(() => {
              this.editingItemId = this.editingItemId === item.id ? '' : item.id;
            });
        }
        Button('移除')
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 40 })
          .fontSize(TypeSize.bodySmall)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.red)
          .backgroundColor(Color.Transparent)
          .borderRadius(Radius.card)
          .padding({ left: Space.sm, right: Space.sm })
          .onClick(() => {
            this.draft.items = this.draft.items.filter((entry: EditorItem) => entry.id !== item.id);
            if (this.editingItemId === item.id) this.editingItemId = '';
            this.syncLinkMeta();
            this.changed();
          });
      }
      .width('100%')
      .padding({ top: Space.sm, bottom: Space.sm })
      .border({ width: { bottom: 1 }, color: Colors.hairline });
    }, (item: EditorItem) => item.id);
  }

  @Builder
  private LinkPickerSheet() {
    Column({ space: Space.md }) {
      Row({ space: Space.sm }) {
        Text('关联已有事项')
          .fontSize(TypeSize.title)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink);
        Text(`已选 ${this.linkedIds.length}`)
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS);
        Blank();
        Button('完成')
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 44 })
          .fontSize(TypeSize.body)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .backgroundColor(Color.Transparent)
          .borderRadius(Radius.card)
          .padding({ left: Space.sm, right: 0 })
          .onClick(() => {
            this.closeLinkPicker();
          });
      }
      .width('100%')
      .constraintSize({ minHeight: 44 })
      .alignItems(VerticalAlign.Center);

      if (this.candidates.length > 0) {
        Row({ space: Space.xs }) {
          TextInput({ placeholder: '搜索事项标题或说明', text: this.linkQuery })
            .constraintSize({ minHeight: 40 })
            .fontSize(TypeSize.body)
            .fontColor(Colors.ink)
            .placeholderColor(Colors.inkMuted)
            .caretColor(Colors.red)
            .backgroundColor(Color.Transparent)
            .padding({ left: Space.md, right: Space.sm })
            .layoutWeight(1)
            .onChange((value: string) => {
              this.linkQuery = value;
            });
          if (this.linkQuery.length > 0) {
            Button('清空')
              .type(ButtonType.Normal)
              .constraintSize({ minHeight: 40 })
              .fontSize(TypeSize.bodySmall)
              .fontWeight(TypeWeight.regular)
              .fontColor(Colors.inkSoft)
              .backgroundColor(Color.Transparent)
              .borderRadius(Radius.card)
              .padding({ left: Space.sm, right: Space.md })
              .onClick(() => {
                this.linkQuery = '';
              });
          }
        }
        .width('100%')
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .alignItems(VerticalAlign.Center);
      }

      if (this.candidates.length === 0) {
        Column() {
          Text('暂无可关联事项，仅支持关联未启用列表且未被其他列表引用的事项')
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft)
            .width('100%');
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ top: Space.md });
      } else if (this.filteredCandidates().length === 0) {
        Column() {
          Text('没有找到匹配的事项')
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft)
            .width('100%');
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ top: Space.md });
      } else {
        List() {
          ForEach(this.filteredCandidates(), (matter: Matter) => {
            ListItem() {
              this.LinkCandidateRow(matter);
            }
          }, (matter: Matter) => matter.id + '_' + (this.isMatterLinked(matter.id) ? '1' : '0'));
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off);
      }

      Text('可连续多选；仅展示未启用列表且未被其他列表引用的事项')
        .fontSize(TypeSize.meta)
        .fontWeight(TypeWeight.regular)
        .fontColor(Colors.inkMuted)
        .width('100%')
        .padding({ top: Space.sm })
        .border({ width: { top: 1 }, color: Colors.hairline });
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      left: Space.page,
      right: Space.page,
      top: Space.xs,
      bottom: Space.md
    })
    .backgroundColor(Colors.card);
  }

  @Builder
  private LinkCandidateRow(matter: Matter) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: Space.md }) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(20)
            .height(20)
            .borderRadius(Radius.chip)
            .backgroundColor(this.isMatterLinked(matter.id) ? Colors.ink : Color.Transparent)
            .border({ width: 1, color: this.isMatterLinked(matter.id) ? Colors.ink : Colors.line });
          if (this.isMatterLinked(matter.id)) {
            Text('✓')
              .fontSize(TypeSize.meta)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.bg);
          }
        }
        .width(20)
        .height(20);

        Column({ space: Space.xs }) {
          Row({ space: Space.xs }) {
            if (this.candidateClusterColor(matter)) {
              Column()
                .width(8)
                .height(8)
                .borderRadius(4)
                .backgroundColor(this.candidateClusterColor(matter) ?? Colors.ink);
            }
            Text(matter.title)
              .fontSize(TypeSize.body)
              .fontWeight(this.isMatterLinked(matter.id) ? TypeWeight.semibold : TypeWeight.regular)
              .fontColor(Colors.ink)
              .textAlign(TextAlign.Start)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1);
          }
          .width('100%')
          .alignItems(VerticalAlign.Center);

          Text(this.candidateSubtitle(matter))
            .fontSize(TypeSize.meta)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkMuted)
            .fontFeature(TABULAR_NUMS)
            .textAlign(TextAlign.Start)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%');
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1);

        if (this.isMatterLinked(matter.id)) {
          Text('已关联')
            .fontSize(TypeSize.meta)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkSoft);
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center);
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 0, right: 0, top: Space.sm, bottom: Space.sm })
    .backgroundColor(Color.Transparent)
    .borderRadius(Radius.card)
    .border({ width: { top: 1 }, color: Colors.hairline })
    .accessibilityText(matter.title + (this.isMatterLinked(matter.id) ? '，已关联，点击取消关联' : '，未关联，点击关联'))
    .onClick(() => {
      this.toggleLinkedMatter(matter);
    });
  }
}
