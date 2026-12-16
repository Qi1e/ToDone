# 数据模型

实现结构以 [Types.ets](../app/entry/src/main/ets/model/Types.ets) 为准，存储行为见 [MatterStore.ets](../app/entry/src/main/ets/store/MatterStore.ets)。本文解释结构；需求中的建议字段不代表全部已实现。代码结构或存储机制改变时同步本文件。

V1 只保留一个核心对象：事项（`Matter`）。短期备忘、关键日期、时间线排程和长期计数都使用同一个模型，并统一保存在原生 RDB 事务快照中。

## Matter / 事项

```ts
interface Matter {
  lastEditorToken?: string
  id: string
  title: string
  tagId?: string
  createdAt: number
  updatedAt: number
  archived: boolean
  orderIndex: number
  clusterId?: string
  disabledModules?: ModuleInstance[]
  enabledModules: ModuleInstance[]
  description?: string // 仅兼容读取旧存档；新创建与编辑统一收口至备注模块
}
```

## ModuleInstance / 模块实例

模块是事项启用的能力，不是事项类型。同一事项每种模块最多启用一份：

```ts
interface ModuleInstance {
  id: string
  matterId: string
  moduleType: ModuleType
  configJson: string
  createdAt: number
  updatedAt: number
}
```

用户可选的五大信息选项卡：

- **时间**（`Deadline`）：`span: 'all_day' | 'range' | 'point'`，`timestamp`（开始/目标时刻），`endAt?`（时间段结束），`dayCountMode?: 'none' | 'countdown' | 'elapsed'`，`reminderMinutes?`，以及重复系列规则 `repeat?`、`repeatFromDay?`、`repeatUntilDay?`、`excludedDays?`、`overrides?`。不再提供独立地点字段，也不再写入冗余的 `Countdown` 模块实例。
- **标签**（`Tag`）：绑定 `AppState.tags` 中的纯文字颜色标签（`{ id, name, color }`，自动剥离 emoji）。关闭模块时清除生效 `tagId` 并在 `disabledModules` 保留原选择。
- **计数**（`Counter`）：合并原事件记录与计数，`mode: 'tally' | 'amount' | 'daily_once'`，支持 `unit?`、`initialValue?`、`fixedSteps?`。流水 `CounterEntry` 支持可选单次短备注 `note?` 及单条撤回删除。
- **备注**（`Note`）：`text`（支持网址识别）与 `attachments?: TimelineAttachment[]`（图片、文档、音频沙箱文件名）。
- **列表**（`Checklist`）：文字项与一层独立事项引用。

旧数据中的 `Countdown`、`Progress` 和 `EventRecord` 仅作兼容读取；编辑保存时自动收敛为上述标准结构。

## ChecklistItem / 列表项

```ts
interface ChecklistItem {
  id: string
  matterId: string
  title: string
  completed: boolean
  entryType?: 'text' | 'matter_ref'
  targetMatterId?: string
  orderIndex: number
  createdAt: number
  updatedAt: number
}
```

`entryType: 'text'` 是普通文字项；`entryType: 'matter_ref'` 是对另一个独立事项的引用。引用事项仍可单独编辑、归档、删除，并可出现在首页或桌面卡片中。

V1 只允许一层引用，不建立递归父子树。

## Cluster / 弱关联簇

```ts
interface Cluster {
  id: string
  color: string
  createdAt: number
  updatedAt: number
}
```

簇不命名、不分层、不作为分类系统。一个事项 V1 最多属于一个簇。

## 本地持久化

事项沿用 AppState 结构，当前保存到原生 RDB 的带版本快照；旧 `todone_store` / `app_state_v1` 仅作首次导入来源：

```ts
interface AppState {
  matters: Matter[]
  clusters: Cluster[]
  eventRecords: EventRecordEntry[]
  counterEntries: CounterEntry[]
  checklistItems: ChecklistItem[]
}
```

