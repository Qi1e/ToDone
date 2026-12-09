import { TimelineTag } from '../contracts/TimelineService';
import { AppState, ChecklistItem, Cluster, CounterEntry, EventRecordEntry, Matter,
  ModuleInstance, ModuleType } from '../model/Types';

// 事项主实体拆表后的行结构。模块的启用/停用与顺序单独存，避免把数组再塞回 JSON。
export interface MatterRecord {
  id: string;
  title: string;
  description?: string;
  createdAt: number;
  updatedAt: number;
  archived: boolean;
  orderIndex: number;
  clusterId?: string;
  lastEditorToken?: string;
}

export interface MatterModuleRecord {
  id: string;
  matterId: string;
  moduleType: string;
  configJson: string;
  name?: string;
  enabled: boolean;
  orderIndex: number;
  createdAt: number;
  updatedAt: number;
}

export interface MatterRelations {
  clusters: Cluster[];
  matters: MatterRecord[];
  modules: MatterModuleRecord[];
  checklistItems: ChecklistItem[];
  eventRecords: EventRecordEntry[];
  counterEntries: CounterEntry[];
}

export interface MatterRemainder {
  singleCardMatterId: string;
  summaryCardMatterIds: string[];
  cardFormIds: string[];
  tags?: TimelineTag[];
  timelineImported?: boolean;
}

export interface RelationChange<T> {
  insert: T[];
  update: T[];
  deleteIds: string[];
}

export interface MatterRelationChanges {
  clusters: RelationChange<Cluster>;
  matters: RelationChange<MatterRecord>;
  modules: RelationChange<MatterModuleRecord>;
  checklistItems: RelationChange<ChecklistItem>;
  eventRecords: RelationChange<EventRecordEntry>;
  counterEntries: RelationChange<CounterEntry>;
}

function moduleRecord(module: ModuleInstance, enabled: boolean, orderIndex: number): MatterModuleRecord {
  return {
    id: module.id,
    matterId: module.matterId ?? '',
    moduleType: String(module.moduleType ?? ''),
    configJson: module.configJson ?? '{}',
    name: module.name,
    enabled: enabled,
    orderIndex: orderIndex,
    createdAt: module.createdAt ?? 0,
    updatedAt: module.updatedAt ?? 0
  };
}

interface IdentifiedRecord {
  id: string;
}

// 旧存档可能缺时间戳/顺序，迁移时补默认值，避免 NOT NULL 约束静默丢行。
export function uniqueIdCount<T extends IdentifiedRecord>(items: T[]): number {
  const ids: string[] = [];
  for (let index = 0; index < items.length; index++) {
    if (ids.indexOf(items[index].id) < 0) ids.push(items[index].id);
  }
  return ids.length;
}

function moduleInstance(record: MatterModuleRecord): ModuleInstance {
  return {
    id: record.id,
    matterId: record.matterId,
    moduleType: record.moduleType as ModuleType,
    configJson: record.configJson,
    name: record.name,
    createdAt: record.createdAt,
    updatedAt: record.updatedAt
  };
}

export function splitMatterRelations(state: AppState): MatterRelations {
  const clusters: Cluster[] = [];
  for (let index = 0; index < state.clusters.length; index++) {
    const cluster = state.clusters[index];
    clusters.push({
      id: cluster.id,
      color: cluster.color ?? '#8A8A8A',
      createdAt: cluster.createdAt ?? 0,
      updatedAt: cluster.updatedAt ?? 0
    });
  }
  const matters: MatterRecord[] = [];
  const modules: MatterModuleRecord[] = [];
  for (let matterIndex = 0; matterIndex < state.matters.length; matterIndex++) {
    const matter = state.matters[matterIndex];
    matters.push({
      id: matter.id,
      title: matter.title ?? '',
      description: matter.description,
      createdAt: matter.createdAt ?? 0,
      updatedAt: matter.updatedAt ?? 0,
      archived: matter.archived ?? false,
      orderIndex: matter.orderIndex ?? matterIndex,
      clusterId: matter.clusterId,
      lastEditorToken: matter.lastEditorToken
    });
    for (let index = 0; index < matter.enabledModules.length; index++) {
      modules.push(moduleRecord(matter.enabledModules[index], true, index));
    }
    const disabled = matter.disabledModules ?? [];
    for (let index = 0; index < disabled.length; index++) {
      modules.push(moduleRecord(disabled[index], false, index));
    }
  }
  const checklistItems: ChecklistItem[] = [];
  for (let index = 0; index < state.checklistItems.length; index++) {
    const item = state.checklistItems[index];
    checklistItems.push({
      id: item.id,
      matterId: item.matterId ?? '',
      title: item.title ?? '',
      completed: item.completed ?? false,
      entryType: item.entryType,
      targetMatterId: item.targetMatterId,
      orderIndex: item.orderIndex ?? index,
      createdAt: item.createdAt ?? 0,
      updatedAt: item.updatedAt ?? 0
    });
  }
  return {
    clusters: clusters,
    matters: matters,
    modules: modules,
    checklistItems: checklistItems,
    eventRecords: state.eventRecords,
    counterEntries: state.counterEntries
  };
}

