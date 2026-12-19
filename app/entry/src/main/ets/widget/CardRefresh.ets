import { formBindingData, formProvider } from '@kit.FormKit';
import { MatterStore } from '../store/MatterStore';
import { CardInstance } from '../domain/CardConfig';
import { MatterState } from '../domain/MatterState';
import { CardBindingData, CardPatch, createCardBindingData } from './CardData';

export interface CardRefreshResult {
  requested: number;
  succeeded: number;
  failed: number;
  failedIds?: string[];
  message: string;
}

export async function deliverCard(formId: string, binding: CardBindingData | CardPatch): Promise<boolean> {
  try {
    await formProvider.updateForm(formId, formBindingData.createFormBindingData(binding));
    return true;
  } catch (error) {
    return false;
  }
}

export async function refreshKnownCards(store: MatterStore, cards: CardInstance[]): Promise<CardRefreshResult> {
  if (cards.length === 0) {
    return {
      requested: 0,
      succeeded: 0,
      failed: 0,
      message: '请先添加桌面卡片'
    };
  }

  // 同一次刷新共享事项快照、日期和对应回执。先构建完所有数据，再等待逐张更新。
  const state = new MatterState(store.readState());
  const now = Date.now();
  const pending: CardBindingData[] = [];
  const failedIds: string[] = [];
  for (const card of cards) {
    try {
      pending.push(createCardBindingData(store, card, state, now));
    } catch (error) {
      failedIds.push(card.formId);
    }
  }
  for (const binding of pending) {
    if (!await deliverCard(binding.formId, binding)) failedIds.push(binding.formId);
  }

  const failed = failedIds.length;
  const succeeded = cards.length - failed;
  return {
    requested: cards.length,
    succeeded, failed, failedIds,
    message: failed === 0 ? `已刷新 ${succeeded} 张桌面卡片` : `已刷新 ${succeeded} 张，${failed} 张失败`
  };
}
