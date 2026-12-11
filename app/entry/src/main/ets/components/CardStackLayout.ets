// 所有距离都用 vp。每张卡先走完超出可读区域的内容，再与下一张之间吸附。
export interface DeckLocation {
  index: number;
  reading: number;
  turn: number;
  endLift: number; // 末尾回弹时整叠卡片共同上移的距离。
}

// 展开态各结构档位的完整高度（不含裁切，由高到低降级以避免切半行字）。
export interface CardExpandProfile {
  full: number;
  noFootnote: number;
  singleBlock: number;
}

// 卡堆的坐标始终从日历下边缘开始。优先铺满当前可读信息区，上方已翻卡紧凑叠放。
const PAIR_GAP: number = 7;
const SAME_CLUSTER_GAP: number = 4;
const DIFF_CLUSTER_GAP: number = 14;
const HISTORY_LIMIT: number = 2;
const HISTORY_PEEK: number = 30;
const END_GAP: number = 4;
const MAX_END_LIFT: number = 32;
const CORNER_OVERLAP: number = 24;
const UPCOMING_LAYERS: number = 8;
const BOTTOM_PILE_STEP: number = 14;
const MIN_TURN: number = 48;
const NEXT_PEEK: number = 56;

interface DeckStop {
  top: number;
  upper: number;
  read: number;
  firstFace: number;
  secondFace: number;
  history: number[]; // 从近到远，各张后卡的上沿。
  upcoming: number[]; // 中央两张以下的卡沿。
}

export class CardStackLayout {
  viewport: number;
  inset: number;
  step: number;
  limit: number = 0;
  private maxEndLift: number;
  private faces: number[] = [];
  private expandedFaces: number[] = [];
  private resolvedTiers: number[] = [];
  private expandEnabled: boolean = false;
  private clusterIds: string[] = [];
  private hasClusters: boolean = false;
  private stops: DeckStop[] = [];
  private starts: number[] = [];
  private readEnds: number[] = [];

  constructor(
    viewport: number,
    bottomInset: number,
    heights: number[],
    pageHeight: number = viewport,
    clusterIds?: string[],
    expandedHeights?: number[],
    expandProfiles?: CardExpandProfile[]
  ) {
    this.viewport = Math.max(0, viewport);
    const usable = Math.max(0, this.viewport - bottomInset);
    this.inset = Math.min(8, usable * 0.03);
    this.step = Math.max(56, Math.min(270, (usable - this.inset) * 0.47));
    this.faces = heights.map((h: number) => h > 0 ? h : this.step - 6);
    this.clusterIds = clusterIds ? clusterIds.slice() : [];
    this.hasClusters = clusterIds !== undefined;
    this.expandEnabled = expandedHeights !== undefined || expandProfiles !== undefined;
    this.resolvedTiers = this.faces.map(() => 0);

    if (this.expandEnabled) {
      this.expandedFaces = this.resolveExpandedFaces(usable, expandedHeights, expandProfiles);
    } else {
      this.expandedFaces = this.faces.slice();
    }

    const last = heights.length - 1;
    const lastFace = this.expandEnabled ? (this.expandedFaces[last] ?? 0) : (this.faces[last] ?? 0);
    this.maxEndLift = Math.min(MAX_END_LIFT, usable * 0.1, lastFace / 4);

    if (this.expandEnabled) {
      // D5：启用展开时落点延续到 max(0, n-2)，确保最后一张也能进入居中展开；
      // 仅当末两张合计仍超出可读区时额外补末张落点，保证可滚到末张底部。
      const maxStop = Math.max(0, last - 1);
      for (let i = 0; i <= maxStop; i++) {
        this.stops.push(this.makeStop(i, usable));
      }
      if (last >= 1 && this.stops.length > 0) {
        const tailStop = this.stops[this.stops.length - 1];
        const bottom = Math.max(0, usable - END_GAP);
        const tailBottom = tailStop.top + tailStop.upper + this.pairGapAfter(maxStop) + tailStop.secondFace;
        if (tailBottom > bottom + 0.5) {
          this.stops.push(this.makeStop(last, usable));
        }
      }
    } else {
      for (let i = 0; i <= last; i++) {
        const stop = this.makeStop(i, usable);
        this.stops.push(stop);
        if (this.tailFitsFrom(i, stop.top, usable)) {
          break;
        }
      }
    }

    let start = 0;
    for (let i = 0; i < this.stops.length; i++) {
      this.starts.push(start);
      this.limit = start + this.stops[i].read;
      this.readEnds.push(this.limit);
      if (i + 1 < this.stops.length) {
        const travel = this.restingTop(i + 1, i) - this.restingTop(i + 1, i + 1);
        start = this.limit + Math.max(MIN_TURN, travel);
      }
    }
  }

