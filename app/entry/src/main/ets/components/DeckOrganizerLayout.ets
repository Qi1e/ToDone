// 二维正交缩放（卡堆在左）与物理夹层插纸纯布局计算引擎，无 SDK 依赖。

export const ORGANIZER_HOLD_MS: number = 260;
export const ORGANIZER_INTRO_MS: number = 360;
export const ORGANIZER_DWELL_MS: number = 260;
export const ORGANIZER_LOCAL_TILT_DEG: number = 14;
export const ORGANIZER_GLOBAL_TILT_DEG: number = 24;
export const ORGANIZER_POCKET_LIFT_DEG: number = 7.5;
export const ORGANIZER_CARD_HEIGHT: number = 84;
export const ORGANIZER_DRAG_HEIGHT: number = 70;
export const ORGANIZER_LEFT_MARGIN: number = 16;

export type OrganizerIntentKind = 'reorder' | 'cluster' | 'cancel';
export type OrganizerZone = 'global' | 'transition' | 'local';

export interface OrganizerItem {
  id: string;
  clusterId?: string;
}

export interface OrganizerIntent {
  kind: OrganizerIntentKind;
  insertIndex: number;
  targetIndex: number;
  targetId: string;
  slipped: boolean;
  inheritClusterId?: string;
  hoverProgress: number;
}

export interface OrganizerCardFrame {
  id: string;
  index: number;
  top: number;
  baseTop: number;
  visibleHeight: number;
  width: number;
  offsetX: number;
  zIndex: number;
  tiltDeg: number;
  scaleX: number;
  shadeOpacity: number;
  detailOpacity: number;
  isPocketFront: boolean;
  isFocusGlobal: boolean;
  isClusterTarget: boolean;
  visible: boolean;
  introProgress: number;
  introAnchorX: number;
  introAnchorY: number;
}

export interface OrganizerDragFrame {
  x: number;
  y: number;
  width: number;
  height: number;
  zIndex: number;
  tiltDeg: number;
  isSlipped: boolean;
  isCluster: boolean;
}

export interface OrganizerTether {
  visible: boolean;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
}

export interface OrganizerSnapshotFrame {
  zone: OrganizerZone;
  zoom: number;
  targetZoom: number;
  focusIndex: number;
  anchorIndex: number;
  colWidth: number;
  xLocal: number;
  xGlobal: number;
  cards: OrganizerCardFrame[];
  drag: OrganizerDragFrame;
  tether: OrganizerTether;
  intent: OrganizerIntent;
  introProgress: number;
}

interface HitFrame {
  top: number;
  visibleHeight: number;
}

function clamp(value: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, value));
}

function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

export function smoothstep(t: number): number {
  const c = clamp(t, 0, 1);
  return c * c * (3 - 2 * c);
}

export class DeckOrganizerController {
  private sourceId: string = '';
  private sourceClusterId?: string = undefined;
  private remaining: OrganizerItem[] = [];
  private width: number = 390;
  private height: number = 660;
  private padTop: number = 18;
  private padBottom: number = 20;
  private xLocal: number = 210;
  private xGlobal: number = 304;
  private fingerX: number = 0;
  private fingerY: number = 0;
  private prevX: number = 0;
  private prevY: number = 0;
  private startFingerX: number = 0;
  private startFingerY: number = 0;
  private introStartMs: number = 0;
  private introActive: boolean = false;
  private introProgress: number = 1;
  private introAnchorX: number = 0;
  private introAnchorY: number = 0;
  private targetZoom: number = 1;
  private zoom: number = 1;
  private focusIndex: number = 0;
  private anchorIndex: number = 0;
  private anchorScreenY: number = 220;
  private dragX: number = 0;
  private dragY: number = 0;
  private dragWidth: number = 152;
  private hoverTargetId: string = '';
  private hoverStartAt: number = 0;
  private clusterLockedId: string = '';
  private pocketOpenAnim: number[] = [];
  private hitFrames: HitFrame[] = [];
  private currentIntent: OrganizerIntent = {
    kind: 'reorder',
    insertIndex: 0,
    targetIndex: -1,
    targetId: '',
    slipped: true,
    hoverProgress: 0
  };

