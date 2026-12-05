import { TimelineBlock, TimelineDeleteScope, TimelineEditScope, TimelineService, TimelineTag, compareTimelineIds } from '../contracts/TimelineService';
import { TimelineLoaded, TimelinePersistence, TimelineSnapshot } from '../contracts/TimelinePersistence';
import { DefaultTimelineService, copyTimelineBlock, copyTimelineTag } from './DefaultTimelineService';
import { StateStorage } from '../store/StateStorage';

// DefaultTimelineService 只依赖同步 StateStorage；这里用内存适配器把每次提交变成
// 「读最新快照 → 应用修改 → CAS 写回」，冲突时重放修改，保持与事项库一致的并发语义。
class MemoryStateStorage implements StateStorage {
  private text: string;

  constructor(text: string) {
    this.text = text;
  }

  read(): string {
    return this.text;
  }

  async write(snapshot: string): Promise<void> {
    this.text = snapshot;
  }
}

export class RdbTimelineService implements TimelineService {
  private persistence: TimelinePersistence;
  private clock: () => number;
  private snapshot: TimelineSnapshot;
  private pending: Promise<void> = Promise.resolve();

  constructor(persistence: TimelinePersistence, loaded: TimelineLoaded, clock: () => number = Date.now) {
    this.persistence = persistence;
    this.clock = clock;
    this.snapshot = loaded.snapshot;
  }

  list(): TimelineBlock[] {
    return this.snapshot.blocks.map(copyTimelineBlock).sort((a: TimelineBlock, b: TimelineBlock) =>
      a.startAt - b.startAt || a.endAt - b.endAt || compareTimelineIds(a.id, b.id));
  }

  listTags(): TimelineTag[] {
    const uses = new Map<string, number>();
    for (const block of this.snapshot.blocks) {
      if (block.tagId !== undefined) uses.set(block.tagId, (uses.get(block.tagId) ?? 0) + 1);
    }
    return this.snapshot.tags.map(copyTimelineTag).sort((a: TimelineTag, b: TimelineTag) =>
      (uses.get(b.id) ?? 0) - (uses.get(a.id) ?? 0));
  }

  async saveTag(tag: TimelineTag): Promise<void> {
    await this.mutate((service: DefaultTimelineService): Promise<void> => service.saveTag(tag));
  }

  async save(block: TimelineBlock, editing: boolean = false): Promise<void> {
    await this.mutate((service: DefaultTimelineService): Promise<void> => service.save(block, editing));
  }

  async saveOccurrence(draft: TimelineBlock, scope: TimelineEditScope,
    occurrenceStart: number): Promise<TimelineBlock> {
    return this.mutate((service: DefaultTimelineService): Promise<TimelineBlock> =>
      service.saveOccurrence(draft, scope, occurrenceStart));
  }

  async remove(id: string, scope: TimelineDeleteScope = TimelineDeleteScope.All,
    occurrenceStart?: number): Promise<void> {
    await this.mutate((service: DefaultTimelineService): Promise<void> => service.remove(id, scope, occurrenceStart));
  }

  private mutate<T>(operation: (service: DefaultTimelineService) => Promise<T>): Promise<T> {
    const run: Promise<T> = this.pending.then(async (): Promise<T> => {
      for (let attempt = 0; attempt < 8; attempt++) {
        const base = await this.persistence.read();
        const memory = new MemoryStateStorage(JSON.stringify({
          version: base.snapshot.version,
          blocks: base.snapshot.blocks,
          tags: base.snapshot.tags
        }));
        const service = new DefaultTimelineService(memory, this.clock);
        const result = await operation(service);
        const next = service.snapshot();
        if (await this.persistence.compareAndSwap(base.revision, next)) {
          this.snapshot = next;
          return result;
        }
      }
      throw new Error('TL-BUSY');
    });
    // 队列在一次写入失败后继续；调用方收到该次 operation 的真实结果。
    this.pending = run.then((): void => {}, (): void => {});
    return run;
  }
}
