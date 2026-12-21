# 3NF 迁移计划

目标：把事项存储从「单行 JSON 快照」逐步演进到 **3NF 关系表**，同时保住现有跨进程原子提交与幂等能力。本文只记录计划与阶段边界，具体实现结构以代码为准。

当前存储事实见 [数据模型](data-model.md)；构建与验证命令见 [开发与验证](development.md)；进度与阻塞见 [TODO](../TODO.md)。

> 2026-12-09 合并 `feat/unify-matter-creation` 后，时间线主数据由 `Matter` 投影，`timeline_*` 表不再承接新写入；`MatterStore.init` 会把表中旧时间线导入事项并置位 `timelineImported`。本文阶段 5 仍保留为历史迁移路径。

## 现状

- 事项主数据在 RDB `todone_matter.db`：`matter_meta(id=1, revision)` 作为提交闸门，`matter_payload(id=1, payload)` 只含卡片选择、标签定义与旧时间线导入标记等剩余字段，事项/簇/模块/清单与记录/计数已拆到 `cluster`、`matter`、`module_instance`、`checklist_item`、`event_record`、`counter_entry`；`matter_receipt` 存每笔操作的回执；旧 `matter_state`、`matter_payload_backup`、`matter_flow_backup` 只读保留。见 [RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets)。
- 提交仍靠 `revision` 做 CAS，但已在一个 RDB 事务内完成「核对 `matter_meta.revision`、只写变化的关系/流水行、写回执、写剩余 payload、revision+1」，冲突重试最多 32 次，见 [TransactionalMatterRepository.ets](../app/entry/src/main/ets/domain/TransactionalMatterRepository.ets)。
- 存储契约只有 `read()` / `compareAndSwap()`，见 [MatterPersistence.ets](../app/entry/src/main/ets/contracts/MatterPersistence.ets)。
- 已缓解：回执不再复制完整事项对象，payload 不再包含回执与业务实体，事项主实体/记录/计数已分表且只写变化行；时间线主数据已随统一模型并入事项事务，`timeline_*` 六表保留为旧数据迁移来源。仍待解决：回执表长期增长、卡片配置为全局批量选择、旧 preferences 键清理。

## 三条总原则

1. **对外契约不变**：`read()` / `compareAndSwap()` 签名不动，`TransactionalMatterRepository` 的并发与幂等逻辑尽量少改，内部实现逐阶段替换。
2. **每阶段独立可回退**：迁移前备份 + 迁移标记 + 旧数据只读保留一个版本，出问题可回退，不跨阶段顺手重构。
3. **每阶段后必验**：`node scripts/check-ci.mjs`（当前 133 项）+ 新增该阶段针对性测试 + 至少模拟器冒烟；卡片与提醒在真机统一验收。

## 阶段总览

| 阶段 | 目标 | 拆出的表 | 风险 |
| --- | --- | --- | --- |
| 0 | 地基：schema 版本 + 迁移框架 + 备份导出 | `schema_meta` | 低 |
| 1 | 卡片独立，先练手 | `card_instance` | 低 |
| 2 | 提交引擎改造（核心） | `matter_meta` + `matter_receipt` | 高 |
| 3 | 事项主实体分表 | `cluster` / `matter` / `module_instance` / `checklist_item` | 中 |
| 4 | 记录/计数分表 | `event_record` / `counter_entry` | 低 |
| 5 | 时间线迁 RDB | `timeline_block` / `timeline_tag` / `timeline_override` / `timeline_excluded_day` / `timeline_attachment` | 中 |
| 6 | 收尾清理 + 文档 + 真机验收 | — | 中 |

## 阶段 0 — 地基

**状态：已完成（2026-12-05，代码落地 + 可移植测试通过，待模拟器/真机验收）。**

**目标**：让后续所有迁移建立在「能安全升级、能回退」之上。

- 加 `schema_meta(schema_version)` 表，记录当前 schema 版本。
- 写迁移运行器：按版本号递增执行迁移脚本，每个迁移包在一个事务里，失败整体回滚，成功后 `schema_version + 1`。
- 加「导出全部数据（事项 JSON + 附件清单）」入口，作为用户可自行回退的最后防线，同时补上当前缺的备份能力。
- 跑一遍 `check-ci` 记录基线（114 项通过）。