  private stopTopFor(index: number, usable: number): number {
    const bottom = Math.max(0, usable - END_GAP);
    const above = Math.min(HISTORY_LIMIT, index);
    const room = Math.max(1, bottom - this.inset);
    const strip = Math.min(HISTORY_PEEK, room * 0.08);
    return this.inset + above * strip;
  }

  private pairBudgetAt(index: number, usable: number): number {
    const last = this.faces.length - 1;
    const bottom = Math.max(0, usable - END_GAP);
    const top = this.stopTopFor(index, usable);
    const avail = Math.max(1, bottom - top);
    if (index + 1 > last) {
      return avail;
    }
    const gap12 = this.pairGapAfter(index);
    const hasThird = index + 2 <= last;
    const nextReserve = hasThird
      ? this.pairGapAfter(index + 1) + Math.min(this.faces[index + 2], NEXT_PEEK)
      : 0;
    return Math.max(1, avail - gap12 - nextReserve);
  }

  private tierHeight(profile: CardExpandProfile, compact: number, tier: number): number {
    if (tier === 0) return Math.max(compact, profile.full);
    if (tier === 1) return Math.max(compact, profile.noFootnote);
    return Math.max(compact, profile.singleBlock);
  }

  private resolveExpandedFaces(
    usable: number,
    expandedHeights?: number[],
    expandProfiles?: CardExpandProfile[]
  ): number[] {
    const n = this.faces.length;
    const resolved: number[] = [];
    const profiles: CardExpandProfile[] = [];
    for (let i = 0; i < n; i++) {
      const compact = this.faces[i];
      const profile = expandProfiles && expandProfiles[i] ? expandProfiles[i] : undefined;
      const raw = expandedHeights && expandedHeights[i] !== undefined && expandedHeights[i] > 0
        ? Math.max(compact, expandedHeights[i])
        : (profile && profile.full > 0 ? Math.max(compact, profile.full) : compact);
      if (profile) {
        const cleanProfile: CardExpandProfile = {
          full: Math.max(compact, profile.full > 0 ? profile.full : raw),
          noFootnote: Math.max(compact, profile.noFootnote > 0 ? profile.noFootnote : raw),
          singleBlock: Math.max(compact, profile.singleBlock > 0 ? profile.singleBlock : compact)
        };
        profiles.push(cleanProfile);
        resolved.push(cleanProfile.full);
      } else {
        profiles.push({ full: raw, noFootnote: raw, singleBlock: compact });
        resolved.push(raw);
      }
    }

    if (n === 0 || usable <= 0) {
      return resolved;
    }

    // 共享两卡总高度预算：若一对卡片之和超出可用预算，优先对较高那张做结构降级（去脚注 → 单块），
    // 一短一长时高卡可自然借用短卡留出的空间，不切半行字。
    const hasExplicitProfiles = expandProfiles !== undefined;
    if (hasExplicitProfiles && n >= 2) {
      for (let i = 0; i < n - 1; i++) {
        const budget = this.pairBudgetAt(i, usable);
        while (resolved[i] + resolved[i + 1] > budget + 0.5) {
          const canLeft = this.resolvedTiers[i] < 2 &&
            this.tierHeight(profiles[i], this.faces[i], this.resolvedTiers[i] + 1) < resolved[i] - 0.5;
          const canRight = this.resolvedTiers[i + 1] < 2 &&
            this.tierHeight(profiles[i + 1], this.faces[i + 1], this.resolvedTiers[i + 1] + 1) < resolved[i + 1] - 0.5;
          if (!canLeft && !canRight) {
            break;
          }
          const target = canLeft && (!canRight || resolved[i] >= resolved[i + 1]) ? i : i + 1;
          this.resolvedTiers[target] = this.resolvedTiers[target] + 1;
          resolved[target] = this.tierHeight(profiles[target], this.faces[target], this.resolvedTiers[target]);
        }
      }
    }

    // 若仍超出（例如未传 profile 或极端小屏），再按水填法按预算收口，保底不低于 compact。
    if (n >= 2) {
      for (let i = 0; i < n - 1; i++) {
        const budget = this.pairBudgetAt(i, usable);
        if (resolved[i] + resolved[i + 1] <= budget + 0.5) {
          continue;
        }
        if (budget <= this.faces[i] + this.faces[i + 1]) {
          resolved[i] = this.faces[i];
          resolved[i + 1] = this.faces[i + 1];
          continue;
        }
        const half = Math.floor(budget / 2);
        if (resolved[i] <= half) {
          resolved[i + 1] = Math.max(this.faces[i + 1], Math.min(resolved[i + 1], budget - resolved[i]));
        } else if (resolved[i + 1] <= half) {
          resolved[i] = Math.max(this.faces[i], Math.min(resolved[i], budget - resolved[i + 1]));
        } else {
          resolved[i] = Math.max(this.faces[i], half);
          resolved[i + 1] = Math.max(this.faces[i + 1], budget - resolved[i]);
        }
      }
    }
    return resolved;
  }

