import { Want } from '@kit.AbilityKit';
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { CardServices, dimensionLabel } from '../application/CardServices';
import {
  CardInstance, cardContainsMatter, CARD_TYPE_LEGACY, CARD_TYPE_SINGLE, CARD_TYPE_SUMMARY
} from '../domain/CardConfig';
import { applyDesktopCommand, desktopListView } from '../domain/DesktopCard';
import { MatterState } from '../domain/MatterState';
import { MatterDataError, matterErrorMessage } from '../domain/MatterSnapshot';
import { AppState } from '../model/Types';
import { MatterStore } from '../store/MatterStore';
import { CardPatch, createCardBindingData } from '../widget/CardData';
import { deliverCard } from '../widget/CardRefresh';

interface CardEvent {
  reload?: string;
  listFor?: string;
  group?: string;
  refresh?: string;
  command?: string;
  operationId?: string;
  summary: string;
  revision: string;
}

export default class EntryFormAbility extends FormExtensionAbility {
  private store: MatterStore = MatterStore.getInstance();
  private queue: Promise<void> = Promise.resolve();

  onAddForm(want: Want): formBindingData.FormBindingData {
    const params = want.parameters;
    const id = String(params?.[formInfo.FormParam.IDENTITY_KEY] ?? '');
    const name = String(params?.[formInfo.FormParam.NAME_KEY] ?? '');
    const dimension = dimensionLabel(Number(params?.[formInfo.FormParam.DIMENSION_KEY]));
    this.enqueue(async (cards: CardServices): Promise<void> => {
      await cards.ensureRegistered(id, name, dimension);
      await this.synchronize(cards, id);
    });
    // 覆盖安装也会触发 onAddForm。读到实际配置之前不能把已绑定卡误报为未设置。
    return formBindingData.createFormBindingData({ formId: id });
  }

  onUpdateForm(formId: string): void {
    this.enqueue((cards: CardServices) => this.synchronize(cards, formId));
  }

  onFormEvent(formId: string, message: string): void {
    this.enqueue((cards: CardServices) => this.handleMessage(cards, formId, message), formId);
  }

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }

  onRemoveForm(formId: string): void {
    this.enqueue((cards: CardServices) => cards.remove(formId));
  }

  private enqueue(task: (cards: CardServices) => Promise<void>, source: string = ''): void {
    this.queue = this.queue.then(async (): Promise<void> => {
      const cards = CardServices.get(this.context);
      await cards.init();
      await task(cards);
    }).catch(async (): Promise<void> => {
      console.error('ToDone 桌面卡片同步未完成');
      if (!source) return;
      // 数据库或系统服务不可用时只更新提示，保留桌面已有的内容与待确认操作。
      const failure: CardPatch = { saveError: '尚未确认，请重试' };
      if (!await deliverCard(source, failure)) {
        console.error('ToDone 桌面卡片暂时无法接收回执');
      }
    });
  }

  private async synchronize(cards: CardServices, formId: string): Promise<void> {
    if (!formId) return;
    await this.store.reload();
    const running = await cards.list();
    const card = running.find((entry: CardInstance) => entry.formId === formId) ?? await cards.get(formId);
    if (card) await this.update(card);
  }

  private async handleMessage(cards: CardServices, formId: string, message: string): Promise<void> {
    const event = JSON.parse(message) as CardEvent;
    if (event.reload === '1') {
      await this.synchronize(cards, formId);
      return;
    }
    const running = await cards.list();
    const card = running.find((entry: CardInstance) => entry.formId === formId);
    if (!card) return;
    if (event.listFor) {
      await this.browse(card, event);
      return;
    }
    let changed: string;
    try {
      // transact 会在每次尝试中读取最新事项与回执。
      changed = await this.applyEvent(card, event);
    } catch (error) {
      const stale = error instanceof MatterDataError && (error.code === 'MAT-CARD' || error.code === 'MAT-OPERATION');
      if (stale) {
        await this.store.reload();
        await this.update(card, '内容有更新，请重新操作', event.operationId ?? '');
      } else {
        // 只推送失败提示，避免重建卡面后看不到待重试的那一组清单。
        const failure: CardPatch = { saveError: matterErrorMessage(error as Error) };
        if (!await deliverCard(formId, failure)) throw new Error('回执刷新失败');
      }
      return;
    }
    const related = running.filter((item: CardInstance) =>
      item.formId === formId || cardContainsMatter(item, changed)).map((item: CardInstance) => item.formId);
    const result = await cards.refresh(this.store, related, formId);
    if (result.failedIds?.includes(formId)) await this.synchronize(cards, formId);
  }

  private async browse(card: CardInstance, event: CardEvent): Promise<void> {
    await this.store.reload();
    const summary = event.summary === '1';
    const type = summary ? CARD_TYPE_SUMMARY : CARD_TYPE_SINGLE;
    if (Number(event.revision) === card.revision && (card.cardType === type || card.cardType === CARD_TYPE_LEGACY)) {
      const view = desktopListView(new MatterState(this.store.readState()), card.config, summary,
        event.listFor ?? '', Number(event.group), Number(event.refresh));
      if (view) {
        // 局部绑定只替换请求的那一行，不重置其他事项的翻页位置，也不产生保存回执。
        const data: CardPatch = { listView: JSON.stringify(view), saveError: '' };
        if (await deliverCard(card.formId, data)) return;
      }
    }
    await this.update(card);
  }

  private async applyEvent(card: CardInstance, event: CardEvent): Promise<string> {
    const command = event.command;
    const prefix = 'form:' + card.formId + ':';
    if (typeof event.operationId !== 'string' || !event.operationId.startsWith(prefix) ||
      typeof command !== 'string' || (event.summary !== '0' && event.summary !== '1') ||
      Number(event.revision) !== card.revision) {
      throw new MatterDataError('MAT-CARD', '配置已变化，请重新操作');
    }
    return this.store.transact({
      id: event.operationId, fingerprint: 'desktop:' + command
    }, (snapshot: AppState): string => {
      return applyDesktopCommand(snapshot, card, event.summary === '1', command);
    });
  }

  private async update(card: CardInstance, error: string = '', rejected: string = ''): Promise<void> {
    const data = createCardBindingData(this.store, card);
    data.saveError = error;
    data.rejectedOperationId = rejected;
    if (!await deliverCard(card.formId, data)) throw new Error('桌面卡片刷新失败');
  }
}
