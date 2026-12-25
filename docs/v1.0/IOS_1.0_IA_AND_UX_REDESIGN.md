---
title: ApolloCost iOS 1.0 交互与信息架构重塑定案（L0–L4 逐页演进）
domain: 财务产品
source_bot: Codex
type: 产品与交互设计定案
status: 待验收
date: 2026-12-25
---

# ApolloCost iOS 1.0 交互与信息架构重塑定案

> [!NOTE]
> 本文档基于在本机模拟器运行时（当时运行环境 Xcode 27.2 / iOS 27.2 模拟器，`Package.swift` 与工程最低部署基线保持 **iOS 17.0**）对照产生，用于沉淀 **iOS 1.0 高频路径体检与减法优化** 的正式拍板结论。
> - **最新进度**见第十六节。`a9fde13` 与 P7-B 已完成本地回归，应用锁仍待实机验收。
> - **第 1–5 站历史基线**：**iOS 1.0 第 1–5 站已于 2026-12-20 全部完成代码落地与本地门禁验收**（第 1 站 2026-12-14、第 2 站 2026-12-15 及 2026-12-18 EGM 加固、第 3 站 `ae805c1`、第 4 站 `1b73c0d`、第 5 站「我的 / 设置」重构 + P02 权益说明预览已全部通过 8 项本地门禁）；待真机 / 模拟器 UI 与 VoiceOver 交互点检。
> - **关联基线**：[PRODUCT_RULES_DECISION_LIST.md](../../PRODUCT_RULES_DECISION_LIST.md)（17 项核心规则定案）、[APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md](./APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md)、[DESIGN_SPEC.md](../../ios-prototype/DESIGN_SPEC.md)。

---

## 一、全局信息架构总原则（核心铁律）

- **展示与配置彻底分离**：**`账本`、`统计`、`资产`** 三个主 Tab 仅负责高频展示与业务操作，**一律不放置个性化设置或显示开关**。
- **配置统一收口至「我的」**：所有个性化定制、显示开关（如日历显隐、摘要卡指标、底栏配置、显示退款/报销入账开关等）及低频配置管理项，统一收纳至**「我的」**导航栏下。

---

## 二、全局底栏（L0）定案

| 维度 | 已拍板口径（2026-12-13） |
|---|---|
| **可配置能力** | 在「我的 → 个性化设置」中开放**全自定义底栏配置**：支持用户自行决定**哪些模块展示**、**模块的展示顺序**，以及后续 **AI Agent 助手（`✦`）是否展示及其展示位置**。 |
| **默认配置** | 默认展示 4 个核心模块：**`账本`、`统计`、`资产`、`我的`**。 |

---

## 三、账本首页（L1）逐项重排与减法定案

对照现有 `LedgerHomeView.swift` 实屏，对首屏全部元素完成保留、合并、迁移与升级定案：

| 序号 | 模块 / 元素 | 拍板定案口径 | 相比 Phase 4 现状的变化 |
|---|---|---|---|
| **1** | **高频 vs 低频录入分流** | • **截图 OCR**（单笔/几笔高频录入）：**保留在账本首页**作为显性快捷入口；<br>• **账单导入**（批量低频录入）：**移出账本首页**，统一归位至**「我的」**页面下。 | 取消首页与「我的」的导入重复，聚焦高频录入 |
| **2** | **日历热力图** | 在账本首页补齐日历热力图，并在「我的 → 个性化设置」支持用户自定义显隐；**默认值：显示**。 | 补齐原 iOS 首页缺失的日历视图 |
| **3** | **摘要卡主指标** | 在「我的 → 个性化设置」支持用户自定义摘要卡主指标；**默认值：本月支出**。 | 明确默认主视觉为本月支出，同时支持个性化切换 |
| **4** | **预算模块双态展示** | 严格区分预算功能总开关状态：<br>• **未开启预算功能**：账本首页的预算展示区**全部隐藏**；<br>• **已开启预算功能但未设金额**：展示轻量引导（如 `设置月预算 >`，不画空进度条）；已设金额则展示紧凑进度条与余额。 | 消除未启用预算时的空洞占位与视觉噪音 |
| **5** | **待报销区域显隐** | 是否在账本明细区展示待报销信息，交由用户在**报销中心 /「我的」**自定义设置；**默认值：不展示**。 | 解决 `本期待报销 ¥0.00 >` 常驻占行问题 |
| **6** | **顶栏 `…` 显示开关清理** | 移除账本首页顶栏 `…` 菜单中的 3 个显示开关（显示退款入账 / 显示报销入账 / 待报销统计全部日期），统一收归**「我的」**设置项下（贯彻全局原则）。 | 账本页保持纯粹展示与操作 |
| **7** | **批量编辑触发方式** | **取消独立的「批量编辑」按钮入口**，改为**长按任意一条流水卡片直接进入批量编辑态**。 | 减少按钮噪音，贴合原生移动手势直觉 |
| **8** | **流水行左滑快捷操作** | 支持 iOS 原生左滑快捷操作（如标待报 / 退款 / 删除）；**安全要求：点击「删除」必须弹出二次确认弹窗**，禁止一滑即删。 | 补齐高频快捷操作并防误删 |
| **9** | **分享功能升格（显眼入口 + 多形态）** | 将**分享按钮**放在显眼的一级可见位：<br>• **分享范围**：支持分享**某一周期的账本信息**，也支持分享**某一笔单条记录**；<br>• **二级分享/导出选项**：① **记账小票**；② **Markdown 格式**；③ **Excel 格式**；④ **保存至本地图片**。 | 从深藏菜单的单一小票升级为显性多形态分享中心 |
| **10** | **存钱计划 & 记账模板归位** | **存钱计划**与**记账模板**均统一归入**「我的」**页面下作为配置/管理模块，不再堆放在账本首页 `…` 菜单或中部区域。 | 彻底消除首页多头入口重复 |
| **11** | **R13 周期漏期静默补记（口径修订）** | **不弹启动补记轻提示**——既然 R13 定为自动静默补记，则彻底静默执行、不打扰用户（仅在 Phase 5 保障多端幂等防重）。 | 同步修订 `PRODUCT_RULES_DECISION_LIST.md` 与蓝图中的 R13 说明 |

---

## 四、后续待逐页对照清单（推进路线）

| 站点 | 覆盖范围 | 关键议题预览 | 状态 |
|---|---|---|---|
| **第 1 站** | **全局底栏（L0）+ 账本首页（L1）** | 展示/配置分离、自定义底栏、日历、摘要卡、OCR/导入分流、分享升格、长按批量、左滑确认删除 | **已落地代码（2026-12-14；待真机交互与 VoiceOver 点检）** |
| **第 2 站** | **3 秒速记抽屉（L2–L3）** | 运算符统一、金额区与外币换算减噪、转账一键互换、R06 组合付款录入体验、选项条与二级抽屉提速 | **已落地代码（2026-12-15；待真机交互与 VoiceOver 点检）** |
| **第 3 站** | **资产与账户详情（L1–L4）** | 净资产卡与分组信息密度、R04 账户明细汇率计算按钮、信用卡周期/分期/借贷入口收口 | **已落地代码（2026-12-20；通过 8 项本地门禁，待真机交互与 VoiceOver 点检）** |
| **第 4 站** | **统计与专项闭环（L1–L4）** | 7 张统计卡默认布局、R11 单分类钻取净额+原价+已退展示、报销中心（含 R05/R06/R07）与退款流 | **已落地代码（2026-12-20；通过 8 项本地门禁，待真机交互与 VoiceOver 点检）** |
| **第 5 站** | **「我的 / 设置」重构 + P02 商业化（L1–L3）** | 将 12 组 31 行重组为清晰工作台与个性化设置中心，承接全部配置项、商业化 Free/Pro 权益卡与定位/地图 Backlog | **已落地代码（2026-12-20；通过 8 项本地门禁，待真机交互与 VoiceOver 点检）** |

---

## 五、第 1 站代码落地与本地验证记录（2026-12-14）

### 5.1 落地范围（Schema v45 保持不变）
- **Core 层（`ApolloCostCore`）**：
  - 新增 [LedgerIOSPreferences.swift](../../prototype/Sources/LedgerIOSPreferences.swift)（`LedgerIOSDockItem` / `LedgerIOSDockAssistantPlacement` / `LedgerIOSDockConfiguration` / `LedgerHomeSummaryMetric`）、[LedgerShareFormatter.swift](../../prototype/Sources/LedgerShareFormatter.swift)（周期与单条记录 Markdown 导出格式化）及 [IOSStation1IARedesignTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation1IARedesignTests.swift)；
  - 扩展 [LedgerLocalPreferences.swift](../../prototype/Sources/LedgerLocalPreferences.swift)（新增 6 项向后兼容可选偏好字段与校验）、放宽 [LedgerCalendarCellDisplay.swift](../../prototype/Sources/LedgerCalendarCellDisplay.swift) 访问级别、为 [LedgerReceipt.swift](../../prototype/Sources/LedgerReceipt.swift) 增加周期 `receiptSummary(in:)`。
- **iOS 1.0 视图层（`ApolloCostiOS`）**：
  - **L0 底栏**（[ApolloCostiOSApp.swift](../../ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift)、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)）：默认展示 `账本 / 统计 / 资产 / 我的` 4 模块，通过「我的 → 个性化设置 → 自定义底部导航栏」支持模块显隐（账本/我的必显）、拖拽排序、超过 5 项自动收纳「更多」、以及 `✦` AI 助手开关与左浮/右浮/内嵌位置选择。
  - **L1 账本首页**（[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)、[HomeCalendarHeatmapView.swift](../../ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift)、[LedgerShareHubView.swift](../../ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift)、[BatchEditSupport.swift](../../ios-app/ApolloCostiOS/Views/BatchEditSupport.swift)、[TransactionProjection.swift](../../ios-app/ApolloCostiOS/Views/TransactionProjection.swift)）：
    - 顶栏减法（移除 `…` 菜单及 3 个显示开关、独立批量入口、导入/存钱/模板入口），保留搜索与一级分享按钮；
    - 摘要卡支持「本月支出 / 本月收入 / 本月结余」主指标切换与预算三态展示（关闭隐藏 / 开启未设仅显示引导 / 已设显示进度条）；
    - 新增月历热力图卡片（支持点击按日筛选下方流水）；待报销模块默认隐藏并可由设置开启；
    - 高频区仅留「记一笔」（若未固定到底栏）、「截图 OCR」与币种切换；
    - 原生 `List` 分组流水支持长按进入批量编辑（含 VoiceOver 辅助动作）与左滑快捷操作（退款 / 标待报 / 必须弹出二次确认对话框的删除）；
    - 升格多形态分享中心（周期账本 / 单条记录 × 记账小票 / Markdown / 范围 3 表 Excel / 保存相册图片），并联动 [LedgerSearchView.swift](../../ios-app/ApolloCostiOS/Views/LedgerSearchView.swift) 账单详情页。

### 5.2 本机验证实测与未做边界
- **已通过本地门禁**：Core 单元测试 **151/151**（XCTest `13/13` + Swift Testing `138/138`，16 Suites）、`run-core-regression.sh` **5/5**、`verify-preference-migration.sh` **32/32**、`verify-complete-local-backup.sh` **57/57**、`run-local-store-smoke.sh` **7/7**、Mac `build.sh`（按 `macos13.0` 基线产出 `ApolloCost.app`，尚未纳入 Wave 3A 3 个 `*SyncMerge.swift`）、iOS 17 模拟器全源码 typecheck（`IOS_TYPECHECK_PASS`）。注：以 macos13 编译的独立脚本含 6 条 `UUID: Comparable` 警告及 `verify-complete-local-backup.swift` 2 条 `expectThrows` 警告。
- **明确未做**：真机 / iOS 模拟器实际点击交互、热力日历视觉走查、相册写入实机权限弹窗及 VoiceOver 朗读点检；第 2–5 站逐页评审。

---

## 六、3 秒速记抽屉（L2–L3，第 2 站）逐项拍板定案（2026-12-14）

> [!NOTE]
> 本节全部改动仅涉及 iOS 视图层与交互路径减法提速，严格保持 **Schema v45** 与既有 17 项核心业务规则（含 R01 零额允许、R02 同户拦截、R06 同级关联子单、外链确认草稿、模板套用/编辑与账户提醒）不变；速记抽屉内不新增配置开关。

