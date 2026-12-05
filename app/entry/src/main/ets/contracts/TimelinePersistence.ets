import { TimelineBlock, TimelineTag } from './TimelineService';

// 时间线快照与事项快照相互独立：各自维护 revision，互不阻塞。
export interface TimelineSnapshot {
  version: number;
  blocks: TimelineBlock[];
  tags: TimelineTag[];
}

export interface TimelineLoaded {
  revision: number;
  snapshot: TimelineSnapshot;
}

export interface TimelinePersistence {
  read(): Promise<TimelineLoaded>;
  compareAndSwap(expectedRevision: number, next: TimelineSnapshot): Promise<boolean>;
}
