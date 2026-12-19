import { Want } from '@kit.AbilityKit';
import { formInfo } from '@kit.FormKit';
import { router, UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

// 冷启动时 loadContent 完成不代表首页路由栈已经就绪，由 Index 首次显示时消费。
export class CardRoute {
  private static pending?: router.RouterOptions;

  static receive(want: Want): void {
    const params = want.parameters;
    CardRoute.pending = undefined;
    if (!params) return;
    const fromCard = params['source'] === 'desktop';
    const matterId = fromCard ? String(params['matterId'] ?? '') : '';
    const formId = String(params['formId'] ?? params[formInfo.FormParam.IDENTITY_KEY] ?? '');
    if (!matterId && !formId) return;
    CardRoute.pending = { url: matterId ? 'pages/MatterDetail' : 'pages/WidgetPreview',
      params: { matterId: matterId, formId: formId } };
  }

  static hasPending(): boolean {
    return !!CardRoute.pending;
  }

  static async open(context: UIContext): Promise<boolean> {
    const route = CardRoute.pending;
    if (!route) return false;
    CardRoute.pending = undefined;
    try {
      const navigator = context.getRouter();
      const current = navigator.getState();
      if (current.name === route.url.split('/')[1]) {
        await navigator.replaceUrl(route);
      } else {
        await navigator.pushUrl(route);
      }
      return true;
    } catch (error) {
      hilog.error(0x0000, 'ToDone', 'Desktop navigation failed');
      return false;
    }
  }
}
