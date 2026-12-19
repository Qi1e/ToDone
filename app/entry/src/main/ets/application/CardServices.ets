import { common } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { CardConfig, CardInstance, cardTypeFromFormName, legacyCardSeeds } from '../domain/CardConfig';
import { MatterStore } from '../store/MatterStore';
import { RdbCardPersistence } from '../store/RdbCardPersistence';
import { CardRefreshResult, refreshKnownCards } from '../widget/CardRefresh';

interface PublishedCard {
  formId: string;
  name: string;
  dimension: string;
}

export function dimensionLabel(value: number): string {
  if (value === formInfo.FormDimension.Dimension_2_2) return '2×2';
  if (value === formInfo.FormDimension.Dimension_2_4) return '2×4';
  if (value === formInfo.FormDimension.Dimension_4_4) return '4×4';
  return '';
}

// 卡片应用服务：管理卡片实例、旧数据迁移和全量刷新。
export class CardServices {
  private static instance?: CardServices;
  private context: common.UIAbilityContext | common.FormExtensionContext;
  private persistence: RdbCardPersistence;
  private initialized: boolean = false;

  private constructor(context: common.UIAbilityContext | common.FormExtensionContext) {
    this.context = context;
    this.persistence = new RdbCardPersistence(context);
  }

  static get(context: common.UIAbilityContext | common.FormExtensionContext): CardServices {
    if (!CardServices.instance) CardServices.instance = new CardServices(context);
    return CardServices.instance;
  }

  async init(): Promise<void> {
    if (this.initialized) return;
    await MatterStore.getInstance().init(this.context);
    await this.migrateLegacyCards();
    this.initialized = true;
  }

  private async migrateLegacyCards(): Promise<void> {
    if (await this.persistence.isLegacyMigrated()) return;
    const state = MatterStore.getInstance().readState();
    const seeds = legacyCardSeeds(state.cardFormIds, state.singleCardMatterId, state.summaryCardMatterIds);
    for (const seed of seeds) {
      await this.persistence.register(seed.formId, '', seed.cardType, seed.config);
    }
    await this.persistence.markLegacyMigrated();
  }

  private async published(): Promise<PublishedCard[] | undefined> {
    if (deviceInfo.sdkApiVersion >= 20) {
      try {
        const result: PublishedCard[] = [];
        for (const info of await formProvider.getPublishedRunningFormInfos()) {
          result.push({ formId: info.formId, name: info.formName, dimension: dimensionLabel(info.dimension) });
        }
        return result;
      } catch (error) {
        console.warn('ToDone 暂时无法读取系统卡片清单，使用已登记的卡片');
      }
    }
    return undefined;
  }

  // 系统清单可补齐早期仅记录 ID 的卡片。未返回的旧记录仍保留在库中。
  async list(): Promise<CardInstance[]> {
    const running = await this.published();
    const stored = await this.persistence.list();
    if (!running) return stored;
    const byId = new Map<string, CardInstance>();
    for (const entry of stored) byId.set(entry.formId, entry);
    const result: CardInstance[] = [];
    for (const info of running) {
      const card = byId.get(info.formId) ?? await this.ensureRegistered(info.formId, info.name, info.dimension);
      if (!card) continue;
      card.formName = info.name;
      card.cardType = cardTypeFromFormName(info.name);
      card.config.dimension = info.dimension || card.config.dimension;
      result.push(card);
    }
    return result.sort((a: CardInstance, b: CardInstance) => a.createdAt - b.createdAt || a.formId.localeCompare(b.formId));
  }

  get(formId: string): Promise<CardInstance | null> {
    return this.persistence.get(formId);
  }

  updateConfig(card: CardInstance, config: CardConfig): Promise<void> {
    return this.persistence.updateConfig(card.formId, config, card.revision);
  }

  remove(formId: string): Promise<void> {
    return this.persistence.remove(formId);
  }

  async ensureRegistered(formId: string, formName: string, dimension: string): Promise<CardInstance | null> {
    if (!formId) return null;
    const existing = await this.persistence.get(formId);
    if (existing) return existing;
    const config: CardConfig = { dimension, matterIds: [] };
    await this.persistence.register(formId, formName, cardTypeFromFormName(formName), config);
    return this.persistence.get(formId);
  }

  private refreshQueue: Promise<void> = Promise.resolve();

  refreshAll(store: MatterStore, first: string = ''): Promise<CardRefreshResult> {
    return this.refresh(store, undefined, first);
  }

  refresh(store: MatterStore, ids?: string[], first: string = ''): Promise<CardRefreshResult> {
    const work = this.refreshQueue.then(async (): Promise<CardRefreshResult> => {
      const running = await this.list();
      const cards = ids ? running.filter((card: CardInstance) => ids.includes(card.formId)) : running;
      const index = cards.findIndex((card: CardInstance) => card.formId === first);
      if (index > 0) cards.unshift(cards.splice(index, 1)[0]);
      return refreshKnownCards(store, cards);
    });
    this.refreshQueue = work.then((): void => {}, (): void => {});
    return work;
  }
}
