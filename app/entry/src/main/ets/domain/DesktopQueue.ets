// 单张桌面卡片的待确认操作。每次只发送一条，收到对应回执后才发送下一条。
const RETRY_AFTER_MS: number = 2500;

export class DesktopQueue {
  command: string = '';
  operationId: string = '';
  queued: string[] = [];
  unconfirmed: boolean = false;
  private sentAt: number = 0;

  reset(): void {
    this.command = '';
    this.operationId = '';
    this.queued = [];
    this.unconfirmed = false;
  }

  overdue(now: number = Date.now()): boolean {
    return !!this.command && now - this.sentAt > RETRY_AFTER_MS;
  }

  // 返回 true 时，调用者需发送当前请求。重试保留原 ID，避免丢失回执造成重复计数。
  press(formId: string, command: string, repeatable: boolean, now: number = Date.now()): boolean {
    if (!formId || !command) return false;
    if (!this.command) {
      this.begin(formId, command, now);
      return true;
    }
    if (this.command === command && (this.unconfirmed || this.overdue(now))) {
      this.sentAt = now;
      return true;
    }
    if (this.unconfirmed) return false;
    // 计数保留每一次点击。勾选和每日打卡以目标状态去重。
    if (repeatable || (this.command !== command && !this.queued.includes(command))) {
      this.queued = this.queued.concat([command]);
    }
    return false;
  }

  acknowledge(formId: string, completed: string): boolean {
    if (!completed || completed !== this.operationId) return false;
    if (!this.queued.length) {
      this.reset();
      return false;
    }
    this.begin(formId, this.queued[0], Date.now());
    this.queued = this.queued.slice(1);
    return true;
  }

  private begin(formId: string, command: string, now: number): void {
    this.operationId = 'form:' + formId + ':' + now.toString(36) + ':' + Math.random().toString(36).slice(2);
    this.command = command;
    this.sentAt = now;
    this.unconfirmed = false;
  }
}