  pairGapAfter(index: number): number {
    if (!this.hasClusters) {
      return PAIR_GAP;
    }
    const left = this.clusterIds[index] ?? '';
    const right = this.clusterIds[index + 1] ?? '';
    return left.length > 0 && left === right ? SAME_CLUSTER_GAP : DIFF_CLUSTER_GAP;
  }

  private tailFitsFrom(index: number, top: number, usable: number): boolean {
    const bottom = Math.max(0, usable - END_GAP);
    let cursor = top;
    for (let i = index; i < this.faces.length; i++) {
      cursor += this.faces[i];
      if (i + 1 < this.faces.length) {
        cursor += this.pairGapAfter(i);
      }
      if (cursor > bottom + 0.5) {
        return false;
      }
    }
    return true;
  }

  private makeStop(index: number, usable: number): DeckStop {
    const last = this.faces.length - 1;
    const bottom = Math.max(0, usable - END_GAP);
    const above = Math.min(HISTORY_LIMIT, index);
    const room = Math.max(1, bottom - this.inset);
    const strip = Math.min(HISTORY_PEEK, room * 0.08);
    const top = this.inset + above * strip;
    const history: number[] = [];
    for (let d = 1; d <= above; d++) {
      history.push(top - d * strip);
    }

    const firstFace = this.expandEnabled ? this.expandedFaces[index] : this.faces[index];
    const hasNext = index + 1 <= last;
    const secondFace = hasNext ? (this.expandEnabled ? this.expandedFaces[index + 1] : this.faces[index + 1]) : 0;
    const avail = Math.max(1, bottom - top);
    const gap = hasNext ? this.pairGapAfter(index) : 0;
    let upper = firstFace;
    if (firstFace > avail) {
      if (hasNext) {
        const nextPeek = Math.min(secondFace, 64, avail * 0.28);
        upper = Math.max(1, avail - gap - nextPeek);
      } else {
        upper = avail;
      }
    }
    const read = Math.max(0, firstFace - upper);

    const upcoming: number[] = [];
    if (index + 2 <= last) {
      let cursor = top + upper + gap + secondFace + this.pairGapAfter(index + 1);
      const pileStart = Math.max(top + upper + gap, bottom - 28);
      let pileLayer = 0;
      const maxD = Math.min(last - index, UPCOMING_LAYERS + 2);
      for (let d = 2; d <= maxD; d++) {
        const cardIdx = index + d;
        if (cursor <= pileStart) {
          upcoming.push(cursor);
          cursor += this.faces[cardIdx] + (cardIdx < last ? this.pairGapAfter(cardIdx) : 0);
        } else {
          const piledY = pileStart + pileLayer * BOTTOM_PILE_STEP;
          upcoming.push(Math.min(this.viewport, piledY));
          pileLayer++;
        }
      }
    }
    return { top, upper, read, firstFace, secondFace, history, upcoming };
  }

