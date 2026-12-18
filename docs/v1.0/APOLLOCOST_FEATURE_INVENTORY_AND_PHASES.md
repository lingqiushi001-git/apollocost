---
title: ApolloCost 全量功能清单与分阶段实现规划
domain: 财务产品
source_bot: Antigravity
type: 功能清单与分阶段规划
status: 已定版
date: 2026-12-07
---

# ApolloCost 全量功能清单与分阶段实现规划

> [!IMPORTANT]
> **历史基线与 SSOT 替代声明（2026-12-18）**：本文档为 2026-12-07 冻结 `v0.9` 基线（96 文件 / Schema v44）时的初期盘点快照。其中关于「排除会员付费」「R06 仅限整单 `splitLines`」「R12 零容忍阻断」「R13 仅提示手动确认」以及底部右侧默认 `✦` 按钮的表述**已被后续签收定案推翻**；最新活跃口径一律以 [docs/v1.0/README.md](./README.md)、[PRODUCT_RULES_DECISION_LIST.md](../../PRODUCT_RULES_DECISION_LIST.md)（含 [WAVE2_EXECUTION_PLAN.md](./WAVE2_EXECUTION_PLAN.md)）及 [IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md) 为准。

> [!NOTE]
> 本文档基于对 [prototype/Sources/](../../prototype/Sources) 历史 `v0.9` 阶段全部 **96 个 Swift 源码文件（49,561 行，Schema v44）** 以及 [docs/archive/](../archive) 历史盘点文档的只读深度审计整理而成，作为 **Mac 1.0 收口与 iOS 1.0 全量对等复刻** 的初期基线锚点。
>
> - **核心基线原则**：Mac 端 4.96 万行源码功能底座完备，早期 iOS HTML 原型仅作视觉探路、不代表目标范围；**iOS 端确定做 100% 全量功能承接**，确保双端业务能力完全一致；**账单导入、OCR 识别与多币种管理**提升至 Phase 1 高优先级先行落地；另独立预留 **AI 对话 / Agent 模块**（底部悬浮胶囊 + 右侧独立悬浮星芒按钮），**现阶段暂缓规划具体设计**。

---

## 一、源码资产与 iCost Mac 原版全貌总览

### 1.1 源码与原版规模对照

| 盘点维度 | 实测事实数据 | 说明与依据 |
|---|---|---|
| **现行 Swift 源码总量** | **96 个 `.swift` 文件 / 49,561 行** | 冻结基线 `v0.9-baseline`，`baseSchemaVersion = 5`、`currentSchemaVersion = 44` |
| **原版 iCost Mac 基准** | iCost Mac 4.7.1（`20260921034701`） | 含 `P01–P12` 12 类核心页面、4 固定主导航区、设置 **12 组 31 行**（29 个菜单入口 + 2 个独立功能行） |
| **核心领域引擎规模** | 模型与仓库 9,590 行 + 分期 5,935 行 + 周期 3,713 行 | 核心财务逻辑高度集中于纯领域层，其中约 91.3% 代码不依赖 AppKit |
| **本地测试与工具资产** | 3,500+ 分类/银行/系统图标 + 2 套数字字体 + 5 套核心回归脚本 | 详见 [prototype/Resources/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Resources) 与 [run-core-regression.sh](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/scripts/run-core-regression.sh) |

### 1.2 实现现状三态分层矩阵

基于 [MAC_FEATURE_COVERAGE.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/MAC_FEATURE_COVERAGE.md)、[PROJECT_PROGRESS_CURRENT.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/PROJECT_PROGRESS_CURRENT.md) 与源码核验，所有能力明确划分为三类：

| 状态分类 | 包含功能域与能力 | 关键事实与限制说明 |
|---|---|---|
| **已实现（Mac 主干闭环）** | 账本首页三列总览、日历与热力图、记账小票；支出/收入/转账/退款记账表单与四则计算器；多账本/两级分类/标签管理；多周期预算与结转；完整资产分组/信用卡周期/借入借出；5 周期 7 卡片统计与单分类下钻；消费分期与周期计划；存钱计划；多维搜索与 8 项批量操作；模板 CSV/微信 CSV/12 图 Vision OCR/3 表 Excel 导出；POSIX 锁 + v3 备份包与独立恢复副本；24 项本地偏好设置与中英文切换 | 主干财务逻辑已高度完备；部分 UI 浅色/窄窗视觉配对与 `0ee632` 同日开户跨币余额复验见 [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) |
| **半成品 / 受限范围** | 1. **多币种**：仅支持 `CNY`/`USD`/`HKD`/`GBP` 四币种及离线参考/自定义汇率（**无实时在线汇率**），外币信用/借贷及非白名单跨币种端点受限<br>2. **账单导入**：支持标准模板 CSV/单表 XLSX 与微信限定 CSV（拒绝 `.xls`、多表与自由列映射，**不含支付宝账单文件导入**）<br>3. **智能录入**：支持截图 OCR 与 `apollocost://quick_record` 外链（仅 CNY，仅开草稿不静默落账；无语音/纯文本/系统快捷指令）<br>4. **自动调度**：周期自动入账仅在**应用前台**执行、每日提醒仅限**应用内横幅**（无后台任务与系统推送）；存钱计划仅更新虚拟进度不改账户流水 | 这些受限边界均在代码校验层显式防呆，不会产生静默错账 |
| **明确未实现 / 暂缓 / 不纳入** | 1. **iCloud 云同步**：设置页只读关闭（规划至双端同步阶段，严禁碰原版 iCloud）<br>2. **密码保护 / Touch ID 锁屏**：设置页只读关闭，本地备份未加密<br>3. **记账位置与记账地图**：设置页灰置，不请求定位权限<br>4. **原版云阻塞项（`DEFERRED_DEPENDENCIES.json`）**：分类分享链接云导入（HTTP 401）、全局图标样式入口<br>5. **主动不纳入个人/Mac 版**：会员付费订阅、iOS 桌面/锁屏小组件与 Watch 端（部分适合 iOS 1.0+ 增补） | 参考 [DEFERRED_DEPENDENCIES.json](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/stage2-work/DEFERRED_DEPENDENCIES.json) |

---

## 二、ApolloCost 全量功能清单（12 个现存核心功能域 + 1 个暂缓独立 AI 域）

### 域 01｜应用框架、账本总览、日历与记账小票