**已落地**：

- [SchemaMigrations.ets](../app/entry/src/main/ets/domain/SchemaMigrations.ets)：版本常量（`SCHEMA_VERSION_BASE=0`、`LATEST_SCHEMA_VERSION=0`、空迁移清单）与 `pendingSchemaMigrations` 升序选择，纯逻辑、可移植。
- [SchemaMigrator.ets](../app/entry/src/main/ets/store/SchemaMigrator.ets)：`ensureMigrated(db)` 建 `schema_meta` 表，按事务执行待迁移步骤、失败回滚并抛 `MAT-MIGRATE`，最后校验版本一致；在 [RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets) 打开数据库时调用。
- [DataBackup.ets](../app/entry/src/main/ets/domain/DataBackup.ets)：备份包 `buildBackup/parseBackup/validateBackup`（校验格式、版本、事项快照、时间线、附件清单），纯逻辑、可移植。
- [BackupService.ets](../app/entry/src/main/ets/application/BackupService.ets)：把 `MatterStore.exportSnapshot()` + 时间线 Preferences + `filesDir/timeline_attachments` 附件清单打包写入 `filesDir/backups/`。
- [MatterStore.ets](../app/entry/src/main/ets/store/MatterStore.ets) 新增 `exportSnapshot()`；首页「设置」页新增「导出数据备份」按钮。2026-12-21 起底栏设置改为直达卡片设置页，该按钮按用户决定暂时移除，导出服务保留。
- 新增 `tests/schema-migrations.test.mjs`、`tests/data-backup.test.mjs`，`check-ci` 现为 114 项全通过。

**验收**：`schema_meta` 可读写（幂等建表，当前版本 0）；迁移脚本空跑不破坏现有数据（无迁移步骤时只建表）；导出文件能重新导入（往返 + 校验测试覆盖）。**剩余**：模拟器/真机确认导出文件落盘与重新导入。

## 阶段 1 — 卡片独立（最低风险，先练手）

**目标**：把卡片从 `AppState` 挪到同库的 `card_instance`，验证「拆表但不动事项提交」这套动作。

- 建 `card_instance(form_id PK, form_name, card_type, config_json, revision, created_at, updated_at)`。
- 迁移 `AppState.singleCardMatterId` / `summaryCardMatterIds` / `cardFormIds` 三个字段到卡片表；迁移标记放 preferences（如 `todone_card_migrated_v1`），避免删除后重复导入。
- [EntryFormAbility.ets](../app/entry/src/main/ets/entryformability/EntryFormAbility.ets)、[CardRefresh.ets](../app/entry/src/main/ets/widget/CardRefresh.ets)、[CardData.ets](../app/entry/src/main/ets/widget/CardData.ets)、[WidgetPreview.ets](../app/entry/src/main/ets/pages/WidgetPreview.ets) 改走 `CardRepository`；加删卡片不再写 `matter_state`、不再递增事项 revision。
- `AppState` 三个字段保留一个版本只读，等阶段 6 再删。

**已落地（2026-12-05）**：

- 新增 [CardConfig.ets](../app/entry/src/main/ets/domain/CardConfig.ets)：卡片类型、配置解析/序列化、最多 3 个汇总选择、旧卡种子，纯逻辑可移植。
- 新增 [CardRepository.ets](../app/entry/src/main/ets/contracts/CardRepository.ets)、[RdbCardPersistence.ets](../app/entry/src/main/ets/store/RdbCardPersistence.ets)：同库 `card_instance` 表，`SchemaMigrator` 版本 1 建表；增删卡片不再写 `matter_state`。
- 新增 [CardServices.ets](../app/entry/src/main/ets/application/CardServices.ets)：卡片初始化、旧 `cardFormIds` 迁移（preferences 标记 `todone_card_migrated_v1`）、全局批量选择、逐卡刷新。
- `EntryFormAbility` 的加卡/删卡/刷新改走 `CardServices`；`CardData` 支持按 `CardInstance` 渲染；`CardRefresh` 返回 `{requested, succeeded, failed}`；`MatterServices.requestCardRefresh` 改 async。
- `WidgetPreview` 保留现有全局选择交互，但改为批量更新所有对应卡；`AppState` 三个字段仍保留只读兼容。
- 新增 `tests/card-config.test.mjs`，`check-ci` 现为 119 项全通过。

