# 服务卡片验证

2026-11-17 至 18 在 `main@84d107c`、Pura 90 模拟器、OpenHarmony 6.1.1.125 / API 24 上实际操作桌面卡片。物理设备仍待验收。完整范围和环境恢复见 [本轮报告](product-validation.md)。

2026-11-20 按用户要求调整任务分类。卡片展示与交互整体进入后续完善，已有写入操作的数据安全问题优先修复。旧复现保留用于追溯；下表区分本轮修复与后续功能完善。

## 一、已实现功能的 Bug

| 项目 | 优先级与状态 | 复现与完成条件 |
| --- | --- | --- |
| App 与卡片交替写入丢数（F01） | 已修复，11-20 模拟器通过 | 旧版卡片 +1、App 新建、卡片 +1 后只剩 1。当前两张卡交替操作后为 2，新事项保留，冷启动一致；业务测试另覆盖独立进程同时写入。 |
| 注册与设置被旧快照覆盖 | 写入已统一，生命周期压力待验收 | 注册、移除与设置进入相同事务；本轮原有三张卡 ID 保留。新增/移除与更新同时发生、后台退出仍需专项验收。 |
| 失败结果与重试 | 已修复，11-20 模拟器通过 | RDB 拒绝写入时卡片保持旧读数并显示错误；“确认保存”沿用原 ID，解除故障后只追加一笔。容量超限明确报 MAT-SIZE。规则见 [数据一致性实现](data-model.md#数据一致性实现)。 |

## 二、待实现或完善的功能

| 项目 | 实现与验收状态 | 下一步完善 |
| --- | --- | --- |
| 单事项显示与快捷动作 | 11-20 模拟器中 +1、记录、失败重试均落盘，已有两张卡同步更新；副指标真实化与「今日一次」已实现 | 继续验收更多尺寸、后台生命周期和触控体验，并复验副指标与每日一次。 |
| 点击卡片定位事项 | 已能拉起 App，回到之前页面 | 完成对应事项定位。 |
| 汇总内容与尺寸（原 F04） | 基础代码存在，旧版新旧 2×4 卡均显示三行“未设置”，内容裁切；现按 2×4/4×4 分支，并用 `first`–`third` 直接字段绑定三行。模拟器已验证 4×4 桌面卡显示真实三行 | 验证 2×4 桌面卡、0/1/3 个事项与真机表现。 |
| App 配置与预览 | 切换单事项/汇总选择会写入对应 formId 的配置；预览页按“已添加的卡片”逐张展开设置，预览跟随选中卡片，仍为独立组件。模拟器已验证两张 2×2 卡分别显示不同事项 | 验证 2×4 汇总桌面卡、旧卡回退全局默认与真机表现。 |
| 同事项多卡刷新 | 11-20 原有两张单事项卡在计数、记录和重试后均更新 | 继续验证新增/移除卡片及系统更新失败重试。 |
| 清空汇总选择 | 存档为 []，桌面仍显示旧数量 | 在注册 ID 一致性修复后验收桌面空状态。 |
| 主副属性选择、独立副页与滑动 | 完整能力尚未实现 | 按产品规格在后续版本补齐。 |
| 刷新后回到主属性页 | 随副页实现补齐 | 验证刷新、重新加载及系统重启。 |

## 当前实现

- 单事项卡片默认展示 App 内选中的一个事项；未选择时回退到第一个未归档事项。
- 单事项卡片快捷按钮按事项能力显示「记录」「+N」「今日一次」或「打开」，通过 `postCardAction` 发送消息，由 `EntryFormAbility.onFormEvent` 写入事件记录、计数或每日一次去重记录。
- 卡片绑定数据包含 `formDimension` 和每张卡自己的选择：新建 2×2 单事项卡使用单快捷动作，2×4 保留打开与快捷动作；汇总 2×4/4×4 都使用整卡点击、不显示底部按钮，避免三行与按钮重叠。`cardFormDimensions` 按 formId 保存 `singleMatterId` / `summaryMatterIds`；旧卡没有配置时回退全局默认，移除重加后进入新布局。
- 汇总卡三行改用 `firstTitle`/`firstPrimary`/`firstColor` 至 `third` 直接字段绑定，并在构建时直接读取，避免经方法或中间 Builder 传参时状态更新不触发重绘；旧卡片仍保留原分行字段作为回退。根因是汇总行通过 `@Builder` 参数传入，`@LocalStorageProp` 更新后 Builder 参数仍保留默认值；改为 build 内直接读取属性后，模拟器 4×4 桌面卡已显示真实三行。
- App 内「卡片设置」预览同步四尺寸骨架：单事项 2×2/2×4 分别展示单快捷动作与双按钮，汇总 2×4/4×4 都使用整卡点击、不显示底部按钮；预览同时显示单事项副指标和汇总三行真实事项。预览仍使用独立组件，不代表桌面卡片验收。
- 单事项卡片主数值与副指标按模块显示真实数据：记录显示今日与累计次数、计数显示今日与累计、列表显示进度与剩余、日期显示倒计时与截止日期，不再显示模块名罗列。
- 请求包含发送端生成的操作 ID；未确认期间按钮用于确认原请求，绑定数据返回已提交 ID。写入确认后通过 `formProvider.updateForm` 刷新当前卡片，并请求刷新其他已登记实例。
- 汇总卡片展示该卡片选中的最多 3 个事项；清空该卡选择后显示空状态，旧卡缺少 per-form 选择时才回退全局默认。
- 两类卡片都通过 `postCardAction` 的 `router` 动作进入 App。
- App 内「卡片设置」页按“已添加的卡片”逐张选择显示事项，并请求刷新已添加的桌面卡片。
- App 内事项、模块或卡片设置变更后，会通过统一刷新 helper 请求更新已记录的桌面卡片。

## 2026-12-06 每卡独立配置与汇总行修复记录

### 背景与目标

用户反馈两件事：在卡片设置页修改单事项后，所有单事项卡都变成同一个事项；汇总卡选择了事项，App 内预览和桌面卡仍看不到内容。目标是让每张桌面卡独立保存自己的选择，并让汇总卡三行显示真实事项。

### 修改汇总

| 文件 | 修改 |
| --- | --- |
| [Types.ets](../app/entry/src/main/ets/model/Types.ets) | `CardFormDimension` 扩展为 `CardFormConfig`，按 formId 增加可选的 `singleMatterId`、`summaryMatterIds`；字段名 `cardFormDimensions` 保持不变，兼容旧存档。 |
| [MatterSnapshot.ets](../app/entry/src/main/ets/domain/MatterSnapshot.ets) | 校验新增可选字段；旧卡尺寸/表单名为空时仍可读取。 |
| [MatterState.ets](../app/entry/src/main/ets/domain/MatterState.ets) | 增加按 formId 的读取、写入和回退：`cardSingleMatter`、`cardSummaryMatters`、`setCardSingleMatter`、`toggleCardSummaryMatter` 等；旧卡没有 per-form 选择时回退全局字段。 |
| [MatterStore.ets](../app/entry/src/main/ets/store/MatterStore.ets) | 增加 per-card 异步门面，供设置页和卡片绑定数据调用。 |
| [EntryFormAbility.ets](../app/entry/src/main/ets/entryformability/EntryFormAbility.ets) | 添加卡片时读取尺寸和 formName，登记到 `cardFormDimensions`；刷新时按 formId 生成对应类型数据。 |
| [CardData.ets](../app/entry/src/main/ets/widget/CardData.ets) | 单事项和汇总分别按 formId 取数；汇总绑定改为 `firstTitle`/`firstPrimary`/`firstColor` 至 `third` 三组直接字段。 |
| [SummaryCard.ets](../app/entry/src/main/ets/widget/pages/SummaryCard.ets) | 三行不再经过带参数的 `@Builder`，改为在 build 内直接读取 `@LocalStorageProp` 字段；2×4/4×4 都使用整卡点击，不显示底部按钮。 |
| [SingleMatterCard.ets](../app/entry/src/main/ets/widget/pages/SingleMatterCard.ets) | 按 `formDimension` 分支：2×2 单快捷动作，2×4 打开 + 快捷动作；“确认保存”只在存在 `saveError` 时出现，消除成功写入时的闪现。 |
| [Cards.ets](../app/entry/src/main/ets/components/Cards.ets) | 预览子组件字段改为 `@Prop`，父页面选择变化时能重新渲染。 |
| [WidgetPreview.ets](../app/entry/src/main/ets/pages/WidgetPreview.ets) | 设置页改为“已添加的卡片”列表，逐张展开编辑；预览跟随当前卡片；移除单独的“新卡默认”区域；列表 key 带上当前选择，保证芯片选中态刷新。 |
| [matter-transactions.test.mjs](../tests/matter-transactions.test.mjs) | 增加“每张卡片独立保存单事项和汇总选择，旧卡回退全局默认”回归测试。 |

### 调试过程

1. **单事项卡互相覆盖**：原实现只有一个全局 `singleCardMatterId`，所有 formId 共用。改为在 `cardFormDimensions` 中按 formId 保存 `singleMatterId`，旧卡没有自己的值时继续回退全局字段。
2. **选择后芯片高亮不更新**：`@Builder` 中的 `config` 参数可能保留旧对象，且列表 key 只有 formId。现在选中判断直接读当前 store，并让 ForEach key 包含该卡当前选择，选择变化时重建该卡片条目。
3. **汇总卡三行一直“未设置”**：
   - 先在绑定数据中临时把 `summaryTitle` 改成 `DBG:健身|六级考试`，确认 store 已生成正确行数据。
   - 但 `summaryTitle`/`summaryPrimary` 能更新，三行字段仍保持默认值；尝试 JSON 单键、改字段名均无效。
   - 再把表头临时改为直接读取 `firstTitle`，桌面预览显示“健身”，确认 `@LocalStorageProp` 数据已经注入。
   - 根因是汇总行通过带参数的 `@Builder RowItem(...)` 传入，Builder 参数在数据更新后仍保留初始默认值。改为在 build 中直接读取 `this.firstTitle`/`this.secondTitle`/`this.thirdTitle` 后，三行恢复正常。
   - 期间曾怀疑桌面表单渲染进程缓存旧卡片代码，执行过模拟器重启和重新安装；最终修复以直接读取属性为准。
4. **模拟器验收**：
   - 两张单事项 2×2 卡分别显示“六级考试”和“健身”，修改一张不影响另一张。
   - 汇总 4×4 桌面卡显示“健身 / 六级考试 / 书单”三行真实内容。
   - 修改一张汇总卡后，另一张汇总卡保持原选择；App 内预览与当前编辑卡片一致。

### 验证命令与结果

- `node scripts/check-ci.mjs`：114 项通过，0 失败。
- `node scripts/check-docs.mjs`：20 个 Markdown 文件通过。
- `node scripts/verify.mjs --build`：`BUILD SUCCESSFUL`。
- 模拟器：Mate 90 Pro，安装未签名 HAP 后通过 `hdc` 操作卡片设置和桌面卡片完成上述验收。

### 遗留

- 2×4 汇总桌面卡未单独重新添加观察；它与 4×4 共用同一套三行渲染代码。
- 真机尚未验证，本轮为模拟器验收。
- 构建工具可能在 [app/build-profile.json5](../app/build-profile.json5) 留下仅换行的差异，不含功能改动。

## V1 限制

服务卡片先作为高频查看和记录入口，不承载完整编辑、模块配置和复杂管理操作。
独立滑动若不可行，按 [产品规格](../PROJECT_SPEC.md) 第 11 节评估降级方式，不能将“待验证”自动写成“不支持”。
验收失败时记录现象和复现步骤；重要产品取舍更新 [决策](../DECISIONS.md)，当前阻塞更新 [任务](../TODO.md)。