  begin(
    items: OrganizerItem[],
    sourceId: string,
    width: number,
    height: number,
    pointerX: number,
    pointerY: number,
    nowMs: number = 0
  ): OrganizerSnapshotFrame {
    const sourceIndex = items.findIndex((item: OrganizerItem) => item.id === sourceId);
    const source = sourceIndex >= 0 ? items[sourceIndex] : undefined;
    this.sourceId = sourceId;
    this.sourceClusterId = source?.clusterId;
    this.remaining = items.filter((item: OrganizerItem) => item.id !== sourceId);
    this.pocketOpenAnim = this.remaining.map(() => 0);
    this.hitFrames = [];

    this.width = Math.max(240, width);
    this.height = Math.max(260, height);
    this.xLocal = Math.round(this.width * 0.54);
    this.xGlobal = Math.round(this.width * 0.78);

    this.fingerX = clamp(pointerX, 0, this.width);
    this.fingerY = clamp(pointerY, 0, this.height);
    this.prevX = this.fingerX;
    this.prevY = this.fingerY;
    this.startFingerX = this.fingerX;
    this.startFingerY = this.fingerY;
    this.introStartMs = nowMs;
    this.introActive = true;
    this.introProgress = 0;
    this.introAnchorX = this.fingerX;
    this.introAnchorY = this.fingerY;

    this.dragX = clamp(this.fingerX - 70, ORGANIZER_LEFT_MARGIN, this.width - 160);
    this.dragY = clamp(this.fingerY - 40, 10, this.height - ORGANIZER_DRAG_HEIGHT - 12);
    this.dragWidth = 152;

    const initialFocus = this.remaining.length > 0
      ? clamp(sourceIndex >= 0 ? sourceIndex : 0, 0, this.remaining.length - 1)
      : 0;
    this.targetZoom = 1;
    this.zoom = 1;
    this.focusIndex = initialFocus;
    this.anchorIndex = initialFocus;
    this.anchorScreenY = clamp(this.fingerY, this.padTop + 70, this.height - this.padBottom - 90);
    this.hoverTargetId = '';
    this.hoverStartAt = nowMs;
    this.clusterLockedId = '';
    const initialInsert = clamp(sourceIndex >= 0 ? sourceIndex : 0, 0, this.remaining.length);
    this.currentIntent = {
      kind: 'reorder',
      insertIndex: initialInsert,
      targetIndex: -1,
      targetId: '',
      slipped: false,
      inheritClusterId: this.detectInheritedCluster(initialInsert),
      hoverProgress: 0
    };
    return this.step(nowMs, 1);
  }

