---
title: ApolloCost 1.0 阶段工作摘要与接续指南（2026-12-07）
domain: 财务产品
source_bot: Antigravity
type: 阶段工作摘要
status: 待验收
date: 2026-12-07
---

# ApolloCost 1.0 阶段工作摘要与接续指南（2026-12-07）

> [!NOTE]
> 本文档为截至 `2026-12-07` 的全流程工作压缩摘要与接续检查单，严格区分**已验证事实**、**已锁定产品/设计决策**与**尚待确认/待人工验证事项**，便于跨会话无损接续推进。

---

## 一、核心结论与当前项目节点

**当前所处节点**：ApolloCost 已正式完成 **Mac 端 `v0.9-baseline` 工程冻结**、**96 个 Swift 文件全量功能盘点与 Phase 0–6 分阶段规划定版**，以及 **iOS 1.0 高保真交互原型选型（方案 A）与多配色/夜间模式/统计图表/二级与自定义分类升级验收**；现已具备启动 **Phase 0（跨平台核心包抽离）** 的全部前置条件，仅待您的最终确认指令。

### 项目当前核心状态总览

| 维度 | 当前状态 | 证据与基准依据 |
|---|---|---|
| **Mac 源码基线** | **已冻结（`v0.9-baseline`）** | Git 提交 `ce8b4fa`（标签 `v0.9-baseline`），[prototype/Sources/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources) 下 **96 个 `.swift` 文件 / 49,561 行 / Schema（数据模型版本）v44**，`prototype/` 源码自冻结以来零改动 |
| **自动化核心回归** | **5 套全部通过（已验证事实）** | [run-core-regression.sh](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/scripts/run-core-regression.sh) 5 个隔离套件均已验证通过 |
| **规则与架构蓝图** | **已起草（待审定）** | [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md)（17 项规则）与 [APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md) |
| **全量清单与分阶段路线** | **已定版（Phase 0 → Phase 6）** | [APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md)（含 12 个现有功能域 + 1 个远期 AI 域） |
| **iOS 原型设计与选型** | **已选定方案 A 并升级验收通过** | [design-a-celadon-glass.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-a-celadon-glass.html)（4 套配色 + 夜间模式 + 3 大交互图表 + 二级/自定义分类），393×852 实拍校验 0 报错 |
| **Mac `0ee632` 隔离沙箱目检** | **待人工验证** | [ApolloCost-QA/same-day-cutoff-20261207/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ApolloCost-QA/same-day-cutoff-20261207) 数据与二进制 SHA-256（安全哈希校验值）已就绪，`$1.00 / -¥186.09` GUI（图形用户界面）目检尚未打开运行 |
| **付费 Apple Developer 账号** | **暂未开通（外置前置条件）** | Phase 0–4 可在本地无付费账号推进；Phase 5 的 CloudKit（苹果云端私有库同步）需开通后方可启用 |

---

## 二、本轮已锁定的 5 项核心产品与设计决策

1. **对“简陋感”的基线澄清**：此前的“简陋感”仅指早期几版覆盖功能过少的 iOS 探路原型，**Mac 端现行 4.96 万行 Swift 源码的财务规则与功能覆盖已高度完整**；后续 iOS 原型与原生开发须直面完整产品全貌，不再停留在浅层演示。
2. **双端 100% 全量功能对等**：iOS 移动端确定 **100% 全量承接 Mac 端所有业务能力**（含 4 档分期精度与 6 种舍入策略、三轨编辑、复杂周期调度、31 项系统设置、统计图表与一/二级自定义分类），确保双端能力完全一致，不做业务功能阉割。
3. **高优先级前置调整**：**多币种管理（4 币种 `CNY`/`USD`/`HKD`/`GBP`）、账单导入（模板 CSV/XLSX 与微信 CSV）以及离线截图 OCR（光学字符识别）** 由原后期规划提级至 **Phase 1 高优先级**，与日常基础记账同期交付。
4. **底部导航形态与 AI 模块边界**：
   - 采用 iOS 26 **Liquid Glass（液态玻璃）** 底部导航结构：**左侧 4-Tab 半透明悬浮胶囊**（账本 / 统计 / 资产 / 我的）+ **右侧独立圆形悬浮 `✦` AI 按钮**。
   - 独立 **AI 对话 / Agent（智能体）** 仅完成入口架构预留，用于未来自然语言自动检索、对话记账与智能统计分析；**AI 功能现阶段明确暂缓，不纳入当前设计与开发排期**。