**验收**：卡片表与旧卡迁移逻辑的可移植测试通过；加删卡片已不再走事项快照（代码路径已改）。**剩余**：ArkTS 编译、模拟器/真机确认加删卡片后事项 revision 不变、卡片显示正常；设备侧卡片 CRUD 测试待补；一卡一配与独立分页留到后续阶段。

## 阶段 2 — 提交引擎改造（核心，风险最高）

**目标**：把「单行 `UPDATE`」换成「单事务多表提交」，同时把回执拆出去。这一步到位后，后面拆数据表只是把 `payload` 里的数组往新表搬。

- 建 `matter_meta(id=1, revision)`，作为提交闸门。
- 建 `matter_receipt(operation_id PK, fingerprint, result, created_at)`，`operation_id` 唯一保证幂等。
- `compareAndSwap()` 改成**一个 RDB 事务**：核对 `matter_meta.revision` → 写回执 → 写 payload → `matter_meta.revision + 1`。
- `read()` 改成事务内读取 payload + 回执，组装一致快照（方向已在 [data-model.md](data-model.md) 预留）。
- 回执 `result` 只存幂等重放所需的最小结果，不再把完整事项对象复制进回执——这是缓解 1.5MB 上限最有效的一刀。

**迁移**：把 `matter_state.payload.receipts` 导入 `matter_receipt`，`payload` 只留 `state`；旧表 `matter_state` 保留只读一个版本。

**验收**：双进程并发测试（App + 卡片同时写）仍不丢更新；回执幂等测试仍过；`check-ci` 全绿。这是整个计划唯一可能翻车的阶段，单独多花时间。

**已落地（2026-12-05）**：

- `SchemaMigrations` 升到版本 2，新增 `matter_meta(id=1, revision)`、`matter_receipt(operation_id PK, fingerprint, result, created_at)`、`matter_payload(id=1, payload)` 三张表；`matter_state` 保持只读。
- [RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets)：`read()` 在一个事务内读 revision + payload + 回执；`compareAndSwap()` 在一个事务内核对 `matter_meta.revision`、写新增回执、写 payload、条件更新 revision，任一失败回滚；首次打开把旧 `matter_state` 的 revision、回执和 state 幂等导入新表；连接设 `busy_timeout=5000`。
- [MatterSnapshot.ets](../app/entry/src/main/ets/domain/MatterSnapshot.ets)：新增 `encodeMatterPayload` / `decodeMatterPayload`，payload 只含 `{version, state}`，不再复制 receipts；损坏、版本不符和格式错误分别报 `MAT-JSON` / `MAT-VERSION` / `MAT-DATA`。
- `MatterStore.addMatter` 回执只存新建事项 ID；其余操作本来只返回 void / 字符串 / 数字，回执体积不再随事项对象增长。
- 新增 `tests/matter-payload.test.mjs`（3 项）；`tests/matter-transactions.test.mjs` 的双进程测试改用阶段 2 的 meta + receipt + payload 表结构与事务；`check-ci` 现为 **122 项全通过**。

**验收**：可移植测试覆盖 payload 编解码、版本推进与双进程并发事务；**剩余**：ArkTS 编译、模拟器/真机确认升级后旧数据可读、双进程卡片+App 同时写不丢。回执长期增长已在阶段 6 补保留策略（最近 500 条）。

## 阶段 3 — 事项主实体分表

**目标**：把事项、簇、模块、清单从 JSON 拆成真正的表。

- 建：
  - `cluster(id, color, created_at, updated_at)`
  - `matter(id, title, description, archived, order_index, cluster_id FK, created_at, updated_at, last_editor_token)`
  - `module_instance(id, matter_id FK, module_type, config_json, name, enabled, order_index, created_at, updated_at)`
  - `checklist_item(id, matter_id FK, title, completed, entry_type, target_matter_id, order_index, created_at, updated_at)`
- `read()` 从多表组装 `AppState`；`compareAndSwap()` 在阶段 2 的事务里按差异只写变化行。
- `module_instance.config_json` 作为受控反范式保留；计数档位若需查询再拆 `counter_step` 子表。