事项变更与操作回执在一个事务中提交。桌面卡片实例独立保存在同一数据库的 `card_instance` 表。草稿独立存储，时间线由事项数据投影。

「补充示例」按四张示例事项的固定 ID 查找缺项，把新增事项和所属列表项一起写入当前快照。已有事项的排序、模块、归档状态和桌面卡片选择均沿用原值。[示例定义](../app/entry/src/main/ets/model/Defaults.ets)

## 时间线投影与旧独立时间块迁移

时间线视图不再维护独立的写入存储，而是由 [MatterSchedule](../app/entry/src/main/ets/domain/MatterSchedule.ets) 从当前未归档且启用了「时间（`span: 'range'`）」的 `Matter` 实时投影出 [TimelineBlock](../app/entry/src/main/ets/contracts/TimelineService.ets) 列表，供[重复日期计算](../app/entry/src/main/ets/domain/TimelineRecurrence.ets)、[布局计算](../app/entry/src/main/ets/domain/TimelineLayout.ets)、日期圆环及[系统提醒规划](../app/entry/src/main/ets/domain/TimelineReminderPlan.ets)共用。

- **主页常驻与按日筛选**：仅开启了 `range` 时间段且未开启天数计算（倒数/正数）、计数或列表的纯轻日程，默认不混入主页「全部常驻」卡堆，避免日常琐碎安排塞满首页；用户在主页周日期条点选某日（或开启关键词搜索）时，该日的所有时间段事项（含重复实例与单次改期）与当日关键日事项一并在主页浮现并支持直接编辑。
- **重复范围编辑与删除**：在统一创建页或时间线抽屉修改、删除重复事项时，继续支持「仅这一次（写入 `overrides` 或 `excludedDays`）」、「这次及以后（截断 `repeatUntilDay` 并在同一 RDB 事务内生成后段事项）」与「整个系列」。
- **附件管理**：备注中的图片、文件与音频由 [TimelineAttachmentFiles](../app/entry/src/main/ets/application/TimelineAttachmentFiles.ets) 导入应用私有沙箱，清理前扫描全部 `Matter`（含禁用模块与单次改期例外）及活动编辑会话，防止误删。
- **旧时间线只读导入与恢复**：首次检测到 `AppState.timelineImported !== true` 时，`MatterStore.init` 先读取 3NF 阶段 5 的 `timeline_*` 表；有数据则剥离旧标签 emoji、去重映射 ID 后原子导入为事项并置位导入标记。表为空时才只读回退到旧 `todone_timeline`（`timeline_blocks_v1`），避免对已迁移数据重复导入。原 `todone_timeline` 与 `todone_store` 文件全程只读保留、不删除；若旧文件损坏则跳过置位并保留原始字节供排查恢复。

## 协作开发边界

- [事项服务契约](../app/entry/src/main/ets/contracts/MatterService.ets) 复用 Types.ets，不另建平行模型；定义创建参数、失败结果、查询和保存重试。
- [创建业务](../app/entry/src/main/ets/domain/DefaultMatterService.ets) 在独立快照中校验并一次提交事项、初始文字项与关联，避免校验失败留下部分数据。
- [共享引用规则](../app/entry/src/main/ets/domain/MatterLinks.ets) 同时供旧 MatterStore 与新创建服务使用，保持一层独立引用语义。
- MatterStore 作为旧页面与系统卡片的异步门面，所有修改委托统一事务仓库。[RDB 适配器](../app/entry/src/main/ets/store/RdbMatterPersistence.ets) 负责事项存储；旧 preferences 时间线只在首次导入时读取，不再写入。
- 现有 AppState 还包含 `singleCardMatterId`、`summaryCardMatterIds`、`cardFormIds`，字段以 Types.ets 为准，新服务整份保留这些字段。
- 写入契约已从 `commitState(oldSnapshot)` 改为 `transact(operation, change)`。失败结果中的事项 ID 是待确认请求的稳定 ID，不表示事项已发布或保存。重试原操作，持久化确认后才发布视图。
- [内存 Mock](../app/entry/src/main/ets/mocks/MockMatterService.ets) 与真实实现复用相同业务规则，只替换仓库，不接触 SDK、preferences 或卡片。