5. **iOS 视觉选型锁定方案 A 并完成关键补齐**：
   - 在 A（清瓷液态玻璃）、B（晴光金融工作台）、C（墨玉多币账阁）三套对比方案中，选定 **方案 A**。
   - 针对您的 3 项反馈已完成源码核验与原型升级：
     - 补充 **4 套浅色/深色主题配色**（`celadon` 青瓷玉绿、`cobalt` 晴光金融蓝、`warmtea` 暖杏茶褐、`graphite` 极简石墨）及 **夜间模式**；
     - 在统计页实装 **3 大可交互 SVG（可缩放矢量图形）图表**（收支柱状/折线切换趋势图、多色分类占比环形图、资产折线面积图）；
     - 在速记抽屉补齐 **二级分类展开条与快捷入口**，并新增可持久化至本地 `apollocost_compare_v3` 的 **自定义一级/二级分类管理器**（`openCategoryManager`）。

---

## 三、已验证基线事实与全量源码盘点核心发现

### 3.1 工程基线与隔离回归（已验证事实）

- **代码体量**：[prototype/Sources/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources) 共 **96 个 `.swift` 文件 / 49,561 行**（`baseSchemaVersion = 5`、`currentSchemaVersion = 44`），配合 [prototype/Resources/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Resources) 内 3,500+ 分类/银行/系统图标及 2 套数字字体。
- **核心回归脚本通过情况**：[run-core-regression.sh](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/scripts/run-core-regression.sh) 下 5 套隔离验证套件全部通过：
  - `verify-same-day-opening`（18 项用例）
  - `verify-foreign-transfer`（265 项用例）
  - `verify-credit-currency`（64 项用例）
  - `verify-account-groups`（146 项用例）
  - `verify-overview-refund-toggle`

### 3.2 跨平台可移植性与 4 处 macOS 独占阻塞（已验证事实）

对全库 96 个文件（重点审计其中 **46 个 Core/Domain（核心领域层）文件，共 23,116 行**）完成只读盘点后，确认 **约 91.3% 的核心财务逻辑不依赖 AppKit**（仅依赖纯 Foundation / Combine / CryptoKit / Vision / ImageIO），跨端迁往 iOS 的阻断极少，仅集中于 **4 处 macOS 独占实现**：

1. `LedgerCSVImport.swift`：依赖 `/usr/bin/unzip` 与 `XMLElement` 解析 `.xlsx`（Excel 工作簿格式）
2. `LedgerExcelExport.swift`：依赖 `/usr/bin/zip` 打包导出 `.xlsx`
3. `LedgerAttachments.swift`：依赖 `AppKit` 处理图像转存
4. `SystemIconPreferences.swift`：依赖 `AppKit` 处理图标自定义

### 3.3 现有重型引擎与您重点关切功能的源码核验

- **重型领域引擎完备**：包含核心仓库 `LedgerStore.swift`（7,578 行）与主视图 `LedgerViews.swift`（6,557 行）、**消费分期引擎（5,935 行）**（4 档精度含 3 位厘级 `milles`、6 种舍入×差额策略、提前计欠虚拟投影、本息原子双流水、三轨隔离编辑）、**周期记账引擎（3,713 行）**（含 `[外部账户]` 转账、时区锁定、动态汇率确认、单设备前台自动执行与幂等令牌）、**导入导出与 12 图离线 Vision OCR**、以及 **12 组 31 行深度设置体系**。
- **统计图表确认（源码已具备）**：Mac 源码 `ReplicaStatistics.swift`、`ReplicaOverview.swift`、`ReplicaCategoryStatistics.swift` 已完整实现 **7 大统计卡片**（含柱/折收支趋势图、分类详情环形图与防重叠引线、资产截止今日折线图等），进入 Phase 3 工程阶段将直接对等复刻至 iOS。
- **自定义分类与二级分类确认（源码已具备）**：Mac 源码 `ReplicaCategories.swift`、`LedgerViews.swift`、`FinanceModels.swift` 已完整支持一级与二级分类的新增、编辑、排序与归属；进入 Phase 1 时即在 iOS 原生工程全量交付。