  move(pointerX: number, pointerY: number, nowMs: number, smoothAlpha: number = 0.28): OrganizerSnapshotFrame {
    const nx = clamp(pointerX, 0, this.width);
    const ny = clamp(pointerY, 0, this.height);
    const dx = nx - this.prevX;
    const dy = ny - this.prevY;
    this.prevX = nx;
    this.prevY = ny;
    this.fingerX = nx;
    this.fingerY = ny;

    const u = (this.xGlobal - nx) / Math.max(1, this.xGlobal - this.xLocal);
    this.targetZoom = smoothstep(u);

    const count = this.remaining.length;
    if (count > 0) {
      const trackH = this.height - this.padTop - this.padBottom;
      if (this.targetZoom < 0.16) {
        const normY = clamp((ny - (this.padTop + 18)) / Math.max(1, trackH - 72), 0, 1);
        const mapped = normY * (count - 1);
        this.focusIndex = mapped;
        this.anchorIndex = mapped;
        this.anchorScreenY = clamp(ny, this.padTop + 70, this.height - this.padBottom - 90);
        this.hoverTargetId = '';
        this.clusterLockedId = '';
      } else if (this.targetZoom < 0.78) {
        // 横移锚点锁定：从右往左推近时锁住瞄准卡片，仅在明显竖直滑动时微调锚点
        const mostlyVertical = Math.abs(dy) > Math.abs(dx) * 1.4;
        if (mostlyVertical) {
          const deltaItems = (dy / 82) * lerp(2.0, 0.7, this.targetZoom);
          this.anchorIndex = clamp(this.anchorIndex + deltaItems, 0, count - 1);
          this.focusIndex = this.anchorIndex;
        }
        this.anchorScreenY = clamp(
          lerp(this.anchorScreenY, ny, 0.12),
          this.padTop + 70,
          this.height - this.padBottom - 90
        );
      } else {
        if (ny < this.padTop + 54) {
          const push = (this.padTop + 54 - ny) / 54;
          this.anchorIndex = clamp(this.anchorIndex - push * 0.14, 0, count - 1);
          this.focusIndex = this.anchorIndex;
        } else if (ny > this.height - this.padBottom - 58) {
          const push = (ny - (this.height - this.padBottom - 58)) / 58;
          this.anchorIndex = clamp(this.anchorIndex + push * 0.14, 0, count - 1);
          this.focusIndex = this.anchorIndex;
        }
      }
    }

    return this.step(nowMs, smoothAlpha);
  }

  tick(nowMs: number, smoothAlpha: number = 0.24): OrganizerSnapshotFrame {
    return this.step(nowMs, smoothAlpha);
  }

  intent(): OrganizerIntent {
    return this.currentIntent;
  }

  private detectInheritedCluster(insertIndex: number): string | undefined {
    const prev = insertIndex > 0 ? this.remaining[insertIndex - 1] : undefined;
    const next = insertIndex < this.remaining.length ? this.remaining[insertIndex] : undefined;
    if (prev?.clusterId && prev.clusterId === next?.clusterId) {
      return prev.clusterId;
    }
    if (this.sourceClusterId && (prev?.clusterId === this.sourceClusterId || next?.clusterId === this.sourceClusterId)) {
      return this.sourceClusterId;
    }
    return undefined;
  }