## 创建与编辑

草稿按新建、来源列表 ID 或编辑事项 ID 存入独立 preferences。确认后由 MatterService 校验并一次提交事项与引用。保存标识随事项持久化，恢复未确认的提交后可以重试。编辑快照包含表单配置和列表内容，用于识别过期草稿；计数流水、记录和勾选状态保留当前值。

disabledModules 保存关闭的模块配置。日期用途缺省为截止时间；计数初始值缺省为零，累计值为初始值加流水之和。编辑原有配置沿用模块与列表项 ID。

## 数据一致性实现

2026-11-20 在本地 `f3a8ba6` 基础上实施。App 与 FormExtension 共用业务提交规则，生产后端采用系统 RDB；不增加依赖，也不改变事项、模块和一层引用的产品模型。

### 分层与提交顺序

| 文件 | 职责 |
| --- | --- |
| [MatterState](../app/entry/src/main/ets/domain/MatterState.ets) | 从旧 MatterStore 提取的同步业务规则，只修改候选状态。 |
| [DefaultMatterService](../app/entry/src/main/ets/domain/DefaultMatterService.ets) | 创建、编辑校验，保留请求和编辑基线。 |
| [TransactionalMatterRepository](../app/entry/src/main/ets/domain/TransactionalMatterRepository.ets) | 读取最新版本、重放操作、去重、冲突重试和提交确认。没有 SDK 依赖。 |
| [MatterPersistence](../app/entry/src/main/ets/contracts/MatterPersistence.ets) | `read()` 与原子 `compareAndSwap(expectedRevision, next)` 契约。 |
| [RdbMatterPersistence](../app/entry/src/main/ets/store/RdbMatterPersistence.ets) | 原生数据库、旧数据导入、版本条件更新。 |
| [MatterStore](../app/entry/src/main/ets/store/MatterStore.ets) | 兼容页面和卡片的异步入口，成功后的视图通知。 |

每个操作携带 `id` 和请求指纹 `fingerprint`。服务传入同步回调，在最新状态的副本上执行。回调可能因版本竞争重复执行，不能在其中刷新 UI、发送卡片消息或改变外部状态。

1. 读取已提交的状态、revision 和回执。页面缓存仅用于展示。
2. 若有相同 ID、相同指纹的回执，直接返回原结果；同 ID 不同内容报 `MAT-OPERATION`。
3. 在候选状态上应用业务规则，生成下一版本并加入回执。校验失败不写入、不发布候选状态。
4. 通过原子版本条件提交。如果其他入口已更新版本，重新读取并重放，最多 32 次；耗尽后报 `MAT-BUSY`，沿用原 ID 重试。
5. 提交确认后发布缓存、通知页面、请求卡片刷新。刷新失败不回滚业务数据。
6. 写入抛错时再读持久化回执：查到则确认原结果；未查到或读取仍失败则向入口报告未确认，不发布候选状态。

例如卡片 A 的 +1、App 新建、卡片 B 的 +1，分别作用于最新状态，最终计数为 2，新增事项仍保留。A 的旧请求再次到达时，回执阻止重复计数。各实例自己的 Promise 队列只负责调用顺序，跨实例安全由底层原子条件更新提供。

### 当前 RDB 适配器（阶段 6）

数据库 `todone_matter.db` 中：