export function splitMatterRemainder(state: AppState): MatterRemainder {
  return {
    singleCardMatterId: state.singleCardMatterId,
    summaryCardMatterIds: state.summaryCardMatterIds,
    cardFormIds: state.cardFormIds,
    tags: state.tags,
    timelineImported: state.timelineImported
  };
}

export function remainderToState(remainder: MatterRemainder): AppState {
  return {
    matters: [],
    clusters: [],
    eventRecords: [],
    counterEntries: [],
    checklistItems: [],
    singleCardMatterId: remainder.singleCardMatterId,
    summaryCardMatterIds: remainder.summaryCardMatterIds,
    cardFormIds: remainder.cardFormIds,
    tags: remainder.tags,
    timelineImported: remainder.timelineImported
  };
}

export function mergeMatterState(remainder: MatterRemainder, relations: MatterRelations): AppState {
  const grouped = new Map<string, MatterModuleRecord[]>();
  for (let index = 0; index < relations.modules.length; index++) {
    const module = relations.modules[index];
    const list = grouped.get(module.matterId) ?? [];
    list.push(module);
    grouped.set(module.matterId, list);
  }
  const matters: Matter[] = [];
  for (let index = 0; index < relations.matters.length; index++) {
    const record = relations.matters[index];
    const modules = grouped.get(record.id) ?? [];
    modules.sort((left: MatterModuleRecord, right: MatterModuleRecord) => left.orderIndex - right.orderIndex);
    const enabled: ModuleInstance[] = [];
    const disabled: ModuleInstance[] = [];
    for (let moduleIndex = 0; moduleIndex < modules.length; moduleIndex++) {
      const module = modules[moduleIndex];
      if (module.enabled) {
        enabled.push(moduleInstance(module));
      } else {
        disabled.push(moduleInstance(module));
      }
    }
    matters.push({
      id: record.id,
      title: record.title,
      description: record.description,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      archived: record.archived,
      orderIndex: record.orderIndex,
      clusterId: record.clusterId,
      lastEditorToken: record.lastEditorToken,
      enabledModules: enabled,
      disabledModules: disabled.length > 0 ? disabled : undefined
    });
  }
  return {
    matters: matters,
    clusters: relations.clusters,
    eventRecords: relations.eventRecords,
    counterEntries: relations.counterEntries,
    checklistItems: relations.checklistItems,
    singleCardMatterId: remainder.singleCardMatterId,
    summaryCardMatterIds: remainder.summaryCardMatterIds,
    cardFormIds: remainder.cardFormIds,
    tags: remainder.tags,
    timelineImported: remainder.timelineImported
  };
}

function diffRecords<T extends IdentifiedRecord>(previous: T[], next: T[]): RelationChange<T> {
  const previousById = new Map<string, T>();
  for (let index = 0; index < previous.length; index++) {
    previousById.set(previous[index].id, previous[index]);
  }
  const nextIds = new Set<string>();
  const insert: T[] = [];
  const update: T[] = [];
  for (let index = 0; index < next.length; index++) {
    const row = next[index];
    nextIds.add(row.id);
    const old = previousById.get(row.id);
    if (!old) {
      insert.push(row);
    } else if (JSON.stringify(old) !== JSON.stringify(row)) {
      update.push(row);
    }
  }
  const deleteIds: string[] = [];
  for (let index = 0; index < previous.length; index++) {
    if (!nextIds.has(previous[index].id)) deleteIds.push(previous[index].id);
  }
  return { insert: insert, update: update, deleteIds: deleteIds };
}

export function diffMatterRelations(previous: MatterRelations, next: MatterRelations): MatterRelationChanges {
  return {
    clusters: diffRecords<Cluster>(previous.clusters, next.clusters),
    matters: diffRecords<MatterRecord>(previous.matters, next.matters),
    modules: diffRecords<MatterModuleRecord>(previous.modules, next.modules),
    checklistItems: diffRecords<ChecklistItem>(previous.checklistItems, next.checklistItems),
    eventRecords: diffRecords<EventRecordEntry>(previous.eventRecords, next.eventRecords),
    counterEntries: diffRecords<CounterEntry>(previous.counterEntries, next.counterEntries)
  };
}