  clamp(offset: number): number {
    return Math.max(0, Math.min(this.limit, offset));
  }

  dragBy(position: number, delta: number): number {
    const next = position + delta;
    if (next <= this.limit || delta <= 0 || this.maxEndLift === 0) {
      return Math.max(0, Math.min(this.limit + this.maxEndLift, next));
    }
    const lift = Math.max(0, position - this.limit);
    const push = next - Math.max(position, this.limit);
    // 每推一段只消耗剩余弹性行程的一部分，结果与手势的采样频率无关。回拉直接跟手。
    return this.limit + lift + (this.maxEndLift - lift) * (1 - Math.exp(-push / this.maxEndLift));
  }

  start(index: number): number {
    return this.starts[index] ?? (index >= this.starts.length && this.starts.length > 0 ? this.limit : 0);
  }

  focusOffset(index: number): number {
    if (this.faces.length === 0) return 0;
    const bounded = Math.max(0, Math.min(this.faces.length - 1, index));
    if (bounded >= this.starts.length) return this.limit;
    return this.clamp(this.starts[bounded]);
  }

  compactFace(index: number): number {
    return this.faces[index] ?? this.step;
  }

  expandedFace(index: number): number {
    return this.expandedFaces[index] ?? this.compactFace(index);
  }

  // 返回卡片经预算求解后的结构档位：0 完整 / 1 去脚注 / 2 单块+脚注
  resolvedTier(index: number): number {
    return this.resolvedTiers[index] ?? 0;
  }

  isExpandEnabled(): boolean {
    return this.expandEnabled;
  }

  /** @deprecated 优先使用 faceAt / compactFace */
  faceHeight(index: number): number {
    return this.compactFace(index);
  }

  expansionAt(depth: number): number {
    if (!this.expandEnabled) return 0;
    if (depth >= 0 && depth <= 1) return 1;
    if (depth > -1 && depth < 0) return 1 + depth;
    if (depth > 1 && depth < 2) return 2 - depth;
    return 0;
  }

  private restingFace(index: number, stopIndex: number): number {
    if (!this.expandEnabled) return this.compactFace(index);
    const stop = this.stops[stopIndex];
    if (!stop) return this.compactFace(index);
    if (index === stopIndex) return stop.firstFace;
    if (index === stopIndex + 1) return stop.secondFace;
    return this.compactFace(index);
  }

  faceAt(index: number, at: DeckLocation): number {
    const startFace = this.restingFace(index, at.index);
    if (!this.expandEnabled || at.turn === 0 || !this.stops[at.index + 1]) {
      return startFace;
    }
    const endFace = this.restingFace(index, at.index + 1);
    return startFace + (endFace - startFace) * at.turn;
  }

  locate(value: number): DeckLocation {
    const offset = this.clamp(value);
    let lo = 0;
    let hi = this.starts.length - 1;
    while (lo < hi) {
      const mid = Math.ceil((lo + hi) / 2);
      if (this.starts[mid] <= offset) lo = mid;
      else hi = mid - 1;
    }
    const end = this.readEnds[lo] ?? 0;
    const travel = this.start(lo + 1) - end;
    return { index: lo, reading: Math.min(offset, end) - this.start(lo),
      turn: travel > 0 ? Math.max(0, offset - end) / travel : 0,
      endLift: Math.min(this.maxEndLift, Math.max(0, value - this.limit)) };
  }

  offsetAt(index: number, reading: number, turn: number): number {
    if (index >= this.starts.length) return this.limit;
    const start = this.start(index);
    const end = this.readEnds[index] ?? 0;
    if (index + 1 < this.starts.length && turn > 0) {
      return end + (this.start(index + 1) - end) * turn;
    }
    return Math.min(start + reading, end);
  }