### 3.4 现行源码的明确功能缺口（待 Phase 5/远期按需补齐）

- **暂无云同步**：iCloud 云同步目前仅占位，未接入真实私有库同步；
- **暂无安全锁与加密备份**：无应用密码保护、Touch ID / Face ID 与加密备份包；
- **暂无在线实时汇率**：当前仅支持 `CNY`/`USD`/`HKD`/`GBP` 4 币种离线汇率体系；
- **暂无支付宝 CSV 导入**：当前仅支持模板 CSV/XLSX 与微信 CSV（逗号分隔值文件）；
- **暂无后台周期执行与系统推送**、**暂无记账地图/定位**、**暂无云端分类共享导入**（原接口鉴权受限）。

---

## 四、定版分阶段实现路线总览（Phase 0 → Phase 6）

> 完整功能域逐项拆解与验收标准（DoD）详见 [APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md)。

| 阶段 | 核心定位 | 纳入核心范围 | 前置条件 / 备注 |
|---|---|---|---|
| **Phase 0** | 底座解耦与基线冻结 | 抽取 **46 个 Core/Domain 文件（23,116 行）** 至跨平台 SPM（Swift 包管理器）`ApolloCostCore`；替换 **4 处 macOS 独占依赖**；双端编译通过 5 套回归测试 | **无需付费 Apple 开发者账号**；可与 Mac `0ee632` 目检收口并行 |
| **Phase 1** | 日常记账 MVP + 高优前置三件套 | 多账本总览与 3 秒速记、一/二级自定义分类；**4 币种多币管理与三向汇率面板、模板 CSV/XLSX 与微信 CSV 导入及历史、12 图离线 Vision OCR 识别**；`flock` 持久化与单笔 3 图附件；预留底部胶囊+`✦` 结构 | MVP（最小可行产品）首期即可高频记账+对账导入 |
| **Phase 2** | 专业财务闭环与完整资产预算 | 转账手续费/优惠、组合付款、部分/多次/超额/跨币退款、单笔/批量报销；80+ 账户体系、资产分组与独立排序、信用卡周期与一键还款、借贷合同与本息收还；周/月/年多周期结转预算 | 全量复用 `ApolloCostCore`，iOS 采用抽屉/二级页渐进披露 |
| **Phase 3** | 重型计划引擎与深度统计全量承接 | **5,935 行消费分期**（厘级/6 舍入/三轨编辑/归档双删）与 **3,713 行周期引擎**全量承接；存钱计划、12 汇总卡高级搜索与 8 项批量改写；7 大统计卡与单分类深度下钻；小票与模板 | 双端数值核算与防篡改规则 100% 一致 |
| **Phase 4** | 31 项设置全量对齐、导出与外链 | 设置 **12 组 31 行全量承接**（含 8 种数字字体、23 个系统图标自定义、4 种日期样式、5 角色底部导航排序、12 项资产设置、中英动态切换）；3 表（25/8/4 列）Excel 导出；v3 备份包预检与独立副本恢复；`apollocost://` 外链 | 完成双端业务功能 100% 对等闭环 |
| **Phase 5** | 双端 CloudKit 同步与安全补齐 | `ApolloCostSync`（`CKSyncEngine` 私有库同步 + 墓碑删除 + `CKAsset` 附件 + 周期单设备锁）；密码与 Face ID / Touch ID、加密备份；按需增补支付宝导入/小组件/快捷指令 | **硬前置：需开通付费 Apple Developer 账号** |
| **Phase 6** | 独立 AI 对话 / Agent 模块 | 激活右侧 `✦` 独立入口，落地自然语言检索、对话记账与智能统计分析 | **现阶段明确暂缓（Deferred）** |

---

## 五、关键产出物清单与仓库工作树状态

### 5.1 仓库现有核心文档与原型资产

