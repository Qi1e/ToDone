import { formBindingData, formProvider } from '@kit.FormKit';
import { MatterStore } from '../store/MatterStore';
import { CardInstance } from '../domain/CardConfig';
import { createCardBindingData } from './CardData';

export interface CardRefreshResult {
  requested: number;
  succeeded: number;
  failed: number;
  message: string;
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

  let succeeded = 0;
  let failed = 0;
  for (const card of cards) {
    try {
      const data = formBindingData.createFormBindingData(createCardBindingData(store, card.formId, card));
      await formProvider.updateForm(card.formId, data);
      succeeded++;
    } catch (error) {
      failed++;
    }
  }

  return {
    requested: cards.length,
    succeeded: succeeded,
    failed: failed,
    message: failed === 0 ? `已刷新 ${succeeded} 张桌面卡片` : `已刷新 ${succeeded} 张，${failed} 张失败`
  };
}
