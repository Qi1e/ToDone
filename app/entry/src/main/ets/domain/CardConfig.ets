// 卡片配置：与设备无关的纯数据与迁移规则，便于在可移植测试中校验。
export interface CardConfig {
  matterId?: string;
  matterIds?: string[];
}

export interface CardInstance {
  formId: string;
  formName: string;
  cardType: string;
  config: CardConfig;
  revision: number;
  createdAt: number;
  updatedAt: number;
}

export interface LegacyCardSeed {
  formId: string;
  cardType: string;
  config: CardConfig;
}

export const CARD_TYPE_SINGLE: string = 'single';
export const CARD_TYPE_SUMMARY: string = 'summary';
export const CARD_TYPE_LEGACY: string = 'legacy';

export function cardTypeFromFormName(formName: string): string {
  if (formName === 'summary_card') return CARD_TYPE_SUMMARY;
  if (formName === 'single_matter_card') return CARD_TYPE_SINGLE;
  return CARD_TYPE_LEGACY;
}

export function parseCardConfig(raw: string): CardConfig {
  if (!raw) return {};
  try {
    const parsed = JSON.parse(raw) as CardConfig;
    const config: CardConfig = {};
    if (typeof parsed.matterId === 'string' && parsed.matterId.length > 0) {
      config.matterId = parsed.matterId;
    }
    if (Array.isArray(parsed.matterIds)) {
      const ids = parsed.matterIds.filter((id: string) => typeof id === 'string' && id.length > 0);
      config.matterIds = ids.slice(0, 3);
    }
    return config;
  } catch (error) {
    return {};
  }
}

export function serializeCardConfig(config: CardConfig): string {
  return JSON.stringify(config);
}

export function toggleMatterId(ids: string[], id: string, max: number = 3): string[] {
  const next = ids.slice();
  const index = next.indexOf(id);
  if (index >= 0) {
    next.splice(index, 1);
  } else {
    if (next.length >= max) next.shift();
    next.push(id);
  }
  return next;
}

// 旧 AppState 的 cardFormIds 没有卡片类型信息，统一按 legacy 迁移并带上当时的全局选择。
export function legacyCardSeeds(formIds: string[], singleMatterId: string, summaryMatterIds: string[]): LegacyCardSeed[] {
  const config: CardConfig = {};
  if (singleMatterId.length > 0) config.matterId = singleMatterId;
  if (summaryMatterIds.length > 0) config.matterIds = summaryMatterIds.slice(0, 3);
  return formIds.map((formId: string): LegacyCardSeed => {
    const seed: LegacyCardSeed = { formId: formId, cardType: CARD_TYPE_LEGACY, config: config };
    return seed;
  });
}