| 序号 | 评审模块 | 拍板定案口径（2026-12-14） | 核心源码落点 |
|---|---|---|---|
| **1（1A）** | **运算符统一与主按钮算式态** | 移除金额卡右上角孤立的 `× ÷ =` 圆钮；4×4 主键盘保持大按键高命中率，在键盘最上沿加一行紧凑运算符微条（统一收口 `+ − × ÷`，或主键盘保留 `⌫ + −`、仅将 `× ÷` 收紧至紧贴键盘上沿），且尊重 `showsMultiply` 偏好；存在待结算算式时金额区副行实时预演结果，底部主按钮动态变为 **`=`**（点一次落算结果，再点变为「完成」保存）。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift) |
| **2（2B）** | **外币换算减噪、顶栏币种按需显示与原地双向反算汇率** | **CNY 记账零噪音**：当前币种为 `CNY` 时完全隐藏金额卡底部常驻 3 币换算与缺失汇率提示；**仅当「货币与汇率」中启用了外币时，才在顶栏右上角显示币种胶囊**；外币消费/收入与跨币转账（含 `CNY → USD`）均在底部显示单行换算，**点击该行弹出半高汇率编辑抽屉（`QuickRecordRateSheet`），支持直接填写原币金额与目标币种金额、自动反算精确汇率并可选同步更新账本参考汇率**。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[LedgerCurrency.swift](../../prototype/Sources/LedgerCurrency.swift) |
| **3** | **转账一键互换与账户卡片** | 升级为双账户卡片 + 居中圆形一键互换按钮（`⇅`），点击即时对调 `fromAccountID` 与 `toAccountID` 并联动更新币种与汇率（严格保持 R02 同账户拦截）；若为跨币转账，卡底显示单行汇率与预计到账预览。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift) |
| **4** | **R06 组合付款 1 跳直达 + 自动配平** | 1. 在选项条「账户」菜单底部直增「组合付款（多账户）…」（CNY 支出 1 跳直达）；<br>2. 进入前自动结算键盘待算算式带入总支出；<br>3. 顶部常驻实时配平状态条（总支出 / 已分 / 待分 / 已配平 / 超出）；<br>4. 每行提供「填余款」一键按钮，并支持总支出为空时自动按分摊合计回填；<br>5. 优惠框默认折叠为 `+ 优惠` 胶囊（严格遵守 R06 全组至多一行优惠）。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[SpecialPaymentOptions.swift](../../ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift) |
| **5** | **选项条直切 + 半高抽屉提速** | • **待报销**：选项条点击直接原地开关（1 步完成）；<br>• **账单标记**：改为选项条轻量 `Menu`（直接勾选不计收支 / 不计预算）；<br>• **图片附件**：无图时点击芯片直接拉起系统 `PhotosPicker`（1 步选图），有图时显示角标并点开半高管理抽屉；<br>• **标签 / 优惠 / 手续费 / 全量选项**：改为 `[.medium, .large]` 可展开半高抽屉（防止大字号/组合行裁切；标签为流式多选胶囊网格）。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift) |
| **6（6A）** | **二级分类默认原地展开** | iOS 端默认使用原地展开二级胶囊条（点带子分类的一级图标直接在其下方展开二级分类胶囊，1 次点击少弹 1 层窗；若用户在「我的 → 个性化设置」显式切回「弹窗样式」则尊重设置，不影响 Mac 端旧默认）。 | [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift) |

### 6.1 第 2 站代码落地范围（Schema v45 保持不变）
- **Core 层（`ApolloCostCore`）**：
  - 扩展 [LedgerLocalPreferences.swift](../../prototype/Sources/LedgerLocalPreferences.swift)（新增可选字段 `iosInlineCategories: Bool? = nil`，保持原有 `inlineCategories = false` 以维持 Mac 默认与历史迁移兼容）；
  - 扩展 [LedgerIOSPreferences.swift](../../prototype/Sources/LedgerIOSPreferences.swift)（新增 `LedgerIOSTransferPreview`、`LedgerIOSSplitBalanceSummary` 与 `LedgerIOSQuickRecordPolicy`：iOS 二级分类默认原地展开、顶栏外币胶囊按需显隐、跨币转账预览及组合付款配平/余款计算）；
  - 新增单元测试 [IOSStation2QuickRecordTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation2QuickRecordTests.swift)（覆盖 6A 默认口径与 v3 备份回环、2B 外币显隐、R06 配平与余款自动回填、跨币转账预览与待算算式结算）。
- **iOS 1.0 视图与设置层（`ApolloCostiOS`）**：
  - [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)：落实 1A 键盘上沿紧凑 `× ÷` 微条（受 `showsMultiply` 控制）、待算算式副行实时预演与主按钮动态 `=` 态；2B CNY 零噪音、顶栏币种胶囊按需显隐与点击外币换算行弹出半高汇率编辑抽屉（`QuickRecordRateSheet`）；3 双账户转账卡片 + 居中圆形 `⇅` 一键互换与跨币预览；4 选项条账户菜单直达组合付款（先结算待算算式）；5 待报销直切、账单标记轻量 `Menu`、无图点击直拉 `PhotosPicker`、`.medium` 半高抽屉与流式多选标签网格（`LedgerFlowLayout`）；6A 二级分类默认原地展开。
  - [SpecialPaymentOptions.swift](../../ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift)：升级 `SplitPaymentEditor`，新增顶部常驻实时配平状态条（总支出 / 已分 / 待分 / 已配平 / 超出 / 自动回填）、每行「填余款」按钮、总支出留空按分摊合计自动回填，以及默认折叠为 `+ 优惠` 胶囊的 R06 单行优惠入口。
  - [CurrencySettingsView.swift](../../ios-app/ApolloCostiOS/Views/CurrencySettingsView.swift) 与 [PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)：补充「货币与汇率」外币启用开关（写入 `enabledCurrencyCodes`）与「个性化设置 → 分类选择样式」对 `iosInlineCategories` 的读取/写回。

### 6.2 本机验证实测与未做边界（2026-12-15）
- **已通过本地门禁**：Core 单元测试 **156/156**（XCTest `13/13` + Swift Testing `143/143`，17 Suites）、`run-core-regression.sh` **5/5**、`verify-preference-migration.sh` **32/32**、`verify-complete-local-backup.sh` **57/57**、`run-local-store-smoke.sh` **7/7**、Mac `build.sh`（产出并签名 `ApolloCost.app`，尚未纳入 Wave 3A 3 个 `*SyncMerge.swift`）、iOS 17 模拟器全源码 typecheck（`IOS_TYPECHECK_PASS`，0 错误；独立验证脚本含 6 条 `UUID: Comparable` 警告与 2 条 `expectThrows` 警告）。
- **说明（渐进未迁项）**：第 1–2 站保留 `StatsView` 图标排序面板、`AssetsView`/`ReimbursementCenterView` 顶部开关等既有控件至第 3–5 站逐页迁入「我的」。
- **明确未做**：真机 / iOS 模拟器实际点击交互、`PhotosPicker` 实机选图与 VoiceOver 朗读点检；第 3–5 站逐页评审。

---

## 七、第 1–2 站真机交互与 VoiceOver 可执行 QA 点检清单（ACT-M11）

1. **底栏与安全边界（L0）**：确认 iOS 1.0 底栏默认且仅展示允许模块，不暴露 `✦` AI 助手入口；主账本首次打开默认授权自动静默周期补记，恢复副本保持只读且禁自动补记。
2. **首页摘要、热力日历与列表（L1）**：切换 `usesHeatmapCalendar` 与 `monthStartDay`，验证日历网格跨月边界、摘要币种切换后的单格数字及 VoiceOver 播报一致；验证 `showsBillImages` 与 `colorsBillAmounts` 设置即时生效。
3. **长按批量编辑与左滑确认**：长按流水进入多选批量编辑，检查全选/跨日归属/不可逆删除二次确认弹窗及 VoiceOver 辅助动作朗读无截断。
4. **3 秒速记与跨币双向反算汇率（L2）**：
   - 在外币支出与 `CNY → USD` 跨币转账中点击换算预览行打开 `QuickRecordRateSheet`，分别填入原币金额与目标币金额，核对精确汇率自动反算、`customCurrencyRates` 同步更新与保存后金额完全一致；
   - 打开 `apollocost://` 外部链接进入草稿时，核对顶部橙色外链风险提示条完整展示；
   - 切换动态字体至辅助特大号，验证 `SplitPaymentEditor`、`QuickRecordRateSheet`、标签流式胶囊无截断。
5. **分享导出与相册权限**：在首页与「我的」导出入口打开 `LedgerShareHubView`，确认小票/Markdown/Excel 与写入本地相册权限弹窗行为符合预期。

---

## 八、第 3 站：资产与账户详情（L1–L4）Zero-Decision 实施详设（2026-12-20 已拍板）

> [!NOTE]
> 本节已于 **2026-12-20** 由 Apollo 确认全部推荐口径，严格保持 **Schema v45** 与既有 17 项核心业务规则（不新增数据库版本、不向视图层泄漏核算逻辑）。待新对话按以下白名单直接启动编码与全量 8 项门禁验证。

### 8.1 锁定设计口径（L1–L4）

| 模块 | 锁定实施方案 | 关键约束与决策 |
|---|---|---|
| **1. 资产首页（L1 · `AssetsView.swift`）** | • **净资产摘要卡**：保留右上角隐私遮罩眼睛按钮（`hidesAssetAmounts`）；移除卡底 `Toggle("仅统计至今日")`，改为标题旁**仅只读口径角标**（`截至今日` / `含未来流水`，**不跳转设置**）；金额格式统一接入 `@Environment(\.ledgerMoneyDisplay)`。<br>• **顶栏与工具条**：右侧改为一级 `+` 新建账户按钮 + 精简 `…` 菜单；`…` **仅保留 5 项业务入口**：`消费分期`、`借入借出`、`资产分组`、`已归档账户`、`记账账户排序`；移除 `周期记账`、`开户引导`、`汇率`、`按归属账本展示` Toggle 与 `显示隐藏账户与账单` Toggle；中部移除重复「新建账户」行（仅多账本时留账本切换胶囊）。<br>• **分组与账户行**：保留折叠与 Core 分组折合余额（`assetGroupBaseTotalMinor`）；副标题补充 `不计资产`（`includesInAssets == false`）与 `已隐藏`（`isHidden`）胶囊；**激活 `showsCurrentCreditBill` 开关**：信用卡账户在开关开启时显示 Core 计算的本期已出账应还与下次还款日（未设账单日或无应还时不额外占行）。 | 严格遵守 L1 展示与配置分离铁律；只读角标不带跳转。 |
| **2. 账户详情页（L2–L4 · `AccountDetailView.swift`）** | • **快捷操作条**：摘要卡底新增紧凑 1 行高频操作条（仅可写且未归档时显示）：普通账户「记一笔」（预选 `defaultAccountID: account.id`）+「调整余额」；信用卡账户「记一笔」+「还本期账单」（有应还高亮）+「消费分期」+「调整余额」。<br>• **管理入口收口**：低频管理项（`计入资产`、`调整余额`、`期初余额`、`信用额度与还款设置`、`隐藏账户`、`归档账户`、`删除账户`）统一收口至顶栏右上角 **`管理` 按钮弹出的表单抽屉**，降低首屏误触归档/删除风险。<br>• **流水体验与 R04**：首次加载自动展开最近 1 个月份分组（`grouped.keys.max()`）；每条流水行支持点击打开 `LedgerBillDetail(entryID:bookID:)`；凡 `LedgerTransferCalculation` 非空，右侧展示独立 `.bordered` 胶囊按钮 **`汇率`**（点开半高说明抽屉，不触发整行详情跳转）；接入 `@Environment(\.ledgerMoneyDisplay)` 与 `theme.billAmountColor(for:)`。 | 严格守护 **R08**：取消归档不自动改写 `includesInAssets`。 |
| **3. 借贷管理与资产设置收口** | • 将 `BorrowManagerView.swift` 内 `Picker("显示范围", ...)` 移出；<br>• 在 `PersonalizationSettingsView.swift` 的 `AssetSettingsView`「显示借款入口」下方承接 `showBorrowedInAssets` / `showLentInAssets` 子开关。 | 借入借出页保持纯粹合同管理与收还款视图。 |
| **4. Core 层最小只读辅助** | • 在 `LedgerStore.swift`（或 `LedgerModels.swift`）新增只读结构体 `LedgerCreditRowSummary`（`statementOutstandingMinor: Int64?`、`nextDueDate: Date?`、`isOverdueOrDueSoon: Bool`）与 `LedgerStore.creditRowSummary(for:asOf:options:)`。 | 严禁在视图层拼接信用卡账期/金额算术。 |

### 8.2 精确文件白名单（Schema v45 不变，零禁止路径改动）

| 层级 | 文件路径 | 改动类型 |
|---|---|---|
| **Core** | `prototype/Sources/LedgerStore.swift`（或 `LedgerModels.swift`） | 新增 `LedgerCreditRowSummary` 与 `creditRowSummary(for:asOf:options:)` |
| **iOS** | `ios-app/ApolloCostiOS/Views/AssetsView.swift` | 净资产卡减噪、只读口径角标、顶栏 `+` 与精简 `…`、激活 `showsCurrentCreditBill`、`不计资产` 胶囊、`ledgerMoneyDisplay` |
| **iOS** | `ios-app/ApolloCostiOS/Views/AccountDetailView.swift` | 快捷操作条（含预选当前账户「记一笔」）、顶栏 `管理` 抽屉、默认展开最近月份、点击流水钻取 `LedgerBillDetail`、R04 独立 `汇率` 胶囊、`ledgerMoneyDisplay` / `billAmountColor` |
| **iOS** | `ios-app/ApolloCostiOS/Views/BorrowManagerView.swift` | 移出内嵌显示范围 `Picker` |
| **iOS** | `ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift` | 在 `AssetSettingsView` 承接 `showBorrowedInAssets` / `showLentInAssets` 子开关 |
| **Tests** | `prototype/Tests/ApolloCostCoreTests/IOSStation3AssetsTests.swift`（新建） | 覆盖 `creditRowSummary`、R04 多类型 `LedgerTransferCalculation`（转账/外币支出/跨币退款）、`showsCurrentCreditBill` 偏好与 v3 备份回环、R08 归档恢复不改资产标识 |
| **Docs** | `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md`、`docs/v1.0/README.md` | 落地后更新完成状态与实测门禁计数 |

### 8.3 验收门禁与真机 / VoiceOver QA 项
- **8 项本地门禁（代码完成后全部后置实测通过方可提交）**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`（含 `IOSStation3AssetsTests`，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`（5/5）
  3. `zsh prototype/scripts/verify-preference-migration.sh`（32/32）
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`（57/57）
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`（7/7）
  6. `zsh prototype/scripts/build.sh`（exit 0，产出 `ApolloCost.app`）
  7. iOS 17 模拟器 `swiftc -typecheck`（`IOS_TYPECHECK_PASS`）
  8. `git diff --check`（exit 0）
