import { DesktopFace } from '../components/Cards';
import { DesktopModel } from '../domain/DesktopCard';
import { DesktopQueue } from '../domain/DesktopQueue';

@Component
export struct DesktopForm {
  @Prop formId: string;
  @Prop @Watch('clearPending') revision: number;
  @Prop @Watch('observeRefresh') refresh: number;
  @Prop payload: string;
  @Prop listView: string;
  @Prop summary: boolean;
  @Prop @Watch('acknowledge') completed: string;
  @Prop @Watch('reject') rejected: string;
  @Prop @Watch('observeError') error: string;
  @State private actions: DesktopQueue = new DesktopQueue();

  aboutToAppear(): void {
    if (this.formId && (!this.revision || !this.payload)) {
      postCardAction(this, { action: 'message', params: { reload: '1' } });
    }
  }

  private observeRefresh(): void {
    if (this.actions.overdue()) this.actions.unconfirmed = true;
  }

  private observeError(): void {
    if (this.actions.command && this.error) this.actions.unconfirmed = true;
  }

  private model(): DesktopModel {
    // 桌面升级会先恢复旧版本的渲染缓存，再收到提供方推送的新数据。
    if (this.payload) {
      try {
        const data = JSON.parse(this.payload) as DesktopModel;
        if (data && data.weekdays && Array.isArray(data.rows)) return data;
      } catch (error) {
        console.warn('ToDone 无法读取桌面缓存，等待刷新');
      }
    }
    return { dimension: '', rows: [], date: '', weekdays: '', empty: '正在读取事项' };
  }

  private clearPending(): void {
    this.actions.reset();
  }

  private reject(): void {
    if (this.rejected && this.rejected === this.actions.operationId) this.actions.reset();
  }

  private acknowledge(): void {
    if (this.actions.acknowledge(this.formId, this.completed)) this.send();
  }

  private post(command: string, repeatable: boolean): void {
    if (this.actions.press(this.formId, command, repeatable)) this.send();
  }

  private send(): void {
    postCardAction(this, {
      action: 'message',
      params: { operationId: this.actions.operationId, command: this.actions.command, summary: this.summary ? '1' : '0',
        revision: String(this.revision) }
    });
  }

  build() {
    DesktopFace({ model: this.model(), refresh: this.refresh, summary: this.summary, listView: this.listView,
      browse: (id: string, group: number) => {
        postCardAction(this, { action: 'message', params: {
          listFor: id, group: String(group), refresh: String(this.refresh),
          summary: this.summary ? '1' : '0', revision: String(this.revision)
        } });
      },
      pending: this.actions.command, queued: this.actions.queued, retry: this.actions.unconfirmed, error: this.error,
      send: (command: string, repeatable: boolean) => this.post(command, repeatable),
      open: (id: string) => {
        postCardAction(this, { action: 'router', abilityName: 'EntryAbility',
          params: { source: 'desktop', matterId: id, formId: this.formId } });
      }
    })
  }
}
