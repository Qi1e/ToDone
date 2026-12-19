import { CardConfig, CardInstance } from '../domain/CardConfig';

// 卡片只存配置，不存渲染文字；matterId 是软引用，渲染时校验有效性。
export interface CardRepository {
  list(): Promise<CardInstance[]>;
  get(formId: string): Promise<CardInstance | null>;
  register(formId: string, formName: string, cardType: string, config: CardConfig): Promise<void>;
  updateConfig(formId: string, config: CardConfig, expectedRevision: number): Promise<void>;
  remove(formId: string): Promise<void>;
}