- `matter_meta(id=1, revision)`：提交闸门。
- `matter_payload(id=1, payload)`：只存 `{ version: 1, state }` 的剩余字段（卡片选择、标签定义与旧时间线导入标记），事项/簇/模块/清单与记录/计数已拆表。
- `matter_receipt(operation_id PK, fingerprint, result, created_at)`：每笔操作一行，`result` 只存幂等重放所需的最小结果。
- `cluster`、`matter`、`module_instance`、`checklist_item`：事项主实体；`module_instance` 用 `enabled` 保留启用/停用，用 `order_index` 保留数组顺序，`config_json` 作为受控反范式。
- `event_record`、`counter_entry`：事项记录与计数流水，按 `(matter_id, timestamp)` 建索引；排序按 `timestamp ASC, id ASC`。
- `matter_payload_backup(id=1, payload)`：阶段 3 首次拆表前的旧 payload；`matter_flow_backup(id=1, payload)`：阶段 4 拆流水前的 payload；都只读保留，供回退。
- `matter_migration(id)`：迁移标记，当前为 `stage3`、`stage4`；旧 `matter_state` 只读保留一个版本。
- `timeline_meta(id=1, revision)`、`timeline_block`、`timeline_tag`、`timeline_override`、`timeline_excluded_day`、`timeline_attachment`：旧时间线的迁移来源与回退依据；统一模型合并后不再承接新写入，首次初始化会把表中数据导入事项。附件二进制仍在 `filesDir/timeline_attachments/`，表里只存文件名、引用与 kind。

提交在一个 RDB 事务内完成：

```sql
SELECT revision FROM matter_meta WHERE id = 1;
-- 读取当前关系表/流水表，与 next.state 做差异
UPDATE matter SET title = ?, ... WHERE id = ?;       -- 只写发生变化的行
INSERT INTO event_record (id, matter_id, timestamp, note) VALUES (?, ?, ?, ?);
INSERT INTO matter_receipt (operation_id, fingerprint, result, created_at) VALUES (?, ?, ?, ?);
INSERT OR REPLACE INTO matter_payload (id, payload) VALUES (1, ?);  -- 只含卡片字段
UPDATE matter_meta SET revision = ? WHERE id = 1 AND revision = ?;
```

任一语句失败整体回滚；版本不符返回 false，由仓库重读最新快照并重放。`read()` 同样在一个事务内读取 revision、剩余 payload、关系表、流水表与回执，避免读到半份提交。连接设置 `busy_timeout=5000`，不同连接与进程由 SQLite 写锁协调。只改一个标题时差异只产生一条 `matter` 更新，新增一条记录只产生一条 `event_record` 插入，不再全量重写整份 JSON。

payload 只计算卡片字段，仍以 UTF-8 **1,500,000 字节**为上限。阶段 6 起每次提交成功后只保留最近 `RECEIPT_RETENTION = 500` 条回执，旧回执直接删除；清理失败只记日志，不回滚已提交事项。500 条只覆盖近期重试，不能当作永久幂等日志。

### 入口、重试与视图

- 创建/编辑沿用草稿 token。失败后保留原内容与 token，输入锁定、重试按钮可用；跨重启恢复草稿继续确认原请求。
- 计数、记录、勾选、列表、关联、排序、归档、删除、示例操作等事项操作经过 `transact`。卡片实例的增删与选择走 `CardServices`/`card_instance` 表，不再写事项快照；卡片刷新失败不回滚事项。页面等待 Promise 后才清空输入、显示完成提示或请求刷新。
- 详情订阅提交通知，App 进入前台重读。卡片设置在页面显示和手动刷新时读取事项与系统卡片清单。桌面动作进入相同事项事务，刷新读取已提交的快照。
- 单事项与汇总卡片都在发送端生成操作 ID。同一张卡的连续计数按发送顺序逐笔等待确认，失败或超时后点击原按钮沿用请求 ID。绑定数据返回该卡最后确认的 ID，失效操作单独返回拒绝的 ID，避免把旧命令套到新配置上。
- 页面内旧操作在同进程保留失败 ID。创建草稿可跨重启恢复。桌面卡片待确认操作和排队点击仅在当前渲染进程内保留，进程退出时无法保证尚未发送的点击。旧版无 ID 的消息不写入。
- 不自动清理回执的旧口径已被阶段 6 取代：每次提交后只保留最近 500 条，旧回执删除；500 条只覆盖近期重试，不能按任意数量截断后宣称永久幂等。真正删除 `matter_state`、旧 preferences 与 `AppState` 三个卡片字段留到下一版本，并在设备确认后再做。

