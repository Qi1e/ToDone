import { AnimatorResult, LengthMetrics, router } from '@kit.ArkUI';
import { MatterServices } from '../application/MatterServices';
import { MatterService } from '../contracts/MatterService';
import { CardInsight, estimateCardInsightHeights } from '../domain/CardInsight';
import { dayOccurrenceStartForMatter } from '../domain/MatterSchedule';
import { matterErrorMessage } from '../domain/MatterSnapshot';
import { MatterOrganizationSnapshot } from '../domain/MatterState';
import { timelineDayHeading } from '../domain/TimelineLayout';
import {
  Colors,
  Radius,
  Space,
  TABULAR_NUMS,
  TypeSize,
  TypeWeight,
  resolveClusterColor,
  resolveClusterTint
} from '../common/Theme';
import { Matter } from '../model/Types';
import { MatterStore } from '../store/MatterStore';
import { CardInsightPanel } from './CardInsightView';
import { CardExpandProfile, CardStackLayout, DeckLocation, DECK_PAN_SLOP, deckDragDistance } from './CardStackLayout';
import {
  DeckOrganizerController,
  ORGANIZER_CARD_HEIGHT,
  ORGANIZER_HOLD_MS,
  ORGANIZER_LEFT_MARGIN,
  OrganizerCardFrame,
  OrganizerItem,
  OrganizerSnapshotFrame
} from './DeckOrganizerLayout';
import { DOCK_CLEARANCE } from './HomeNavigation';

type DeckGestureMode = 'idle' | 'pending' | 'panY' | 'swipeX' | 'organize';

interface CardMeasure {
  header: number;
  summary: number;
  block1: number;
  block2: number;
  footnote: number;
}

const SWIPE_WIDTH_PLAIN: number = 84;
const SWIPE_WIDTH_CLUSTER: number = 160;
const NOTICE_DURATION_MS: number = 3200;
const SETTLED_HIGHLIGHT_MS: number = 950;
const ORGANIZER_TICK_MS: number = 16;
const CARD_VERTICAL_PAD: number = Space.md * 2 + 2;
const DEFAULT_SUMMARY_HEIGHT: number = 22;
const PANEL_TOP_PAD: number = 4;
const EMPTY_INSIGHT: CardInsight = { blocks: [], footnote: '', blockFootnotes: [] };

@Component
export struct MatterCardDeck {
  @Prop @Watch('returnToDeck') revision: number = 0;
  @Prop @Watch('searchChanged') searchOpen: boolean = false;
  @Prop @Watch('filterArgsChanged') filterActive: boolean = false;
  @Prop @Watch('filterArgsChanged') selectedDay: number = 0;
  @Prop @Watch('filterArgsChanged') today: number = 0;
  @Prop @Watch('resizeDeck') pageHeight: number = 0;
  @Prop @Watch('returnToFront') homeRequest: number = 0;
  onBrowseChange: (awayFromFront: boolean) => void = () => {};
  onOrganizeChange: (organizing: boolean) => void = () => {};
  onClearDateFilter: () => void = () => {};
  onFilterToday: () => void = () => {};
  @State private cards: Matter[] = [];
  @State private searchText: string = '';
  @State private searchFocused: boolean = false;
  @State private pendingReset: boolean = false;
  @State private addingExamples: boolean = false;
  @State private savingMatter: boolean = false;

  @State private at: DeckLocation = { index: 0, reading: 0, turn: 0, endLift: 0 };
  @State private layout: CardStackLayout = new CardStackLayout(0, DOCK_CLEARANCE, [], 0, []);

  // 左划操作栏状态（仅支持移出关联 / 删除，已移除归档）
  @State private swipedMatterId: string = '';
  @State private swipeLiveMatterId: string = '';
  @State private swipeLiveOffsetX: number = 0;
  @State private armedDeleteMatterId: string = '';

  // 落定聚焦高亮与底部 3 秒墨纸提示条（带撤销）
  @State private settledMatterId: string = '';
  @State private noticeText: string = '';
  @State private noticeCanUndo: boolean = false;

  // 二维缩放与物理夹层插纸整理态
  @State private organizing: boolean = false;
  @State private orgSourceMatter?: Matter = undefined;
  @State private orgFrame?: OrganizerSnapshotFrame = undefined;
  @State private orgCardIds: string[] = [];

  private measures: Map<string, CardMeasure> = new Map<string, CardMeasure>();
  private insights: Map<string, CardInsight> = new Map<string, CardInsight>();
  private deckWidth: number = 390;
  private deckHeight: number = 0;
  private deckOffset: number = 0;
  private store: MatterStore = MatterStore.getInstance();
  private service: MatterService = MatterServices.getService();
  private matters: Matter[] = [];
  private matterById: Map<string, Matter> = new Map<string, Matter>();
  private anim?: AnimatorResult;
  private snapTarget: number = 0;
  private generation: number = 0;

  // 统一触摸仲裁状态
  private gestureMode: DeckGestureMode = 'idle';
  private activeTouchId: number = -1;
  private touchStartX: number = 0;
  private touchStartY: number = 0;
  private touchLastY: number = 0;
  private touchLastMoveTime: number = 0;
  private touchVelocityY: number = 0;
  private touchStartOffset: number = 0;
  private touchCardId: string = '';
  private touchCardIndex: number = -1;
  private touchBaseSwipeX: number = 0;
  private touchActionWidth: number = SWIPE_WIDTH_PLAIN;
  private touchOnSwipeAction: boolean = false;
  private caughtAnimation: boolean = false;
  private suppressTap: boolean = false;
  private panStarted: boolean = false;
  private lastPanDistance: number = 0;