**迁移**：`payload.state` 里的数组导入对应表，导入后校验「行数 = 数组长度」；旧 `matter_state` 只读保留，拆表前的 payload 备份到 `matter_payload_backup`，用 `matter_migration('stage3')` 标记。

**验收**：改一个标题只写 `matter` 一行（不再全量重写）；改簇颜色全局生效；查询接口可换成 SQL。

**已落地（2026-12-05）**：

- `SchemaMigrations` 升到版本 3，新增 `cluster`、`matter`、`module_instance`、`checklist_item` 四表及 `idx_module_instance_matter` / `idx_checklist_item_matter` 索引，新增 `matter_migration` 与 `matter_payload_backup`。
- 新增 [MatterRelations.ets](../app/entry/src/main/ets/domain/MatterRelations.ets)：`splitMatterRelations` / `splitMatterRemainder` / `mergeMatterState` / `diffMatterRelations`，负责 AppState 与关系表/剩余 payload 的互转和按 ID 差异。
- [RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets)：`read()` 在事务内组装四表 + 剩余 payload；`compareAndSwap()` 在阶段 2 事务里只删/改/插变化行；首次打开把旧 payload 备份到 `matter_payload_backup`、导入四表、校验行数、写剩余 payload 与 `stage3` 标记，失败整体回滚。
- `matter_payload` 在阶段 3 完成后只存 `eventRecords`、`counterEntries` 与三类卡片字段；阶段 4 已把记录/计数拆到流水表，现在只剩卡片字段。
- 新增 `tests/matter-relations.test.mjs`（4 项）覆盖拆分/合并往返、只改标题只产生一条 matter update、删除与剩余字段；`tests/schema-migrations.test.mjs` 改为版本 1/2/3；`check-ci` 现为 **126 项全通过**。
- 已做语法检查（`stripTypeScriptTypes`）但**未做 ArkTS 编译、Hypium、模拟器/真机**；验收项「改标题只写一行」「双进程卡片+App 同时写」仍需设备验证。

## 阶段 4 — 记录 / 计数分表

**目标**：拆出增长最快、最需要查询的两类流水。

- 建 `event_record(id, matter_id FK, timestamp, note)`、`counter_entry(id, matter_id FK, value, timestamp)`。
- 建索引：`event_record(matter_id, timestamp)`、`counter_entry(matter_id, timestamp)`。
- 为后续「查询功能」铺路：按事项、按时间范围过滤可直接走 SQL 而非内存遍历。

**验收**：大量记录下增删查性能正常；按时间排序/分页正确。

**已落地（2026-12-05）**：

- `SchemaMigrations` 升到版本 4，新增 `event_record`、`counter_entry` 两表及 `idx_event_record_matter_time` / `idx_counter_entry_matter_time` 索引，新增 `matter_flow_backup`。
- [MatterRelations.ets](../app/entry/src/main/ets/domain/MatterRelations.ets) 的 `MatterRelations` / `MatterRelationChanges` 纳入 `eventRecords` / `counterEntries`；`splitMatterRemainder` 只保留卡片字段，`diffMatterRelations` 对新增记录/计数只生成 insert。
- [RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets)：首次打开把阶段 3 的流水备份到 `matter_flow_backup`、导入两表、校验行数、写回只含卡片字段的 payload 与 `stage4` 标记；`read()` 从六表组装，`compareAndSwap()` 只写变化的流水行。
- 新增 `tests/matter-relations.test.mjs`（5 项）覆盖流水拆分/合并、只改标题、只增流水、删除级联、剩余字段；schema 测试改为版本 1/2/3/4；`check-ci` 现为 **127 项全通过**。
- 已做语法检查，但**未做 ArkTS 编译、Hypium、模拟器/真机**；大量记录下的性能、按时间排序/分页仍需设备与后续查询接口验证。

## 阶段 5 — 时间线迁 RDB

**目标**：把时间线从 Preferences 单值 JSON 迁到 RDB，并补上 CAS。

- 建 `timeline_block` / `timeline_tag` / `timeline_override` / `timeline_excluded_day` / `timeline_attachment`。
- 附件文件仍留在 `filesDir/timeline_attachments/`，只把元数据（文件名、引用 block/override、kind）搬进表，二进制不进库。
- 给时间线也加 `revision` + 事务提交，消除「多入口写入丢更新」的风险。
- 迁移 Preferences `todone_timeline/timeline_blocks_v1` → 表，校验后旧键只读保留。