- **第 3 站真机 / VoiceOver 点检项**：
  1. 资产首页净资产卡无设置开关，只读角标清晰无跳转；顶栏 `+` 与精简 `…` 菜单操作可达。
  2. 切换 `showsCurrentCreditBill` 后，信用卡行即时显隐本期应还与下次还款日；隐私遮罩下所有金额与 VO 播报均隐藏。
  3. 账户详情点击「记一笔」正确预选当前账户；点击流水行进入 `LedgerBillDetail`；点击独立 `汇率` 胶囊仅弹汇率抽屉不误触详情跳转。
  4. 顶栏 `管理` 抽屉内归档/取消归档严守 R08；借款显示范围在「我的 → 资产设置」中即时生效。

### 8.4 第 3 站代码落地与本地验证实测（2026-12-20）
- **落地范围（Schema v45 保持不变）**：
  - Core 层：[LedgerStore.swift](../../prototype/Sources/LedgerStore.swift) 新增顶层只读结构体 `LedgerCreditRowSummary`（含 `hasStatementDue`）及 `LedgerStore.creditRowSummary(for:asOf:calendar:options:)`；
  - iOS 视图层：[AssetsView.swift](../../ios-app/ApolloCostiOS/Views/AssetsView.swift)（净资产卡去 Toggle 改只读口径角标、顶栏 `+` 与精简 5 项 `…` 菜单、`ledgerMoneyDisplay`、激活 `showsCurrentCreditBill`、`不计资产`/`已隐藏` 胶囊、隐私遮罩 VoiceOver 保护）、[AccountDetailView.swift](../../ios-app/ApolloCostiOS/Views/AccountDetailView.swift)（紧凑快捷操作条与预选当前账户「记一笔」、顶栏 `管理` 表单抽屉与安全 sheet 交接、默认展开最近月份、点击流水钻取 `LedgerBillDetail`、独立 `.bordered` 胶囊 `汇率` 按钮、`ledgerMoneyDisplay`/`billAmountColor`）、[BorrowManagerView.swift](../../ios-app/ApolloCostiOS/Views/BorrowManagerView.swift)（移除内嵌「显示范围」Picker）、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（`AssetSettingsView` 承接 `showBorrowedInAssets` / `showLentInAssets` 子开关）；
  - 测试：[IOSStation3AssetsTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation3AssetsTests.swift)（覆盖 `creditRowSummary`、R04 跨币转账/外币支出/跨币退款、偏好 v3 备份回环、R08 归档恢复与预选草稿）。
- **8 项本地门禁实测全部通过**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**170/170** 通过（XCTest `13/13` + Swift Testing `157/157`，20 Suites，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  7. iOS 17 模拟器全源码 typecheck：`IOS_TYPECHECK_PASS`（exit 0）
  8. `git diff --check`：exit 0（零格式/空白问题）
- **明确未做**：真机 / iOS 模拟器实际点击交互、隐私遮罩下 VoiceOver 播报点检与 `管理` 抽屉/快捷操作条动态字体走查；第 4–5 站逐页评审。

---

## 九、第 4 站：统计与专项闭环（L1–L4）Zero-Decision 实施详设（2026-12-20 已拍板）

> [!NOTE]
> 本节已于 **2026-12-20** 由 Apollo 确认全部推荐口径（**`1A + 2A + 3A + 4A`**），严格保持 **Schema v45** 与既有 17 项核心业务规则（特别是 R03/R05/R06/R07/R09/R11/R15），零禁止路径改动。

### 9.1 锁定设计口径（`1A + 2A + 3A + 4A`）

| 模块 | 锁定实施方案 | 关键约束与决策 |
|---|---|---|
| **1. 展示与配置彻底分离（1A）** | • **统计顶栏 (`StatsView.swift`)**：移除 `slider.horizontal.3` 设置按钮与 `Panel.order`（卡片排序与统计偏好统一走「我的 → 统计设置」），仅保留 `预算中心`、`筛选`（带计数）及条件显示的 `重置筛选`。<br>• **账单汇总表 (`StatsCardSections.swift`)**：移除内嵌的 `隐藏无消费期`、`结余染色` 2 个 Toggle。<br>• **资产趋势图 (`StatsCardSections.swift`)**：移除内嵌 `Toggle("仅统计至今日")`，保留 R15 动态标题并在旁新增纯只读口径角标（`截至今日` / `含未来流水`，不可点击不跳转）。<br>• **报销管理 (`ReimbursementCenterView.swift`)**：移除底部 `Section("显示设置")`（3 个开关统一收口「我的 → 退款与报销」）。 | 彻底贯彻展示与配置分离原则。 |
| **2. 统计卡分层、去重 Bug 与 `ledgerMoneyDisplay` 对齐（2A）** | • **修复报销统计卡重复指标 Bug**：移除重复的 `("报销收入", totals?.reimbursementIncome)`，精简为 3 格（`待报销` / `已报销` / `报销入账`）。<br>• **收支统计卡主次双层结构**：顶部 3 列核心主指标（`支出` / `收入` / `结余`，`ledgerHero(24)` + 语义色；大字号自动单列），下方紧凑次级网格展示 5 项辅助指标（均值支出 / 退款 / 退款收入 / 优惠 / 手续费）。<br>• **全量接入 `@Environment(\.ledgerMoneyDisplay)`**：覆盖统计页（甜甜圈中心、趋势图气泡、汇总表、指标格）、分类钻取页、报销中心与退款流。 | 消除重复指标与硬编码 `Money.display` 格式漂移。 |
| **3. R11 单分类钻取增强与分层（3A）** | • 当分类存在退款冲抵（`netBreakdown.hasRefundOffset == true`）时，顶部第一格标题明确标注「净支出（已扣退款）」，并在网格底新增只读对照条（`原支出 ¥X · 优惠 ¥Y · 已退 ¥Z`）。<br>• 明细行将 R11 冲抵信息与 `账本 · 账户` 彻底拆分，R11 信息以独立胶囊标签展示；主金额接入 `theme.billAmountColor(for:)`。 | 不新增 Schema，数据全部来自 Core `LedgerStatisticsCategory.netBreakdown`。 |
| **4. 专项闭环提速（4A）** | • **报销中心 (`ReimbursementCenterView.swift`)**：顶部新增当前列表合计条（`待报销/已报销合计（N 笔）`），仅在多账本或带 `statisticsScope` 进入时显示 `账本范围` 选择器。<br>• **退款流 (`RefundSheet.swift`)**：金额输入旁新增「填全额」一键快捷填充（调用 Core `suggestedFullRefundMinor(for:currencyCode:)`），严守 R03 仍允许手动改超额退款并保留 `refundImpact` 预览。 | 严守 R05 / R06 / R07 / R09 / R15 零回归。 |

### 9.2 精确文件白名单（Schema v45 不变，零禁止路径改动）

| 层级 | 文件路径 | 改动类型 |
|---|---|---|
| **Core** | `prototype/Sources/LedgerStatistics.swift` | 新增 `LedgerCategoryNetBreakdown` 与 `LedgerStatisticsCategory.netBreakdown` |
| **Core** | `prototype/Sources/LedgerReimbursementDisplay.swift` | 新增 `managementTotalMinor(for:completed:in:)` |
| **Core** | `prototype/Sources/LedgerStore.swift` | 新增 `suggestedFullRefundMinor(for:currencyCode:)` |
| **iOS** | `ios-app/ApolloCostiOS/Views/StatsView.swift` | 移除顶栏设置入口与冗余状态，接入 `ledgerMoneyDisplay` |
| **iOS** | `ios-app/ApolloCostiOS/Views/StatsCardSections.swift` | 收支卡双层、报销卡去重、移出 3 个 Toggle、资产趋势只读角标、`ledgerMoneyDisplay` |
| **iOS** | `ios-app/ApolloCostiOS/Views/StatsSupportingViews.swift` | `StatisticsLabels.money` 支持 `display` 参数，`StatisticsMetrics`/`StatisticsTrendChart` 接入 `ledgerMoneyDisplay` |
| **iOS** | `ios-app/ApolloCostiOS/Views/CategoryStatsDetailView.swift` | R11 顶部净支出对照条、行内胶囊分层、`ledgerMoneyDisplay`、`billAmountColor` |
| **iOS** | `ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift` | 移出 `Section("显示设置")`、顶部合计条、按需显隐账本范围、`ledgerMoneyDisplay`/`billAmountColor` |
| **iOS** | `ios-app/ApolloCostiOS/Views/RefundSheet.swift` | 新增「填全额」快捷按钮、全量接入 `ledgerMoneyDisplay` |
| **Tests** | `prototype/Tests/ApolloCostCoreTests/IOSStation4StatsAndClosedLoopsTests.swift`（新建） | 覆盖 R11 `netBreakdown`、报销合计与 R05/R06/R07、`suggestedFullRefundMinor` 与 R03 超退、R15/R09 与偏好 v3 备份回环 |
| **Docs** | `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md`、`docs/v1.0/README.md` | 锁定详设并回填 8 项本地门禁实测结果 |

### 9.3 验收门禁与真机 / VoiceOver 点检项
- **8 项本地门禁（代码完成后全部实测通过）**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`（含 `IOSStation4StatsAndClosedLoopsTests`，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`（5/5）
  3. `zsh prototype/scripts/verify-preference-migration.sh`（32/32）
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`（57/57）
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`（7/7）
  6. `zsh prototype/scripts/build.sh`（exit 0，产出 `ApolloCost.app`）
  7. iOS 17 模拟器 `swiftc -typecheck`（`IOS_TYPECHECK_PASS`）
  8. `git diff --check`（exit 0）
- **第 4 站真机 / VoiceOver 点检项**：
  1. 统计页无设置图标与内嵌 Toggle；账单汇总与资产趋势切换口径后仅展示只读状态。
  2. 报销统计卡仅 3 格无重复；收支统计卡大字号下双层网格自动退化为单列无截断。
  3. 单分类钻取页含退款冲抵时顶部显「净支出（已扣退款）」与对照条，明细行 R11 胶囊与账户信息清晰分离。
  4. 报销中心顶部合计实时刷新且单账本隐藏范围选择器；退款抽屉「填全额」准确回填且允许手动超退。

### 9.4 第 4 站代码落地与本地验证实测（2026-12-20）
- **落地范围（Schema v45 保持不变）**：
  - Core 层：[LedgerStatistics.swift](../../prototype/Sources/LedgerStatistics.swift)（新增 `LedgerCategoryNetBreakdown` 与 `LedgerStatisticsCategory.netBreakdown`）、[LedgerReimbursementDisplay.swift](../../prototype/Sources/LedgerReimbursementDisplay.swift)（新增 `managementTotalMinor(for:completed:in:)`）、[LedgerStore.swift](../../prototype/Sources/LedgerStore.swift)（新增 `suggestedFullRefundMinor(for:currencyCode:)`）；
  - iOS 视图层：[StatsView.swift](../../ios-app/ApolloCostiOS/Views/StatsView.swift)（移除顶栏设置按钮与 `Panel.order`、冗余错误状态，接入 `ledgerMoneyDisplay`）、[StatsCardSections.swift](../../ios-app/ApolloCostiOS/Views/StatsCardSections.swift)（收支统计双层主次结构、修复报销统计卡重复指标 Bug、移出汇总表与资产趋势内嵌 3 个 Toggle、资产趋势只读口径角标、全量 `ledgerMoneyDisplay`）、[StatsSupportingViews.swift](../../ios-app/ApolloCostiOS/Views/StatsSupportingViews.swift)（`StatisticsLabels.money` 支持 `display` 参数，`StatisticsMetrics` 与 `StatisticsTrendChart` 接入 `ledgerMoneyDisplay`）、[CategoryStatsDetailView.swift](../../ios-app/ApolloCostiOS/Views/CategoryStatsDetailView.swift)（R11 顶部净支出与原支出/优惠/已退对照条、行内胶囊分层、`ledgerMoneyDisplay` 与 `billAmountColor`）、[ReimbursementCenterView.swift](../../ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift)（移出 `Section("显示设置")`、顶部合计条、按需显隐账本范围、`ledgerMoneyDisplay` 与 `billAmountColor`）、[RefundSheet.swift](../../ios-app/ApolloCostiOS/Views/RefundSheet.swift)（新增「填全额」快捷按钮并全量接入 `ledgerMoneyDisplay`）；
  - 测试：[IOSStation4StatsAndClosedLoopsTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation4StatsAndClosedLoopsTests.swift)（覆盖 R11 `netBreakdown`、报销合计与 R05/R06/R07、`suggestedFullRefundMinor` 与 R03 超退、R15/R09 与偏好 v3 备份回环）。
- **8 项本地门禁实测全部通过**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**174/174** 通过（XCTest `13/13` + Swift Testing `161/161`，21 Suites，0 失败，0 测试警告）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  7. iOS 17 模拟器 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0，0 错误）
  8. `git diff --check`：exit 0（零格式/空白问题）
- **明确未做**：真机 / iOS 模拟器实际点击交互、大字号下双层收支卡与 R11 胶囊动态字体走查、VoiceOver 朗读点检；第 5 站逐页评审。

---

## 十、第 5 站：「我的 / 设置」重构 + P02 商业化（L1–L3）Zero-Decision 实施详设（2026-12-20 已拍板）

> [!NOTE]
> 本节已于 **2026-12-20** 由 Apollo 确认全部推荐口径（**`1A + 2A + 3A + 4A`**），严格保持 **Schema v45** 与既有 17 项核心业务规则，零 StoreKit / Paywall / 网络请求，零禁止路径改动。

### 10.1 锁定设计口径（`1A + 2A + 3A + 4A`）