| 类别 | 文件路径 | 说明与状态 |
|---|---|---|
| **项目总览** | [README.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/README.md) | 已修改（工作区待提交），概括 `v0.9-baseline` 目录索引 |
| **产品规则清单** | [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) | 17 项产品/财务口径决策清单（`P01–P02`、`R01–R15`） |
| **1.0 架构蓝图** | [APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md) | 1.0 顶层架构、CloudKit 同步设计与双端对等蓝图 |
| **全量清单与规划** | [APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md) | **已定版**，12+1 域全量源码盘点与 Phase 0–6 拆解 |
| **阶段工作摘要** | [SESSION_SUMMARY_20261207.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/SESSION_SUMMARY_20261207.md) | 本文档，待验收 |
| **iOS 定选原型（方案 A）** | [design-a-celadon-glass.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-a-celadon-glass.html) | **用户已选定并完成升级**（4 套配色 + 夜间模式 + 3 图表 + 二级/自定义分类） |
| **iOS 对比原型 B / C** | [design-b-finance-desk.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-b-finance-desk.html)、[design-c-obsidian-wallet.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-c-obsidian-wallet.html) | 同源共享核心脚本 [shared-core.js](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/shared-core.js) 的对比稿 |
| **早期 v2 原型与规范** | [ios-prototype/index.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/index.html)、[DESIGN_SPEC.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/DESIGN_SPEC.md) | 早期青瓷晴账单文件版与旧版设计说明（待按升级版方案 A 同步更新） |
| **视觉核验截图（已忽略）** | [a-upgraded 截图目录](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-compare-v3/shots/a-upgraded) | `stats-charts` / `record-subcat` / `custom-cat` / `dark-mode` / `palette-warmtea` 五态 393×852 实拍全通过（0 控制台报错、0 横向溢出） |

### 5.2 Git 工作树状态说明（截至当前）

- **当前 `HEAD`**：`ce8b4fa (HEAD -> main, tag: v0.9-baseline)`
- **未提交改动**：
  - `M` [README.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/README.md)
  - `??` [docs/v1.0/](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0)（含蓝图、全量规划与本摘要文档）
  - `??` [ios-prototype/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype)（含 v2 原型、字体与 compare A/B/C 方案）
  - `??` `.oil-ui/`（过程截图工作区，目录内含 `.gitignore` 忽略其内部产物）
- **`prototype/` 状态**：**完全干净，未做任何工程代码修改**。

---

## 六、待确认事项与推荐下一步行动

### 下一步可执行的 3 项选择（请您拍板确认）

1. **设计冻结与版本收口（推荐优先）**：
   - 确认将升级版 **方案 A**（[design-a-celadon-glass.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-a-celadon-glass.html)）正式升格为 iOS 1.0 唯一设计规范，同步更新 [DESIGN_SPEC.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/DESIGN_SPEC.md) 与 [README.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/README.md)，并将 `docs/v1.0/` 与 `ios-prototype/` 提交至本地 Git，保持文档与原型基线干净。
2. **启动工程 Phase 0（无开发者账号即可开始）**：
   - 正式授权改动代码后，着手将 46 个核心 Swift 文件抽离为跨 `macOS 14` + `iOS 17` 的 `ApolloCostCore` Swift Package，解耦上述 4 处 macOS 独占实现，并在双端跑通 5 套核心回归测试。
3. **补做 Mac `0ee632` 隔离沙箱人工目检（可选并行）**：
   - 若希望彻底封闭 Mac 旧账期规则历史疑问，可随时打开 [ApolloCost-QA/same-day-cutoff-20261207/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ApolloCost-QA/same-day-cutoff-20261207) 手动复核 `$1.00 / -¥186.09` 视图，以及拍板 [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) 中的 17 项规则口径。

---

## 七、全程红线与协作约束备忘

- **数据与隐私隔离红线**：严禁打开原版 iCost 应用、严禁触碰真实个人账本与真实 iCloud 账号、严禁修改 macOS 系统权限。
- **源码冻结纪律**：未经您明确授权进入工程 Phase 0，不擅自修改 [prototype/Sources/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources) 下的 Swift 源码，不擅自执行 `git commit` 或 `git push`。
- **多端存储与外网红线**：严禁将活跃 `.git` 仓库、构建缓存或未压缩 `.app` 放入 OneDrive；涉及 GitHub 项目下载需先分析并获确认；AI 对话 / Agent 模块保持暂缓占位，不提前过度展开细节。
