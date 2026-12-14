---
title: ApolloCost iOS 1.0 交互与信息架构重塑定案（L0–L4 逐页演进）
domain: 财务产品
source_bot: Antigravity
type: 产品与交互设计定案
status: 待验收
date: 2026-12-13
---

# ApolloCost iOS 1.0 交互与信息架构重塑定案

> [!NOTE]
> 本文档基于 **iPhone 18 Pro（iOS 27.2）** 原生客户端实屏逐页对照产生，用于沉淀 **iOS 1.0 高频路径体检与减法优化** 的正式拍板结论。
> - **当前进度**：**全局原则、全局底栏（L0）与账本首页（L1）已于 2026-12-13 完成拍板定案，并于 2026-12-14 完成第 1 站代码落地与本地编译/回归门禁验收**；第 2–5 站（3 秒速记、资产、统计与「我的」页）待逐页评审，真机/模拟器 UI 与 VoiceOver 交互点检待执行。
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
| **第 2 站** | **3 秒速记抽屉（L2–L3）** | 运算符统一、金额区与外币换算减噪、转账一键互换、R06 组合付款录入体验、选项条与二级抽屉提速 | 待逐页评审 |
| **第 3 站** | **资产与账户详情（L1–L4）** | 净资产卡与分组信息密度、R04 账户明细汇率计算按钮、信用卡周期/分期/借贷入口收口 | 待逐页评审 |
| **第 4 站** | **统计与专项闭环（L1–L4）** | 7 张统计卡默认布局、R11 单分类钻取净额+原价+已退展示、报销中心（含 R05/R06/R07）与退款流 | 待逐页评审 |
| **第 5 站** | **「我的 / 设置」重构 + P02 商业化（L1–L3）** | 将 12 组 31 行重组为清晰工作台与个性化设置中心，承接全部配置项、商业化 Free/Pro 权益卡与定位/地图 Backlog | 待逐页评审 |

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
- **已通过本地门禁**：Core 单元测试 **151/151**（XCTest `13/13` + Swift Testing `138/138`，16 Suites）、`run-core-regression.sh` **5/5**、`verify-preference-migration.sh` **32/32**、`verify-complete-local-backup.sh` **57/57**、`run-local-store-smoke.sh` **7/7**、Mac `build.sh`（产出 `ApolloCost.app`）、iOS 17 模拟器全源码 typecheck（`IOS_TYPECHECK_PASS`）。
- **明确未做**：真机 / iOS 模拟器实际点击交互、热力日历视觉走查、相册写入实机权限弹窗及 VoiceOver 朗读点检；第 2–5 站逐页评审。