  private updateIntent(nowMs: number): void {
    const count = this.remaining.length;
    if (this.introActive) {
      this.hoverTargetId = '';
      this.clusterLockedId = '';
      if (this.targetZoom < 0.16) {
        this.currentIntent = {
          kind: 'cancel',
          insertIndex: -1,
          targetIndex: -1,
          targetId: '',
          slipped: false,
          hoverProgress: 0
        };
      } else {
        this.currentIntent = {
          kind: 'reorder',
          insertIndex: clamp(Math.round(this.focusIndex), 0, count),
          targetIndex: -1,
          targetId: '',
          slipped: false,
          hoverProgress: 0
        };
      }
      return;
    }
    if (count === 0) {
      this.currentIntent = {
        kind: 'reorder',
        insertIndex: 0,
        targetIndex: -1,
        targetId: '',
        slipped: true,
        hoverProgress: 0
      };
      return;
    }

    if (this.zoom < 0.62) {
      this.hoverTargetId = '';
      this.clusterLockedId = '';
      if (this.targetZoom < 0.25) {
        this.currentIntent = {
          kind: 'cancel',
          insertIndex: -1,
          targetIndex: -1,
          targetId: '',
          slipped: false,
          hoverProgress: 0
        };
      } else {
        const insertIndex = clamp(Math.round(this.focusIndex), 0, count);
        this.currentIntent = {
          kind: 'reorder',
          insertIndex,
          targetIndex: -1,
          targetId: '',
          slipped: false,
          inheritClusterId: this.detectInheritedCluster(insertIndex),
          hoverProgress: 0
        };
      }
      return;
    }

    if (this.hitFrames.length !== count) {
      return;
    }

    const py = this.fingerY;
    let hitIndex = -1;
    for (let i = 0; i < count; i++) {
      const frame = this.hitFrames[i];
      if (py >= frame.top - 4 && py <= frame.top + frame.visibleHeight + 4) {
        hitIndex = i;
        break;
      }
    }

    if (hitIndex >= 0) {
      const frame = this.hitFrames[hitIndex];
      const target = this.remaining[hitIndex];
      const rel = clamp((py - frame.top) / Math.max(1, frame.visibleHeight), 0, 1);

      if (frame.visibleHeight >= 52 && rel >= 0.28 && rel <= 0.72) {
        if (this.hoverTargetId !== target.id) {
          this.hoverTargetId = target.id;
          this.hoverStartAt = nowMs;
          this.clusterLockedId = '';
        }
        const elapsed = Math.max(0, nowMs - this.hoverStartAt);
        if (elapsed >= ORGANIZER_DWELL_MS) {
          this.clusterLockedId = target.id;
          this.currentIntent = {
            kind: 'cluster',
            insertIndex: hitIndex + 1,
            targetIndex: hitIndex,
            targetId: target.id,
            slipped: false,
            hoverProgress: 1
          };
          return;
        }
        const insertIndex = rel < 0.5 ? hitIndex : hitIndex + 1;
        this.currentIntent = {
          kind: 'reorder',
          insertIndex,
          targetIndex: hitIndex,
          targetId: target.id,
          slipped: true,
          inheritClusterId: this.detectInheritedCluster(insertIndex),
          hoverProgress: clamp(elapsed / ORGANIZER_DWELL_MS, 0, 1)
        };
        return;
      }

      this.hoverTargetId = '';
      this.clusterLockedId = '';
      const insertIndex = rel < 0.5 ? hitIndex : hitIndex + 1;
      this.currentIntent = {
        kind: 'reorder',
        insertIndex,
        targetIndex: -1,
        targetId: '',
        slipped: true,
        inheritClusterId: this.detectInheritedCluster(insertIndex),
        hoverProgress: 0
      };
      return;
    }

    this.hoverTargetId = '';
    this.clusterLockedId = '';
    let insertIndex = count;
    for (let i = 0; i < count; i++) {
      if (py < this.hitFrames[i].top + this.hitFrames[i].visibleHeight * 0.5) {
        insertIndex = i;
        break;
      }
    }
    this.currentIntent = {
      kind: 'reorder',
      insertIndex,
      targetIndex: -1,
      targetId: '',
      slipped: true,
      inheritClusterId: this.detectInheritedCluster(insertIndex),
      hoverProgress: 0
    };
  }

