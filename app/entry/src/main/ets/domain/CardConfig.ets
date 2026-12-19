// 卡片配置：与设备无关的纯数据与迁移规则，便于在可移植测试中校验。
export type CardField = 'count' | 'list' | 'time' | 'note';
export type FieldPlacement = 'primary' | 'secondary' | 'hidden';

export interface CardPreference {
  matterId: string;
  primary: CardField[];
  secondary: CardField[];
}

export interface CardConfig {
  matterId?: string;
  matterIds?: string[];
  dimension?: string;
  preferences?: CardPreference[];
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

export function cardContainsMatter(card: CardInstance, matterId: string): boolean {
  if (!matterId) return false;
  const single = card.cardType !== CARD_TYPE_SUMMARY && card.config.matterId === matterId;
  const summary = card.cardType !== CARD_TYPE_SINGLE && card.config.matterIds?.includes(matterId);
  return single || !!summary;
}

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
      config.matterIds = uniqueCardIds(parsed.matterIds);
    }
    if (typeof parsed.dimension === 'string' && ['2×2', '2×4', '4×4'].includes(parsed.dimension)) {
      config.dimension = parsed.dimension;
    }
    if (Array.isArray(parsed.preferences)) {
      const targets = (config.matterIds ?? []).concat([config.matterId ?? '']);
      const preferences: CardPreference[] = [];
      for (const pref of parsed.preferences) {
        if (!pref || !pref.matterId || !targets.includes(pref.matterId) ||
          preferences.some((item: CardPreference) => item.matterId === pref.matterId) ||
          !Array.isArray(pref.primary) || !Array.isArray(pref.secondary)) continue;
        const primary = validFields(pref.primary).slice(0, 3);
        const secondary = validFields(pref.secondary).filter((field: CardField) => !primary.includes(field));
        preferences.push({ matterId: pref.matterId, primary, secondary });
      }
      config.preferences = preferences;
    }
    return config;
  } catch (error) {
    return {};
  }
}

function uniqueCardIds(ids: string[]): string[] {
  return Array.from(new Set(ids.filter((id: string) => typeof id === 'string' && !!id))).slice(0, 3);
}

function validFields(fields: CardField[]): CardField[] {
  return Array.from(new Set(fields.filter((field: CardField) => ['count', 'list', 'time', 'note'].includes(field))));
}

export function cardPreference(config: CardConfig, id: string, available: CardField[], summary: boolean): CardPreference {
  const saved = config.preferences?.find((item: CardPreference) => item.matterId === id);
  if (saved) {
    return {
      matterId: id,
      primary: saved.primary.filter((field: CardField) => available.includes(field)).slice(0, summary ? 3 : 2),
      secondary: summary ? saved.secondary.filter((field: CardField) => available.includes(field)) : []
    };
  }
  const twoActions = available[0] === 'count' && available[1] === 'list';
  const expanded = config.dimension === '4×4' && (config.matterIds?.length ?? 0) <= 2;
  const primary = available.slice(0, summary && !expanded && !twoActions ? 1 : 2);
  return { matterId: id, primary, secondary: summary ? available.slice(primary.length) : [] };
}

export function withSelection(config: CardConfig, ids: string[], summary: boolean): CardConfig {
  const next: CardConfig = { dimension: config.dimension, matterId: config.matterId, matterIds: config.matterIds };
  if (summary) next.matterIds = uniqueCardIds(ids);
  else next.matterId = ids[0];
  next.preferences = config.preferences?.filter((pref: CardPreference) => ids.includes(pref.matterId));
  return next;
}

export function withPreference(config: CardConfig, id: string, pref?: CardPreference): CardConfig {
  const preferences = (config.preferences ?? []).filter((item: CardPreference) => item.matterId !== id);
  if (pref) preferences.push(pref);
  return { dimension: config.dimension, matterId: config.matterId, matterIds: config.matterIds, preferences };
}

export function moveField(pref: CardPreference, field: CardField, target: FieldPlacement,
  summary: boolean): CardPreference | undefined {
  const primary = pref.primary.filter((key: CardField) => key !== field);
  const secondary = pref.secondary.filter((key: CardField) => key !== field);
  if (target === 'primary') {
    if (primary.length >= (summary ? 3 : 2)) return undefined;
    primary.push(field);
  } else if (target === 'secondary' && summary) {
    secondary.push(field);
  }
  return { matterId: pref.matterId, primary, secondary };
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
