import { common } from '@kit.AbilityKit';
import { MatterService } from '../contracts/MatterService';
import { DefaultMatterService } from '../domain/DefaultMatterService';
import { MatterStore } from '../store/MatterStore';
import { CardRefreshResult } from '../widget/CardRefresh';
import { CardServices } from './CardServices';

export class MatterServices {
  private static service: MatterService = new DefaultMatterService(MatterStore.getInstance());
  private static previewMode: boolean = false;
  private static context?: common.UIAbilityContext;

  static async initialize(context: common.UIAbilityContext): Promise<void> {
    MatterServices.context = context;
    if (!MatterServices.previewMode) await MatterStore.getInstance().init(context);
  }

  static getService(): MatterService {
    return MatterServices.service;
  }

  // 仅用于本地预览；必须在页面创建前注入，提交时保持真实实现为默认值。
  static setForPreview(service: MatterService): void {
    MatterServices.service = service;
    MatterServices.previewMode = true;
  }

  static isPreview(): boolean {
    return MatterServices.previewMode;
  }

  static clusterColor(clusterId?: string): string {
    if (!clusterId || MatterServices.previewMode) {
      return '';
    }
    return MatterStore.getInstance().clusterColor(clusterId);
  }

  static async requestCardRefresh(completedAction?: string): Promise<CardRefreshResult> {
    if (MatterServices.previewMode) {
      return { requested: 0, succeeded: 0, failed: 0, message: '预览数据仅保存在内存中' };
    }
    if (!MatterServices.context) {
      return { requested: 0, succeeded: 0, failed: 0, message: '卡片刷新请求未完成，请稍后重试' };
    }
    try {
      const cards = CardServices.get(MatterServices.context);
      await cards.init();
      const result = await cards.refreshAll(MatterStore.getInstance());
      return completedAction ? {
        requested: result.requested,
        succeeded: result.succeeded,
        failed: result.failed,
        message: result.failed ? completedAction + '，' + result.failed + ' 张卡片刷新失败' : completedAction
      } : result;
    } catch (error) {
      return {
        requested: 0,
        succeeded: 0,
        failed: 0,
        message: completedAction ? completedAction + '，桌面卡片刷新待重试' : '卡片刷新请求未完成，请稍后重试'
      };
    }
  }
}