| 模块 | 锁定实施方案 | 关键约束与决策 |
|---|---|---|
| **1. 语义工作台重组（1A）** | • 顶部新增轻量化 **账本工作台概览卡**（`LedgerSettingsWorkbenchSummary`：当前账本名、活跃账本数/活跃账户数/本账本流水数；恢复副本只读态醒目标注）。<br>• 将原 12 个无标题分组（含 6 个单行孤儿组）重组为 **5 大带清晰标题的语义分区**（保留中英双语）：`数据与导入导出`（含升格的「分享与小票」）、`账本与专项管理`、`偏好与外观设置`、`规划中功能`（带 `Phase 5` / `Backlog` 胶囊角标，合并原 `location` 与 `map`）、`帮助与关于`。 | 消除单行孤儿组与未实现功能占据首屏。 |
| **2. 原生推入 + 重工具模态分离（2A）** | • `SettingsView` 外层包裹 `NavigationStack`，右上角工具菜单保留「搜索账单」及 DEBUG 本机演示工具。<br>• 纯设置与信息子页改为原生 `NavigationLink` 推入（支持右滑返回）；自带独立 `NavigationStack` 的重工具页保持 `.sheet` 模态展示，避免双层 `NavigationStack` 冲突。 | 保留 `SettingsPage` 定义以兼容 `TagManagerView.swift`。 |
| **3. 去重设置项收口（3A）** | • 移除顶层独立的 `时间设置` 行（由「个性化设置 → 选择样式」统一承接）。<br>• `PersonalizationSettingsView` 的「账本首页」Section 仅保留首页专属项，将重复的 3 个退报开关收归 `RefundSettingsView` 并提供直达 `NavigationLink`。 | 消除镜像重复开关。 |
| **4. P02 权益说明预览与 Backlog 收口（4A）** | • Core 新增只读结构 `LedgerMembershipOverview.v1Preview`；在「我的」概览卡底嵌入低干扰「Free / Pro 权益说明（规划预览）」入口，推入 `MembershipOverviewView`。<br>• 明确「暂未开放扣款、当前版本全部已实现功能均可免费使用」与 Free 永久免费承诺（无限记账、Excel 导出、v3 含附件备份恢复）。<br>• `记账位置与地图` 合并为单条 `Backlog` 说明页。 | 零 StoreKit、零付费拦截、零 Schema 变更。 |

### 10.2 精确文件白名单（Schema v45 不变，零禁止路径改动）

| 层级 | 文件路径 | 改动类型 |
|---|---|---|
| **Core** | `prototype/Sources/LedgerIOSPreferences.swift` | 新增只读 `LedgerMembershipOverview` 与 `LedgerSettingsWorkbenchSummary` |
| **iOS** | `ios-app/ApolloCostiOS/Views/SettingsView.swift` | 重组为 `NavigationStack` + 工作台概览卡 + P02 权益预览 + 5 大语义分区 + 推入/模态分离 |
| **iOS** | `ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift` | 移除重复 3 个退报开关并添加直达 `RefundSettingsView` 的 `NavigationLink` |
| **Tests** | `prototype/Tests/ApolloCostCoreTests/IOSStation5SettingsAndP02Tests.swift`（新建） | 覆盖 P02 免费边界、工作台概览计数与隐藏/归档隔离、设置收口偏好 v3 备份回环 |
| **Docs** | `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md`、`docs/v1.0/README.md` | 锁定详设并回填 8 项本地门禁实测结果 |

### 10.3 验收门禁与真机 / VoiceOver 点检项
- **8 项本地门禁（代码完成后全部实测通过）**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`（含 `IOSStation5SettingsAndP02Tests`，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`（5/5）
  3. `zsh prototype/scripts/verify-preference-migration.sh`（32/32）
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`（57/57）
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`（7/7）
  6. `zsh prototype/scripts/build.sh`（exit 0，产出 `ApolloCost.app`）
  7. iOS 17 模拟器 `swiftc -typecheck`（`IOS_TYPECHECK_PASS`）
  8. `git diff --check`（exit 0）
- **第 5 站真机 / VoiceOver 点检项**：
  1. 「我的」首屏展示账本概览卡与 5 大带标题语义分区；无单行孤儿卡片；规划项清晰标注 `Phase 5` / `Backlog`。
  2. 纯设置子页支持左边缘右滑返回；重工具页模态弹出无双层导航栏冲突。
  3. 个性化设置内不再重复退报 3 开关，底部链接可直达「退款与报销」设置页。
  4. P02 权益说明页明确「免费完整版 / 暂未开放扣款」，无购买按钮与拦截。

### 10.4 第 5 站代码落地与本地验证实测（2026-12-20）
- **落地范围（Schema v45 保持不变，零 StoreKit / Paywall / 网络请求）**：
  - Core 层：[LedgerIOSPreferences.swift](../../prototype/Sources/LedgerIOSPreferences.swift)（新增只读 `LedgerMembershipOverview.v1Preview` 与 `LedgerSettingsWorkbenchSummary.make(from:isViewingRestoredCopy:)`）；
  - iOS 视图层：[SettingsView.swift](../../ios-app/ApolloCostiOS/Views/SettingsView.swift)（重构为 `NavigationStack` + 顶部账本工作台概览卡 + P02 权益预览 `MembershipOverviewView` + 5 大带标题语义分区 + 原生 `NavigationLink` 推入 / 重工具 `.sheet` 模态分离，合并 `记账位置与地图` Backlog，移除重复顶层 `时间设置`，保留 `SettingsPage` 兼容 `TagManagerView`）、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（移除重复 3 个退报开关并添加直达 `RefundSettingsView` 的 `NavigationLink`）；
  - 测试：[IOSStation5SettingsAndP02Tests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation5SettingsAndP02Tests.swift)（覆盖 P02 免费边界与无付费拦截、工作台概览计数与隐藏/归档隔离、5 项收口设置偏好 v3 备份回环）。
- **8 项本地门禁实测全部通过**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**177/177** 通过（XCTest `13/13` + Swift Testing `164/164`，22 Suites，0 失败，0 测试警告）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  7. iOS 17 模拟器 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0，0 错误）
  8. `git diff --check`：exit 0（零格式/空白问题）
- **明确未做**：真机 / iOS 模拟器实际点击交互、设置子页左边缘右滑返回体验、大字号与 VoiceOver 朗读点检；StoreKit 2 购买接入待 Wave 3B 商业化立项。

### 10.5 第 5 站体验收口迭代（Station 5.1：首页去币种噪音 + OCR 上传/拍照双入口，2026-12-21）
- **改动背景**：基于 `iPhone 18 Pro` 模拟器首轮实屏预览反馈，将首页快捷操作区较突兀的 `CNY` 币种胶囊迁入「我的 → 个性化设置 → 账本首页」，并将截图 OCR 入口拆分为「上传图片（相册/文件）」与「拍照识别」双能力。
- **改动清单（7 文件白名单，Schema v45 不变）**：
  - Core 层：[LedgerLocalPreferences.swift](../../prototype/Sources/LedgerLocalPreferences.swift)（新增 `homeSummaryDisplayCurrencyCode: String?` 与币种白名单校验）；
  - iOS 视图层：[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)（移除临时 `@State` 与首页 `CNY` 胶囊，改为读取 `homeSummaryDisplayCurrencyCode`）、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（在「账本首页」新增「摘要显示币种」Picker）、[ScreenshotOCRView.swift](../../ios-app/ApolloCostiOS/Views/ScreenshotOCRView.swift)（新增 `拍照识别` + 相机权限检查 + `CameraCaptureView` + `OCRImageStaging` 方向/像素归一化与 HEIC 转 JPEG，兼容相册/文件上传）、[Info.plist](../../ios-app/ApolloCostiOS/Info.plist)（补充 `NSCameraUsageDescription`）；
  - 测试：[IOSStation5SettingsAndP02Tests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation5SettingsAndP02Tests.swift)（新增 `homeSummaryDisplayCurrencyPreferenceValidationAndV3BackupRoundTrip` 校验非法币种拒绝、重开持久化与 v3 备份回环）；
  - 文档：本节。
- **本地门禁与模拟器验证结果**：
  1. `plutil -lint ios-app/ApolloCostiOS/Info.plist`：`OK`
  2. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**178/178** 通过（XCTest `13/13` + Swift Testing `165/165`，22 Suites，0 失败）
  3. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过
  4. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  5. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  6. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  7. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  8. iOS 17 模拟器 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0）
  9. `git diff --check`：exit 0；`xcodebuild` 模拟器 Debug 构建 `** BUILD SUCCEEDED **` 并已在 `iPhone 18 Pro` 重新启动预览（首页实屏确认 `CNY` 胶囊已移除）。
- **真机待验边界**：模拟器无物理相机，点击「拍照识别」已做安全降级提示；相机权限弹窗、拍摄方向归一化与 HEIC 实拍 OCR 识别待真机复验。

### 10.6 iOS 1.0 体验精修 P1（项目级 DESIGN.md + 全站底栏承托 + 首屏呼吸感与常驻速记，2026-12-22）
- **改动背景**：基于 `iPhone 18 Pro`（iOS 27.2）`argent` + `simctl` 采集的 5 大核心页 × 浅/深色 10 屏体检结果，先建立项目级 [DESIGN.md](./DESIGN.md)，再集中修复首屏折行、底栏穿帮、日历占屏、`+ 记一笔` 易滚走及原型文案/截断 5 项硬伤。
- **改动清单（7 文件白名单，Schema v45 不变）**：
  - 文档总控：[DESIGN.md](./DESIGN.md)（新建，沉淀赛道 B / 清瓷液态玻璃审美铁律、4 配色 × 浅/深 Token 契约、组件边界与 4 维源码契约核查表）；本节；
  - 全局导航：[ApolloCostiOSApp.swift](../../ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift)（在 `dock` 外层叠加延伸至底部安全区的 `LinearGradient` 渐隐承托层，消除 4 个主 Tab 底部透出半行文字穿帮）；
  - 账本首页与日历：[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)（收敛顶栏账本胶囊/月份箭头/双圆按钮尺寸保持单行不折行；将 `+ 记一笔` 提至右下角常驻悬浮胶囊并补齐列表底部 `.contentMargins` 留白）、[HomeCalendarHeatmapView.swift](../../ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift)（默认折叠并在收起态显示 `N 天有记录`，释放首屏直见当天流水）；
  - 文案去原型化：[SettingsView.swift](../../ios-app/ApolloCostiOS/Views/SettingsView.swift)（工作台副标题改为 `本机离线存储`；`Free / Pro 权益说明` 去冗词消除 `...` 截断）、[AppLedgerController.swift](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift)（合成账本名称统一为 `日常账本`）。
- **本地门禁与 10 屏前后实拍验证**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**178/178** 通过（XCTest `13/13` + Swift Testing `165/165`，22 Suites，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  7. iOS 17 模拟器 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0）
  8. `git diff --check`：exit 0；`xcodebuild`（临时传 `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` 验证健康合成数据）`** BUILD SUCCEEDED **`，已通过 10 张浅/深色实屏截图逐张目视确认。
- **P2 待推进打磨项（已由 10 屏实拍定位）**：
  - 首页空预算态底行右栏仍显示 `余预算 ¥0.00`（应回退 `结余 ¥0.00`）；
  - 速记页深色模式下未选中分类网格对比度偏弱，且分类底排与二级胶囊条之间缺柔和渐隐；
  - 统计页 `收支统计` 2 列 × 5 项次指标末尾留白不对称，且深色态 `支出/收入` 分段选中胶囊缺主题色阶强调；
  - Haptics 触觉反馈、Dynamic Type AX 大字号与 VoiceOver 隐私遮罩走查（P3）。

### 10.7 iOS 1.0 体验精修 P2（速记深色对比度/渐隐/触觉反馈 + 首页空预算口径 + 统计双细节 + Dynamic Type AX 走查，2026-12-22）
- **协同方式与独立验收**：由本机 Codex `GPT-6.3-Astra (high)` 在隔离 Git worktree（`codex_b6ab2fd5ad1b9471`）内完成 5 个 Swift 视图修改（`+107/-20`），经主代理逐行审查 diff 无越界后无冲突合入主工作区，并完成全量门禁与 8 屏实拍验收（Schema v45 不变）。
- **改动清单（7 文件白名单）**：
  - 分类图标与色彩：[CategoryManagerSheet.swift](../../ios-app/ApolloCostiOS/Views/CategoryManagerSheet.swift)（`LedgerCategoryGlyph` 补 `.renderingMode(.template)`，新增 `ledgerCategoryTint(_:dark:)` 在深色态向白提亮 35%）；
  - 速记工作台：[QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)（深色分类图标提亮与底块透明度 `0.22`、分类滚动区底部 20pt 渐隐与 16pt 留白、键盘/分类/切换/保存 `.light` + `selection` + `.success/.warning` 三级 Haptics 触感反馈）；
  - 账本首页：[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)（未设置月预算时底行右栏回退显示 `结余`，补充浮动 `+ 记一笔` 与月份切换触感反馈）；
  - 统计页：[StatsCardSections.swift](../../ios-app/ApolloCostiOS/Views/StatsCardSections.swift)（补齐 `日均收入` 构成对称 2×3 次指标网格并修正 `openMetric` 映射）、[StatsSupportingViews.swift](../../ios-app/ApolloCostiOS/Views/StatsSupportingViews.swift)（`StatisticsChoicePicker` 升级为主题自适应胶囊分段控件，`180ms easeOut` 与选择触感，AX 大字号保留原生 `.menu`）；
  - 文档：[DESIGN.md](./DESIGN.md)（补充模板图标、触觉分级与分段胶囊契约）、本节。
- **8 项本地门禁实测全部通过**：
  1. `swift test --package-path prototype --disable-sandbox --manifest-cache local`：**178/178** 通过（XCTest `13/13` + Swift Testing `165/165`，22 Suites，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. `zsh prototype/scripts/build.sh`：exit 0，产出并签名 `prototype/.build/ApolloCost.app`
  7. iOS 17 模拟器 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0）
  8. `git diff --check`：exit 0；`xcodebuild` `** BUILD SUCCEEDED **`。