  private restingTop(index: number, stopIndex: number): number {
    const stop = this.stops[stopIndex];
    if (!stop) return this.inset;
    const depth = index - stopIndex;
    if (depth < 0) return stop.history[Math.min(-depth, stop.history.length) - 1] ?? stop.top;
    if (depth === 0) return stop.top;
    if (depth === 1) return stop.top + stop.upper + this.pairGapAfter(stopIndex);
    return stop.upcoming[Math.min(depth - 2, stop.upcoming.length - 1)] ?? this.viewport;
  }

  sheetTop(index: number, at: DeckLocation): number {
    const start = this.restingTop(index, at.index);
    const t = at.turn;
    if (t === 0) {
      if (index === at.index) return start - at.reading;
      return start;
    }
    if (!this.stops[at.index + 1]) return start;
    const end = this.restingTop(index, at.index + 1);
    if (index <= at.index) {
      // 以最靠后的上沿为基准。叠满前保留已有卡位，叠满后相邻卡一起退一层。
      const back = this.restingTop(0, at.index);
      const nextBack = this.restingTop(0, at.index + 1);
      const fromEdge = start - back;
      const toEdge = end - nextBack;
      const slide = Math.min(1, 2 * t);
      const reading = index === at.index ? at.reading * (1 - t) : 0;
      return back + (nextBack - back) * t + fromEdge + (toEdge - fromEdge) * slide * (2 - slide) -
        reading;
    }
    return start + (end - start) * t;
  }

  private frontPivot(at: DeckLocation): number {
    if (this.faces.length === 0) return 0;
    const raw = at.turn > 0 ? at.index + 1 : at.index;
    return Math.max(0, Math.min(this.faces.length - 1, raw));
  }

  zIndexAt(index: number, at: DeckLocation): number {
    const count = this.faces.length;
    if (count === 0) return 0;
    const pivot = this.frontPivot(at);
    if (index <= pivot) {
      return (count - (pivot - index)) * 2;
    }
    return (count - (index - pivot)) * 2 - 1;
  }

  private coveringEdge(index: number, at: DeckLocation): number {
    let edge = this.sheetTop(index + 1, at);
    if (index < at.index - 1) edge = Math.min(edge, this.sheetTop(at.index, at));
    return edge;
  }

  private coveringBottom(index: number, at: DeckLocation): number {
    const pivot = this.frontPivot(at);
    let bottom = Number.NEGATIVE_INFINITY;
    for (let j = pivot; j < index; j++) {
      bottom = Math.max(bottom, this.sheetTop(j, at) + this.faceAt(j, at));
    }
    return bottom;
  }

  private underFront(index: number, at: DeckLocation): boolean {
    return index < this.frontPivot(at);
  }

  private underUpper(index: number, at: DeckLocation): boolean {
    return index > this.frontPivot(at);
  }

  paintTop(index: number, at: DeckLocation): number {
    if (index < 0 || index >= this.faces.length) return 0;
    const top = this.sheetTop(index, at);
    if (this.underFront(index, at)) {
      const exposed = Math.max(0, this.coveringEdge(index, at) - top);
      return Math.max(0, top - Math.min(PAIR_GAP, exposed));
    }
    const face = this.faceAt(index, at);
    const rawTop = Math.max(0, top - Math.min(PAIR_GAP, Math.max(0, this.viewport - top)));
    if (this.underUpper(index, at)) {
      const sheetBottom = Math.min(this.viewport, top + face);
      const coverBottom = this.coveringBottom(index, at);
      const exposed = Math.max(0, sheetBottom - coverBottom);
      const end = Math.min(this.viewport, top + face + Math.min(PAIR_GAP, exposed));
      const overlap = Math.min(CORNER_OVERLAP, 2 * exposed);
      return Math.max(rawTop, Math.min(end, coverBottom - overlap));
    }
    return rawTop;
  }