### 桌面卡片数据

- [卡片配置](../app/entry/src/main/ets/domain/CardConfig.ets) 沿用 `card_instance.config_json`。单事项读 `matterId`，汇总读有序的 `matterIds`。可选字段 `dimension` 记录尺寸，`preferences` 按事项 ID 存主副页字段顺序。没有偏好记录时自动选择。空选择、失效选择都不会转去读其他事项。
- [卡片服务](../app/entry/src/main/ets/application/CardServices.ets) 用系统已发布卡片清单补齐旧实例的类型与尺寸，接口不可用时按已登记记录读取。保留旧兼容卡和原配置。保存带上读取时的 `revision`，条件更新未命中时提示重载，不覆盖已修改或已移除的卡。
- [桌面数据与动作](../app/entry/src/main/ets/domain/DesktopCard.ets) 只生成卡面需要的数据。扩展按系统回调的 `formId` 查绑定，核对配置版本，在事项事务内按最新状态比对模块、步长、单位、日期或列表项 ID、目标值及修改时间。只处理普通文字项。消息本身不能指定任意写入数值或切换到其他事项。
- 清单按 8 条一组绑定，优先未完成项且保留最近两条已完成项。请求下一组时按原绑定与配置版本重新读取，仅发送目标行的局部绑定。只有刷新标识相同的结果会被采用。浏览不写事项、不占用回执，完整刷新后回第一组。
- [桌面请求队列](../app/entry/src/main/ets/domain/DesktopQueue.ets)按卡片串行投递。计数保留每一次点击，勾选和每日打卡对相同目标去重。只有匹配当前请求的成功回执会推进队列。暂时失败只更新提示，保留当前清单组，重试复用原操作 ID。配置或命令已失效时，重读并拒绝旧请求。队列驻留在渲染进程，持久化的是已提交回执。
- 桌面写入成功后，按事务返回的事项 ID 刷新来源卡和其他绑定该事项的卡。兼容旧卡双配置时，优先按系统提供的实际卡片类型匹配。App 手动刷新和常规编辑仍覆盖全部卡片。
- 同一批[刷新](../app/entry/src/main/ets/widget/CardRefresh.ets)共用事项快照和时间。先构建数据与回执，再逐张等待 `updateForm` 返回，单张失败不阻断其余卡。只改变计数读数和趋势时复用原有按钮，避免刷新打断连续点击。系统接口返回成功与桌面最终呈现分别验收。

### 旧数据与恢复

