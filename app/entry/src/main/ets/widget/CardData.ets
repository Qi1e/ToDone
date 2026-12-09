import { Matter } from '../model/Types';
import { MatterStore } from '../store/MatterStore';

export interface SingleCardBindingData {
  formId: string;
  formDimension: string;
  completedOperationId: string;
  saveError: string;
  title: string;
  primary: string;
  secondary: string;
  quickActionLabel: string;
  quickActionType: string;
  matterId: string;
  clusterColor: string;
}

export interface SummaryCardBindingData {
  formDimension: string;
  saveError: string;
  summaryTitle: string;
  summaryPrimary: string;
  firstTitle: string;
  firstPrimary: string;
  firstColor: string;
  secondTitle: string;
  secondPrimary: string;
  secondColor: string;
  thirdTitle: string;
  thirdPrimary: string;
  thirdColor: string;
}

export interface LegacyCardBindingData extends SingleCardBindingData {
  summaryTitle: string;
  summaryPrimary: string;
  firstTitle: string;
  firstPrimary: string;
  firstColor: string;
  secondTitle: string;
  secondPrimary: string;
  secondColor: string;
  thirdTitle: string;
  thirdPrimary: string;
  thirdColor: string;
}

export function createCardBindingData(store: MatterStore, formId: string = '', dimension: string = '',
  formName: string = ''): SingleCardBindingData | SummaryCardBindingData | LegacyCardBindingData {
  if (formName === 'summary_card') {
    return createSummaryCardBindingData(store, formId, dimension);
  }
  if (formName === 'single_matter_card') {
    return createSingleCardBindingData(store, formId, dimension);
  }
  return createLegacyCardBindingData(store, formId, dimension);
}

export function createSingleCardBindingData(store: MatterStore, formId: string = '',
  dimension: string = ''): SingleCardBindingData {
  const primaryMatter = store.cardSingleMatter(formId);
  const formDimension = dimension.length > 0 ? dimension : store.cardFormDimension(formId);
  const title = primaryMatter ? primaryMatter.title : '事项';
  const matterId = primaryMatter ? primaryMatter.id : '';
  const primary = primaryMatter ? store.cardPrimaryText(primaryMatter) : '暂无事项';
  const secondary = primaryMatter ? store.cardSecondaryText(primaryMatter) : '打开 App 创建事项';
  const color = primaryMatter ? store.clusterColor(primaryMatter.clusterId) : '';
  const quickActionLabel = primaryMatter ? store.cardQuickActionLabel(primaryMatter) : '打开';
  const quickActionType = primaryMatter ? store.cardQuickActionType(primaryMatter) : 'open';

  return {
    formId,
    formDimension,
    completedOperationId: store.completedFormOperation(formId),
    saveError: '',
    title,
    primary,
    secondary,
    quickActionLabel,
    quickActionType,
    matterId,
    clusterColor: color
  };
}

export function createSummaryCardBindingData(store: MatterStore, formId: string = '',
  dimension: string = ''): SummaryCardBindingData {
  const summaryMatters = store.cardSummaryMatters(formId);
  const formDimension = dimension.length > 0 ? dimension : store.cardFormDimension(formId);
  const titleAt = (index: number): string => index < summaryMatters.length ? summaryMatters[index].title : '';
  const primaryAt = (index: number): string =>
    index < summaryMatters.length ? store.cardPrimaryText(summaryMatters[index]) : '';
  const colorAt = (index: number): string =>
    index < summaryMatters.length ? store.clusterColor(summaryMatters[index].clusterId) : '';

  return {
    formDimension,
    saveError: '',
    summaryTitle: '事项汇总',
    summaryPrimary: summaryMatters.length > 0 ? `${summaryMatters.length} 个显示事项` : '暂无事项',
    firstTitle: titleAt(0),
    firstPrimary: primaryAt(0),
    firstColor: colorAt(0),
    secondTitle: titleAt(1),
    secondPrimary: primaryAt(1),
    secondColor: colorAt(1),
    thirdTitle: titleAt(2),
    thirdPrimary: primaryAt(2),
    thirdColor: colorAt(2)
  };
}

export function createLegacyCardBindingData(store: MatterStore, formId: string = '',
  dimension: string = ''): LegacyCardBindingData {
  const single = createSingleCardBindingData(store, formId, dimension);
  const summary = createSummaryCardBindingData(store, formId, dimension);
  return {
    formId: single.formId,
    formDimension: single.formDimension,
    completedOperationId: single.completedOperationId,
    saveError: single.saveError,
    title: single.title,
    primary: single.primary,
    secondary: single.secondary,
    quickActionLabel: single.quickActionLabel,
    quickActionType: single.quickActionType,
    matterId: single.matterId,
    clusterColor: single.clusterColor,
    summaryTitle: summary.summaryTitle,
    summaryPrimary: summary.summaryPrimary,
    firstTitle: summary.firstTitle,
    firstPrimary: summary.firstPrimary,
    firstColor: summary.firstColor,
    secondTitle: summary.secondTitle,
    secondPrimary: summary.secondPrimary,
    secondColor: summary.secondColor,
    thirdTitle: summary.thirdTitle,
    thirdPrimary: summary.thirdPrimary,
    thirdColor: summary.thirdColor
  };
}