- **核心源码**：[ApolloCostApp.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ApolloCostApp.swift)、[LedgerStartup.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStartup.swift)、[LedgerViews.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerViews.swift)、[ReplicaOverview.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaOverview.swift)、[LedgerCalendarCellDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerCalendarCellDisplay.swift)、[LedgerReceipt.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerReceipt.swift)、[ReplicaReceipt.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaReceipt.swift)、[LedgerOrdinaryEntryRoute.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerOrdinaryEntryRoute.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **1.1 应用启动与数据模式** | 支持 3 种启动模式：① 标准安装目录迁移（先原子复制旧数据并初始化独立偏好作用域，Fail-Closed 防污染）；② 便携预览模式（`ApolloCost Preview Data/` 校验 `.apollocost-preview-scope` 标记，缺失时原子生成虚构账本）；③ 恢复副本独立实例（`--open-restored-copy`，顶部提示「正在查看恢复副本」且禁用外链接收）。注册 `ICDIN-Bold` 与 `Quicksand-Bold` 字体；默认 `980×680` 最小窗口与 `1335×1027` 初始窗口；应用激活及每 30 秒前台触发周期计划扫描。 |
| **1.2 主导航与多窗口草稿保护** | 左侧栏按用户配置顺序展示「账本 / 统计 / 资产 / 存钱 / 可选侧栏记账 `+` / 固定设置 / 本机保存提示」；全局快捷键 `Cmd+N` 记账；通过 `localSheetOwners` 互斥锁防止同一或跨窗口覆盖普通记账、复制、模板、外链、资产创建与详情弹窗；支持「秒开模式」（仅首次启动或回前台活跃时触发）；首页顶部集成基于 `TimelineView` 的应用内每日记账提醒横幅。 |
| **1.3 账本首页三列总览** | 按宽度自适应比例展示：周/月/年三周期切换（状态持久化于 `ReplicaOverviewCycle.v1`）；4 张顶部指标卡——**总支出卡**（`Decimal` 精确汇总防大额溢出）、**剩余预算卡**（含结转可用预算与剩余日均，可关闭）、**待报销卡**（支持按当前周期或跨全日期统计，点击入报销管理）、**净资产卡**（总资产/总负债与小眼睛隐私隐藏 `••••`）。 |
| **1.4 交互式图表群** | ① **收支统计图**：支出/收入/结余三态、柱状/折线图切换、均值虚线、拖拽悬浮气泡联动右侧日历选日；② **净资产趋势图**：净资产/总资产/总负债三态，按今日实线/未来虚线分段（受截止日与归属开关影响）；③ **分类详情环形图**：支出/收入切换、一级/全部分类聚合、同比/环比增量（`▲/▼`）显隐、`ReplicaDonutCalloutLayout` 防重叠引线排布，点击下钻分类统计或派生明细。 |
| **1.5 收支日历与热力图** | 周/月 7 列日历（周日/周一首列随偏好切换），无流水显示农历（初一显月份），年模式 6×2 月网格；**热力图算法**：选中日优先主题色（`alpha 0.35`），否则按日净差 `\|支出-收入\|` 分 3 档着色（`≤500` `0.15`、`500–1000` `0.20`、`>1000` `0.40`）。 |
| **1.6 日账单列表与原位批量** | 周/月显选中日、年模式按选中月倒序展开，支持每日折叠与小计；展示备注优先、退款/优惠原额划线+净额、分期期次角标、标签/报销角标、图片缩略图、转账派生费用/优惠与退款收入行；长按 0.5 秒进入原位批量编辑，右键支持复制账单；右下悬浮 `+` 按钮长按 0.5 秒弹模板列表。 |
| **1.7 记账小票生成与分享** | 读取单日未排除收支记录（含派生项），支持按账本切换、全部/仅支出/仅收入模式、一级/二级分类筛选；支持编辑小票副标题（默认「不止记账，更是生活方式」）、滚轮切换小票日期、生成 `No.yyyyMMddHHmmss` 单号与条形码；通过 `ImageRenderer`（2x 强制浅色）导出 `NSImage` 并唤起系统分享面板。 |

---

### 域 02｜记账表单、时间选择、计算器、复制、模板与外链

- **核心源码**：[LedgerModels.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerModels.swift)、[LedgerViews.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerViews.swift)、[ReplicaAmountPanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaAmountPanel.swift)、[ReplicaControls.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaControls.swift)、[ReplicaCalendarDatePanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaCalendarDatePanel.swift)、[ReplicaPreciseTimelinePanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaPreciseTimelinePanel.swift)、[ReplicaTwelveHourTimelinePanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaTwelveHourTimelinePanel.swift)、[LedgerPreciseTimelineSelection.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPreciseTimelineSelection.swift)、[LedgerFlexibleDayPeriod.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerFlexibleDayPeriod.swift)、[LedgerClockDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerClockDisplay.swift)、[ReplicaEntryCopy.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaEntryCopy.swift)、[ReplicaTemplatePanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaTemplatePanel.swift)、[ReplicaTemplateUIPolicy.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaTemplateUIPolicy.swift)、[LedgerExternalEntryURL.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerExternalEntryURL.swift)、[ExternalEntryURLCoordinator.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ExternalEntryURLCoordinator.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **2.1 记账表单与双样式选项条** | 支持支出/收入/转账三态切换（资产停用隐藏转账；记住上次属性按偏好恢复）；支持**草稿跨账本切换**（自动重配账户/默认分类；模板与外链锁定账本）；7 列分类网格支持二级弹窗或原地展开、可选隐藏一级分类；转账模式显示转出/转入卡与一键交换。选项条支持**标准样式**（6 项可排序显隐）与**简洁样式**（固定紧凑图标胶囊）；支持独立「账单标记」弹窗（不计收支/不计预算）、备注自动推荐（去重近 6 条）。 |
| **2.2 四则计算器与键盘输入** | 软键盘 4×4 布局（支持标准/较大高度、1-9 升序或 789 倒序、删除键 3 个位置、乘除复用 `+ ×`/`− ÷` 开关）；双操作数精准 `Decimal` 运算（乘除要求精确到分，禁连续三数算式）；同步绑定物理键盘数字、运算符、回车、退格与 Esc；「保存再记」按新建/编辑差异重置草稿并支持跨账本无缝连续录入；人民币空金额自动补 0；「选择账户提醒」防漏选账户。 |
| **2.3 四种时间选择面板与时钟引擎** | 打开时锁定偏好快照：① **日历样式**（7 列月历 + 年月快速切换 + 内联时间胶囊，24h 支持输 `1234` 瞬译 `12:34`，12h 支持中文时段与 `13→3` 容错）；② **日期滚轮**（3D 圆柱透视 `NSScrollView` 年月日滚轮）；③ **24h 精确时间轴**（367 天动态滑动窗口防边界覆盖）；④ **12h 灵活时间轴**（4 滚轮含凌晨/早上/上午/中午/下午/晚上 6 时段，底层 24h 环跨段自动反算）。全局 `LedgerClockDisplay` 响应式渲染 24h/12h 格式。 |
| **2.4 账单详情原地修改与账单复制** | 详情支持原地单字段修改（分类、跨本移动、时间、金额/组合、币种汇率、账户、备注、标签、附件、费用优惠、报销、排除标记），每次写入执行**编辑快照乐观锁校验**；分期已入账流水允许修改标签/统计标记等未锁元信息。**账单复制**严格限定当前账本人民币简单收支/转账，拒绝含退款/报销/分期/周期/借贷/外币/组合/附件/费用优惠/失效分类的记录，时间可按偏好选当前时间或原时间 `+10ms`。 |
| **2.5 记账模板系统** | 支持从详情「存为模板」或模板面板新建/编辑/删除（重名校验、≤60 字、同批并发检测）；按收支转三组折叠展示，实时读取最新分类名称与图标；应用时捕获不可变快照防中途删模板崩塌；受 `templateShortcutsEnabled`（快捷开关）与 `returnsHomeAfterTemplateEntry`（普通保存自动关闭层叠弹层退回首页，保存再记保留连续录入）控制。 |
| **2.6 外部 URL Scheme 快捷记账** | 支持 `apollocost://quick_record`（预览版 `apollocost-validation://`）；空参数开空白人民币支出草稿；带参数强制 `v=1` + UUID `request_id` + 允许参数白名单（≤8 KiB、仅 CNY、备注 ≤1000 字）；`ExternalEntryURLCoordinator` 确保仅落内存确认草稿（**绝不自动入账**），先校验账本/账户/分类合法性、防冷启动丢请求、同 `request_id` 会话级去重并在文档注入不可变 `externalRequestID` 持久化防重放；多草稿弹窗并发冲突时拒绝覆盖。 |

---

### 域 03｜特种财务交易闭环（转账派生、组合付款、退款、报销）

- **核心源码**：[FinanceModels.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/FinanceModels.swift)、[LedgerStore.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStore.swift)、[LedgerViews.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerViews.swift)、[ReplicaTransferDerivedDetail.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaTransferDerivedDetail.swift)、[ReplicaSplitAccounts.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSplitAccounts.swift)、[ReplicaRefundIncomeDetail.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaRefundIncomeDetail.swift)、[LedgerRefundConversion.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRefundConversion.swift)、[LedgerReimbursementDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerReimbursementDisplay.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **3.1 转账手续费与优惠派生** | 转账支持独立指定扣费账户与优惠入账账户，并在首页/搜索/统计中投影为 `transfer-fee` 支出与 `transfer-discount` 收入派生行；`ReplicaTransferDerivedDetail` 展示完整派生详情与原转账跳转，支持精准删除单侧手续费或优惠（周期托管转账禁止删）。 |
| **3.2 支出多账户组合付款** | `ReplicaSplitAccountsPanel` 支持单选/组合切换、账户搜索、已选胶囊横滑与单账户行编辑；**规则**：限人民币普通支出、至少 2 个不同账户、各行分摊金额 `>0` 且总和严等于总支出、最多仅允许 **1 个** 账户挂接优惠；落账后按各分摊行分别扣减账户余额，详情支持改回单账户。 |
| **3.3 全形态退款与退款收入派生** | 支持部分、多次、跨账户、跨月/年及超额退款（退款日期不可早于原消费）；**顺序冲抵算法**按 `date → createdAt → id` 冲抵实付额，超额部分生成虚拟「退款收入」行（支持独立开关 `refundIncomeExcluded` 不计收支）；外币消费先在原币累加扣减再折算人民币防 1 分舍入偏差；跨币种/第三币种退款持久化 `LedgerRefundConversionSnapshot` 与 `thirdCurrencyRefundPosting`；支持撤销整组/单笔退款；「显示退款入账」开关控制列表隐去普通凭证但保留超额收入与经济汇总。 |
| **3.4 报销全生命周期** | **单笔报销**：时间须在原消费至 `now` 之间，限人民币账户（可不选）；**少额二选一**：①「留在待报销」（拆单缩减原支出并生成差额待报销新单；外币/组合付款禁拆单）；②「直接结案」（原单置 `completed`，生成差额支出单计入统计）；**超额报销**自动生成超额收入调整单。<br>**批量报销**：按原消费秒级时间顺序贪心分摊实收额并生成分组凭证与差额单；**整组撤销**联动恢复全部关联源单；支持跨账本只读浏览（严格禁写非打开账本记录）；支持修改收据金额/账户/时间并重算差额；提供「显示报销入账」「待报销统计全部日期」开关。 |

---

### 域 04｜多账本、分类、标签与图标体系

- **核心源码**：[ReplicaBooks.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaBooks.swift)、[ReferenceBookPresets.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReferenceBookPresets.swift)、[ReplicaCategories.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaCategories.swift)、[ReplicaTags.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaTags.swift)、[ReplicaIconCatalog.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaIconCatalog.swift)、[SystemIconPreferences.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/SystemIconPreferences.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **4.1 多账本全生命周期与预设** | 双列网格管理（独立弹窗或嵌入设置）、切换/新建/编辑/复制（仅复制结构不复制流水）/归档/恢复；删除非默认账本需经过 **4 位随机数字校验码（1000–9999）** 二次确认，删前自动备份且级联清除该账本全部流水/计划；内置 **9 套场景预设模板**（日常/旅游/宝宝/汽车/宠物/装修/结婚/人情/生意），从 `presetCategory.plist` 解码两级分类树；本位币目前锁定人民币。 |
| **4.2 两级分类管理与批量迁移** | 支出/收入双 Tab（支持跨账本管理而不切换主账本）；一级展开 7 列二级网格；新建选图标未手动改名时自动同步分类名；单分类支持改名/改色（11 预设 + `ReplicaColorWheel`）/改图标/拖拽排序/查账单/归档（一级联动二级）/一二级互转（含子类时拦截转二级与删除）；**批量编辑**支持整组勾选、批量查账单（含拆分行与无 ID 同名旧流水）、批量换色、批量归档、批量删除未使用分类、**数据迁移（需 4 位随机校验码确认不可逆）**；支持本机 JSON 分层导入与预览。 |
| **4.3 标签与标签分组管理** | 账本级总开关 + 流式标签云（自定义分组 + 默认分组折叠）；标签支持系统灰/自定义色（色轮）、组内拖拽排序、移动到分组、按标签跳搜索、归档/恢复、删除未使用标签；删除非空分组将成员安全退回默认分组；`ReplicaRecordTagLabels` 负责流水行 `#标签` 渲染。 |
| **4.4 三族图标库与系统图标定制** | `ReferenceIconPicker` 加载线性图标、Emoji、彩色 PRO 图标三套 plist（共 3,500+），支持分组导航与中英文/资源名去重搜索；`ReplicaSystemIconCatalogView` 管理 23 个固定系统衍生角色图标（全局切换「线性」/「浅底彩色」两种风格；单图标支持自定义 HEX 色、导入 PNG/JPEG/HEIC/TIFF 自定义图、一键还原默认色）。 |

---

### 域 05｜预算管理与跨期结转体系

- **核心源码**：[ReplicaBudget.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaBudget.swift)、[FinanceModels.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/FinanceModels.swift)、[LedgerStore.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStore.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **5.1 三周期预算与 41 年连续日历** | 支持周/月/年预算管理，完整遵循自定义周起始日（周日/周一）与月起始日（1–28 日），采用固定 `storageAnchor` 确保修改周期偏好不丢失历史预算键；日期选择配备月面板、1900–2100 年面板及基于 AppKit 自绘的 41 年连续周预算日历（单画布命中计算无复用错位）。 |
| **5.2 总预算与自动结转气泡** | 点击总预算弹计算器设置，支持「设为默认」与「合计预算（汇总全一级分类预算）」，支持重置/删除当期预算；**跨期结转**：按周/月/年独立配置结转开关与起算日，支持正/负剩余结转，存在结转时旁侧 `info.circle` 弹出精确锚点说明气泡（展示本期预算、结转预算、本期支出、可用余额）。 |
| **5.3 一/二级分类预算与排除** | 列示活跃一级支出分类（进度条+两位小数使用率+可用/超支），有子类可下钻二级并支持「合计」回写一级；右键可查该周期分类明细或切换「不计预算」；会话内新排除的分类保留展示并标「不计入」胶囊且拦截改额，防操作后瞬间消失引发困惑。 |

---

### 域 06｜资产、账户分组、排序、信用卡与借入借出

- **核心源码**：[ReplicaAssets.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaAssets.swift)、[LedgerAssetsUIPolicy.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAssetsUIPolicy.swift)、[LedgerAssetOwnerDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAssetOwnerDisplay.swift)、[ReplicaAccountGroups.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaAccountGroups.swift)、[ReplicaAccountSort.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaAccountSort.swift)、[ReplicaAccountDetail.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaAccountDetail.swift)、[ReplicaBorrowManager.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaBorrowManager.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **6.1 资产总览、策略与多账本归属** | 50%/50% 左右分栏（左侧净资产/总资产/总负债/借贷快捷条/折叠分组，右侧嵌入详情）；支持小眼睛隐藏金额、快捷切账本、「仅统计至今日」截止计算（同步截断资产趋势图未来期）；`LedgerAssetOwnerDisplay` 在多账本与归属开关同时开启时控制纯展示层可见性；进入记账时锁定资产启用状态防中途修改破坏草稿。 |
| **6.2 资产分组与记账账户独立排序** | 9 底层类别/80+ 细分子类型归属 6 默认组（资金/信用/充值/理财/应收/应付）及无限自定义分组；`ReplicaAccountGroups` 复用支持「资产分组」与「已归档账户」，支持添加/改名/删组（成员退回默认组）、弹窗跨组移动、分组拖拽排序，执行全局删除/排序前审计跨账本写权限；`ReplicaAccountSort` 独立管理记账账户顺位并带「重置」及切本失效保护。 |
| **6.3 账户生命周期与信用卡/借贷周期** | 三级开户引导（类型分组 → 带字母索引的银行目录 `banks.json` → 差异化表单）；信用卡支持总额度、1–31 日账单日（31 显示月末）、固定日期或账单日后 N 天二选一还款日、出账日计入当期开关、还款提醒时间（提示当前无法开启通知）、`CreditBillingCalendar` 已出/未出切换与一键还本期账单、分周期可折叠流水；详情页支持余额调整（可选是否计入收支）、修改/删除期初余额、隐藏、归档二选一（仅归档 vs 归档且不计资产）、空流水账户 **4 位校验码** 删除（有流水引导归档）。 |
| **6.4 借入借出合同与本息收还款** | 独立 `ReplicaBorrowManager` 双 Tab 视图，支持「仅当前页 / 同时显示在资产首页」开关与已归档视图；汇总严格校验隐藏账户与估值溢出，无法完整计算时明确降级报错绝不虚报 `0`；借入/借出专用合同表单与 `ReplicaLoanPayment` 收还款支持拆分**本金与利息**（填利息同步生成利息支出/收入并绑定展示关联账户）、凭证附件与到期日。 |

---

### 域 07｜多维统计与单分类深度下钻

- **核心源码**：[ReplicaStatistics.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaStatistics.swift)、[LedgerStatistics.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStatistics.swift)、[LedgerStatisticsDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStatisticsDisplay.swift)、[ReplicaCategoryStatistics.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaCategoryStatistics.swift)、[ReplicaStatisticsSettings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaStatisticsSettings.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **7.1 5 周期多维筛选与瀑布流布局** | 支持周/月/年/全部/自定义范围（后两者受 `allowsCustomStatisticsRange` 控制，范围模式隐藏趋势图）；支持标签多选（任意/所有匹配）、多账本、多账户筛选及独立重置；自研 `StatisticsWaterfall`（1/2/3 列自适应）严格按用户自定义顺序排版 7 张卡片。 |
| **7.2 7 大统计卡片精确核算** | ① **收支统计**（8 项：支出/收入/结余/日均/退款/退款收入/优惠/手续费；扣减精准退款分摊并纳入转账派生费用/优惠与超额退款收入）；② **分类详情**（环形图防重叠引线 + 排行榜 + 环比切换）；③ **账单汇总表**（周期明细倒序、支持隐藏无消费日、结余染色开关）；④ **收支趋势图**（三态、柱/折切换、均值线、点选跳转）；⑤ **资产趋势图**（三态、截至今天截断、断点处理、万元单位格式化）；⑥ **流转统计**（还款/收款/转账/充值/借入/借出 6 项独立端点判定）；⑦ **报销统计**（待报销/已报销/报销入账/报销收入 4 项，直达报销管理）。 |
| **7.3 单分类深度统计与图表排序** | 支持普通分类与 3 种系统派生分类（`transfer-fee`/`transfer-discount`/`refund-excess`）；展示 4 KPI（受 `showsNonConsumptionPeriods` 控制均值分母）、分类趋势图（自适应气泡）、可折叠每日明细及纯账单排序视图（时间/金额升降序）；点外本账单自动切本进详情、关闭自动切回；`ReplicaStatisticsSettings` 支持 7 图表拖拽/方向键排序与重置。 |

---

### 域 08｜消费分期引擎（5,935 行重型模块）

- **核心源码**：[LedgerInstallment.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerInstallment.swift)、[LedgerInstallmentLedger.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerInstallmentLedger.swift)、[ReplicaInstallments.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaInstallments.swift)、[ReplicaInstallmentArchivePage.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaInstallmentArchivePage.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **8.1 准入条件与 4 档高精度引擎** | 仅限当前账本非共享、未归档、未隐藏的普通人民币信用卡（设非负额度）+ 活跃支出分类；最多 **60 期**；全整型分/厘算术配溢出守卫；支持 **0 位（含整数利息开关）、1 位、2 位（默认）、3 位厘级（`milles` 精准合同分摊，入账时逐项四舍五入至分，预览合并单期后统一舍入）** 4 档精度，以及 **3 种舍入（四舍五入/向上/向下）× 首尾期差额归属 = 6 种策略**。 |
| **8.2 利息、历史期与日期锚点** | 支持利息「分期入账 vs 首期一次性入账」及「分期占用额度 vs 创建时全额占额」；支持起始期数 `startTerm`（`1…k-1` 自动置为历史期不生成账单、不占额度）；按月日期顺延自适应月末天数钳位（1/31→2/28→3/31）并校验本地有效时刻。 |
| **8.3 提前计欠（GI）、专项恢复与可用额度** | 支持本金及利息创建时提前计欠（只读虚拟欠款投影 `virtualDebtMinor`，待真实流水入账后自动消减）；支持 **分期专项额度恢复**（随已入账本金递减）；信用卡实时可用额度精算：`总额度 + 账面余额 - (待入账本金 - 剩余恢复额) - 待入账一次性占额利息`。 |
| **8.4 元数据（GL）与本息原子双流水** | 支持报销、不计收支、不计预算、标签与显式空备注；每期确认入账同事务生成**本金支出流水**（带分类/报销/标签）+ 利息 > 0 时的**分期利息流水**（强制无分类/无标签/不报销），反向强绑定且严格顺序入账。 |
| **8.5 三轨编辑、完结、归档与删防护** | 未入账计划拆分为**核心信息 / 计算设置 / 元数据备注**三轨隔离编辑与乐观锁比对；手动「提前入账」幂等防重并弹快捷「还款」按钮带入当次分期总额；「完结」二选一（补全剩余账单 vs 直接关闭尾部期不生成流水）；独立归档页区分消费分期/账单分期空态；已归档删除可选连删账单或仅删计划（保留只读上下文转普通支出）；全链路锁死所属信用卡/分类/账本非法改删，禁直接对分期流水挂退款/报销。 |

---

### 域 09｜周期记账引擎（3,713 行重型模块）

- **核心源码**：[LedgerRecurring.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRecurring.swift)、[LedgerRecurringLedger.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRecurringLedger.swift)、[ReplicaRecurring.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaRecurring.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **9.1 类型、外部转账与跨账本支持** | 覆盖支出、收入与转账；普通收支绑定当前目标账本非信用/非借贷普通账户 + 一级分类；周期转账支持**单边留空作 `[外部账户]`**、独立手续费与优惠（优惠 ≤ 本金）；表单「关联账本」可跨账本保存并自动过滤账本内有效账户/分类/标签。 |
| **9.2 复杂调度、终止条件与时区锁定** | 支持按日/按周（1–365 间隔 + 星期日～六多选，UTC 基准防历史跳日）/按月（1–31 日矩阵 +「最后一天」开关）；点选星期/月日芯片自动切频次；支持开始日、永不结束/结束日期、不限次数/1–10,000 次双重终止条件，全量校验 1900–2100 范围并锁定计划创建时区。 |
| **9.3 外币动态折算与标签保护** | 收支/转账均支持外币（外币普通账户禁用报销）；每次确认入账前实时拉取目标账本最新汇率并在确认框展示折算结果与落地汇率 `executionExchangeRate`；未执行计划保留曾关联的已归档标签不丢失。 |
| **9.4 前台自动执行、幂等令牌与生命周期** | 提供账本级「在此设备执行周期记账」开关，严格限定**仅应用在前台时自动入账当天到期项（`startOfDay == due`），历史漏期只提醒由用户手动确认**；手动入账使用一次性 `pendingOccurrenceID` 令牌 + 防双击状态 + 领域层幂等返回；支持暂停/继续；**仅 0 次执行计划允许编辑**，有执行历史立即锁定防篡改；删除计划保留全部历史流水；普通编辑流程禁止改删周期自有流水。 |

---

### 域 10｜存钱计划、全局搜索与共享批量编辑

- **核心源码**：[ReplicaSavings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSavings.swift)、[ReplicaSearch.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSearch.swift)、[LedgerSearch.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerSearch.swift)、[LedgerPriceSearchPolicy.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPriceSearchPolicy.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **10.1 存钱计划（虚拟目标）** | 仅限 CNY 账本；管理存钱目标进度条、更改关联参考账户及存入/取出流水（防超额取出与切账本/并发写入冲突）；**明确账务边界：仅更新计划进度，不生成真实资金流水、不改变账户余额**。 |
| **10.2 全局搜索、筛选与 12 汇总卡** | 复用多种视图模式（通用搜索、纯账单、分组报销源单、收入构成、只读浏览）；内置本地搜索历史（上限 20 条跨窗同步）与 **13 个快捷建议词**；支持时间（含自定义范围）、金额（6 档预设+自定义范围）、标签（任一/全部）、多账本、多账户 4 维筛选及 5 种排序；`LedgerPriceSearchPolicy` 支持精确字面量金额与开关控制的子串模糊金额匹配；「保留搜索筛选条件」带双窗并发碰撞检测；顶部滚动展示 12 项精确防溢出汇总卡；超额退款在列表中生成双行投影；点击外本账单临时切本查看，未再记则自动切回。 |
| **10.3 共享批量编辑与安全删除** | 首页与搜索共用统一底部浮条（实时统计条数与净收支，不可选退款/虚拟退款收入行）；支持**账户、账本、分类、备注、时间、标签、货币、标记（不计预算/收支/待报销）** 8 项批量改写及不可逆批量删除；打开确认前全图遍历锁定关联退款/报销闭环快照，任意并发变更即零落盘拒绝提交；批量跨本迁移自动携带目标缺失分类与共享标签，同时保护跨本私有账户权限。 |

---

### 域 11｜多币种汇率、导入导出与截图 OCR

- **核心源码**：[LedgerCurrency.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerCurrency.swift)、[LedgerRecordCurrencyPreferences.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRecordCurrencyPreferences.swift)、[ReplicaSettingsCurrency.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSettingsCurrency.swift)、[ReplicaCurrencyPanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaCurrencyPanel.swift)、[LedgerMoneyDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerMoneyDisplay.swift)、[LedgerCSVImport.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerCSVImport.swift)、[LedgerWechatFile.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerWechatFile.swift)、[ReplicaCSVImport.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaCSVImport.swift)、[LedgerExcelExport.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerExcelExport.swift)、[LedgerScreenshotRecognition.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerScreenshotRecognition.swift)、[LedgerScreenshotSession.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerScreenshotSession.swift)、[LedgerScreenshotImportPage.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerScreenshotImportPage.swift)、[ReplicaScreenshotImport.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaScreenshotImport.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **11.1 多币种核算与汇率面板** | 支持 `CNY`/`USD`/`HKD`/`GBP`（本位币固定 `CNY`）；汇率支持正小数 ≤10 位，反推/交叉汇率保留 8 位并反向验算；离线参考优先级：**用户自定义 > 本账本近期真实历史流水 > 账本活跃外币账户估值**（改自定义汇率不溯及历史）；支持外币账户原币余额变动、白名单跨币转账（含 `HKD→CNY信用卡`）、外币含优惠净额 `round((gross-discount)*rate)`；禁信用/借贷设为外币；4 种记账货币选择策略；三向联动汇率面板（改原币/汇率/换算额反向推算，支持 6–10 位精度切换）。 |
| **11.2 通用模板导入与导入历史** | 支持 RFC 4180 CRLF UTF-8 CSV 及单表 `.xlsx`（`/usr/bin/unzip` 解压、防 XXE、禁公式），≤5 MiB / 5,000 行，固定 10 列 + 可选 1 个`账单ID`列同批二次关联跨币/第三币退款；自动匹配或暂存新建未知账户（CNY 其他资产）/两级分类/标签；完整指纹去重 + **零容忍整批阻断**；`ReplicaImportHistoryView` 支持按导入批次删除记录或连删账单。 |
| **11.3 微信 CSV 智能解析与核对** | 自动兼容 `UTF-8` / `GB18030` / `UTF-16` 与三种分隔符（≤8,000 行）；自适应表头位置并做 9 类微信常见消费特征归类；支持开关控制识别「转入/转出/充值/提现」（限已存在唯一 CNY 账户）；提取交易单号确定性 UUIDv8 全局去重，并做账户尾号防歧义检查；含未确定项进入 `ReplicaWechatInspectionView`，**疑似退款须手工逐行绑定原消费**（通过文件 SHA-256 防换文件串用）。 |
| **11.4 3 表 Excel 导出引擎** | 只读快照拒绝覆写；导出「流水（25 列）」「账户（8 列）」「账本（4 列）」三表 `.xlsx`，首行冻结+自动筛选，超 15 位有效数自动降级 `inlineStr` 防浮点失真，`/usr/bin/zip` 原子打包。 |
| **11.5 12 图本机 Vision OCR 导入** | 支持最多 12 张本机 PNG/JPEG（≤24 MiB、≤8192px、EXIF 对齐、Metadata ≤2 MiB），纯离线高精度中文+英文 OCR（关闭语言纠错防改数字，支持任务取消）；提取单图单笔或多笔候选字段，按图片 SHA-256 + 版面哈希持久化 `LedgerScreenshotImportReceipt` 防重复确认与版面漂移；两段式校验入账（类似账单需人工勾选确认独立交易）；不可识别图支持「手动补录一笔」（每图限 1 笔）与原识别文本查看/复制。 |

---

### 域 12｜持久化安全、备份恢复、附件与 31 项深度设置

- **核心源码**：[LedgerPersistence.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPersistence.swift)、[LedgerBackupAssets.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerBackupAssets.swift)、[LedgerBackupSupplement.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerBackupSupplement.swift)、[LedgerBackupGroupOrder.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerBackupGroupOrder.swift)、[LedgerAttachments.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAttachments.swift)、[ReplicaImagePanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaImagePanel.swift)、[ReplicaBillImageSettings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaBillImageSettings.swift)、[ReplicaBillImageThumbnails.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaBillImageThumbnails.swift)、[ReplicaSettings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSettings.swift)、[ReplicaSettingsOptions.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaSettingsOptions.swift)、[ReplicaRecordSettings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaRecordSettings.swift)、[ReplicaRecordOptionsStyle.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaRecordOptionsStyle.swift)、[LedgerRecordDateStyle.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRecordDateStyle.swift)、[ReplicaPersonalizationSettings.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaPersonalizationSettings.swift)、[ReplicaMainNavigationSort.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaMainNavigationSort.swift)、[LedgerMainNavigationOrder.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerMainNavigationOrder.swift)、[ReplicaNumberFontPanel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaNumberFontPanel.swift)、[LedgerNumberFonts.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerNumberFonts.swift)、[ReplicaInterfaceLanguage.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaInterfaceLanguage.swift)、[ReplicaColorWheel.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ReplicaColorWheel.swift)、[LedgerAppearance.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAppearance.swift)、[LedgerLocalPreferences.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerLocalPreferences.swift)、[LedgerPreferenceStorage.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPreferenceStorage.swift)、[LedgerPreferenceContext.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPreferenceContext.swift)

| 二级模块 | 具体功能点与业务规则 |
|---|---|
| **12.1 账本持久化、并发锁与作用域隔离** | `ledger.json` + `filters.json` + `templates.json`（≤8 MiB）+ `asset-groups.json` + `preferences.json` + `attachments/`；POSIX `flock` 目录锁 + 磁盘 SHA-256 修订校验 + 二次回读全图校验 + 伴随文件引用保护（禁止误删被模板/筛选引用的实体）；Schema 升级前自动保留 `pre-vN` 备份；`LedgerFilePreferences` 差异合并字段且用 `preferences-scope.json` 做 Fail-Closed 隔离，绝不串读全局 `UserDefaults`。 |
| **12.2 完整备份包、预检与独立副本恢复** | 未加密 JSON 备份（v1–v3，≤64 MiB；v3 含全量附件载荷、分组顺序 ≤256 KiB、完整本地偏好快照）；`preview` 执行全结构与缺失引用预检；写入使用 `renamex_np(..., RENAME_EXCL)` 防覆写；恢复创建独立副本文件夹（**自动清除 `automaticRecurringExecution`** 防未授权入账）并支持单键新实例启动打开。 |
| **12.3 账单图片附件体系** | 每笔最多 **3 张**（支持 PNG/JPEG/HEIC/TIFF 转存单帧 PNG 至 `attachments/<UUID>.png`，单图 ≤20 MiB、备份总附件 ≤32 MiB/1000 张）；3 档清晰度偏好（较低 1280 / 标准 2560 / 清晰 4096 px，仅影响新增）；底层 POSIX `openat(O_NOFOLLOW)` 防软链逃逸；列表缩略图 `ReplicaBillImageThumbnails` 受独立开关控制。 |
| **12.4 系统设置 12 组 31 行清单** | 左右分栏：安全与云（密码保护、iCloud 云同步只读占位）、数据进出（账单导入/导出/截图导入）、账务模块 7 项（周期/分期/分类/标签/预算/报销/货币汇率）、核心偏好 9 项（资产/统计/模板/退款/多账本/存钱/记账位置只读/账单图片/时间设置）、地图只读占位、备份与恢复、体验增强 3 项（效率/个性化/外观）、帮助与语言 5 项（常见问题/使用指南/反馈草稿/分享/语言设置）。 |
| **12.5 记账、资产、个性化与外观细分设置** | ① **资产设置 12 项**：总开关、漏选提醒、账本优先支出/收入账户、按分类/上次选择推荐、只统计至今日、隐藏账户记账/显示开关、显示本期信用卡账单、显示借款入口、账户跨本归属；<br>② **个性化 16 项**：小数位（0–5）、千分位、正负号、备注优先、记住上一次记账属性、复制时间/位置策略、账单标记/支出优惠开关、隐藏一级分类、日历/时间轴日期样式、分类弹窗/原地样式、浮动/侧栏记账按钮、底部 5 角色导航拖拽排序、标准/简洁选项条、金额模糊搜索、保留搜索条件；<br>③ **外观与语言 7+1 项**：系统/浅/深主题、8 种记账数字字体（含基线校准）、3 套收支配色、账单金额着色开关、分类统计图标取色模式、热力日历开关、取色轮桥接 `NSColorPanel`、系统/简中/英文动态切换（含 `en.lproj` 词表）。 |

---

### 域 13｜AI 对话与财务 Agent（独立模块 · 现阶段暂缓规划）

- **状态标记**：**暂缓（Deferred）** — 当前阶段仅完成导航架构预留与职责定位，**暂不进入原型设计与工程排期**。

| 预留要素 | 用户确认的定位与形态约束 |
|---|---|
| **13.1 独立模块入口与导航结构** | 移动端底部导航采用**悬浮胶囊 + 右侧独立圆钮结构**：左侧为半透明毛玻璃悬浮胶囊承载 **4 个核心 Tab**（如账本 / 统计 / 资产 / 我的，当前选中项配轻胶囊底色高亮），右侧分离放置一枚**独立圆形悬浮 AI 按钮（`✦` 星芒图标）**；点击 `✦` 直接进入独立的全新 AI 对话与财务 Agent 模块（不混入传统记账表单页）。在 AI 模块未激活前的当前研发阶段，底部右侧独立悬浮位优先承接高频快捷入口，待进入远期阶段再按双端策略平滑接入 AI 入口。 |
| **13.2 远期愿景能力（边界备注）** | 未来规划支持通过自然语言对话完成：**① 自动检索**（口语化多条件查账、汇总）；**② 对话记账**（语义拆解收支转/分期/多币种并生成待确认草稿）；**③ 智能统计分析**（自然语言生成月度洞察、异常支出归因与预算预警）。现阶段不设计 Prompt、模型选型、工具调用协议与对话交互流。 |

---

## 三、分阶段实现拆解规划（Phase 0 → Phase 6）

```mermaid
flowchart LR
  P0["Phase 0\n底座解耦与基线冻结\n(无开发者账号可执行)"] --> P1["Phase 1\n日常记账MVP + 导入/OCR + 多币种\n(高优前置)"]
  P1 --> P2["Phase 2\n专业财务闭环与完整资产体系"]
  P2 --> P3["Phase 3\n重型分期/周期引擎与深度统计全量承接"]
  P3 --> P4["Phase 4\n31项深度设置全量对齐、导出与备份"]
  P4 --> P5["Phase 5\n双端CloudKit同步与安全补齐\n(需开发者账号)"]
  P5 -.-> P6["Phase 6 (远期暂缓)\n独立 AI 对话 / Agent 模块"]
```

### 阶段规划总表与边界拆解（全量承接、分期交付）

| 阶段 | 核心定位 | 纳入的功能清单（对应域编号） | 跨端与端侧承接策略 | 验收标准（DoD） |
|---|---|---|---|---|
| **Phase 0**<br>底座解耦 | 抽离跨 Mac/iOS 编译的纯 Swift 内核，冻结全量基线 | • 抽取 **46 个 Core/Domain 文件（23,116 行）** 至独立 SPM `ApolloCostCore`（支持 `macOS 14` + `iOS 17`）<br>• 替换 **4 处 macOS 独占阻塞**：`LedgerCSVImport.swift`（`/usr/bin/unzip` & `XMLElement` → 纯 Swift ZIP + `XMLParser`）、`LedgerExcelExport.swift`（`zip` → 纯 Swift ZIP）、`LedgerAttachments.swift` & `SystemIconPreferences.swift`（`AppKit` → `ImageIO`/`CGImage`）<br>• 收口 Mac `0ee632` 同日开户跨币余额复验与 [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) 规则定案 | **100% 共享 Swift Package**（UI 不在此阶段重写） | 1. `ApolloCostCore` 在 macOS 与 iOS Simulator 均零错误编译<br>2. 现有 5 套核心回归脚本及 `LedgerStore`/`LedgerPersistence` 全量单测在双端通过 |
| **Phase 1**<br>日常记账 MVP + 导入/OCR + 多币种（高优前置） | 首期即交付高频真实可用度：3 秒记账 + 导入 + OCR + 四币种同步可用 | • **域 01（核心）**：启动隔离、三列/单手账本总览、摘要指标卡、简化日历、每日流水折叠<br>• **域 02（核心）**：支出/收入/转账表单、四则计算器键盘、保存再记、基础日历时间、账单复制<br>• **域 04（基础）**：多账本（9 预设）增改切、两级分类增改、基础标签与 3,500+ 内置图标<br>• **域 11（高优前置）**：**4 币种（CNY/USD/HKD/GBP）原币/折算/三向汇率面板、模板 CSV/XLSX 导入与导入历史、微信多编码 CSV（含尾号防歧义与手工绑定退款）、12 图本机 Vision OCR 识别与手动补录**<br>• **域 12（部分）**：POSIX `flock` 持久化 + 3 张单笔图片附件 | • 数据、导入、OCR 与多币种内核：直接复用 `ApolloCostCore`（Vision OCR 天然跨平台）<br>• **iOS 原生 SwiftUI**：文件/图片入口改为 `FileImporter` + `PhotosPicker`，构建高流畅低密度界面，预留底部悬浮胶囊+独立右圆钮布局框架<br>• Mac 端对齐 R01/R02 防呆（零元、同户拦截） | 1. iOS 真机/模拟器可完成普通与外币收支转记账、微信 CSV 导入、12 图 OCR 识别与带图持久化<br>2. Mac 与 iOS 生成的 `ledger.json` 互相打开校验 100% 通过 |
| **Phase 2**<br>专业财务交易闭环、完整资产与预算 | 把个人与家庭复杂账务全部打通：信用、借贷、退款、报销、组合付款与预算 | • **域 03 全量**：转账手续费/优惠派生详情与精准删除、支出多账户组合付款（单笔限 1 优惠）、部分/多次/超额/跨币退款与退款收入投影、单笔/批量报销入账（少额拆单或差额结案、多账本只读）<br>• **域 05 全量**：周/月/年多周期预算、自定义起算日、41 年自绘/自适应日历、正负结转与明细气泡、一/二级分类预算<br>• **域 06 全量**：80+ 账户类型与银行目录、资产自定义分组与跨本写审计、记账账户独立排序、信用卡账单周期与一键还款、借入借出合同与本息拆分收还款、余额与期初调整、今日截止/归属过滤 | • 全部财务算账与状态机：**零重写复用 `ApolloCostCore`**<br>• **iOS 100% 全量承接**：复杂规则均采用移动端渐进披露抽屉与二级管理页呈现，保证首屏清爽不拥挤<br>• Mac 端对齐 R03/R05/R08/R10/R15 | 1. 同日跨币、多次部分+超额退款、少额拆单报销、信用卡周期与借贷本息核算双端结果分毫不差<br>2. 无跨账本或已归档账户误统计 |
| **Phase 3**<br>重型计划与深度统计全量承接 | **100% 全量承接** 5,935 行分期与 3,713 行周期引擎，加上深度统计、批量与小票 | • **域 08 全量**：消费分期 4 档精度（含 **3 位厘级 `milles`**）、**6 种舍入×差额策略**、利息入账/占额双维、起始历史期、提前计欠虚拟投影（GI）、专项恢复额度、本息原子双流水（GL）、**三轨分离编辑**、手动入账联动还款、完结二选一、独立归档页与双模式删除<br>• **域 09 全量**：周期收支与外部双端转账（含手续费优惠）、日/周/月+最后一天复杂调度、时区锁定、外币动态汇率确认、单设备前台自动执行与幂等令牌<br>• **域 10 全量**：存钱计划、13 快捷词、12 汇总卡高级搜索（含精确/模糊金额与条件记忆）、首页/搜索共享 8 项批量改写与安全删除<br>• **域 07 全量**：7 大统计卡自由排序与响应式布局、单分类 4 KPI/趋势图与纯账单下钻<br>• **域 01/02 增强**：记账小票生成分享、完整记账模板 | • **全量承接不阉割**：iOS 前端完整提供 4 档精度、6 种舍入、三轨编辑、4 种日期面板与全部统计口径，通过原生分段表单与步进抽屉适配触屏操作（拒绝桌面巨型弹窗直搬）<br>• 小票导出适配 iOS `ShareLink` | 1. 分期/周期领域校验、三轨编辑乐观锁、单期本息双流水与 7 大统计卡片在 Mac 与 iOS 100% 行为一致<br>2. 首页与统计相同口径下数字严丝合缝 |
| **Phase 4**<br>31 项深度设置全量对齐、导出备份与外链 | 完成双端 100% 功能一致性的最后拼图 | • **域 11 收口**：3 表 Excel（25/8/4 列）.xlsx 导出<br>• **域 12 全量**：**设置 12 组 31 行全量承接**——v3 完整备份包导出/预检/独立副本恢复、外观 7 项（**8 种记账数字字体**、3 套收支配色、热力日历、**23 个系统衍生图标自定义颜色/图片**、自定义取色器）、个性化 16 项（**4 种日期样式含 12h 6 段中文灵活时段**、**5 角色底部导航排序**、标准/简洁选项条等）、资产 12 项设置、效率（秒开/每日提醒）、中英文动态切换、外链 `apollocost://` | • 桌面取色轮 `NSColorPanel` 与文件打开面板映射为 iOS 原生 `ColorPicker` 与 `PhotosPicker`<br>• 桌面 3 列/鼠标右键能力映射为 iOS 原生列表开关与长按上下文菜单 | 1. Mac 导出的 v3 完整备份包（含附件、偏好与分组排序）可在 iOS 完整预检并恢复打开，反之亦然<br>2. 全部 31 项设置与双语切换双端对齐 |
| **Phase 5**<br>双端 CloudKit 同步与安全补齐 | 苹果生态双端实时协同，补齐原版暂缓安全能力 | • **CloudKit 私有库双端同步**（`ApolloCostSync` / `CKSyncEngine` + 墓碑删除表 + 附件 `CKAsset` + 周期单设备防重分布式锁）<br>• **安全增强**：密码保护、Face ID / Touch ID 解锁、加密备份包<br>• **可选生态增补（按需）**：支付宝账单文件导入、可选实时汇率、iOS 小组件与 App Intents 快捷指令、记账位置与地图（按需） | • **前置硬依赖**：须已开通付费 Apple Developer 账号方能启用 CloudKit Entitlements 与真机联调 | 1. Mac 与 iPhone 离线记账、并发改分期/报销、离线删除重连后余额与流水零冲突、周期零重复入账<br>2. 通过断网、换机重装与附件压测 |
| **Phase 6**<br>（远期暂缓）AI 对话与财务 Agent | 智能化记账、检索与分析独立工作区 | • **域 13 全量**：接入底部右侧独立 `✦` 按钮，上线自然语言检索、对话记账与智能统计分析 | • 现阶段仅保留底部悬浮胶囊 + 右侧 `✦` 的结构空间，**具体方案与排期暂缓** | 暂不设定（待 Phase 1–5 启动后再独立立项设计） |

---

## 四、已定版产品决策记录（2026-12-07）

以下 4 项关键取舍已由用户明确拍板，作为后续原型重构与工程实施的刚性约束：

1. **当前基准认知定调**：Mac 端现行 4.96 万行代码功能已相当丰富，此前的“简陋感”指代早期高保真 HTML iOS 原型覆盖功能过少；后续 iOS 端原型与原生实现须面向完整产品全貌，不再停留在浅层演示。
2. **功能一致性原则（iOS 全量承接）**：iOS 移动端确定 **100% 全量承接 Mac 端所有财务规则、计算引擎与深度设置**（含分期厘级精度/6 舍入/三轨编辑、周期复杂调度、全部 31 项设置与 4 种日期/8 种数字字体），确保双端功能严格一致，不作业务功能阉割。
3. **高优先级前置顺序**：在阶段推进上，**账单导入（模板 CSV/XLSX、微信 CSV）、截图 Vision OCR 识别与多币种管理** 已明确调整至 **Phase 1 高优前置实现**，与日常基础记账同期落地。
4. **独立 AI 对话 / Agent 模块占位与暂缓策略**：规划单独的 AI 对话 / Agent 独立模块（支持自动检索、记账、统计分析），移动端底部导航拟参照用户提供参考图采用 **「左侧 4 Tab 悬浮毛玻璃胶囊 + 右侧独立圆形悬浮 `✦` 按钮」** 承接；**但 AI 相关功能现阶段明确暂缓，暂不纳入当前设计与开发排期**。

> **下一步可执行选项**：若本定版清单无补充调整，请告诉我是否启动 **Phase 0（解耦 `ApolloCostCore` 跨平台 Swift Package，同步完成 Mac `0ee632` 实窗收口）**。