- **实拍验收与新增 P3 细项**：已完成 `iPhone 18 Pro` 8 张验收截图（浅/深色首页、速记、统计 + AX 大字号首页/统计）；统计 AX 单列降级无裁切；新增记录 **2 项首页 AX 细项**待 P3 专项收口：① 账本胶囊 `maxWidth: 132` 在 `accessibility-extra-large` 下省略为 `...`；② 首页摘要卡底行 `收入 / 余预算` 尾数折行。其余 P3 项：4 套配色全量巡检、VoiceOver 隐私遮罩朗读与真机相机 OCR / `apollocost://` 外链实测。

---

## 十一、iOS 1.0 体验精修 P3（首页 OCR 归位 + 资产页轻量化与自定义分组双视图 + 移除默认应收应付卡 + 首页 AX 收口）Zero-Decision 定案（2026-12-23 已拍板，待新对话执行）

> [!NOTE]
> 本节已于 **2026-12-23** 由 Apollo 逐项拍板确认，严格保持 **Schema v45** 与既有 17 项核心财务规则。本轮仅固化定案文档并本地提交，**未修改任何业务代码**；新对话可直接按本节白名单实施与验收。

### 11.1 已拍板核心决策（5 项零歧义口径）

| 序号 | 议题 | 锁定实施方案 | 关键约束 |
| :--- | :--- | :--- | :--- |
| **1** | **首页 `截图 OCR` 归位顶栏** | 移除首页中间孤立的 `截图 OCR` 行（`actions` 区无剩余内容则整体移除），将 `截图 OCR`（`text.viewfinder`）收进首页顶栏右上角，与「搜索」并排为高频双圆钮；原低频「分享或导出」收归「我的 → 分享与小票」（或账本次级入口）。 | 保持标准字号下单行顶栏清爽不折行。 |
| **2** | **首页「记一笔」保持自定义双形态** | **不调整「记一笔」现有逻辑**：用户可继续通过「个性化设置 → 自定义底部导航栏」自由决定将「记一笔」放入底部导航栏内展示，或保留首页右下角悬浮胶囊展示。 | 零回归，保留已有 dock 配置偏好。 |
| **3** | **资产页分组 UI 极浅化（2.1）** | 将分组标题移出白色卡片、降为卡片上方极浅灰小字（左：分组名 + 账户数 + 轻折叠箭头；右：轻量化小计金额）；白卡内部仅承托账户条目，账户间改用 `0.5pt` `theme.hairline` 左侧缩进细分割线并补充轻量账户类型图标；资产首页默认隐藏 0 账户的空系统分组（管理/新建仍在右上角 `… → 资产分组`）。 | 视觉主角回归「账户名称 + 余额」，杜绝粗硬边框。 |
| **4** | **资产页「自定义分组 / 按账户类型」双视图（2.2B）** | 净资产卡下方提供轻量视图切换（默认进入 **`自定义分组`**；尚未创建任何自定义分组时自动回退 **`按账户类型`**）。在 `自定义分组` 视图下：支持按各自定义分组胶囊筛选查看该分组下的账户与分组小计；选「全部」时按用户自定义分组优先展示，尚未归入自定义分组的账户收归底部轻量 `未分组账户` 分区。 | **本轮作用范围先聚焦 `AssetsView`**，暂不改动速记选账户与统计筛选弹窗。 |
| **5** | **移除资产页默认应收应付双白卡（2.3A）** | 彻底移出资产主页净资产卡下方的「待还本金 / 待收本金」两张独立白卡，净资产卡直接衔接分组切换与账户列表；借入/借出统一保留在右上角 `…` 菜单内管理，真实借贷账户仍正常参与净资产 / 总资产 / 总负债核算。 | 同步梳理 `AssetSettingsView` 文案（保留既有 Core 偏好字段兼容与 v3 备份回环，避免误指已移除双卡）。 |

### 11.2 同步收口的遗留 P3 体检项
- **首页 Dynamic Type AX（`accessibility-extra-large`）2 处实拍细节**：
  1. `bookButton` 在 AX 档取消 `maxWidth: 132` 限制，避免 `"日常账本"` 省略成 `...`；
  2. 首页摘要卡底行在 AX 档自动换行/纵排，避免 `收入 / 余预算` 金额尾数折行。
- **多配色与无障碍抽检**：4 套主题配色（清瓷玉绿 / 晴光金融蓝 / 暖杏茶褐 / 极简石墨）× 浅/深色抽检 + VoiceOver 隐私遮罩朗读复核。

### 11.3 建议精确文件白名单（Schema v45 不变，供新对话直接派单）

| 层级 | 文件路径 | 预期改动 |
| :--- | :--- | :--- |
| **iOS** | `ios-app/ApolloCostiOS/Views/LedgerHomeView.swift` | 顶栏 OCR 归位、移除孤立 `actions` 行、修复首页 2 处 AX 细节（不动「记一笔」双形态逻辑） |
| **iOS** | `ios-app/ApolloCostiOS/Views/AssetsView.swift` | 撤除默认借贷双卡、浅量化分组外置头 + `0.5pt` 缩进细线 + 隐藏空分组 + `自定义分组 / 按账户类型` 双视图与分组筛选 |
| **iOS** | `ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift` | `AssetSettingsView` 借贷展示开关文案对齐（保留既有偏好字段兼容与备份回环） |
| **Core（按需）** | `prototype/Sources/LedgerIOSPreferences.swift` | 如需持久化资产页视图偏好或补充只读分组投影辅助，按最小增量添加；不改 Schema v45 |
| **Tests（按需）** | `prototype/Tests/ApolloCostCoreTests/IOSStation3AssetsTests.swift` | 如新增 Core 投影或偏好字段，补齐对应单测与 v3 备份回环断言 |
| **Docs** | `docs/v1.0/DESIGN.md`、`docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md`、`docs/v1.0/README.md` | 同步 P3 契约与 7/7 纯 iOS/Core 门禁 + 实屏验收记录 |

### 11.4 新对话验收门禁
> [!IMPORTANT]
> **平台红线**：未经用户主动指令开启 Mac 端前，禁止修改、编译或打包任何 iOS 移动端以外的版本（不再运行 `prototype/scripts/build.sh`）。

1. **7 项纯 iOS/Core 本地门禁全绿**：`swift test`、`run-core-regression.sh`、`verify-preference-migration.sh`、`verify-complete-local-backup.sh`、`run-local-store-smoke.sh`、iOS 17 `swiftc -typecheck`、`git diff --check`。
2. **`iPhone 18 Pro` 实屏前后对比验收**：首页（无孤立 OCR 行、单行顶栏、AX 无省略/折行）、资产页（无默认借贷双卡、浅灰外置分组头 + `0.5pt` 缩进细线、自定义分组视图 / 按账户类型视图切换、单分组筛选）及 4 套配色抽检。

