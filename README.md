![ToDone · 先记下一件事，再决定怎么用。亮纸首页与夜纸双日时间线](docs/images/todone.jpg)

# ToDone

**一款为 HarmonyOS NEXT 设计的个人事项应用。** 只写「校园影展布展」就能保存。等场地定下来，再补时间、展签清单和现场备注。在首页看进度，切到时间线找空档。

[界面设计](docs/design-principles.md) · [产品规格](PROJECT_SPEC.md) · [运行项目](docs/development.md) · [开发进度](TODO.md) · [变更记录](CHANGELOG.md)

> 课程团队项目。截图来自 Pura 90 模拟器（API 24），使用同一组影展示例数据。第 04、05 节展示开发版的清单交互与桌面卡片，主分支的实现进度见[当前任务](TODO.md)。[查看 9 张全屏原图](docs/screenshots/README.md)

## 01　从一个名字开始

创建时不用先选「任务」「日程」或「习惯」。**时间、标签、计数、列表、备注**可以自由组合。从首页点加号，五项都留给用户选。从时间线点加号，直接展开时间段。

![首页新建只需名称，时间线新建默认展开时间段，编辑布展时四项已启用](docs/images/capture.jpg)

## 02　给正在看的两张卡更多空间

「每日速写」用一排圆点表示最近 14 天的打卡，「沿河慢跑」用柱高表示 7 天的跑量。常驻卡堆只展开中间两张，翻过的卡片留下标题。切到按日筛选或搜索，卡片收成紧凑摘要，方便扫读。

长按一张卡，向右拉可以看全局，向左推可以找落点。**插进卡缝是排序，停在卡面是关联。** 相关事项靠在一起，共用侧边色标，省去给文件夹起名的步骤。

![翻卡后的打卡与里程、拖动时的全局视图、插入和关联两种松手反馈](docs/images/cards.jpg)

## 03　沿着同一刻度，对照今天和明天

17 日的布展占用 14:00–16:00。顺着刻度往右看，18 日的羽毛球和设计史之间还空着半小时。向下拉开周条，先看月历与选中日的安排，再展开到整月。

![双日网格共用时刻刻度，月历用日期圈提示安排，全屏月历展开日程条](docs/images/calendar.jpg)

## 04　把查看、执行和编辑分开（开发版）

在时间线上点开便签，可以确认布展时间和地点。进入详情，点一整行就能勾选「挂好相框」。需要增删步骤或关联「冲洗胶卷」时，再进编辑页。关联事项保留自己的记录，引用只允许一层。

![布展日程抽屉、清单详情和夜纸模式下的关联事项选择器](docs/images/focus.jpg)

## 05　从桌面完成下一步（开发版）

桌面支持单事项卡和最多三项的汇总卡。每一行都能独立翻页，也可以指定哪些信息放在主页、副页或隐藏。勾选「挂好相框」后，进度从 **2/4** 变成 **3/4**，下一项「调试展灯」出现在原位。点标题打开详情，第三项已经划掉。

![汇总卡设置、桌面操作前后进度对照、应用详情的第三项已完成](docs/images/widget.jpg)

## 墨纸的视觉取舍

- **纸色分层，墨色读字。** 页面与卡面只差一层浅色，细实线划出卡片，虚线分隔卡内信息。亮纸和夜纸沿用相同的阅读顺序。
- **朱红留给动作和时刻。** 加号、当前时间线和需要注意的状态共用强调色。标签色把日期圈与便签连起来，左侧色杠标记卡片之间的关联。
- **数字按场景排版。** 布展读剩余步骤，速写读连续天数，慢跑读里程。空间紧张时先收起次要信息，保留主要读数和操作。

## 从界面读代码

应用使用 ArkTS、ArkUI 和 Stage 模型。卡堆、时间线与桌面卡片读取同一个 `Matter`。时间段由事项投影生成，首页与时间线共用创建和编辑页。

| 设计问题 | 实现入口 |
| --- | --- |
| 一件事如何组合多种信息？ | [创建与编辑](app/entry/src/main/ets/pages/CreateMatter.ets) · [模块规则](docs/module-system.md) |
| 两张长卡如何分配高度？ | [信息选择](app/entry/src/main/ets/domain/CardInsight.ets) · [卡堆布局](app/entry/src/main/ets/components/CardStackLayout.ets) |
| 日程如何出现在两天的网格里？ | [事项与排程](app/entry/src/main/ets/domain/MatterSchedule.ets) · [时间线布局](app/entry/src/main/ets/domain/TimelineLayout.ets) |
| 怎么区分连续计数与失败重试？ | [开发版桌面请求队列](https://github.com/Qi1e/ToDone/blob/2aa2490e85b5cf2ea6f674524fc29916309391b0/app/entry/src/main/ets/domain/DesktopQueue.ets) · [事务与回执](app/entry/src/main/ets/domain/TransactionalMatterRepository.ets) · [RDB 存储](docs/data-model.md) |

## 运行与验证

1. 用 DevEco Studio 打开 [`app/`](app/)，同步依赖，配置本地签名。
2. 选择 HarmonyOS 模拟器或已连接设备，运行 `entry`。首次启动的默认示例与图中影展数据不同。
3. 演示时可创建一个带时间段和列表的事项，切到时间线查看，再返回首页核对进度。要复现第 05 节的桌面勾选，可使用[桌面卡片开发版](https://github.com/Qi1e/ToDone/tree/2aa2490e85b5cf2ea6f674524fc29916309391b0)，从「设置 → 桌面服务卡片」添加并绑定。

在仓库根目录可运行以下检查。

```sh
node scripts/check-docs.mjs       # 本地文档路径
node scripts/check-ci.mjs         # Node 24+，脚本语法及可移植业务测试
node scripts/verify.mjs --build   # 需先按照开发说明配置 tools.local.json
```

Node 测试、ArkTS 构建与设备验收分别记录。复盘入口仍为占位，提醒送达、平板适配及物理设备上的卡片表现仍待验证。详见[当前任务](TODO.md)与[服务卡片验收](docs/widget-technical-validation.md)。

[开发说明](docs/development.md) · [设计原则与核对步骤](docs/design-principles.md) · [技术决策](DECISIONS.md) · [协作开发](CONTRIBUTING.md) · [工作约定](AGENTS.md)
