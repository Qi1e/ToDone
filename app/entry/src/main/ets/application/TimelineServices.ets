import { timelineReadCode } from '../domain/TimelineReadError';
import { common } from '@kit.AbilityKit';
import { TimelineService } from '../contracts/TimelineService';
import { RdbTimelineService } from '../domain/RdbTimelineService';
import { RdbTimelinePersistence } from '../store/RdbTimelinePersistence';

export class TimelineServices {
  private static service?: TimelineService;
  private static loading?: Promise<TimelineService>;

  static async getAsync(context: common.UIAbilityContext): Promise<TimelineService> {
    if (TimelineServices.service !== undefined) return TimelineServices.service;
    if (TimelineServices.loading !== undefined) return TimelineServices.loading;
    const pending = TimelineServices.create(context);
    TimelineServices.loading = pending;
    return pending;
  }

  private static async create(context: common.UIAbilityContext): Promise<TimelineService> {
    try {
      const persistence = new RdbTimelinePersistence(context);
      await persistence.open();
      const loaded = await persistence.read();
      const service = new RdbTimelineService(persistence, loaded);
      TimelineServices.service = service;
      return service;
    } catch (error) {
      TimelineServices.loading = undefined;
      throw new Error(timelineReadCode(error as Error, 'OPEN'));
    }
  }
}