### 11.5 iOS 1.0 体验精修 P3 代码落地、7/7 纯 iOS/Core 门禁与实屏验收实测（2026-12-23）
- **协同与回退依据**：按 `model-advisor` 三段分流规则，先探测 Codex 额度达标（5h 剩余 96%、7d 剩余 54%）并派发隔离 worktree（`codex_b28137dc33241474`）；实际执行 40 秒后触发账号额度限流（`You've hit your usage limit`，`touchedFiles: []`），已立即 `discard` 清理空 worktree；随后探测第二优先级 `grok` CLI 结果为未安装（`grok not found`），按规自动回退 **Antigravity 内置 Gemini** 直接完成实施与全量验收。
- **改动清单（5 源码/测试文件 + 3 文档，Schema v45 不变，零禁止路径改动）**：
  - Core 层：[LedgerIOSPreferences.swift](../../prototype/Sources/LedgerIOSPreferences.swift)（新增只读 `LedgerIOSAssetGroupingMode`、`LedgerIOSAssetGroupSection` 与 `LedgerIOSAssetGroupingProjection`：无自定义分组自动回退按账户类型、自定义分组顺序优先与 `未分组账户` 收归、单分组筛选及隐藏 0 账户系统空分组）；
  - 账本首页：[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)（移除中间孤立 `actions` OCR 行与 `LedgerChip`；顶栏右上角改为「搜索 + 截图 OCR」双圆钮并移除 `HomeSheet.share`；修复 2 处 AX 大字号细节：`bookButton` 取消 `maxWidth: 132` 限制、`summary` 标题行与底行自动纵排且附加 `.lineLimit(1).minimumScaleFactor(0.75)`；完整保留「记一笔」底栏/悬浮自定义双形态）；
  - 资产页：[AssetsView.swift](../../ios-app/ApolloCostiOS/Views/AssetsView.swift)（彻底移除默认借贷双白卡与 `Route.lent`，筛选口径解耦至 `showBorrowedInAssets` / `showLentInAssets`；净资产卡下新增 `自定义分组 / 按账户类型` 双视图分段胶囊、空自定义分组「去新建」引导与横向分组筛选胶囊条；分组 UI 极浅化为外置浅灰头〔名称+数量+轻箭头 / 小计〕+ 纯白账户容器卡〔`32×32` 类型图标 + `0.5pt` 左缩进细线〕并隐藏空系统分组；`总资产 / 总负债` 在 AX 档自动纵排）；
  - 设置页：[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（`AssetSettingsView` 移除旧「显示借款入口」开关，直接展示「账户列表显示借入账户 / 账户列表显示借出账户」，保留 Core `showsBorrowShortcuts` 历史兼容）；
  - 测试：[IOSStation3AssetsTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation3AssetsTests.swift)（新增 `assetGroupingProjectionAutoFallbackAndDualViewSections`，覆盖自动回退、`.accountType` 忽略自定义分组并隐藏空分组、`.customGroups` 全部与单分组筛选、`未分组账户` 收归及 `assetGroupBaseTotalMinor` 小计断言）；
  - 文档：[DESIGN.md](./DESIGN.md)、本节、[README.md](./README.md)。
- **7 项纯 iOS/Core 本地门禁实测全部通过（7/7）**：
  1. `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`：**179/179** 通过（XCTest `13/13` + Swift Testing `166/166`，22 Suites，0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
  3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
  5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
  6. iOS 17 模拟器全源码 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0，0 错误）
  7. `git diff --check`：exit 0（零格式/空白问题）
  - （注：按平台红线已剔除 Mac `prototype/scripts/build.sh` 门禁，并已清理此前临时产出的 `prototype/.build/ApolloCost.app`。）
- **`iPhone 18 Pro`（iOS 27.2）实屏验收实测（`xcodebuild Debug ** BUILD SUCCEEDED **`）**：
  - **首页（清瓷玉绿浅/深色 + OCR 弹窗 + AX）**：单行顶栏清爽不折行（`日常账本` + `< 2026年12月 >` + 搜索/OCR 双圆钮），中间无孤立 OCR 行，点击右上角 OCR 正常拉起 `ScreenshotOCRView`；AX 超大字号（`accessibility-extra-large`）下 `"日常账本"` 完整无省略，摘要卡标题行与底行 `收入 / 余预算` 自动纵排无尾数折行。
  - **资产页（初始态 / 空自定义提示 / 真实自定义分组双视图）**：无默认「待还本金 / 待收本金」双白卡；无自定义分组时自动回退选中「按账户类型」并隐藏 0 账户空系统分组；外置浅灰分组头 + `0.5pt` 左缩进细线 + `32×32` 类型图标层次清晰；手动切「自定义分组」展示「尚未创建自定义分组 / 去新建」；新建「外币储备」并移入「美元钱包」后重启自动默认选中「自定义分组」，「全部」态按 `外币储备 (1) → 未分组账户 (4)` 展示，点选「外币储备」单分组筛选准确显示小计 `¥2,448.72`，分组头折叠/展开与回切「按账户类型」均正常。
  - **隐私遮罩与 VoiceOver**：开启遮罩后屏幕全显示 `••••`，`argent` 无障碍树中净资产、总资产、总负债、分组小计与各账户原币/折合金额全部播报为「…已隐藏」，零真值泄露。
  - **资产设置页**：确认已移除「显示借款入口」，仅清晰展示「账户列表显示借入账户 / 账户列表显示借出账户」。
  - **4 套主题配色抽检**：清瓷玉绿（浅/深）、晴光金融蓝（浅/深）、暖杏茶褐（浅）、极简石墨（深）对比度与胶囊/分割线协调一致，无穿帮。
- **真机待验边界**：物理相机 OCR 实拍与方向归一化、真机 `apollocost://` 外链唤起流程仍待真机复验。

---

## 十二、iOS 1.0 体验精修 P4（L2 高频二级页清瓷统一 + 逻辑与铁律收口）（2026-12-24 已落地）

> [!NOTE]
> 本节严格保持 **Schema v45** 与既有 17 项核心财务规则，**零触碰 Mac 端**（未修改任何 Mac 源码、未运行 `prototype/scripts/build.sh`），全部改动仅限 5 个 iOS 视图文件与 3 份文档。

### 12.1 协同方式与改动清单（5 视图文件 + 3 文档）
- **协同方式**：探测本机 Codex 额度充足（5h 剩余 100%〔窗口已重置〕、7d 剩余 39%），经 `agy-powertools_external` 派发 Codex `GPT-6.3-Astra (high)` 在隔离临时 worktree 内完成 5 个 iOS 视图修改（`+391/-224`），经主代理逐行审查 diff 无越界后合入主工作区并清理临时目录。
- **改动清单**：
  - 预算中心：[BudgetCenterView.swift](../../ios-app/ApolloCostiOS/Views/BudgetCenterView.swift)（修复未设分类预算误报红字 `超支` Bug，未设预算隐藏空进度条与孤立 `—` 仅显 `本期支出 ¥X · 未设预算` / `未设预算`；新增 `BudgetPeriodLabel.compact(_:cycle:)` 消除 `2026年12月` 折行；周期切换升级为主题自适应 `StatisticsChoicePicker`；顶栏 `…` 移除 `开启预算功能` 开关；分类图标接 `ledgerCategoryTint` + 柔底圆，全量接入 `ledgerMoneyDisplay` 与 `0.5pt` 左缩进细线）；
  - 搜索与账单详情：[LedgerSearchView.swift](../../ios-app/ApolloCostiOS/Views/LedgerSearchView.swift)（工具栏移除 `…` 设置开关保持纯粹检索；结果列表升级 `.insetGrouped` + 清瓷圆角卡与柔和投影；`LedgerBillRow` 深色分类图标提亮；`LedgerBillDetail` 统一 `.listRowBackground(theme.card)` 修复深色 `#1C1C1E` 漂移，顶部升级为 `44×44` 分类图标 + 类型胶囊 Hero 抬头，全量接入 `ledgerMoneyDisplay`）；
  - 退款明细区：[RefundSheet.swift](../../ios-app/ApolloCostiOS/Views/RefundSheet.swift)（`RelatedTransactionSections` 零退款支出仅显示单行轻量「登记退款」，有退款时完整保留实付/已退/净额/凭证与撤销；全部 `Section` 对齐 `theme.card`）；
  - 账户详情：[AccountDetailView.swift](../../ios-app/ApolloCostiOS/Views/AccountDetailView.swift)（主容器升级为清瓷 `ScrollView` + `LazyVStack`：摘要卡配 `36×36` 账户类型图标与轻量化主题胶囊快捷操作条；信用账单卡切换改用 `StatisticsChoicePicker`；流水区改用外置浅灰月份头 + 纯白容器卡 + `32×32` 分类图标 + `0.5pt` 左缩进细线，完整保留 R04 独立 `汇率` 胶囊、默认展开最近月份与 R08 归档恢复）；
  - 首页日历 AX：[HomeCalendarHeatmapView.swift](../../ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift)（`accessibility-extra-large` 下收起/展开标题栏改为上下纵排，彻底消除 `"消 / 费日历"` 与 `"3 天有 / 记录"` 断词折行）。

### 12.2 7/7 纯 iOS/Core 本地门禁实测结果
1. `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`：**179/179** 通过（XCTest `13/13` + Swift Testing `166/166`，22 Suites，0 失败）
2. `zsh prototype/scripts/run-core-regression.sh`：**5/5** 通过（`ALL 5 CORE REGRESSION SUITES PASSED`）
3. `zsh prototype/scripts/verify-preference-migration.sh`：**32/32** 通过
4. `zsh prototype/scripts/verify-complete-local-backup.sh`：**57/57** 通过
5. `zsh ios-app/Verification/run-local-store-smoke.sh`：**7/7** 通过
6. iOS 17 模拟器全源码 `swiftc -typecheck`：`IOS_TYPECHECK_PASS`（exit 0，0 错误）
7. `git diff --check`：exit 0（零格式/空白问题）

### 12.3 `iPhone 18 Pro`（iOS 27.2）实屏验收实测（`xcodebuild Debug ** BUILD SUCCEEDED **`）
截图已留存至对话 artifact `p4-screenshots/` 并逐张目视确认：
- **首页日历 AX（`accessibility-extra-large`）**：`"消费日历"` 与 `"3 天有记录"` 上下纵排完整显示，零中文断词。
- **预算中心（浅/深色）**：未设预算「餐饮」显示 `本期支出 ¥36.80 · 未设预算`（无红字 `超支`），其余未设预算分类仅单行 `未设预算`（无空进度条）；顶部 `2026年12月` 单行居中；`周 / 月 / 年` 为清瓷主题胶囊；`…` 菜单已无 `开启预算功能` 开关。
- **搜索账单（浅/深色）**：工具栏仅留 `筛选` 与 `排序`；汇总卡带柔和投影；明细列表为清瓷圆角白卡/深墨卡。
- **账户详情（浅/深色）**：摘要卡配类型图标与轻量化胶囊快捷操作条；外置浅灰月份头 + 纯白容器卡 + 分类图标；点击独立 `汇率` 胶囊仅弹「汇率计算」半高抽屉不误触详情页。
- **账单详情（浅/深色）**：深色态卡片表面恢复清瓷 `#161D1C`（无 `#1C1C1E` 漂移）；顶部 `44×44` 分类图标 + `支出` 胶囊 + `$9.90` Hero 抬头清爽；零退款消费底部仅单行轻量「登记退款」。

### 12.4 P4.1 用户实屏验收 3 点整改（2026-12-24 已落地，待用户确认提交）
- **协同方式**：探测 Codex 额度充足（5h 剩余 100%、7d 剩余 38%，`decision: "CODEX"`），经 `agy-powertools_external` 派发本机 Codex `gpt-6.3-astra (high)` 完成 20 个 Swift 文件修改与 7/7 门禁验证；后续在实屏目视审查发现统计筛选行偏高，微调 `StatsSupportingViews.swift` 收敛行高并复验 `IOS_TYPECHECK_PASS`。全程零触碰 Mac 端与 `prototype/scripts/build.sh`。
- **3 点整改明细**：
  1. **全站删除按钮红化 + 强制二次确认弹窗**：`LedgerTheme.swift` 新增独立 `destructive` 警示红（浅 `#D64535` / 深 `#FF6B5B`，不随 `LedgerColorMode` 变色）；修复 `LedgerPresentationPreferences` / `LedgerForm` 覆盖系统破坏性红的问题，全站 12 处删除/撤销/移除/还原按钮统一显式红化；补齐 **删除空资产账户（`AccountActionSheet(.delete)` 校验码后表单内与顶栏红色按钮 + `.confirmationDialog` 二次确认）**、**清空搜索历史**、**删除分期计划（保留账单/连带账单两档）**、**还原默认颜色和图标** 的 `.confirmationDialog` 确认弹窗。
  2. **检索和筛选页面舒展排版美化**：`LedgerSearchView` 快捷搜索升级清瓷白卡、胶囊/汇总卡增留白与投影、`PaymentRows` 改 `top/bottom: 8pt`；`LedgerSearchFilterSheet` 与 `StatisticsFilterSheet` 统一 `defaultMinListRowHeight: 48`、`listSectionSpacing: 16`、`checkmark.circle.fill / circle` 清爽勾选行（统计筛选收敛为 `minHeight: 36pt` + `padding(.vertical, 2)`，整屏完整展示全部 5 个账户无空旷感），并补充表单底部「重置全部筛选」。
  3. **账户详情快照余额右置 + 个性化分类展示层级**：Core 新增 `LedgerCategoryDisplayStyle`（`parentAndChild` / `parentOnly` / `childOnly`，默认 `.childOnly` 兼容存量）、`LedgerLocalPreferenceSnapshot.RecordValues.categoryDisplayStyle`（带白名单校验，Schema v45 不变）及 `LedgerStore.formattedCategoryName` / `entryTitle(_:categoryStyle:)`；`PersonalizationSettingsView` 新增「账单与分类展示」Picker 与实时预览；`AccountDetailView` 将快照余额移至右侧变动金额下方右对齐（左侧保留分类名 + 日期/备注）；`LedgerBillRow`、`LedgerBillDetail`、`CategoryStatsDetailView` 全量接入。
- **7/7 纯 iOS/Core 本地门禁**：Core `181/181`（XCTest 13 + Swift Testing 168，22 Suites）、核心回归 `5/5`（531/531 项，第 5 套在临时目录做 iOS 适配不触碰 Mac 视图）、偏好迁移 `32/32`、完整备份恢复 `57/57`、iOS 本地存储冒烟 `7/7`、iOS 17 `swiftc -typecheck` `IOS_TYPECHECK_PASS`、`git diff --check` exit 0。（另跑通 23/23 补充检查，66 个受保护文件校验一致。）
- **`iPhone 18 Pro`（iOS 27.2）实屏截图验收（artifact `p4-1-screenshots/`）**：
  - 账户详情（浅/深色）：快照余额清晰右置于变动金额下方；
  - 账户管理 & 删除空账户「英镑钱包」：管理抽屉「删除账户」鲜明警示红，输入校验码前灰/后红，点击弹原生 Liquid Glass `.confirmationDialog`（*注：iOS 27 popover 样式不显示独立「取消」按钮，点击弹窗外侧即可取消*）；
  - 账单详情底部「删除账单」：鲜明警示红；
  - 搜索页 + 账单筛选抽屉（浅/深色，含展开账户）+ 统计筛选抽屉（行高微调后重截）：清瓷舒展、整屏比例匀称；
  - 个性化设置切换：`一级 + 二级`（`餐饮 · 三餐` / `交通 · 地铁`）、`仅一级分类`（`餐饮` / `交通`）即时生效，验完已恢复默认「仅二级分类」与浅色模式。
- **当前状态**：已于提交 `efa8722` 合入 `origin/main`。

---

## 十三、iOS 1.0 体验精修 P5（速记工作台 + 6 大专项中心清瓷收口）（2026-12-24 已落地）

> [!NOTE]
> 本节为**纯 iOS 视图层精修**，**零修改 `prototype/` Core 源码**，严格保持 **Schema v45** 与既有 17 项核心财务规则，**零触碰 Mac 端**（未运行 `prototype/scripts/build.sh`），3,841 个受保护文件 SHA-256 校验零变动。

### 13.1 协同方式与改动清单（9 个 iOS 视图文件）
- **协同方式**：探测本机 Codex 额度充足（5h 剩余 85%、7d 剩余 35%，`decision: "CODEX"`），经 `agy-powertools_external` 派发 Codex `gpt-6.3-astra (high)` 完成 9 个 iOS 视图文件修改与 7/7 纯 iOS/Core 门禁验证。
- **北极星速记工作台（2 文件）**：
  - [QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)：顶栏分段升级 `StatisticsChoicePicker` 清瓷胶囊（关闭圆钮补柔影，辅助字号菜单补触感避免重复震动）；选项条统一 SF Symbols 线框图标（移除优惠/手续费高饱和彩圆），未选中胶囊补 `0.5pt` `theme.hairline` 细边；二级分类条 `+ 加二级` 改 `theme.soft` 柔底胶囊；深色分类图标提亮；全部抽屉表单统一 `defaultMinListRowHeight: 48`、`listSectionSpacing: 16`。
  - [SpecialPaymentOptions.swift](../../ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift)：配平状态条接入 `ledgerMoneyDisplay`，统一表单行高与分区间距。
- **6 大专项中心（7 文件）**：
  - [InstallmentsView.swift](../../ios-app/ApolloCostiOS/Views/InstallmentsView.swift) & [InstallmentDetailView.swift](../../ios-app/ApolloCostiOS/Views/InstallmentDetailView.swift)：统一 `.inline` 顶栏、右上角标准 `+`、归档页清瓷分段胶囊、空态引导文案、统一 `ledgerMoneyDisplay`（保留毫厘 2–3 位高精度）与原有破坏性确认。
  - [ReimbursementCenterView.swift](../../ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift)：报销状态升级 `StatisticsChoicePicker` 清瓷分段；接入 `LedgerCategoryDisplayStyle` 与 `40×40` 分类圆标 Hero；批量「撤销报销」按钮红化（`theme.destructive`）；错误文案用 `theme.expense` 并补齐 `theme.card` 表面。
  - [RecurringView.swift](../../ios-app/ApolloCostiOS/Views/RecurringView.swift)：接入 `ledgerMoneyDisplay`（外币原币继续使用原币格式）与 `LedgerCategoryDisplayStyle`；统一行高与分区间距，保留红化删除与确认弹窗。
  - [SavingsView.swift](../../ios-app/ApolloCostiOS/Views/SavingsView.swift)：顶部边界提示改柔底信息条、补空态引导、三枚操作按钮升级为带轻触感清瓷胶囊条、`0.5pt` `theme.hairline` 细线、接入 `ledgerMoneyDisplay`。
  - [TemplatesView.swift](../../ios-app/ApolloCostiOS/Views/TemplatesView.swift)：修复硬编码默认金额格式改为 `ledgerMoneyDisplay`、接入 `LedgerCategoryDisplayStyle`、深色分类图标提亮与 `0.5pt` 缩进细线。
  - [ImportCenterView.swift](../../ios-app/ApolloCostiOS/Views/ImportCenterView.swift)：修复主列表/批次/确认/映射四层页面深色表面漂移（全量补 `theme.card` / `theme.background` / `theme.accentText`）；关闭按钮移至左侧 `.cancellationAction`；接入 `ledgerMoneyDisplay` 并统一分类 `·` 分隔符。

### 13.2 7/7 纯 iOS/Core 本地门禁与 `iPhone 18 Pro` 实屏验收
- **7/7 门禁**：Core `181/181`（XCTest 13 + Swift Testing 168，22 Suites）、核心回归 `5/5`（531/531 项，第 5 套在临时目录适配 iOS 未编译 Mac 视图）、偏好迁移 `32/32`、完整备份恢复 `57/57`、iOS 存储冒烟 `7/7`、iOS 17 `swiftc -typecheck` `IOS_TYPECHECK_PASS`（59 Core + 49 iOS，0 错误 0 警告）、`git diff --check` exit 0。（另跑通 13/13 显示逻辑补充检查。）
- **`iPhone 18 Pro`（iOS 27.2）实屏截图验收（`xcodebuild Debug ** BUILD SUCCEEDED **`，artifact `p5-screenshots/` 共 13 张逐张目视通过）**：
  - 速记工作台（浅/深色 + 转账态）：清瓷三段胶囊顶栏、统一线框选项图标与 `0.5pt` 细边、`+ 加二级` 柔底胶囊视觉干净统一；
  - 报销管理（浅/深色）：清瓷双段胶囊、纯正 `#161D1C` 深色浮卡；
  - 消费分期（主/归档）：`.inline` 顶栏、右上角 `+`、归档清瓷分段；
  - 周期记账（浅/深色）、存钱计划（柔底边界提示 + 空态引导）、记账模板：风格高度一致；
  - 账单导入（浅/深色）：左置「关闭」按钮、纯正深色清瓷表面，零系统灰漂移。
- **当前状态**：已于提交 `50986de` 合入 `origin/main`。

---

## 十四、iOS 1.0 P6（全站 100% 清瓷收口）+ P7-A（账户详情月份头净变动小计）（2026-12-24 已落地）

> [!NOTE]
> 本节为**纯 iOS 视图与主题层精修**，**零修改 `prototype/` Core 源码**，严格保持 **Schema v45** 与既有 17 项核心财务规则，**零触碰 Mac 端**（未运行 `prototype/scripts/build.sh`），3,840 个受保护文件 SHA-256 校验零变动。

### 14.1 协同方式与改动清单（13 个纯 iOS 文件）
- **协同方式**：探测本机 Codex 额度充足（5h 剩余 67%、7d 剩余 33%，`decision: "CODEX"`），经 `agy-powertools_external` 派发 Codex `gpt-6.3-astra (high)` 完成 11 个指定文件修改与 7/7 门禁验证；主代理补齐最后 2 处范围外原生分段（`RecurringSchedule.swift`、`SpecialPaymentOptions.swift`），实现全站 **`.pickerStyle(.segmented)` 0 残留** 与 **硬编码 `LedgerMoneyDisplayOptions()` 0 残留**。
- **P6 全站 100% 清瓷收口（12 文件）**：
  - [LedgerTheme.swift](../../ios-app/ApolloCostiOS/Theme/LedgerTheme.swift)：`LedgerForm` 全局内置 `defaultMinListRowHeight: 48` + `listSectionSpacing: 16`（覆盖全 App 63 个表单调用点）。
  - [CategoryManagerSheet.swift](../../ios-app/ApolloCostiOS/Views/CategoryManagerSheet.swift)、[ScreenshotOCRView.swift](../../ios-app/ApolloCostiOS/Views/ScreenshotOCRView.swift)、[CurrencySettingsView.swift](../../ios-app/ApolloCostiOS/Views/CurrencySettingsView.swift)：消除全站最后 3 处裸 `Form`/`List` 深色系统灰漂移；OCR 主页「关闭」左移；OCR 预览接入 `ledgerMoneyDisplay`。
  - [BorrowManagerView.swift](../../ios-app/ApolloCostiOS/Views/BorrowManagerView.swift)、[AccountGroupsAndSortView.swift](../../ios-app/ApolloCostiOS/Views/AccountGroupsAndSortView.swift)、[LedgerShareHubView.swift](../../ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift)、[RecurringEditor.swift](../../ios-app/ApolloCostiOS/Views/RecurringEditor.swift)、[RecurringSchedule.swift](../../ios-app/ApolloCostiOS/Views/RecurringSchedule.swift)、[SpecialPaymentOptions.swift](../../ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift)：全量升级 `StatisticsChoicePicker` 清瓷分段胶囊（全站 `.segmented` 12 → **0**）。
  - [ReceiptShareView.swift](../../ios-app/ApolloCostiOS/Views/ReceiptShareView.swift)、[InstallmentEditor.swift](../../ios-app/ApolloCostiOS/Views/InstallmentEditor.swift)：补齐 `ledgerMoneyDisplay` 与统一分类 `·` 分隔符；[LedgerShareHubView.swift](../../ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift) 贯通 `LedgerCategoryDisplayStyle`（纸质小票维持浅色打印质感）。
- **P7-A 账户详情月份头净变动小计（1 文件）**：
  - [AccountDetailView.swift](../../ios-app/ApolloCostiOS/Views/AccountDetailView.swift)：新增溢出安全 `monthNetChange(for:account:)`（跨币交易优先取 `accountChange`，任一缺失或溢出时省略）；月份折叠头右侧展示右对齐 `净变动` 小计（收入绿/支出红/零值弱化）；隐私遮罩下显示 `净变动 ••••`，VoiceOver 严格播报「净变动已隐藏」零泄漏；AX 超大字号自动上下纵排。

### 14.2 7/7 纯 iOS/Core 本地门禁与 `iPhone 18 Pro` 实屏验收
- **7/7 门禁**：Core `181/181`（22 Suites）、核心回归 `5/5`（531/531 项，第 5 套临时 iOS 适配未编译 Mac 视图）、偏好迁移 `32/32`、完整备份恢复 `57/57`、iOS 存储冒烟 `7/7`、iOS 17 `swiftc -typecheck` `IOS_TYPECHECK_PASS`（补齐最后 2 处后已复验 0 错误）、`git diff --check` exit 0。（另跑通 36/36 专项逻辑检查。）
- **`iPhone 18 Pro`（iOS 27.2）实屏截图验收（`xcodebuild Debug ** BUILD SUCCEEDED **`，artifact `p6-screenshots/`）**：
  - 账户详情月份头净变动小计（浅/深色 + 隐私遮罩）：`2026年12月 2 笔 ⌄` 右侧清晰显示 `净变动 -¥42.80`，遮罩态显示 `净变动 ••••` 且 VoiceOver 播报 `已展开，净变动已隐藏`；
  - 截图识别（浅/深色）：左置「关闭」按钮，纯正 `#161D1C` 清瓷浮卡；
  - 汇率管理与编辑汇率半高弹窗（深色）：两层均为纯正清瓷深色表面；
  - 分享与导出（浅/深色）：4 处清瓷分段胶囊齐整（含 `记账小票 / Markdown / Excel / 保存图片` 4 项单行零换行零截断）；
  - 资产分组与借入借出：清瓷分段胶囊完全统一。
- **当前状态**：已于提交 `d53c3e6` 合入 `origin/main`。

---

## 十五、iOS 1.0 P7-C（清瓷玉绿三态 App 图标 + 启动过渡底色）（2026-12-24 已落地）

> [!NOTE]
> 本节仅新增 iOS `Assets.xcassets` 资源并接线 `Info.plist` / `project.pbxproj`，**零修改 Core / Swift 源码与 Mac 端**（未运行 `prototype/scripts/build.sh`），Schema 保持 **v45**。

### 15.1 交付内容
- **三态 1024×1024 全出血 RGB PNG**：由原生 `CoreGraphics` + `ImageIO` 矢量渲染脚本生成于 `ios-app/ApolloCostiOS/Assets.xcassets/AppIcon.appiconset/`，均通过 `sips` 验证 `1024×1024`、`hasAlpha: no`：
  - `AppIcon-Light.png`（默认浅色）、`AppIcon-Dark.png`（`luminosity: dark`）、`AppIcon-Tinted.png`（`luminosity: tinted` 严格灰度）。
  - 统一「清瓷玉账」像素级几何重合设计：后层错位页卡 + 前层清瓷钱包 + 右侧磁吸搭扣宝石 + 左侧几何 Apollo `"A"` 徽记。
- **冷启动过渡底色**：`Assets.xcassets/LaunchBackground.colorset`（浅色 `#F3F6F5`、深色 `#0D1110`），经 `Info.plist` `UILaunchScreen.UIColorName` 接线消除冷启动白屏闪烁。
- **工程接线**：[project.pbxproj](../../ios-app/ApolloCostiOS.xcodeproj/project.pbxproj) 注册 `Assets.xcassets` 至 `Resources` 并为 Debug/Release 配置 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`。

### 15.2 验证与实屏验收
- `plutil -lint project.pbxproj Info.plist` → **OK**；`git diff --check` → exit 0。
- `xcodebuild Debug` → **`** BUILD SUCCEEDED **`**；产物生成 `Assets.car`（`1.8M`），`CFBundleIcons` 指向 `AppIcon`，`UILaunchScreen.UIColorName` 指向 `LaunchBackground`。
- `iPhone 18 Pro`（iOS 27.2）桌面 App 资源库浅/深色壁纸下实屏目视核验通过（artifact `p7c-screenshots/`）：圆角裁切、色彩质感、`"A"` 徽记与磁吸搭扣在小尺寸下清晰锐利，与系统原生图标协调一致。
- **P7-C 后续提交**为 `98c6707`。

---

## 十六、iOS 1.0 三批交互精修（`a9fde13`）与 P7-B 本机应用锁（2026-12-25）

本节更新首页、搜索、统计、资产和「我的」的交互基线。此前关于顶栏截图入口、分组共用账单卡、五组设置目录及密码保护等候 Phase 5 的描述仅作历史记录。Schema v45 与 17 项财务规则（P01–P02、R01–R15）保持不变。

### 16.1 三批实现与验收微调

| 批次 | 交互决策与验收要点 | 主要代码落点 |
| --- | --- | --- |
| 1 · 账单与导航坞 | 首页与搜索逐笔独立卡。钱包置于金额右下方，账户名不重复附带币种，跨币转账仍显示目标金额。大字号纵排。根布局为底栏单独留出实际高度，首页末行另留悬浮按钮高度。 | `ApolloCostiOSApp.swift`、`LedgerHomeView.swift`、`LedgerSearchView.swift`、`TransactionProjection.swift` |
| 1 · 三种速记 | 悬浮操作按钮（FAB）弹簧展开语音、截图、手工记账。遮罩覆盖底栏，点空白收起。截图识别可选相册、文件、相机。语音首版本机识别，权限不足时可输入文字，核对后保存。 | `LedgerHomeView.swift`、`VoiceQuickRecordSheet.swift`、`ScreenshotOCRView.swift`、`Info.plist` |
| 1 · 长按批量勾选方案 B | 首页与搜索长按可选行 0.45 秒，触感反馈并选中该笔。未选时显示全选，部分选中时显示全选和清空，全选后只显示清空。清空保留批量模式，退出恢复普通浏览。仅处理当前账本可见且符合编辑条件的记录。 | `BatchEditSupport.swift`、`LedgerHomeView.swift`、`LedgerSearchView.swift` |
| 2 · 统计 | 账单汇总表铺满卡片，数字列等宽右对齐，辅助大字号允许横滚。柱状与折线切换降低视觉权重，次指标单行展示，分类旁箭头按行手风琴展开子类。模块顺序、显隐由用户设置。 | `StatsView.swift`、`StatsCardSections.swift`、`StatsSupportingViews.swift`、`StatisticsSettingsSheet.swift` |
| 2 · 资产 | 每账户独立成卡，类型、币种和备注可分别配置。总览提供折算币种与开关，关闭时按原币分别列净资产、资产及负债，不跨币种直接相加。 | `AssetsView.swift`、`PersonalizationSettingsView.swift`、`LedgerLocalPreferences.swift`、`LedgerStore.assetNativeTotalsByCurrency` |
| 3 · 我的 | 个人名片显示头像、昵称和本地账本摘要。昵称与预设图标或 PNG 头像保存在本地。Apple、Google、微信登录仅作规划说明。一级目录中文统一四字、无副标，二级保留说明。 | `SettingsView.swift`、`ProfileSettingsView.swift`、`LedgerLocalPreferences.swift` |

**四组十项目录**按以下顺序展示。

| 账本管理 | 数据安全 | 个性偏好 | 帮助关于 |
| --- | --- | --- | --- |
| 基础资料、预算存钱、周期分期、报销退款 | 导入导出、备份同步 | 外观显示、记账偏好 | 帮助反馈、分享应用 |

`a9fde13` 的提交记录包含模拟器实屏验收和 Debug 演示数据工具配置。本轮沿用该基线，未变更工程文件。

### 16.2 P7-B 本机认证与隐私边界

- **入口与能力**　「我的 → 备份同步 → 密码保护」进入 [AppLockSettingsView](../../ios-app/ApolloCostiOS/Views/AppLockSupport.swift)。状态卡显示可用方式与保护状态。开启、关闭均先向系统验证，成功后才写入偏好。未设置生物识别时可用设备密码，系统认证不可用时提示设置设备密码并保留原值。仅云端同步和记账地图保留规划徽章。
- **认证方式**　`AppLockCoordinator` 使用 `LAContext` 的 `.deviceOwnerAuthentication`，按设备显示面容 ID、触控 ID、视控 ID 或设备密码。生物识别能力检测只决定图标与文案。系统完成认证，应用不获取密码或生物特征。`Info.plist` 增加 `NSFaceIDUsageDescription`。此项不涉及云端身份、账本加密或备份加密。
- **本地偏好**　[LedgerLocalPreferences.swift](../../prototype/Sources/LedgerLocalPreferences.swift) 的 `RecordValues` 仅新增 `appLockEnabled: Bool?` 和 `appLockDelaySeconds: Int?`，旧快照缺项均为 `nil`，按关闭和立即锁定解释。合法秒数为 0、60、300、900。设置页仅在启用时显示四档延时与「立即锁屏测试」。查看只读恢复副本时沿用主账本保护策略。
- **遮罩与辅助功能**　[LedgerRootView](../../ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift) 共享协调器，`AppLockWindow` 在已打开的表单和全屏草稿上方覆盖不透明清瓷渐变与毛玻璃。锁定时屏蔽底层触摸与 VoiceOver，显示盾牌锁、ApolloCost、账本已锁定、错误提示和解锁按钮。自动化定位使用 `applock.overlay` 和 `applock.unlock`。

| 场景 | 行为与验收条件 |
| --- | --- |
| 已开启，冷启动 | 先遮挡首帧，首次激活锁定并自动验证一次，与延时档位无关。 |
| 短暂失活，包括系统认证面板 | 立即遮挡，既不开始计时也不触发第二次认证。取消或失败保持锁定，提示手动重试。 |
| 真正进入后台 | 记录时间，作废未完成的验证。旧回调不得解锁新会话。 |
| 后台返回 | 已达所选时长（含等于）或原先仍锁定时自动验证一次，未到期且未锁则直接撤下遮罩。 |
| 立即锁屏测试 | 立即显示锁屏，点按解锁按钮重新验证。 |
| 启动速记或收到外链 | 锁定时暂缓 `launchIntoEntry` 和外链领取，解锁并激活后优先处理外链，保留防重放和已有草稿冲突检查。 |

### 16.3 本地验证基线

| 纯 iOS/Core 门禁 | 2026-12-25 实测 |
| --- | --- |
| Core 单测 | 193/193，XCTest 13 项，Swift Testing 180 项、25 套。新增应用锁旧快照、两种开关与四档延时往返，拒绝 −1、30、3600 秒。 |
| 财务回归 | 5/5，共 517 项（18 + 265 + 64 + 146 + 24）。前四套直接执行。第五套在 `/tmp` 复用合成夹具，以 `LedgerStore.updateRecordPreferences` 和 iOS `TransactionRow.overview` 校验退款与报销显隐、日期、批量来源、默认值、余额、统计和账本文件不变性。 |
| 偏好迁移 | 32/32 |
| 完整本地备份 | 57/57 |
| iOS 本地存储冒烟 | 7/7 |
| iOS 17 模拟器类型检查 | 59 份 Core 与 52 份 iOS 源码，含 `AppLockSupport.swift`，0 错误、0 警告。 |
| 格式与清单 | `plutil -lint` 通过，`git diff --check` 无异常。 |

**补充验证**　在临时目录对协调器使用模拟认证和指定时钟，36 项检查通过，覆盖设备能力分支、取消与重试、四档时间边界、并发请求和后台过期回调。未编译 Mac 视图，未执行 Mac 构建。

**待实机验收**　分别验证面容 ID、触控 ID、仅密码及无密码设备。打开全屏草稿切到多任务预览，检查金额、键盘与 VoiceOver 均无法暴露底层内容。取消后确认不重复弹框，再完成解锁，核对外链和启动速记不会重复弹出。

---

## 十七、P8 高频记账效率包（`896fc1a`）与 P9 v2 统一卡片式「周期管理」（2026-12-25）

### 17.1 P8 高频记账效率包（`896fc1a`）

| 能力 | 关键实现与边界 | 核心文件 |
| --- | --- | --- |
| 自动归类规则 | `RecordValues` 新增 `merchantMappingRules`（最多 128 条）；`LedgerAutoMapper` 提供规则匹配与历史归类建议；入口位于「我的 → 记账偏好 → 自动归类」。 | `LedgerLocalPreferences.swift`、`LedgerAutoMapping.swift`、`AutoMappingSettingsView.swift` |
| 语音速记 v2 | 支持 `CNY / USD / HKD / GBP` 币种识别、最长匹配账户识别与自动归类建议，仍经人工确认后写入。 | `VoiceQuickRecordSheet.swift` |
| OCR 与导入建议 | 截图 OCR（补齐子分类选择）与账单导入在确认态展示归类建议，严守 R12 不自动落盘原则。 | `ScreenshotOCRView.swift`、`ImportCenterView.swift` |
| 再来一笔 | `LedgerStore.makeDuplicateDraft` 仅支持普通支出、收入与转账复记；在账本首页左滑与账单详情内提供入口。 | `LedgerHomeView.swift`、`LedgerBillDetail`、`LedgerAutoMapping.swift` |
| 账户详情卡片化 | 月度流水条目升级为独立 `16pt` 圆角、`8pt` 间距卡片，保留右侧快照余额与月度净变动小计。 | `AccountDetailView.swift` |

### 17.2 P9 v2 统一卡片式「周期管理」

- **入口与命名**：`我的 → 周期分期 → 周期管理`（四字中文），同步将首页到期横幅 [PlanDueBanners.swift](../../ios-app/ApolloCostiOS/Views/PlanDueBanners.swift) 标题由「周期记账」更新为「周期管理」。
- **单一中心架构**：取消独立的 `订阅统计` 二级页面；打开即默认进入 **`可视化`** 视图，顶部共享 `可视化 | 列表` 切换与淡化 **`全部 / 支出 / 收入 / 转账`** 胶囊筛选条；右上角 `ellipsis.circle` 菜单收纳「在此设备自动执行」开关、继续补记与列表排序。
- **全类型卡片与提醒**：移除 `纳入订阅视图` 开关；支出（含订阅）、收入、转账全部使用统一卡片式设计、5 色卡面配色（或跟随语义色）、`1/3/7` 天本地通知提醒及底部统一详情弹窗（`RecurringItemDetailSheet`），动态适配 `续费/到期`、`入账/预计到账`、`划转/计划划转` 文案。
- **预测口径隔离**：顶部筛选为 `全部` 时，2×2 指标展示 `月均支出 / 月均收入 / 月均净现金流（不含内部转账）/ 启用中计划（支出 X · 收入 Y · 转账 Z）`；未来 12 个月预测柱状图默认展示支出预测，右上角提供淡化 **`支出 / 收入`** 胶囊轻切换，避免支出、收入与内部转账混算失真。
- **视觉比例收紧与兼容性**：将「即将到期」Apple Wallet 叠卡主卡与详情弹窗 Banner 内的装饰性同心圆移入 `.background(alignment: .topTrailing)`，收紧卡片底部留白；完整保留 `recurringSubscriptionMeta` 编码键名与 **Schema v45** 兼容。

### 17.3 P9 v2 本地门禁与 `Apollo Cost` 模拟器实屏基线

| 纯 iOS/Core 门禁 | 2026-12-25 实测 |
| --- | --- |
| Core 单测 | `swift test --package-path prototype`：**192 Swift Testing tests / 27 suites PASS**（含 [IOSP9SubscriptionTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSP9SubscriptionTests.swift) 5/5，覆盖元数据校验、折合月均/年化/占比、12 个月预测边界、净现金流不含转账、方向切换隔离及收入/转账文案）。 |
| 偏好迁移 | `verify-preference-migration.sh`：**32/32 PASS** |
| 完整本地备份 | `verify-complete-local-backup.sh`：**57/57 PASS** |
| iOS 本地存储冒烟 | `run-local-store-smoke.sh`：**7/7 PASS** |
| 核心财务与周期专项回归 | 核心回归 1–4/4（`18/18 + 265/265 + 64/64 + 146/146 PASS`）；`verify-recurring-domain.sh`：**122/122 PASS**；`verify-recurring-store.sh`：**303/303 PASS** |
| iOS Debug 构建与格式校验 | `plutil -lint Info.plist && git diff --check`：**OK**；`xcodebuild` Debug（`Apollo Cost` UDID `A37017A6-305D-48E4-A626-354FB8D8ABC6`）：**`BUILD SUCCEEDED`** |

**`Apollo Cost` 模拟器实屏核验（8 屏）**：入口分层、可视化顶部（收紧叠卡 + 2×2 指标）、12 个月预测柱状图（默认支出与切换收入）、列表视图（独立分组卡片 + 类型角标 + 排序胶囊）、统一底部详情弹窗、全类型编辑器（`卡片与提醒`）与暗色模式对比度均已通过核验；未触碰任何 Mac 端目标或 `build.sh`。

---

## 十八、「我的」4 组 8 一级目录收口（`c4e714e`）与 P02 会员体系、配置化付费墙、任务中心及 4 配色桌面图标（2026-12-26）

### 18.1 「我的」4 组 8 一级目录收口（`c4e714e`）

- **结构收敛**：将原 4 组 10 一级目录精简为 **4 组 8 一级（均四字、无副标）**：
  - **账本工具**：`账本设置`（账本/分类/标签/模板/货币汇率）、`财务规划`（预算/存钱/周期管理/消费分期）、`报销退款`（报销管理/报销规则）。
  - **数据安全**：`导入导出`（账单/截图/表格/小票）、`安全备份`（备份恢复/密码保护/云端同步）。
  - **系统设置**：`记账设置`（记账体验/自动归类/速记提醒/账单图片/记账地图）、`个性设置`（外观主题/首页显示/资产设置/统计设置/语言设置）。
  - **关于应用**：`帮助关于`（使用指南/常见问题/意见反馈/权益说明/分享应用）。
- **拆分与更名**：原大杂烩「个性设置」无损拆分为 `RecordingBehaviorSettingsView`（记账体验）与 `HomeDisplaySettingsView`（首页显示），热力日历收口至 `显示首页消费日历` 下方；**批量报销分摊**迁入 `RefundSettingsView`（报销规则）；原「系统图标定制」更名为 **`账单图标`**（避免与 iOS 桌面应用图标混淆）；`云端同步` 与 `记账地图` 徽章统一为 **`暂未开放`**。

### 18.2 P02 配置化会员体系、付费墙与 4 配色桌面图标

- **定价与配置化**：默认锁定 **¥4.90/月 · ¥29.90/年（默认选中 + 7 天免费试用） · ¥59.90 永久买断**。在 Core 新增 `LedgerMonetizationConfig` 强类型策略表与 `RemoteMonetizationConfigProvider` 预留协议，未来服务端通过下发 `productIDs` 切换价位，客户端始终以 StoreKit 2 `product.displayPrice` 为准（附本地 [ApolloCost.storekit](../../ios-app/ApolloCostiOS/Resources/ApolloCost.storekit) 测试配置）。
- **硬免费红线（Core 写死，远程不可覆盖）**：手工收支转/组合付款/退款报销、语音速记、截图 OCR、微信/支付宝账单导入、统计模块排序显隐、多币种折算与资产卡片字段定制、周期管理可视化仪表盘、标准 3 表 Excel 导出、v3 含附件完整本地备份与恢复、Face ID / 密码保护。
- **可配置配额与 Pro 装扮权益**：
  - 配额型：自动归类规则 Free 上限 **5 条**（Pro 无限）；周期计划 Free 上限 **5 条**（含可视化仪表盘，Pro 无限）。
  - 开关型：高级主题色板（钴蓝 / 暖茶 / 石墨黑，清瓷玉绿免费）、高级数字字体（除默认外 7 套）、23 类账单图标定制、3 套 Pro 配色桌面图标（`AppIconCobalt` / `AppIconWarmTea` / `AppIconGraphite`，默认清瓷玉绿免费）。
  - 规划中：`多端云同步（iCloud / OneDrive）` 标注 **`暂未开放`**，不写入首版售卖承诺。
- **全站清晰标记**：共享 `ProBadgeView` 胶囊徽标，在付费墙、「我的」权益说明、外观主题、桌面图标、数字字体、账单图标、自动归类与周期管理等入口统一标注 **`免费`** / **`Pro`** / **`暂未开放`**，触发受限能力时弹出上下文软墙（开屏与记账零打扰）。

### 18.3 本地任务中心与兑换码激活

- **本地任务中心（[TaskCenterView.swift](../../ios-app/ApolloCostiOS/Views/TaskCenterView.swift)）**：每日签到（`+10` 分，连续 7 天额外 `+20` 分）、每日记账打卡（今日有新增流水可领 `+15` 分）、每周小票复盘（`+10` 分）；积分可兑换 **`1 天（30 分）/ 3 天（80 分）/ 7 天（150 分）`** 限时 Pro 体验卡。拉新注册与拉新订阅标注 **`暂未开放`**（待后端账号接入，严守 App Store 3.1.1 / 3.2.2）。
- **兑换码与 Apple 优惠码**：支持标准校验码激活 **Pro 月卡（+30 天）/ 年卡（+365 天，自动顺延叠加）/ 永久买断**（防乱输校验 + 本机防重放，预留 `RemoteRedeemCodeVerifier`）；同时提供原生 StoreKit 2 Apple 优惠码（`.offerCodeRedemption`）入口。Debug 构建下内置 3 个一键测试码方便实屏验收。
- **存储隔离**：会员状态、已兑换码与任务积分全部保存在设备独立 `UserDefaults`（`ApolloCost.monetization.*`），**绝不写入 `ledger.json` 或 v3 完整备份**。

### 18.4 P02 本地门禁与 `Apollo Cost` 实屏基线

| 纯 iOS/Core 门禁 | 2026-12-26 实测 |
| --- | --- |
| Core 单测 | `swift test --package-path prototype`：**197/197（28 suites）PASS**（含 [IOSP02MonetizationTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSP02MonetizationTests.swift) 5/5，覆盖配置校验/硬免费红线、买断优先/平台宽限/72h 离线宽限/时钟回拨、配额门禁、兑换码生命周期与任务中心）。 |
| 偏好迁移 | `verify-preference-migration.sh`：**32/32 PASS** |
| 完整本地备份 | `verify-complete-local-backup.sh`：**57/57 PASS**（验证会员/积分不污染备份） |
| iOS 本地存储冒烟 | `run-local-store-smoke.sh`：**7/7 PASS** |
| iOS Debug 构建与格式校验 | `plutil -lint Info.plist && git diff --check`：**OK**；`xcodebuild` Debug（`Apollo Cost` UDID `A37017A6-305D-48E4-A626-354FB8D8ABC6`）：**`BUILD SUCCEEDED`** |

**`Apollo Cost` 模拟器实屏核验（6 屏）**：「我的」顶部会员与积分横幅卡、清瓷付费墙（浅色/暗色）、任务中心（签到/打卡/兑换体验卡/拉新暂未开放）、外观主题（4 套桌面图标网格 + 配色 Free/Pro 标记）、自动归类（`免费额度 0 / 5 条`）均已核验通过；未触碰任何 Mac 端目标或 `build.sh`。