  private step(nowMs: number, smoothAlpha: number): OrganizerSnapshotFrame {
    const alpha = clamp(smoothAlpha, 0.05, 1);
    this.zoom += (this.targetZoom - this.zoom) * alpha;
    if (Math.abs(this.targetZoom - this.zoom) < 0.002) {
      this.zoom = this.targetZoom;
    }
    if (this.introActive) {
      const raw = clamp((nowMs - this.introStartMs) / ORGANIZER_INTRO_MS, 0, 1);
      this.introProgress = smoothstep(raw);
      if (raw >= 1) this.introActive = false;
    } else {
      this.introProgress = 1;
    }

    this.updateIntent(nowMs);

    const count = this.remaining.length;
    const trackH = this.height - this.padTop - this.padBottom;
    const z = this.zoom;
    const colWidth = lerp(Math.min(206, this.width * 0.53), Math.min(302, this.width * 0.77), z);

    const lastProjG = ORGANIZER_CARD_HEIGHT * Math.cos(ORGANIZER_GLOBAL_TILT_DEG * Math.PI / 180) + 8;
    const availForStepsG = Math.max(80, trackH - lastProjG);

    const clusterBreaks: boolean[] = [];
    let breakCount = 0;
    for (let i = 0; i < count - 1; i++) {
      const leftCluster = this.remaining[i].clusterId ?? '';
      const rightCluster = this.remaining[i + 1].clusterId ?? '';
      const same = leftCluster.length > 0 && leftCluster === rightCluster;
      clusterBreaks.push(!same);
      if (!same) breakCount++;
    }
    const breakBonusG = count > 18 ? 6 : 10;
    const baseStepG = count > 1 ? clamp((availForStepsG - breakCount * breakBonusG) / (count - 1), 15, 52) : 52;

    const rawStepsG: number[] = [];
    let sumStepsG = 0;
    for (let i = 0; i < count - 1; i++) {
      const dist = Math.abs(i - this.focusIndex);
      const peekBoost = baseStepG < 32 ? Math.max(0, 1 - dist / 1.8) * (34 - baseStepG) : 0;
      const s = baseStepG + (clusterBreaks[i] ? breakBonusG : 0) + peekBoost;
      rawStepsG.push(s);
      sumStepsG += s;
    }
    const fitG = sumStepsG > availForStepsG ? availForStepsG / Math.max(1, sumStepsG) : 1;

    const steps: number[] = [];
    for (let i = 0; i < count - 1; i++) {
      const d = i - this.focusIndex;
      const same = !clusterBreaks[i];
      const stepG = rawStepsG[i] * fitG;
      const focusStep = same ? 74 : 88;
      let stepL = focusStep;
      if (d > 1.4) {
        stepL = lerp(focusStep, same ? 22 : 30, smoothstep((d - 1.4) / 1.5));
      } else if (d < -1.6) {
        stepL = lerp(focusStep, same ? 22 : 30, smoothstep((-d - 1.6) / 1.5));
      }
      steps.push(lerp(stepG, stepL, z));
    }

    const rawTops: number[] = [];
    const rawCenters: number[] = [];
    let cursor = 0;
    for (let i = 0; i < count; i++) {
      rawTops.push(cursor);
      const visH = i < count - 1 ? Math.min(ORGANIZER_CARD_HEIGHT, steps[i]) : ORGANIZER_CARD_HEIGHT;
      rawCenters.push(cursor + Math.max(16, visH) * 0.5);
      if (i < count - 1) cursor += steps[i];
    }
    const totalH = cursor + (count > 0 ? ORGANIZER_CARD_HEIGHT : 0);

    const fLo = count > 0 ? clamp(Math.floor(this.focusIndex), 0, count - 1) : 0;
    const fHi = count > 0 ? clamp(Math.ceil(this.focusIndex), 0, count - 1) : 0;
    const fFrac = clamp(this.focusIndex - fLo, 0, 1);
    const rawFocusY = count > 0 ? lerp(rawCenters[fLo], rawCenters[fHi], fFrac) : 0;

    const offsetGlobal = this.padTop + Math.max(0, (trackH - totalH) * 0.5);
    let offsetLocal = offsetGlobal;
    if (totalH > trackH) {
      const minOff = this.padTop + trackH - totalH;
      const maxOff = this.padTop;
      offsetLocal = clamp(this.anchorScreenY - rawFocusY, minOff, maxOff);
    }
    const offsetY = lerp(offsetGlobal, offsetLocal, z);

    const pushedLeft = this.fingerX <= this.startFingerX - 10;
    const isSlipped = this.currentIntent.kind === 'reorder' && this.currentIntent.slipped &&
      z >= 0.62 && !this.introActive && pushedLeft;
    const insertIndex = this.currentIntent.kind === 'reorder' ? this.currentIntent.insertIndex : -1;
    const pocketFrontIndex = isSlipped && insertIndex >= 0 && insertIndex < count ? insertIndex : -1;
    const focusRound = count > 0 ? clamp(Math.round(this.focusIndex), 0, count - 1) : 0;

    const cards: OrganizerCardFrame[] = [];
    const nextHitFrames: HitFrame[] = [];

    for (let i = 0; i < count; i++) {
      const item = this.remaining[i];
      const baseTop = offsetY + rawTops[i];
      const targetOpen = i === pocketFrontIndex ? 1 : 0;
      const prevOpen = this.pocketOpenAnim[i] ?? 0;
      const openT = prevOpen + (targetOpen - prevOpen) * Math.min(1, alpha * 1.1);
      this.pocketOpenAnim[i] = openT;

      const top = baseTop + openT * 5;
      const visibleHeight = i < count - 1 ? Math.min(ORGANIZER_CARD_HEIGHT, Math.max(15, steps[i])) : ORGANIZER_CARD_HEIGHT;
      nextHitFrames.push({ top: baseTop, visibleHeight });

      const d = i - this.focusIndex;
      const absD = Math.abs(d);
      const isClusterTarget = this.currentIntent.kind === 'cluster' && this.currentIntent.targetIndex === i;
      const isFocusGlobal = z < 0.45 && i === focusRound;

      const farExtraL = absD > 1.6 ? Math.min(18, (absD - 1.6) * 5.5) : 0;
      const focusLiftG = Math.max(0, 1 - absD / 2.0);
      const tiltG = lerp(ORGANIZER_GLOBAL_TILT_DEG, Math.max(0, ORGANIZER_GLOBAL_TILT_DEG - 8), focusLiftG);
      const tiltL = ORGANIZER_LOCAL_TILT_DEG + farExtraL + openT * ORGANIZER_POCKET_LIFT_DEG;
      const tiltDeg = lerp(tiltG, tiltL, z);

      const scaleG = lerp(0.95 - Math.min(0.04, absD * 0.003), 1.0, focusLiftG);
      const scaleL = isClusterTarget ? 1.015 : (absD > 1.6 ? Math.max(0.89, 1 - (absD - 1.6) * 0.032) : 1.0);
      const scaleX = lerp(scaleG, scaleL, z);

      const shadeG = lerp(0.07 + Math.min(0.04, absD * 0.003), 0, focusLiftG);
      const shadeL = isClusterTarget ? 0 : (absD > 1.6 ? Math.min(0.11, (absD - 1.6) * 0.03) : 0);
      const shadeOpacity = isFocusGlobal || isClusterTarget ? 0 : lerp(shadeG, shadeL, z);

      const detailOpacity = isClusterTarget ? 1 : smoothstep((visibleHeight - 34) / 28);
      const offsetX = isFocusGlobal ? 10 * (1 - z * 2) : 0;
      const visible = top + ORGANIZER_CARD_HEIGHT > -30 && top < this.height + 30;

      cards.push({
        id: item.id,
        index: i,
        top,
        baseTop,
        visibleHeight,
        width: colWidth,
        offsetX,
        zIndex: (i + 1) * 10,
        tiltDeg,
        scaleX,
        shadeOpacity,
        detailOpacity,
        isPocketFront: i === pocketFrontIndex,
        isFocusGlobal,
        isClusterTarget,
        visible,
        introProgress: this.introProgress,
        introAnchorX: this.introAnchorX,
        introAnchorY: this.introAnchorY
      });
    }
    this.hitFrames = nextHitFrames;

    let targetDragX = 0;
    let targetDragY = 0;
    let targetDragWidth = 128;
    let dragZIndex = 999;
    let dragTiltDeg = ORGANIZER_LOCAL_TILT_DEG;

    if (this.introActive) {
      const heldX = clamp(this.startFingerX + 56, ORGANIZER_LEFT_MARGIN, this.width - 138);
      const heldY = clamp(this.startFingerY - 60, 8, this.height - ORGANIZER_DRAG_HEIGHT - 12);
      const startY = clamp(this.startFingerY - 40, 8, this.height - ORGANIZER_DRAG_HEIGHT - 12);
      targetDragX = lerp(this.startFingerX - 90, heldX, this.introProgress);
      targetDragY = lerp(startY, heldY, this.introProgress);
      targetDragWidth = lerp(152, 128, this.introProgress);
      dragTiltDeg = lerp(0, ORGANIZER_LOCAL_TILT_DEG, this.introProgress);
    } else if (isSlipped && count > 0) {
      dragZIndex = insertIndex * 10 + 5;
      const pushDepth = smoothstep((this.xLocal + 28 - this.fingerX) / Math.max(1, this.xLocal * 0.72));
      targetDragWidth = lerp(188, colWidth - 16, pushDepth);
      targetDragX = lerp(ORGANIZER_LEFT_MARGIN + colWidth - targetDragWidth + 52, ORGANIZER_LEFT_MARGIN + 22, pushDepth);
      if (insertIndex < count) {
        targetDragY = nextHitFrames[insertIndex].top - 35;
      } else {
        targetDragY = nextHitFrames[count - 1].top + 42;
      }
      targetDragY = clamp(targetDragY, 4, this.height - ORGANIZER_DRAG_HEIGHT - 6);
      dragTiltDeg = ORGANIZER_LOCAL_TILT_DEG;
    } else if (this.currentIntent.kind === 'cluster') {
      dragZIndex = 999;
      targetDragWidth = 166;
      const targetFrame = nextHitFrames[this.currentIntent.targetIndex];
      targetDragX = clamp(
        this.fingerX - targetDragWidth * 0.35,
        ORGANIZER_LEFT_MARGIN + colWidth - targetDragWidth + 18,
        this.width - targetDragWidth - 10
      );
      targetDragY = targetFrame
        ? clamp(targetFrame.top + 10, 8, this.height - ORGANIZER_DRAG_HEIGHT - 12)
        : clamp(this.fingerY - 40, 8, this.height - ORGANIZER_DRAG_HEIGHT - 12);
      dragTiltDeg = ORGANIZER_LOCAL_TILT_DEG * 0.6;
    } else {
      dragZIndex = 999;
      targetDragWidth = 128;
      targetDragX = clamp(this.fingerX + 42, ORGANIZER_LEFT_MARGIN, this.width - targetDragWidth - 10);
      targetDragY = clamp(this.fingerY - 54, 8, this.height - ORGANIZER_DRAG_HEIGHT - 12);
      dragTiltDeg = lerp(ORGANIZER_LOCAL_TILT_DEG * 0.4, ORGANIZER_LOCAL_TILT_DEG, z);
    }

    const dragAlpha = Math.min(1, alpha * 1.35);
    this.dragX += (targetDragX - this.dragX) * dragAlpha;
    this.dragY += (targetDragY - this.dragY) * dragAlpha;
    this.dragWidth += (targetDragWidth - this.dragWidth) * alpha;

    const focusFrame = nextHitFrames[focusRound];
    const tetherX1 = ORGANIZER_LEFT_MARGIN + colWidth + (z < 0.45 ? 10 * (1 - z * 2) : 0);
    const tetherY1 = focusFrame ? focusFrame.top + 14 : offsetY + rawFocusY;
    const showTether = !isSlipped && this.currentIntent.kind !== 'cluster' && this.dragX - tetherX1 > 8;

    const zone: OrganizerZone = this.targetZoom < 0.16 ? 'global' : (this.targetZoom < 0.78 ? 'transition' : 'local');

    return {
      zone,
      zoom: z,
      targetZoom: this.targetZoom,
      focusIndex: this.focusIndex,
      anchorIndex: this.anchorIndex,
      colWidth,
      xLocal: this.xLocal,
      xGlobal: this.xGlobal,
      cards,
      drag: {
        x: this.dragX,
        y: this.dragY,
        width: this.dragWidth,
        height: ORGANIZER_DRAG_HEIGHT,
        zIndex: dragZIndex,
        tiltDeg: dragTiltDeg,
        isSlipped,
        isCluster: this.currentIntent.kind === 'cluster'
      },
      tether: {
        visible: showTether,
        x1: tetherX1,
        y1: tetherY1,
        x2: this.dragX,
        y2: this.dragY + ORGANIZER_DRAG_HEIGHT * 0.45
      },
      intent: this.currentIntent,
      introProgress: this.introProgress
    };
  }
}