  paintHeight(index: number, at: DeckLocation): number {
    if (index < 0 || index >= this.faces.length) return 0;
    const top = this.sheetTop(index, at);
    const face = this.faceAt(index, at);
    if (this.underFront(index, at)) {
      let end = Math.min(this.viewport, top + face + PAIR_GAP);
      if (index + 1 < this.faces.length) {
        const front = this.coveringEdge(index, at);
        // 上方历史卡的卡身延伸到前卡圆角下面。裁去已被盖住的部分，避免长卡从下一张底部穿出来。
        const overlap = Math.min(CORNER_OVERLAP, 2 * Math.max(0, front - top));
        end = Math.min(end, front + overlap);
      }
      return Math.max(0, end - this.paintTop(index, at));
    }
    if (this.underUpper(index, at)) {
      const sheetBottom = Math.min(this.viewport, top + face);
      const coverBottom = this.coveringBottom(index, at);
      const exposed = Math.max(0, sheetBottom - coverBottom);
      const end = Math.min(this.viewport, top + face + Math.min(PAIR_GAP, exposed));
      return Math.max(0, end - this.paintTop(index, at));
    }
    const end = Math.min(this.viewport, top + face + PAIR_GAP);
    return Math.max(0, end - this.paintTop(index, at));
  }

  depthAt(index: number, at: DeckLocation): number {
    return index - at.index - at.turn;
  }

  widthScaleAt(depth: number): number {
    if (depth >= 0) return 1 - this.tiltAt(depth) * 0.003;
    const extra = Math.max(0, -depth - HISTORY_LIMIT);
    return 1 - Math.min(-depth, HISTORY_LIMIT) * 0.04 - 0.06 * extra / (extra + 3);
  }

  tiltAt(depth: number): number {
    // 平展区在两端各延伸半个牌位，双卡交接时仍可阅读共用的那张。
    const distance = Math.max(0, -depth - 0.5, depth - 1.5);
    if (distance === 0) return 0;
    const near = Math.min(1, distance * 2);
    const far = Math.min(1, Math.max(0, (distance - 0.5) / 2));
    if (depth < 0) return -4 * near * near * (3 - 2 * near) - 2 * far * far * (3 - 2 * far);
    return 32 * near * near * (3 - 2 * near) + 22 * far * far * (3 - 2 * far);
  }

  opacityAt(depth: number): number {
    // 上叠靠实物遮挡退出。仅下方的远景随纵深淡出。
    return Math.max(0, Math.min(1, UPCOMING_LAYERS + 2 - depth));
  }

  visibleSlots(at: DeckLocation): number[] {
    const slots: number[] = [];
    const focus = -this.depthAt(0, at);
    const stop = this.stops[at.index];
    if (!stop) return slots;
    let back = at.index - stop.history.length;
    const next = this.stops[at.index + 1];
    if (at.turn > 0 && next) back = Math.min(back, at.index + 1 - next.history.length);
    const first = Math.max(0, back - 1);
    const last = Math.min(this.faces.length - 1, Math.ceil(focus) + UPCOMING_LAYERS + 2);
    for (let i = first; i <= last; i++) slots.push(i);
    return slots;
  }

  release(offset: number, began: number, speed: number): number {
    const at = this.locate(offset);
    if (at.turn <= 0) return this.clamp(offset);
    const near = this.readEnds[at.index];
    const far = Math.min(this.limit, this.start(at.index + 1));
    if (offset >= far) return far;
    // 快推仅微调相邻两个落点的分界。短拖和反向收手均以眼前位置为准。
    const projection = Math.abs(offset - began) < 18 ? 0 :
      Math.max(-0.15, Math.min(0.15, speed * 0.085 / (far - near)));
    const threshold = began <= near ? 0.55 : began >= far ? 0.45 : 0.5;
    return (offset - near) / (far - near) + projection >= threshold ? far : near;
  }
}

export const DECK_PAN_SLOP: number = 8;

// 认出纵向拖动后逐渐交给手指控制，越过缓冲区时位移和速度都连续。
export function deckDragDistance(delta: number): number {
  const distance = Math.max(0, Math.abs(delta) - DECK_PAN_SLOP);
  const ramp = Math.min(DECK_PAN_SLOP, distance);
  return Math.sign(delta) * (ramp * ramp / (2 * DECK_PAN_SLOP) + distance - ramp);
}