**验收**：时间线增删改查正常；附件清理逻辑（无引用文件清理）仍正确。

**已落地（2026-12-05）**：

- `SchemaMigrations` 升到版本 5，新增 `timeline_meta`、`timeline_block`、`timeline_tag`、`timeline_override`、`timeline_excluded_day`、`timeline_attachment` 六表及 `idx_timeline_block_start` / `idx_timeline_override_block` / `idx_timeline_attachment_block` / `idx_timeline_excluded_block` 索引。
- 新增 [TimelinePersistence.ets](../app/entry/src/main/ets/contracts/TimelinePersistence.ets) 契约、[RdbTimelinePersistence.ets](../app/entry/src/main/ets/store/RdbTimelinePersistence.ets) 与 [RdbTimelineService.ets](../app/entry/src/main/ets/domain/RdbTimelineService.ets)：`read()` 在事务内组装快照，`compareAndSwap()` 事务内核对 `timeline_meta.revision` 后全量替换并递增版本；服务层冲突时重读最新快照并重放操作，最多 8 次。
- 首次打开无 `timeline_meta` 时，读取旧 preferences `todone_timeline/timeline_blocks_v1`，迁移到六表；失败整体回滚，旧键只读保留。
- 附件元数据按 block 与 override 写入 `timeline_attachment`，二进制仍在 `filesDir/timeline_attachments/`；`TimelineServices` 改为 `getAsync`，首页、前台提醒刷新与备份导出都从 RDB 读取。
- 新增 `tests/timeline-rdb-service.test.mjs`（3 项）覆盖写入可见与 revision、CAS 冲突重放、删除与附件快照；schema 测试改为版本 1/2/3/4/5；`check-ci` 现为 **130 项全通过**。
- 已做语法与可移植测试，但**未做 ArkTS 编译、Hypium、模拟器/真机**；附件清理、真实时区/重复日程和升级后旧时间线可读仍需设备验收。

## 阶段 6 — 收尾清理 + 文档 + 真机验收

**已落地（本版本，2026-12-05）**：

- 回执保留策略：[MatterSnapshot.ets](../app/entry/src/main/ets/domain/MatterSnapshot.ets) 新增 `RECEIPT_RETENTION = 500` 与 `keepLatestReceipts()`；[RdbMatterPersistence.ets](../app/entry/src/main/ets/store/RdbMatterPersistence.ets) 每次提交成功后清理旧回执，只保留最近 500 条，清理失败只记日志、不影响已提交事项。
- 旧数据暂不删除：`matter_state`、旧 preferences 键（`todone_store`/`app_state_v1`、时间线旧键、卡片迁移标记）和 `AppState` 三个卡片字段继续只读保留一个版本；本版先补保留/清理边界与注释，不执行不可回退的删表/删键。
- `tests/matter-payload.test.mjs` 新增回执保留测试；`check-ci` 现为 **131 项全通过**。
- README、数据模型、开发说明、TODO、变更日志已同步阶段 6 的“保留一个版本、下一版再删”口径。

**未做**：真正删除 `matter_state`、旧 preferences 键和 `AppState` 三个卡片字段；模拟器冒烟与真机验收（卡片、提醒、杀进程重开、双进程并发）。这些需要下一版本在设备确认后再做，避免本版失去回退路径。

## 顺序理由

1. **卡片先做**：独立、风险最低，先跑通「拆表 + 迁移 + 回退」整套流程，给后面立样板。
2. **回执第二、数据表第三**：回执是 1.5MB 膨胀的主因，先拆它能立刻减压；而真正把 `matters` 拆开必须等阶段 2 的「多表事务提交」就位，所以数据表排在引擎之后。
3. **时间线最后**：它和事项库解耦、是另一个存储系统，风险独立，放最后不影响主线。
4. **全程不丢 CAS**：这是扛双进程并发的命根子，任何阶段都不能为了分表牺牲它。

## 关联文档

- 存储实现：[数据模型](data-model.md)
- 构建与验证：[开发与验证](development.md)
- 进度与阻塞：[TODO](../TODO.md)
