import { CardInstance, CARD_TYPE_SINGLE, CARD_TYPE_SUMMARY } from '../domain/CardConfig';
import { desktopModel } from '../domain/DesktopCard';
import { MatterState } from '../domain/MatterState';
import { MatterStore } from '../store/MatterStore';

export interface CardPatch {
  saveError: string;
  listView?: string;
}

export interface CardBindingData {
  formId: string;
  single: string;
  summary: string;
  completedOperationId: string;
  saveError: string;
  listView: string;
  rejectedOperationId: string;
  revision: number;
  refresh: number;
}

export function createCardBindingData(store: MatterStore, card: CardInstance,
  state: MatterState = new MatterState(store.readState()), now: number = Date.now()): CardBindingData {
  const config = card.config;
  return {
    formId: card.formId,
    single: card.cardType === CARD_TYPE_SUMMARY ? '' : JSON.stringify(desktopModel(state, config, false, now)),
    summary: card.cardType === CARD_TYPE_SINGLE ? '' : JSON.stringify(desktopModel(state, config, true, now)),
    completedOperationId: store.completedFormOperation(card.formId),
    saveError: '',
    listView: '',
    rejectedOperationId: '',
    revision: card.revision,
    refresh: now
  };
}
