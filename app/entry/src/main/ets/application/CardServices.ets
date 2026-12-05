import { common } from '@kit.AbilityKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { CardConfig, CardInstance, cardTypeFromFormName, legacyCardSeeds, toggleMatterId } from '../domain/CardConfig';
import { MatterStore } from '../store/MatterStore';
import { RdbCardPersistence } from '../store/RdbCardPersistence';
import { createCardBindingData } from '../widget/CardData';

export interface CardRefreshSummary {
  requested: number;
  succeeded: number;
  failed: number;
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

  list(): Promise<CardInstance[]> {
    return this.persistence.list();
  }

  get(formId: string): Promise<CardInstance | null> {
    return this.persistence.get(formId);
  }

  register(formId: string, formName: string, cardType: string, config: CardConfig): Promise<void> {
    return this.persistence.register(formId, formName, cardType, config);
  }

  updateConfig(formId: string, config: CardConfig): Promise<void> {
    return this.persistence.updateConfig(formId, config);
  }

  remove(formId: string): Promise<void> {
    return this.persistence.remove(formId);
  }

  // 新卡首次注册：已存在则返回原记录，不覆盖已有配置；新卡继承当前全局选择。
  async ensureRegistered(formId: string, formName: string): Promise<CardInstance | null> {
    const existing = await this.persistence.get(formId);
    if (existing) return existing;
    const state = MatterStore.getInstance().readState();
    const config: CardConfig = {};
    if (state.singleCardMatterId) config.matterId = state.singleCardMatterId;
    if (state.summaryCardMatterIds.length > 0) config.matterIds = state.summaryCardMatterIds.slice(0, 3);
    await this.persistence.register(formId, formName, cardTypeFromFormName(formName), config);
    return this.persistence.get(formId);
  }

  // 设置页是全局选择：批量更新所有单卡/兼容卡的绑定事项；返回更新数量。
  async setSingleMatter(matterId: string): Promise<number> {
    const cards = await this.persistence.list();
    let updated = 0;
    for (const card of cards) {
      if (card.cardType === 'single' || card.cardType === 'legacy') {
        const config: CardConfig = { matterId: matterId };
        if (card.config.matterIds) config.matterIds = card.config.matterIds;
        await this.persistence.updateConfig(card.formId, config);
        updated++;
      }
    }
    return updated;
  }

  async toggleSummaryMatter(matterId: string): Promise<number> {
    const cards = await this.persistence.list();
    let updated = 0;
    for (const card of cards) {
      if (card.cardType === 'summary' || card.cardType === 'legacy') {
        const current = card.config.matterIds ? card.config.matterIds : [];
        const config: CardConfig = {};
        if (card.config.matterId) config.matterId = card.config.matterId;
        config.matterIds = toggleMatterId(current, matterId, 3);
        await this.persistence.updateConfig(card.formId, config);
        updated++;
      }
    }
    return updated;
  }

  async refreshAll(store: MatterStore): Promise<CardRefreshSummary> {
    const cards = await this.persistence.list();
    let succeeded = 0;
    let failed = 0;
    for (const card of cards) {
      try {
        const data = createCardBindingData(store, card.formId, card);
        await formProvider.updateForm(card.formId, formBindingData.createFormBindingData(data));
        succeeded++;
      } catch (error) {
        failed++;
      }
    }
    return { requested: cards.length, succeeded: succeeded, failed: failed };
  }
}