  private holdTimer: number = -1;
  private orgTickTimer: number = -1;
  private noticeTimer: number = -1;
  private settledTimer: number = -1;
  private organizer: DeckOrganizerController = new DeckOrganizerController();
  private undoSnapshot?: MatterOrganizationSnapshot = undefined;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.stopAnimation();
    this.clearHoldTimer();
    this.stopOrganizerTick();
    clearTimeout(this.noticeTimer);
    clearTimeout(this.settledTimer);
  }

  private returnToDeck(): void {
    const existingIds = new Set<string>();
    this.matters.forEach((matter: Matter) => { existingIds.add(matter.id); });
    this.refresh();
    if (!this.searchOpen) {
      const created = this.cards.findIndex((matter: Matter) => !existingIds.has(matter.id));
      if (created >= 0) {
        this.focusCardAfterChange(this.cards[created].id, false);
      }
    }
  }

  private filterArgsChanged(): void {
    this.closeSwipe();
    this.refresh();
  }

  private loadAllMatters(): Matter[] {
    if (MatterServices.isPreview()) {
      const merged = this.service.activeMatters().concat(this.service.archivedMatters());
      return merged.sort((a: Matter, b: Matter) => a.orderIndex - b.orderIndex);
    }
    return this.store.allMatters();
  }

  private loadDeckMatters(): Matter[] {
    if (this.searchText.trim().length > 0) {
      return this.loadAllMatters();
    }
    if (this.filterActive && this.selectedDay > 0) {
      return this.service.mattersForDay(this.selectedDay);
    }
    if (MatterServices.isPreview()) {
      return this.service.residentActiveMatters();
    }
    return this.store.allMatters().filter((matter: Matter) => !this.store.isLightSchedule(matter));
  }

  private refresh(preserveIndex: boolean = false): void {
    this.matters = this.loadDeckMatters();
    this.matterById = new Map<string, Matter>();
    this.insights = new Map<string, CardInsight>();
    const now = Date.now();
    this.matters.forEach((matter: Matter) => {
      this.matterById.set(matter.id, matter);
      this.insights.set(matter.id, this.store.cardInsight(matter, now));
    });
    if (this.swipedMatterId.length > 0 && !this.matterById.has(this.swipedMatterId)) {
      this.swipedMatterId = '';
      this.armedDeleteMatterId = '';
    }
    this.filterMatters(preserveIndex);
  }

  private searchChanged(): void {
    if (this.searchOpen) {
      this.resizeDeck();
      return;
    }
    this.searchText = '';
    this.pendingReset = false;
    this.refresh();
  }

  private isExpandActive(): boolean {
    return !this.filterActive && !this.searchOpen && this.searchText.trim().length === 0;
  }

  private insightFor(id: string): CardInsight {
    return this.insights.get(id) ?? EMPTY_INSIGHT;
  }

  private measureFor(id: string): CardMeasure {
    let m = this.measures.get(id);
    if (!m) {
      m = { header: 0, summary: 0, block1: 0, block2: 0, footnote: 0 };
      this.measures.set(id, m);
    }
    return m;
  }

  private estimatedHeaderHeight(matter: Matter): number {
    return (matter.description ?? '').trim().length > 0 ? 44 : 24;
  }

  private compactHeightFor(matter: Matter): number {
    const m = this.measures.get(matter.id);
    if (m && m.header > 0) {
      const sumH = m.summary > 0 ? m.summary : DEFAULT_SUMMARY_HEIGHT;
      return CARD_VERTICAL_PAD + m.header + sumH;
    }
    return CARD_VERTICAL_PAD + this.estimatedHeaderHeight(matter) + DEFAULT_SUMMARY_HEIGHT;
  }

  private expandProfileFor(matter: Matter, compactH: number): CardExpandProfile {
    const insight = this.insightFor(matter.id);
    if (insight.blocks.length === 0) {
      return { full: compactH, noFootnote: compactH, singleBlock: compactH };
    }
    const m = this.measures.get(matter.id);
    const est = estimateCardInsightHeights(insight);
    const headH = m && m.header > 0 ? m.header : this.estimatedHeaderHeight(matter);
    const b1 = m && m.block1 > 0 ? m.block1 : est.block1;
    const b2 = insight.blocks.length > 1 ? (m && m.block2 > 0 ? m.block2 : est.block2) : 0;
    const footH = insight.footnote.length > 0 ? (m && m.footnote > 0 ? m.footnote : est.footnote) : 0;
    const full = Math.max(compactH, CARD_VERTICAL_PAD + headH + PANEL_TOP_PAD + b1 + b2 + footH);
    const noFootnote = Math.max(compactH, CARD_VERTICAL_PAD + headH + PANEL_TOP_PAD + b1 + b2);
    const singleFoot = insight.blocks.length > 1 ? (footH > 0 ? footH : 24) : footH;
    const singleBlock = Math.max(compactH, CARD_VERTICAL_PAD + headH + PANEL_TOP_PAD + b1 + singleFoot);
    return { full, noFootnote, singleBlock };
  }

  private filterMatters(preserveIndex: boolean = false): void {
    const index = this.at.index;
    const id = this.cards[index]?.id;
    const keyword = this.searchText.trim();
    const basePool = keyword.length > 0 ? this.loadAllMatters() : this.matters;
    const filtered = keyword.length === 0 ? basePool : basePool.filter((matter: Matter) => {
      const tagName = this.store.matterTag(matter)?.name ?? '';
      return matter.title.includes(keyword) ||
        tagName.includes(keyword) ||
        (matter.description ?? '').includes(keyword) ||
        this.store.getNote(matter.id).includes(keyword);
    });
    this.stopAnimation();
    const fallback = Math.max(0, Math.min(index, filtered.length - 1));
    const retained = preserveIndex ? fallback : filtered.findIndex((matter: Matter) => matter.id === id);
    const previous = this.at;
    this.generation++;
    this.cards = filtered;
    this.rebuildLayout();
    this.moveTo(retained >= 0 ? this.layout.offsetAt(retained, previous.reading, previous.turn) : this.layout.start(fallback));
  }

  private rebuildLayout(): void {
    const compactHeights: number[] = this.cards.map((matter: Matter) => this.compactHeightFor(matter));
    const clusters: string[] = this.cards.map((matter: Matter) => matter.clusterId ?? '');
    if (this.isExpandActive()) {
      const profiles: CardExpandProfile[] = this.cards.map((matter: Matter, idx: number) =>
        this.expandProfileFor(matter, compactHeights[idx]));
      const expandedHeights: number[] = profiles.map((p: CardExpandProfile) => p.full);
      this.layout = new CardStackLayout(
        this.deckHeight,
        DOCK_CLEARANCE,
        compactHeights,
        this.pageHeight,
        clusters,
        expandedHeights,
        profiles
      );
    } else {
      this.layout = new CardStackLayout(this.deckHeight, DOCK_CLEARANCE, compactHeights, this.pageHeight, clusters);
    }
  }

  private resizeDeck(): void {
    const previous = this.at;
    const oldOffset = this.deckOffset;
    const wasAtEnd = (oldOffset > 0 || previous.endLift > 0) && oldOffset === this.layout.limit;
    const landing = this.anim ? this.layout.locate(this.snapTarget) : undefined;
    const snappingToEnd = !!landing && this.snapTarget === this.layout.limit;
    this.stopAnimation();
    this.rebuildLayout();
    this.moveTo(wasAtEnd ? this.layout.limit + previous.endLift :
      this.layout.offsetAt(previous.index, previous.reading, previous.turn));
    if (this.panStarted) {
      this.touchStartOffset += this.deckOffset - oldOffset;
    } else if (landing) {
      this.snapTo(snappingToEnd ? this.layout.limit :
        this.layout.offsetAt(landing.index, landing.reading, landing.turn));
    }
  }

  private updateMeasurePart(id: string, part: string, height: number): void {
    const measured = Math.ceil(height);
    if (measured <= 0) return;
    const m = this.measureFor(id);
    let prev = 0;
    if (part === 'header') {
      prev = m.header;
      if (Math.abs(prev - measured) < 1) return;
      m.header = measured;
    } else if (part === 'summary') {
      prev = m.summary;
      if (Math.abs(prev - measured) < 1) return;
      m.summary = measured;
    } else if (part === 'block1') {
      prev = m.block1;
      if (Math.abs(prev - measured) < 1) return;
      m.block1 = measured;
    } else if (part === 'block2') {
      prev = m.block2;
      if (Math.abs(prev - measured) < 1) return;
      m.block2 = measured;
    } else if (part === 'footnote') {
      prev = m.footnote;
      if (Math.abs(prev - measured) < 1) return;
      m.footnote = measured;
    }
    this.resizeDeck();
  }

  private moveTo(value: number): void {
    const wasAway = this.deckOffset > 0;
    this.deckOffset = this.layout.clamp(value);
    this.at = this.layout.locate(value);
    if (wasAway !== (this.deckOffset > 0)) {
      this.onBrowseChange(this.deckOffset > 0);
    }
  }

  private returnToFront(): void {
    this.closeSwipe();
    this.snapTo(0, 260);
  }

  private stopAnimation(): void {
    const previous = this.anim;
    this.anim = undefined;
    previous?.cancel();
  }

  private snapTo(target: number, customDuration?: number): void {
    this.stopAnimation();
    target = this.layout.clamp(target);
    const from = this.deckOffset + this.at.endLift;
    const distance = Math.abs(target - from);
    if (distance < 0.5) {
      this.moveTo(target);
      return;
    }
    const returning = this.at.endLift > 0;
    const duration = customDuration ?? (returning ? 205 + this.at.endLift * 1.6 : 160 + Math.min(160, distance * 0.45));
    const anim = this.getUIContext().createAnimator({
      duration: Math.round(duration),
      easing: returning ? 'cubic-bezier(0.25, 0.62, 0.28, 1)' : 'cubic-bezier(0.2, 0.74, 0.3, 1)',
      delay: 0,
      fill: 'forwards',
      direction: 'normal',
      iterations: 1,
      begin: from,
      end: target
    });
    this.snapTarget = target;
    this.anim = anim;
    anim.onFrame = (value: number) => {
      if (this.anim === anim) {
        this.moveTo(value);
      }
    };
    anim.onFinish = () => {
      if (this.anim === anim) {
        this.anim = undefined;
        this.moveTo(target);
      }
    };
    anim.play();
  }

  private focusCardAfterChange(matterId: string, highlight: boolean = true): void {
    const index = this.cards.findIndex((matter: Matter) => matter.id === matterId);
    if (index < 0) return;
    const targetOffset = this.layout.focusOffset(index);
    if (highlight) {
      clearTimeout(this.settledTimer);
      this.settledMatterId = matterId;
      this.settledTimer = setTimeout(() => {
        this.settledMatterId = '';
      }, SETTLED_HIGHLIGHT_MS);
    }
    this.snapTo(targetOffset, 300);
  }

  private closeSwipe(): void {
    this.swipedMatterId = '';
    this.swipeLiveMatterId = '';
    this.swipeLiveOffsetX = 0;
    this.armedDeleteMatterId = '';
  }

  private swipeActionWidthFor(matter: Matter): number {
    return matter.clusterId ? SWIPE_WIDTH_CLUSTER : SWIPE_WIDTH_PLAIN;
  }

  private currentSwipeOffsetFor(matter: Matter): number {
    if (this.swipeLiveMatterId === matter.id) {
      return this.swipeLiveOffsetX;
    }
    if (this.swipedMatterId === matter.id) {
      return -this.swipeActionWidthFor(matter);
    }
    return 0;
  }

  private isCardSwipeable(index: number): boolean {
    if (MatterServices.isPreview()) return false;
    if (index < this.at.index) return false;
    return this.layout.paintHeight(index, this.at) >= Math.min(56, this.layout.faceAt(index, this.at) * 0.75);
  }

  private canOrganizeCards(): boolean {
    return !MatterServices.isPreview() && !this.searchOpen && !this.filterActive &&
      this.searchText.trim().length === 0 && this.cards.length >= 2;
  }

  private hitTestBrowseCard(x: number, y: number): number {
    const leftEdge = this.deckWidth * 0.04;
    const rightEdge = this.deckWidth * 0.96;
    if (x < leftEdge || x > rightEdge) {
      return -1;
    }
    const slots = this.layout.visibleSlots(this.at);
    let hitIndex = -1;
    let bestZ = -1;
    for (let s = 0; s < slots.length; s++) {
      const index = slots[s];
      const top = this.layout.paintTop(index, this.at) - this.at.endLift;
      const height = this.layout.paintHeight(index, this.at);
      const opacity = this.layout.opacityAt(this.layout.depthAt(index, this.at));
      if (height > 0 && opacity > 0 && y >= top && y <= top + height) {
        const z = this.layout.zIndexAt(index, this.at);
        if (z > bestZ) {
          bestZ = z;
          hitIndex = index;
        }
      }
    }
    return hitIndex;
  }

  private clearHoldTimer(): void {
    if (this.holdTimer !== -1) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
  }

  private stopOrganizerTick(): void {
    if (this.orgTickTimer !== -1) {
      clearInterval(this.orgTickTimer);
      this.orgTickTimer = -1;
    }
  }

  private startOrganizeMode(matterId: string, pointerX: number, pointerY: number): void {
    const source = this.matterById.get(matterId);
    if (!source || !this.canOrganizeCards()) return;
    this.stopAnimation();
    this.closeSwipe();
    this.suppressTap = true;
    this.gestureMode = 'organize';
    this.organizing = true;
    this.orgSourceMatter = source;
    this.onOrganizeChange(true);

    const items: OrganizerItem[] = this.cards.map((matter: Matter): OrganizerItem => {
      return { id: matter.id, clusterId: matter.clusterId };
    });
    const initialFrame = this.organizer.begin(
      items,
      source.id,
      this.deckWidth,
      this.deckHeight,
      pointerX,
      pointerY,
      Date.now()
    );
    this.orgCardIds = initialFrame.cards.map((cardFrame: OrganizerCardFrame) => cardFrame.id);
    this.orgFrame = initialFrame;

    this.stopOrganizerTick();
    this.orgTickTimer = setInterval(() => {
      if (!this.organizing) {
        this.stopOrganizerTick();
        return;
      }
      this.orgFrame = this.organizer.tick(Date.now(), 0.24);
    }, ORGANIZER_TICK_MS);
  }

  private finishOrganizeMode(cancelled: boolean): void {
    if (!this.organizing) return;
    this.stopOrganizerTick();
    const source = this.orgSourceMatter;
    const intent = this.organizer.intent();

    this.organizing = false;
    this.orgSourceMatter = undefined;
    this.orgFrame = undefined;
    this.orgCardIds = [];
    this.onOrganizeChange(false);

    if (cancelled || !source || intent.kind === 'cancel') {
      this.showNotice('已取消移动，回到原位', false);
      return;
    }

    const snapshot = this.store.captureOrganizationSnapshot();
    if (intent.kind === 'cluster' && intent.targetId.length > 0) {
      const targetTitle = this.matterById.get(intent.targetId)?.title ?? '目标事项';
      this.perform(async (): Promise<void> => {
        const changed = await this.store.attachToCluster(source.id, intent.targetId);
        if (!changed) return;
        this.undoSnapshot = snapshot;
        this.refresh();
        this.focusCardAfterChange(source.id, true);
        MatterServices.requestCardRefresh('已建立关联');
        this.showNotice(`已与「${targetTitle}」建立弱关联并聚拢`, true);
      });
      return;
    }

    if (intent.kind === 'reorder') {
      const targetIndex = intent.insertIndex;
      this.perform(async (): Promise<void> => {
        const outcome = await this.store.placeMatterAt(source.id, targetIndex);
        this.undoSnapshot = snapshot;
        this.refresh();
        this.focusCardAfterChange(source.id, true);
        MatterServices.requestCardRefresh('已调整排序');
        if (outcome.clusterAction === 'detached') {
          this.showNotice(`已插入第 ${outcome.insertIndex + 1} 位，并自动移出原关联`, true);
        } else if (outcome.clusterAction === 'joined') {
          this.showNotice(`已插入第 ${outcome.insertIndex + 1} 位，并加入相邻关联`, true);
        } else {
          this.showNotice(`已将「${source.title}」插入第 ${outcome.insertIndex + 1} 位`, true);
        }
      });
    }
  }

  private handleDeckTouch(event: TouchEvent): void {
    if (this.touchOnSwipeAction) {
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.touchOnSwipeAction = false;
      }
      return;
    }
    const touch = event.touches.length > 0 ? event.touches[0] : (event.changedTouches.length > 0 ? event.changedTouches[0] : undefined);
    if (!touch) return;

    if (event.type === TouchType.Down) {
      this.activeTouchId = touch.id;
      this.caughtAnimation = this.anim !== undefined;
      this.suppressTap = this.caughtAnimation;
      this.stopAnimation();
      this.touchStartX = touch.x;
      this.touchStartY = touch.y;
      this.touchLastY = touch.y;
      this.touchLastMoveTime = Date.now();
      this.touchVelocityY = 0;
      this.touchStartOffset = this.deckOffset;
      this.panStarted = false;
      this.lastPanDistance = 0;

      const hitIndex = this.hitTestBrowseCard(touch.x, touch.y);
      this.touchCardIndex = hitIndex;
      this.touchCardId = hitIndex >= 0 ? this.cards[hitIndex].id : '';
      this.gestureMode = 'pending';

      if (this.swipedMatterId.length > 0 && this.swipedMatterId !== this.touchCardId) {
        this.closeSwipe();
      }
      if (hitIndex >= 0) {
        const matter = this.cards[hitIndex];
        this.touchActionWidth = this.swipeActionWidthFor(matter);
        this.touchBaseSwipeX = this.swipedMatterId === matter.id ? -this.touchActionWidth : 0;
      }

      this.clearHoldTimer();
      if (hitIndex >= 0 && this.isCardSwipeable(hitIndex) && this.canOrganizeCards()) {
        const candidateId = this.touchCardId;
        const startX = touch.x;
        const startY = touch.y;
        this.holdTimer = setTimeout(() => {
          if (this.gestureMode === 'pending' && this.touchCardId === candidateId) {
            this.startOrganizeMode(candidateId, startX, startY);
          }
        }, ORGANIZER_HOLD_MS);
      }
      return;
    }

    if (touch.id !== this.activeTouchId) {
      return;
    }

    if (event.type === TouchType.Move) {
      if (this.gestureMode === 'organize') {
        this.orgFrame = this.organizer.move(touch.x, touch.y, Date.now(), 0.28);
        return;
      }

      const dx = touch.x - this.touchStartX;
      const dy = touch.y - this.touchStartY;

      if (this.gestureMode === 'pending') {
        if (Math.hypot(dx, dy) < DECK_PAN_SLOP) {
          return;
        }
        this.clearHoldTimer();
        this.suppressTap = true;
        this.caughtAnimation = false;

        if (this.touchCardIndex >= 0 && this.isCardSwipeable(this.touchCardIndex) && Math.abs(dx) > Math.abs(dy) * 1.25) {
          this.gestureMode = 'swipeX';
          this.swipeLiveMatterId = this.touchCardId;
        } else {
          if (this.swipedMatterId.length > 0) {
            this.closeSwipe();
          }
          if (this.cards.length > 0) {
            this.gestureMode = 'panY';
            this.panStarted = true;
            this.touchStartOffset = this.deckOffset;
            this.lastPanDistance = 0;
          } else {
            this.gestureMode = 'idle';
          }
        }
      }

      if (this.gestureMode === 'panY') {
        const now = Date.now();
        const dt = Math.max(1, now - this.touchLastMoveTime);
        this.touchVelocityY = ((touch.y - this.touchLastY) / dt) * 1000;
        this.touchLastY = touch.y;
        this.touchLastMoveTime = now;
        const distance = deckDragDistance(dy);
        this.moveTo(this.layout.dragBy(this.deckOffset + this.at.endLift, this.lastPanDistance - distance));
        this.lastPanDistance = distance;
      } else if (this.gestureMode === 'swipeX') {
        const nextX = Math.max(-this.touchActionWidth - 16, Math.min(8, this.touchBaseSwipeX + dx));
        this.swipeLiveOffsetX = nextX;
      }
      return;
    }

    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const cancelled = event.type === TouchType.Cancel;
      this.clearHoldTimer();

      if (this.gestureMode === 'organize') {
        this.finishOrganizeMode(cancelled);
      } else if (this.gestureMode === 'panY') {
        this.panStarted = false;
        this.snapTo(this.layout.release(this.deckOffset, this.touchStartOffset, cancelled ? 0 : -this.touchVelocityY));
      } else if (this.gestureMode === 'swipeX') {
        const finalX = this.swipeLiveOffsetX;
        if (!cancelled && finalX < -this.touchActionWidth * 0.42) {
          this.swipedMatterId = this.touchCardId;
        } else {
          this.closeSwipe();
        }
        this.swipeLiveMatterId = '';
        this.swipeLiveOffsetX = 0;
      } else if (this.gestureMode === 'pending' && this.caughtAnimation) {
        this.caughtAnimation = false;
        this.snapTo(this.layout.release(this.deckOffset, this.deckOffset, 0));
      }

      this.gestureMode = 'idle';
      this.activeTouchId = -1;
      if (this.suppressTap) {
        setTimeout(() => {
          if (this.gestureMode === 'idle' && !this.caughtAnimation && !this.organizing) {
            this.suppressTap = false;
          }
        }, 0);
      }
    }
  }

  private openMatter(matter: Matter): void {
    if (this.suppressTap || this.organizing || MatterServices.isPreview()) return;
    if (this.swipedMatterId === matter.id) {
      this.closeSwipe();
      return;
    }
    if (this.swipedMatterId.length > 0) {
      this.closeSwipe();
    }
    const occStart = this.filterActive
      ? dayOccurrenceStartForMatter(this.store.readState(), matter.id, this.selectedDay)
      : undefined;
    router.pushUrl({
      url: 'pages/MatterDetail',
      params: { matterId: matter.id, occurrenceStart: occStart }
    });
  }

  private async perform(write: () => Promise<void>): Promise<void> {
    if (this.savingMatter) return;
    this.savingMatter = true;
    try {
      await write();
    } catch (error) {
      this.showNotice(matterErrorMessage(error as Error), false);
    } finally {
      this.savingMatter = false;
    }
  }

  private showNotice(message: string, canUndo: boolean = false): void {
    clearTimeout(this.noticeTimer);
    this.noticeText = message;
    this.noticeCanUndo = canUndo && this.undoSnapshot !== undefined;
    this.noticeTimer = setTimeout(() => {
      this.noticeText = '';
      this.noticeCanUndo = false;
    }, NOTICE_DURATION_MS);
  }

  private performUndo(): void {
    const snapshot = this.undoSnapshot;
    if (!snapshot) return;
    this.undoSnapshot = undefined;
    this.noticeText = '';
    this.noticeCanUndo = false;
    this.perform(async (): Promise<void> => {
      await this.store.restoreOrganizationSnapshot(snapshot);
      this.refresh();
      MatterServices.requestCardRefresh('已撤销');
      this.showNotice('已撤销上一次整理', false);
    });
  }

  private detachClusterFromSwipe(matter: Matter): void {
    const snapshot = this.store.captureOrganizationSnapshot();
    this.perform(async (): Promise<void> => {
      await this.store.detachCluster(matter.id);
      this.undoSnapshot = snapshot;
      this.closeSwipe();
      this.refresh();
      MatterServices.requestCardRefresh('已移出弱关联');
      this.showNotice(`已将「${matter.title}」移出弱关联`, true);
    });
  }

  private deleteMatterFromSwipe(matter: Matter): void {
    if (this.armedDeleteMatterId !== matter.id) {
      this.armedDeleteMatterId = matter.id;
      this.showNotice(`再次点击「确认删除」以移除「${matter.title}」`, false);
      return;
    }
    this.perform(async (): Promise<void> => {
      await this.store.deleteMatter(matter.id);
      this.undoSnapshot = undefined;
      this.closeSwipe();
      this.refresh();
      MatterServices.requestCardRefresh('已删除事项');
      this.showNotice(`已删除「${matter.title}」`, false);
    });
  }

  private async addExamples(): Promise<void> {
    if (this.addingExamples || MatterServices.isPreview()) return;
    this.addingExamples = true;
    try {
      const added = await this.store.addDeckExamples();
      this.refresh(true);
      this.showNotice(added > 0 ? `已补充 ${added} 张示例卡片` : '示例卡片已齐全', false);
    } catch (error) {
      this.showNotice('示例保存未确认，请点「补充示例」重试', false);
    } finally {
      this.addingExamples = false;
    }
  }

  private previewClusterColorRaw(target: Matter): string {
    if (target.clusterId) {
      return this.store.clusterColor(target.clusterId);
    }
    if (this.orgSourceMatter?.clusterId) {
      return this.store.clusterColor(this.orgSourceMatter.clusterId);
    }
    return this.store.nextUnusedClusterColor();
  }

  private browseCardBorder(matter: Matter): BorderOptions {
    const isSettled = this.settledMatterId === matter.id;
    const barColor = matter.clusterId ? resolveClusterColor(this.store.clusterColor(matter.clusterId)) : undefined;
    const edgeColor = isSettled ? Colors.ink : Colors.hairline;
    if (barColor) {
      return {
        width: { left: 3, top: 1, right: 1, bottom: 1 },
        color: { left: barColor, top: edgeColor, right: edgeColor, bottom: edgeColor },
        radius: Radius.card
      };
    }
    return {
      width: 1,
      color: edgeColor,
      radius: Radius.card
    };
  }

  @Builder
  private FilterStatusBar() {
    Row({ space: Space.xs }) {
      if (this.filterActive) {
        Text(`${timelineDayHeading(this.selectedDay, this.today)} · ${this.cards.length} 项`)
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .fontFeature(TABULAR_NUMS)
          .layoutWeight(1);
        Button('× 返回全部', { type: ButtonType.Normal })
          .height(28)
          .padding({ left: Space.sm, right: Space.sm })
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.chip)
          .onClick(() => this.onClearDateFilter());
      } else {
        Text(`全部常驻 · ${this.cards.length}`)
          .fontSize(TypeSize.meta)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .layoutWeight(1);
        if (this.store.todayLightScheduleCount(this.today) > 0) {
          Button({ type: ButtonType.Normal }) {
            Text(`今日 ${this.store.todayLightScheduleCount(this.today)} 项日程 · 查看 ›`)
              .fontSize(TypeSize.meta)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.ink)
              .fontFeature(TABULAR_NUMS);
          }
          .height(28)
          .padding({ left: Space.sm, right: Space.sm })
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.chip)
          .onClick(() => this.onFilterToday());
        } else {
          Button('点日期查看当日日程', { type: ButtonType.Normal })
            .height(28)
            .padding({ left: Space.xs, right: Space.xs })
            .fontSize(TypeSize.meta)
            .fontWeight(TypeWeight.regular)
            .fontColor(Colors.inkMuted)
            .backgroundColor(Color.Transparent)
            .borderRadius(Radius.chip)
            .onClick(() => this.onFilterToday());
        }
      }
    }
    .width('100%')
    .height(34)
    .padding({ left: Space.page, right: Space.page })
    .alignItems(VerticalAlign.Center);
  }

  private orgCardBorder(frame: OrganizerCardFrame, matter: Matter): BorderOptions {
    const barColor = frame.isClusterTarget
      ? (resolveClusterColor(this.previewClusterColorRaw(matter)) ?? $r('app.color.cluster_pine'))
      : (matter.clusterId ? resolveClusterColor(this.store.clusterColor(matter.clusterId)) : undefined);
    const topColor = frame.isPocketFront ? Colors.ink : (frame.isFocusGlobal ? Colors.line : Colors.hairline);
    const sideColor = frame.isFocusGlobal ? Colors.line : Colors.hairline;
    const topWidth = frame.isPocketFront ? 1.5 : 1;
    if (barColor) {
      return {
        width: { left: 3, top: topWidth, right: 1, bottom: 1 },
        color: { left: barColor, top: topColor, right: sideColor, bottom: sideColor },
        radius: Radius.card
      };
    }
    return {
      width: { left: 1, top: topWidth, right: 1, bottom: 1 },
      color: { left: sideColor, top: topColor, right: sideColor, bottom: sideColor },
      radius: Radius.card
    };
  }

  private orgCardFrameAt(index: number): OrganizerCardFrame | undefined {
    const cards = this.orgFrame?.cards;
    if (!cards || index < 0 || index >= cards.length) {
      return undefined;
    }
    return cards[index];
  }

  private orgCardBorderAt(index: number, matter: Matter): BorderOptions {
    const frame = this.orgCardFrameAt(index);
    if (!frame) {
      return { width: 1, color: Colors.hairline, radius: Radius.card };
    }
    return this.orgCardBorder(frame, matter);
  }

  private orgCardScale(index: number): ScaleOptions {
    const frame = this.orgCardFrameAt(index);
    if (!frame) {
      return { x: 1, y: 1 };
    }
    const introScale = 1 - 0.14 * (1 - frame.introProgress);
    return {
      x: frame.scaleX * introScale,
      y: introScale
    };
  }

  private orgCardTranslate(index: number): TranslateOptions {
    const frame = this.orgCardFrameAt(index);
    if (!frame) {
      return { x: 0, y: 0 };
    }
    const factor = (1 - frame.introProgress) * 0.7;
    return {
      x: factor * (frame.introAnchorX - (ORGANIZER_LEFT_MARGIN + frame.offsetX + frame.width / 2)),
      y: factor * (frame.introAnchorY - (frame.top + ORGANIZER_CARD_HEIGHT / 2))
    };
  }

  private orgCardPosition(index: number): Position {
    const frame = this.orgCardFrameAt(index);
    if (!frame) {
      return { x: ORGANIZER_LEFT_MARGIN, y: 0 };
    }
    return { x: ORGANIZER_LEFT_MARGIN + frame.offsetX, y: frame.top };
  }

  private orgDragBorder(source: Matter): BorderOptions {
    const isSlipped = this.orgFrame?.drag.isSlipped ?? false;
    const edgeColor = isSlipped ? Colors.line : Colors.ink;
    if (source.clusterId) {
      return {
        width: { left: 3, top: 1, right: 1, bottom: 1 },
        color: {
          left: resolveClusterColor(this.store.clusterColor(source.clusterId)) ?? Colors.ink,
          top: edgeColor,
          right: edgeColor,
          bottom: edgeColor
        },
        radius: Radius.card
      };
    }
    return {
      width: 1,
      color: edgeColor,
      radius: Radius.card
    };
  }

  private orgHoverBarColor(): ResourceColor {
    const frame = this.orgFrame;
    if (frame?.drag.isCluster) {
      const target = this.matterById.get(frame.intent.targetId);
      if (target) {
        return resolveClusterColor(this.previewClusterColorRaw(target)) ?? Colors.ink;
      }
    }
    return Colors.ink;
  }

  private zoneModeLabel(): string {
    const zone = this.orgFrame?.zone;
    if (zone === 'global') return '全局层叠寻位';
    if (zone === 'transition') return '推近展开';
    return '局部物理插纸';
  }

  private zoneHintLabel(): string {
    const frame = this.orgFrame;
    if (!frame) return '右拉看全局 · 悬停卡身成簇';
    if (frame.zone === 'global') return '上下划寻位 · 向左推入夹缝';
    if (frame.intent.kind === 'cluster') return '浮贴正面 · 松手建立关联';
    return '已插入夹层 · 停卡中可成簇';
  }

  private dragStatusLabel(): string {
    const frame = this.orgFrame;
    if (!frame) return '';
    if (frame.intent.kind === 'cluster') {
      const targetTitle = this.matterById.get(frame.intent.targetId)?.title ?? '事项';
      return `贴合「${targetTitle}」关联`;
    }
    if (frame.intent.kind === 'cancel') {
      return '左推入缝 · 松手取消';
    }
    if (frame.drag.isSlipped) {
      if (frame.intent.hoverProgress > 0) {
        return '停住贴面即可成簇…';
      }
      return frame.intent.inheritClusterId ? '插入此处（保持同簇）' : '松手插入此夹层';
    }
    return '向左推入夹缝';
  }

  private dragBadgeLabel(): string {
    const frame = this.orgFrame;
    if (!frame) return '';
    if (frame.intent.kind === 'cluster') return '成簇';
    if (frame.intent.kind === 'cancel') return '全局';
    if (frame.drag.isSlipped) return `#${frame.intent.insertIndex + 1}`;
    return '寻位';
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        if (this.searchOpen && !this.organizing) {
          this.SearchBar()
        } else if (!this.organizing) {
          this.FilterStatusBar()
        }
        if (this.organizing) {
          this.OrganizeBanner()
        }
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.cards.length === 0) {
            Column({ space: Space.sm }) {
              Text(this.searchText.trim()
                ? '没有匹配的事项'
                : this.filterActive
                  ? '这天暂无日程或截止事项'
                  : '还没有常驻事项')
                .textAlign(TextAlign.Center)
                .fontSize(TypeSize.bodySmall)
                .fontColor(Colors.inkSoft);
              if (this.filterActive && !this.searchText.trim()) {
                Button('返回全部事项', { type: ButtonType.Normal })
                  .constraintSize({ minHeight: 36 })
                  .padding({ left: Space.md, right: Space.md })
                  .fontSize(TypeSize.bodySmall)
                  .fontWeight(TypeWeight.semibold)
                  .fontColor(Colors.ink)
                  .backgroundColor(Colors.wash)
                  .borderRadius(Radius.chip)
                  .onClick(() => this.onClearDateFilter());
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .position({ x: 0, y: Math.max(0, (this.layout.viewport - DOCK_CLEARANCE) / 2 - 28) })
          } else {
            // 常态首页卡堆层
            Stack({ alignContent: Alignment.TopStart }) {
              ForEach(this.layout.visibleSlots(this.at), (index: number) => {
                Stack({ alignContent: Alignment.TopStart }) {
                  this.BrowseCardSlot(this.cards[index], index)
                }
                .width('100%')
                .height(this.layout.paintHeight(index, this.at))
                .clip(true)
                .position({ x: 0, y: this.layout.paintTop(index, this.at) })
                .zIndex(this.layout.zIndexAt(index, this.at))
                .hitTestBehavior(HitTestMode.Transparent)
                .accessibilityLevel(this.layout.paintHeight(index, this.at) > 0 ? 'auto' : 'no-hide-descendants')
              }, (index: number) => this.cards[index].id + ':' + index + ':' + this.generation)
            }
            .width('100%')
            .height('100%')
            .translate({ y: -this.at.endLift })
            .opacity(this.organizing ? 1 - (this.orgFrame?.introProgress ?? 0) : 1)
            .visibility(this.organizing && (this.orgFrame?.introProgress ?? 0) >= 0.99
              ? Visibility.Hidden : Visibility.Visible)
            .hitTestBehavior(this.organizing ? HitTestMode.None : HitTestMode.Default)

            // 二维缩放与物理夹层插纸整理层（共享同一 Stack 严格按 zIndex 穿插遮挡）
            if (this.organizing && this.orgFrame) {
              this.OrganizerLayer()
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          const width = Number(size.width);
          const height = Number(size.height);
          if (width > 0) this.deckWidth = width;
          if (height <= 0 || height === this.deckHeight) return;
          this.deckHeight = height;
          this.resizeDeck();
        })
        .onTouch((event: TouchEvent) => this.handleDeckTouch(event))
      }
      .width('100%')
      .height('100%')

      // 底部 3 秒墨纸提示条（带「撤销」操作）
      if (this.noticeText.length > 0 && !this.organizing) {
        this.NoticeBar()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private OrganizeBanner() {
    Row({ space: Space.sm }) {
      Text(this.zoneModeLabel())
        .fontSize(TypeSize.bodySmall)
        .fontWeight(TypeWeight.semibold)
        .fontColor(Colors.ink)
      Blank()
      Text(this.zoneHintLabel())
        .fontSize(TypeSize.meta)
        .fontColor(Colors.inkMuted)
    }
    .width('100%')
    .height(36)
    .padding({ left: Space.page, right: Space.page })
    .backgroundColor(Colors.bg)
    .border({ width: { bottom: 1 }, color: Colors.hairline })
  }

  @Builder
  private NoticeBar() {
    Row({ space: Space.md }) {
      Text(this.noticeText)
        .fontSize(TypeSize.bodySmall)
        .fontColor(Colors.ink)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.noticeCanUndo) {
        Button('撤销')
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 34 })
          .padding({ left: Space.md, right: Space.md })
          .fontSize(TypeSize.bodySmall)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.card)
          .onClick(() => this.performUndo())
      }
    }
    .width('90%')
    .constraintSize({ minHeight: 42 })
    .padding({ left: Space.md, right: Space.md, top: Space.xs, bottom: Space.xs })
    .margin({ bottom: DOCK_CLEARANCE + Space.sm })
    .backgroundColor(Colors.card)
    .borderRadius(Radius.card)
    .border({ width: 1, color: Colors.hairline })
  }

  private cardExpansionFor(matter: Matter, index: number): number {
    if (!this.layout.isExpandEnabled()) return 0;
    if (this.insightFor(matter.id).blocks.length === 0) return 0;
    return this.layout.expansionAt(this.layout.depthAt(index, this.at));
  }

  private shouldMountInsight(matter: Matter, index: number): boolean {
    if (!this.layout.isExpandEnabled()) return false;
    if (this.insightFor(matter.id).blocks.length === 0) return false;
    const depth = this.layout.depthAt(index, this.at);
    return depth >= -1.5 && depth <= 3;
  }

  private summaryDisplayHeight(matter: Matter, index: number): number {
    const e = this.cardExpansionFor(matter, index);
    const m = this.measures.get(matter.id);
    const sumH = m && m.summary > 0 ? m.summary : DEFAULT_SUMMARY_HEIGHT;
    return Math.max(0, sumH * (1 - e));
  }

  private detailDisplayHeight(matter: Matter, index: number): number {
    const e = this.cardExpansionFor(matter, index);
    if (e <= 0.001) return 0;
    const m = this.measures.get(matter.id);
    const headH = m && m.header > 0 ? m.header : this.estimatedHeaderHeight(matter);
    const target = Math.max(0, this.layout.expandedFace(index) - CARD_VERTICAL_PAD - headH);
    return target * e;
  }

  @Builder
  private BrowseCardSlot(matter: Matter, index: number) {
    Stack({ alignContent: Alignment.End }) {
      // 背后右侧左划操作槽（仅主卡可见，移除归档，仅留移出关联与删除）
      if (this.isCardSwipeable(index) && (this.swipedMatterId === matter.id || this.swipeLiveMatterId === matter.id)) {
        Row({ space: Space.xs }) {
          if (matter.clusterId) {
            Button('移出关联')
              .type(ButtonType.Normal)
              .height('100%')
              .constraintSize({ minWidth: 76, minHeight: 44 })
              .padding({ left: Space.sm, right: Space.sm })
              .fontSize(TypeSize.bodySmall)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.inkSoft)
              .backgroundColor(Colors.card)
              .borderRadius(Radius.card)
              .onTouch((event: TouchEvent) => {
                if (event.type === TouchType.Down) this.touchOnSwipeAction = true;
              })
              .onClick(() => this.detachClusterFromSwipe(matter))
          }
          Button(this.armedDeleteMatterId === matter.id ? '确认删除' : '删除')
            .type(ButtonType.Normal)
            .height('100%')
            .constraintSize({ minWidth: 72, minHeight: 44 })
            .padding({ left: Space.sm, right: Space.sm })
            .fontSize(TypeSize.bodySmall)
            .fontWeight(TypeWeight.semibold)
            .fontColor(this.armedDeleteMatterId === matter.id ? Colors.onRed : Colors.red)
            .backgroundColor(this.armedDeleteMatterId === matter.id ? Colors.red : Colors.card)
            .borderRadius(Radius.card)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) this.touchOnSwipeAction = true;
            })
            .onClick(() => this.deleteMatterFromSwipe(matter))
        }
        .height('100%')
        .padding({ left: Space.sm, right: Space.xs, top: Space.xs, bottom: Space.xs })
        .backgroundColor(Colors.wash)
        .borderRadius(Radius.card)
        .border({ width: 1, color: Colors.hairline })
      }

      // 精简墨纸正面卡面（无底部按钮行、无重复 Chip、无冗余弱关联文案）
      Stack({ alignContent: Alignment.TopStart }) {
        Row()
          .width('100%')
          .height('100%')
          .backgroundColor(Colors.ink)
          .opacity(Math.min(0.16, Math.max(0, -this.layout.depthAt(index, this.at)) * 0.05))
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
        Scroll() {
          this.MatterCardBody(matter, index)
        }
        .enableScrollInteraction(false)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.settledMatterId === matter.id ? Colors.wash : Colors.card)
      .borderRadius(Radius.card)
      .clip(true)
      .border(this.browseCardBorder(matter))
      .translate({ x: this.currentSwipeOffsetFor(matter) })
      .animation({
        duration: this.swipeLiveMatterId === matter.id ? 0 : 160,
        curve: Curve.FastOutSlowIn
      })
      .onClick(() => this.openMatter(matter))
    }
    .width('92%')
    .height(this.layout.faceAt(index, this.at))
    .constraintSize({ minHeight: this.layout.faceAt(index, this.at) })
    .borderRadius(Radius.card)
    .clip(true)
    .opacity(this.layout.opacityAt(this.layout.depthAt(index, this.at)))
    .hitTestBehavior(this.layout.opacityAt(this.layout.depthAt(index, this.at)) > 0 ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.layout.opacityAt(this.layout.depthAt(index, this.at)) > 0 ? 'auto' : 'no-hide-descendants')
    .position({ x: '4%', y: this.layout.sheetTop(index, this.at) - this.layout.paintTop(index, this.at) })
  }

  @Builder
  private MatterCardBody(matter: Matter, index: number) {
    Column() {
      Column({ space: 2 }) {
        Row({ space: Space.xs }) {
          Text(matter.title)
            .layoutWeight(1)
            .fontSize(TypeSize.title)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.store.matterTag(matter)) {
            Row({ space: 4 }) {
              Column()
                .width(7)
                .height(7)
                .borderRadius(4)
                .backgroundColor(this.store.matterTag(matter)?.color ?? Colors.ink)
              Text(this.store.matterTag(matter)?.name ?? '')
                .fontSize(TypeSize.meta)
                .fontWeight(TypeWeight.regular)
                .fontColor(Colors.inkSoft)
                .maxLines(1)
            }
            .padding({ left: Space.xs, right: Space.xs, top: 2, bottom: 2 })
            .backgroundColor(Colors.wash)
            .borderRadius(Radius.chip)
            .alignItems(VerticalAlign.Center)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if ((matter.description ?? '').trim().length > 0) {
          Text((matter.description ?? '').trim())
            .width('100%')
            .fontSize(TypeSize.bodySmall)
            .fontColor(Colors.inkSoft)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 2 })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
        this.updateMeasurePart(matter.id, 'header', Number(size.height));
      })

      Scroll() {
        Text(this.store.cardCompactSummary(matter))
          .width('100%')
          .fontSize(TypeSize.meta)
          .fontWeight(this.store.isCardDeadlineUrgent(matter) ? TypeWeight.semibold : TypeWeight.regular)
          .fontColor(this.store.isCardDeadlineUrgent(matter) ? Colors.red : Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ top: Space.xs })
          .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
            this.updateMeasurePart(matter.id, 'summary', Number(size.height));
          })
      }
      .enableScrollInteraction(false)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .width('100%')
      .height(this.summaryDisplayHeight(matter, index))
      .opacity(Math.max(0, 1 - this.cardExpansionFor(matter, index)))
      .clip(true)

      if (this.shouldMountInsight(matter, index)) {
        Scroll() {
          CardInsightPanel({
            insight: this.insightFor(matter.id),
            tier: this.layout.resolvedTier(index),
            onMeasureBlock1: (h: number) => {
              this.updateMeasurePart(matter.id, 'block1', h);
            },
            onMeasureBlock2: (h: number) => {
              if (this.layout.resolvedTier(index) < 2) {
                this.updateMeasurePart(matter.id, 'block2', h);
              }
            },
            onMeasureFootnote: (h: number) => {
              if (this.layout.resolvedTier(index) === 0) {
                this.updateMeasurePart(matter.id, 'footnote', h);
              }
            }
          })
        }
        .enableScrollInteraction(false)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .width('100%')
        .height(this.detailDisplayHeight(matter, index))
        .opacity(this.cardExpansionFor(matter, index) * this.cardExpansionFor(matter, index))
        .clip(true)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: Space.lg, right: Space.lg, top: Space.md, bottom: Space.md })
    .accessibilityGroup(true)
    .accessibilityText('打开' + matter.title)
  }

  @Builder
  private OrganizerLayer() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 右侧全局滑轨轻引导（无边框噪点，靠近卡堆时淡出）
      Column() {
        Text('全局叠放\n上下划定位')
          .fontSize(11)
          .fontColor(Colors.inkMuted)
          .textAlign(TextAlign.End)
        Blank()
        Text('← 左推插纸\n钻进夹缝')
          .fontSize(11)
          .fontColor(Colors.inkMuted)
          .textAlign(TextAlign.End)
      }
      .width(88)
      .height('100%')
      .padding({ top: Space.lg, bottom: Space.lg, right: Space.md })
      .alignItems(HorizontalAlign.End)
      .border({ width: { left: 1 }, color: Colors.hairline, style: BorderStyle.Dashed })
      .position({ x: this.deckWidth - 96, y: 0 })
      .opacity(Math.max(0.08, Math.min(1, 1.15 - (this.orgFrame?.zoom ?? 1) * 1.15)))
      .hitTestBehavior(HitTestMode.None)

      // 左侧可缩放卡片（zIndex = 10, 20, 30... 与被拖纸卡共享同一 Stack 穿插遮挡）
      ForEach(this.orgCardIds, (id: string, index: number) => {
        if ((this.orgCardFrameAt(index)?.visible ?? false) && this.matterById.get(id)) {
          this.OrganizerCardView(index, this.matterById.get(id) as Matter)
        }
      }, (id: string) => id)

      // 被拖纸卡：插缝时 zIndex = insertIndex * 10 + 5 钻入前卡背面；贴面成簇或右侧寻位时 zIndex = 999 浮回最顶层
      if (this.orgSourceMatter) {
        this.OrganizerDraggedView(this.orgSourceMatter)
      }

      // 右侧全局寻位毛细虚线（推入插纸或贴面成簇时自动隐去）
      if (this.orgFrame?.tether.visible ?? false) {
        Line()
          .width('100%')
          .height('100%')
          .startPoint([this.orgFrame?.tether.x1 ?? 0, this.orgFrame?.tether.y1 ?? 0])
          .endPoint([this.orgFrame?.tether.x2 ?? 0, this.orgFrame?.tether.y2 ?? 0])
          .stroke(Colors.dash)
          .strokeWidth(1.2)
          .strokeDashArray([3, 3])
          .zIndex(990)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.deckWidth > 0 ? this.deckWidth : '100%')
    .height(this.deckHeight > 0 ? this.deckHeight : '100%')
    .backgroundColor(Colors.bg)
    .clip(true)
  }

  @Builder
  private OrganizerCardView(index: number, matter: Matter) {
    Stack({ alignContent: Alignment.TopStart }) {
      // 轻度景深墨色压暗
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(Colors.ink)
        .opacity(this.orgCardFrameAt(index)?.shadeOpacity ?? 0)
        .hitTestBehavior(HitTestMode.None)

      Column({ space: 4 }) {
        // 顶部倒 L 形卡眉（贴近 X 轴旋转轴，100% 水平清晰）
        Row({ space: Space.xs }) {
          Text(matter.title)
            .fontSize(TypeSize.body)
            .fontWeight(TypeWeight.semibold)
            .fontColor(Colors.ink)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.store.cardShortMetric(matter).length > 0) {
            Text(this.store.cardShortMetric(matter))
              .fontSize(11)
              .fontWeight(TypeWeight.semibold)
              .fontColor(this.store.isCardDeadlineUrgent(matter) ? Colors.red : Colors.inkSoft)
              .fontFeature(TABULAR_NUMS)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .backgroundColor(this.store.isCardDeadlineUrgent(matter) ? Color.Transparent : Colors.wash)
              .borderRadius(Radius.chip)
              .maxLines(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if ((matter.description ?? '').trim().length > 0) {
          Text((matter.description ?? '').trim())
            .width('100%')
            .fontSize(TypeSize.meta)
            .fontColor(Colors.inkSoft)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .opacity(this.orgCardFrameAt(index)?.detailOpacity ?? 1)
        }

        Text((this.orgCardFrameAt(index)?.isClusterTarget ?? false) ? '松手加入关联' : this.store.cardCompactSummary(matter))
          .width('100%')
          .fontSize(TypeSize.meta)
          .fontWeight((this.orgCardFrameAt(index)?.isClusterTarget ?? false) ? TypeWeight.semibold : TypeWeight.regular)
          .fontColor((this.orgCardFrameAt(index)?.isClusterTarget ?? false) ? Colors.ink : Colors.inkMuted)
          .fontFeature(TABULAR_NUMS)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .opacity((this.orgCardFrameAt(index)?.isClusterTarget ?? false) ? 1 : (this.orgCardFrameAt(index)?.detailOpacity ?? 1))
      }
      .width('100%')
      .height('100%')
      .padding({ left: Space.md + 2, right: Space.md, top: Space.sm, bottom: Space.sm })
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.orgCardFrameAt(index)?.width ?? 220)
    .height(ORGANIZER_CARD_HEIGHT)
    .backgroundColor((this.orgCardFrameAt(index)?.isClusterTarget ?? false)
      ? resolveClusterTint(this.previewClusterColorRaw(matter))
      : Colors.card)
    .borderRadius(Radius.card)
    .clip(true)
    .border(this.orgCardBorderAt(index, matter))
    .scale(this.orgCardScale(index))
    .rotate({ x: 1, y: 0, z: 0, centerY: '0%', angle: -(this.orgCardFrameAt(index)?.tiltDeg ?? 0) })
    .translate(this.orgCardTranslate(index))
    .position(this.orgCardPosition(index))
    .zIndex(this.orgCardFrameAt(index)?.zIndex ?? ((index + 1) * 10))
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private OrganizerDraggedView(source: Matter) {
    Stack({ alignContent: Alignment.TopStart }) {
      // 墨纸 L1 硬边错位投影（仅外浮/贴面态显示，钻进夹层后取消投影贴合夹层纸感）
      if (!(this.orgFrame?.drag.isSlipped ?? false)) {
        Row()
          .width(this.orgFrame?.drag.width ?? 128)
          .height(this.orgFrame?.drag.height ?? 70)
          .borderRadius(Radius.card)
          .backgroundColor(Colors.dragShadow)
          .translate({ x: 4, y: 4 })
      }

      Stack({ alignContent: Alignment.BottomStart }) {
        Column({ space: 3 }) {
          Row({ space: Space.xs }) {
            Text(source.title)
              .fontSize(TypeSize.body)
              .fontWeight(TypeWeight.semibold)
              .fontColor(Colors.ink)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(this.dragBadgeLabel())
              .fontSize(10)
              .fontWeight(TypeWeight.semibold)
              .fontColor((this.orgFrame?.drag.isSlipped ?? false) ? Colors.bg : Colors.inkSoft)
              .fontFeature(TABULAR_NUMS)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .backgroundColor((this.orgFrame?.drag.isSlipped ?? false) ? Colors.ink : Colors.wash)
              .borderRadius(Radius.chip)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.dragStatusLabel())
            .width('100%')
            .fontSize(11)
            .fontWeight((this.orgFrame?.drag.isCluster ?? false) ? TypeWeight.semibold : TypeWeight.regular)
            .fontColor((this.orgFrame?.drag.isCluster ?? false) ? Colors.ink : Colors.inkMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .height('100%')
        .padding({ left: Space.md + 2, right: Space.md, top: Space.sm, bottom: Space.sm })
        .alignItems(HorizontalAlign.Start)

        if ((this.orgFrame?.intent.hoverProgress ?? 0) > 0) {
          Row()
            .width(`${Math.round((this.orgFrame?.intent.hoverProgress ?? 0) * 100)}%`)
            .height(2)
            .backgroundColor(this.orgHoverBarColor())
        }
      }
      .width(this.orgFrame?.drag.width ?? 128)
      .height(this.orgFrame?.drag.height ?? 70)
      .backgroundColor(Colors.card)
      .borderRadius(Radius.card)
      .clip(true)
      .border(this.orgDragBorder(source))
    }
    .width(this.orgFrame?.drag.width ?? 128)
    .height(this.orgFrame?.drag.height ?? 70)
    .rotate({ x: 1, y: 0, z: 0, centerY: '0%', angle: -(this.orgFrame?.drag.tiltDeg ?? 0) })
    .position({ x: this.orgFrame?.drag.x ?? 0, y: this.orgFrame?.drag.y ?? 0 })
    .zIndex(this.orgFrame?.drag.zIndex ?? 999)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private SearchBar() {
    Column({ space: Space.md }) {
      Column() {
        TextInput({ placeholder: '搜索事项', text: this.searchText })
          .width('100%')
          .constraintSize({ minHeight: 38 })
          .fontSize(TypeSize.body)
          .fontWeight(TypeWeight.regular)
          .fontColor(Colors.ink)
          .placeholderColor(Colors.inkMuted)
          .caretColor(Colors.red)
          .backgroundColor(Color.Transparent)
          .padding({ left: Space.md, right: Space.md })
          .onFocus(() => { this.searchFocused = true; })
          .onBlur(() => { this.searchFocused = false; })
          .onChange((value: string) => {
            this.searchText = value;
            this.filterMatters();
          })
        Column()
          .width('100%')
          .height(2)
          .backgroundColor(this.searchFocused ? Colors.ink : Color.Transparent)
      }
      .width('100%')
      .backgroundColor(Colors.wash)
      .borderRadius(Radius.card)
      .clip(true)

      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(Space.sm), cross: LengthMetrics.vp(Space.xs) } }) {
        Button('补充示例')
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 40 })
          .fontSize(TypeSize.body)
          .fontWeight(TypeWeight.semibold)
          .fontColor(Colors.ink)
          .backgroundColor(Colors.wash)
          .borderRadius(Radius.card)
          .padding({ left: Space.md, right: Space.md })
          .opacity(!this.addingExamples && !MatterServices.isPreview() ? 1 : 0.4)
          .enabled(!this.addingExamples && !MatterServices.isPreview())
          .onClick(() => this.addExamples())
        Button(this.pendingReset ? '确认重置' : '重置演示数据')
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: 40 })
          .enabled(!MatterServices.isPreview())
          .opacity(MatterServices.isPreview() ? 0.4 : 1)
          .fontSize(TypeSize.body)
          .fontWeight(this.pendingReset ? TypeWeight.semibold : TypeWeight.regular)
          .fontColor(this.pendingReset ? Colors.red : Colors.inkSoft)
          .backgroundColor(Color.Transparent)
          .borderRadius(Radius.card)
          .padding({ left: Space.md, right: Space.md })
          .onClick(() => {
            this.perform(async (): Promise<void> => {
              if (!this.pendingReset) {
                this.pendingReset = true;
                this.showNotice('再次点击确认重置演示数据', false);
                return;
              }
              await this.store.resetDemoData();
              this.pendingReset = false;
              this.undoSnapshot = undefined;
              this.closeSwipe();
              this.refresh();
              MatterServices.requestCardRefresh('已重置演示数据');
              this.showNotice('已重置演示数据', false);
            });
          })
      }
    }
    .width('100%')
    .padding({ left: Space.page, right: Space.page, top: Space.sm, bottom: Space.sm })
  }
}