1. 首次升级没有 `matter_meta` 时，优先读取旧 `matter_state` 的 revision、payload 与 receipts；没有旧表行时再清除旧 preferences 的进程缓存，读取 `todone_store` 的 `app_state_v1`；两者都不存在才创建初始演示数据。缺少旧可选数组时按旧语义补默认值，其余字段、禁用模块、历史和卡片 ID 保留。
2. JSON 或结构错误直接返回错误；不拿示例覆盖原存档。旧 `matter_state` 损坏时保留原内容并提供重新读取入口。
3. 用 `INSERT OR IGNORE` 把 revision、回执与 state 幂等导入 `matter_meta`、`matter_receipt`、`matter_payload`。App 和卡片同时升级时只保留先成功的一份，再读取真正提交的内容。旧 preferences 文件与旧 `matter_state` 保持只读，后续只写新表。
4. 阶段 3 升级时若没有 `stage3` 标记：读取 `matter_payload` 的完整 state，先把原 payload 备份到 `matter_payload_backup`，再导入 `cluster`/`matter`/`module_instance`/`checklist_item`，校验行数不少于数组长度，写回只含剩余字段的 payload 并写 `matter_migration('stage3')`；任一步失败整体回滚。
5. 阶段 4 升级时若没有 `stage4` 标记：读取阶段 3 留下的 payload，先把原 payload 备份到 `matter_flow_backup`，再导入 `event_record`/`counter_entry`，校验行数后写回只含卡片字段的 payload 并写 `matter_migration('stage4')`；任一步失败整体回滚。旧 `matter_state`、两份备份与旧 preferences 都只读保留。
6. 阶段 5 升级时若没有 `timeline_meta`：读取旧 preferences `todone_timeline/timeline_blocks_v1`，校验后在一个事务里写入 `timeline_meta` 与 `timeline_block`/`timeline_tag`/`timeline_override`/`timeline_excluded_day`/`timeline_attachment`；失败整体回滚，旧键只读保留。附件文件不迁移，只迁元数据。合并统一模型后，`MatterStore` 首次初始化会把这些表导入事项并置位 `timelineImported`，之后时间线新写入只走事项事务。
7. 升级前保留旧文件与草稿备份。若需回退旧版，先停止 App/卡片写入，从新表导出最新 `state` 为旧 `matter_state` 格式，核对后再回退；旧版不会自动读取新表。**只恢复首次旧备份会丢掉切换后的新增数据。**

### 后续分表复用方式

阶段 3 已按这个方向把事项、簇、模块、清单拆成四张表，阶段 4 又把记录/计数拆成两张流水表，阶段 5 把时间线迁到 `timeline_*` 六表；只替换 `MatterPersistence`/`TimelinePersistence` 的映射与原子提交实现。`read()` 在同一读取事务中组装一致快照；`compareAndSwap()` 在写事务内核对 revision，按 ID 差异写业务记录/流水/时间线行、操作回执与新版本，统一提交或回滚；回执 ID 建唯一约束。不能独立读取各张表后拼接不同版本，也不能把状态与回执分开提交。

`MatterState`、`applyEditor`、请求指纹、幂等恢复与冲突重试算法继续复用；适配器仍需做 schema 迁移、字段映射和存储专项验证。时间线已并入事项事务范围，由 `Matter` 投影；`timeline_*` 表只保留旧数据导入与回退。

### 验证与剩余边界

[事务回归](../tests/matter-transactions.test.mjs) 使用生产领域代码，覆盖交替写入、独立仓库并发、写前失败、提交响应丢失、恢复读取失败、重复请求、请求内容冲突、候选状态隔离、过期编辑、删除后的旧操作与旧数据兼容。两个真正的 Node 进程各用独立 SQLite 连接，按阶段 2 的 `matter_meta` + `matter_receipt` + `matter_payload` 表结构与事务，从同一旧版本开始完成 32 次计数，并验证重启重放不重复。`tests/matter-payload.test.mjs` 覆盖 payload 只含 state、解码补默认字段与损坏拒绝；`tests/matter-relations.test.mjs` 覆盖事项/簇/模块/清单的拆分合并、只改标题只产生一条 matter 更新、只增记录/计数只产生 insert、删除差异、剩余字段以及标签/旧时间线导入标记；`tests/schema-migrations.test.mjs` 覆盖版本 1/2/3/4/5 的迁移步骤；`tests/timeline-rdb-service.test.mjs` 覆盖时间线写入可见与 revision、CAS 冲突重放、删除与附件快照。`check-ci` 现为 133 项全通过；ArkTS 编译已通过，模拟器/真机升级验收仍待补。

原生模拟器验证范围与结果见 [开发说明](development.md#2026-11-20-事项一致性修复验证) 和 [卡片清单](widget-technical-validation.md)。真实磁盘耗尽、写入瞬间断电、长期容量、物理设备及正式 Hypium 配置仍未验收。故障注入的拒绝写入与损坏快照不等同于这些场景。
