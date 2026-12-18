---
title: ApolloCost Phase 3A 分期与周期记账验收记录
domain: 财务产品
source_bot: Codex
type: 工程验收记录
status: 历史快照
date: 2026-12-08
---

# Phase 3A 分期与周期记账

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 3A（早期 R13 手动确认漏期规则背景）下的合成验证结果；R13 后续已演进为 Wave 2 自动静默补记（见 [WAVE2_EXECUTION_PLAN.md](../docs/v1.0/WAVE2_EXECUTION_PLAN.md)），最新口径以 [docs/v1.0/README.md](../docs/v1.0/README.md) 为准。

## 交付与验收入口

| 从哪里进入 | 可以验收什么 |
| --- | --- |
| 资产／我的 → 消费分期；信用卡详情 → 消费分期；账本首页 → 分期到期提醒 | 创建最多 60 期的计划，选择精度、舍入、利息入账与占额方式，预览各期本息。信用卡详情按同一截止时点展示可用额度、预占本金与利息、尚未入账的虚拟欠款、剩余专项恢复额度。 |
| 消费分期 → 计划详情 | 分别编辑核心信息、计算设置和账单属性，每次保存核对打开表单时的计划。提前入账按期生成本金与利息原单，随后可用实际入账额发起还款。完结时可生成剩余账单或直接关闭符合条件的尾期。归档页分别呈现消费分期和账单分期，可随账单删除或仅删计划保留流水。 |
| 账本／搜索 → 分期或周期流水详情 | 可回到所属计划。分期已入账流水仅开放核心允许的账单属性，直接退款、报销入账、普通编辑和删除均有归属校验。周期计划删除后保留已入账流水。 |
| 资产／我的 → 周期记账；账本或资产 → 周期到期／漏期提醒 | 选择关联账本后载入该账本账户、分类、标签及汇率。支持支出、收入和单侧外部账户转账，手续费与优惠分别设置。按日、周多选或每月指定日期／最后一天安排，结束日期和次数上限可分别设置。 |
| 周期记账 → 在此设备执行周期记账 | 设备授权按账本保存。进入前台或切换到账本时检查，持续在前台时每 30 秒复查。仅自动处理已打开账本中按计划时区判断为当天到期的计划；历史漏期逐次手动确认。可暂停、恢复，首次入账后锁定计划编辑。 |
| 3B 外部模块调用 | 小票快照、存钱计划与流水、模板、批量编辑、筛选记忆及历史、价格查询、搜索 12 项汇总、统计 7 卡顺序和分类原单下钻均有共享入口。Mac 和 iOS 客户端可复用同一套数据与聚合规则。 |

## 核算样例

- 本金 10.36 元、利息 1.00 元分三期。三位精度下首期合同金额为 3.454 + 0.334 = 3.788 元，整期预览为 3.79 元。本金与利息逐项入账后分别为 3.45、0.33 元，还款草稿使用 3.78 元，重开仍保留原合同精度。
- 信用额度 1,000.00 元，选择提前计入本息欠款 12.60 元后，可用额度为 987.40 元。首期实际入账 4.20 元，虚拟欠款降至 8.40 元，可用额度仍为 987.40 元。独立的额度恢复案例中，随着本金入账，剩余专项恢复额度从 6.00 元降至 2.00 元，再降至零。
- 美元周期支出每期 USD 2.00。手动确认期间汇率从 7.00 变为 7.25 时，旧确认被拒绝，待执行标识保持不变。重新确认后本期入账 14.50 元，下期按 7.50 入账 15.00 元，重开可读回两期各自的执行汇率。
- 舍入组合、历史起始期、提前计欠和直接完结沿用 Mac 核心的适用条件。六种舍入与差额归属组合适用于两位精度，零位、一位和三位精度使用默认舍入与按期计息、占额。未来的分期期次由用户手动确认。

## 验证结果

| 验证 | 结果 |
| --- | --- |
| Swift 包构建及测试 | 在临时目录隔离构建与模块缓存，加载命令行工具的 Testing 框架。13 项 XCTest 和 42 项 Swift Testing 全部通过，含本次新增的 14 个测试方法。 |
| 核心回归 | 原 `run-core-regression.sh` 五组通过，覆盖同日开户与余额、跨币转账、信用卡币种、账户分组，以及首页退款与报销显示对账务的隔离。 |
| iOS 本地存储冒烟 | 通过。使用临时合成账本，从模块外校验模板、存钱进度、批量备注、可选原单、筛选恢复、搜索汇总、小票和统计下钻，以及既有首建与读回流程。 |
| iOS 模拟器编译与链接 | 用 `xcrun --sdk iphonesimulator swiftc` 将 47 个核心源文件编为静态库，再编译全部 32 个 iOS 源文件并链接成可执行文件。产物标记为 arm64 iOS Simulator，最低系统 17.0，SDK 27.2。 |
| Mac 应用构建 | 原 `build.sh --portable-preview` 在临时目录生成签名的 Mac 应用。 |
| 分期专项原脚本 | 297 项断言通过，包括分期领域 109 项、舍入 76 项、存储 56 项、历史起始期存储 56 项。 |
| 周期专项原脚本 | 574 项断言通过，包括周期领域 121 项、账单属性 27 项、存储 302 项、复杂排期单文件 62 项、复杂排期存储 62 项。单文件脚本覆盖夏令时与跳日，完整模块另有外币成交汇率及极小手续费校验。 |
| 工程结构 | 工程及 Info.plist 通过 plutil 校验，新增视图由 Xcode 文件系统同步组编译。 |

测试数据均为临时合成账本。沙箱中的 CoreSimulatorService 无法连接，模拟器画面、触控流程与真机启动仍待设备验收。另有三项历史草稿脚本分别引用当前工作树缺失的 `stage3-work/GD-draft/LedgerInstallment.swift` 或 `stage3-work/GE-draft/LedgerInstallment.swift`，未计入上述专项结果。

## 完整变更清单

本轮共新增 9 个文件、修改 25 个文件。

| 操作 | 目录或用途 | 文件 |
| --- | --- | --- |
| 新增 | iOS 分期 | [InstallmentsView.swift](ApolloCostiOS/Views/InstallmentsView.swift)、[InstallmentEditor.swift](ApolloCostiOS/Views/InstallmentEditor.swift)、[InstallmentDetailView.swift](ApolloCostiOS/Views/InstallmentDetailView.swift) |
| 新增 | iOS 周期及到期提醒 | [RecurringView.swift](ApolloCostiOS/Views/RecurringView.swift)、[RecurringEditor.swift](ApolloCostiOS/Views/RecurringEditor.swift)、[RecurringSchedule.swift](ApolloCostiOS/Views/RecurringSchedule.swift)、[PlanDueBanners.swift](ApolloCostiOS/Views/PlanDueBanners.swift) |
| 新增 | 回归与验收 | [Phase3PlansTests.swift](../prototype/Tests/ApolloCostCoreTests/Phase3PlansTests.swift)、[PHASE3A_VERIFICATION.md](PHASE3A_VERIFICATION.md) |
| 修改 | iOS 前台与页面入口 | [ApolloCostiOSApp.swift](ApolloCostiOS/App/ApolloCostiOSApp.swift)、[AccountDetailView.swift](ApolloCostiOS/Views/AccountDetailView.swift)、[AssetsView.swift](ApolloCostiOS/Views/AssetsView.swift)、[LedgerHomeView.swift](ApolloCostiOS/Views/LedgerHomeView.swift)、[SettingsView.swift](ApolloCostiOS/Views/SettingsView.swift) |
| 修改 | iOS 流水与报销 | [LedgerSearchView.swift](ApolloCostiOS/Views/LedgerSearchView.swift)、[ReimbursementCenterView.swift](ApolloCostiOS/Views/ReimbursementCenterView.swift) |
| 修改 | iOS 冒烟验证 | [LocalStoreSmoke.swift](Verification/LocalStoreSmoke.swift) |
| 修改 | 核心模型与账本 | [FinanceModels.swift](../prototype/Sources/FinanceModels.swift)、[LedgerModels.swift](../prototype/Sources/LedgerModels.swift)、[LedgerStore.swift](../prototype/Sources/LedgerStore.swift) |
| 修改 | 分期与周期领域及其持久化 | [LedgerInstallment.swift](../prototype/Sources/LedgerInstallment.swift)、[LedgerInstallmentLedger.swift](../prototype/Sources/LedgerInstallmentLedger.swift)、[LedgerRecurring.swift](../prototype/Sources/LedgerRecurring.swift)、[LedgerRecurringLedger.swift](../prototype/Sources/LedgerRecurringLedger.swift) |
| 修改 | 搜索、小票与偏好 | [LedgerSearch.swift](../prototype/Sources/LedgerSearch.swift)、[LedgerReceipt.swift](../prototype/Sources/LedgerReceipt.swift)、[LedgerPriceSearchPolicy.swift](../prototype/Sources/LedgerPriceSearchPolicy.swift)、[LedgerPreferenceStorage.swift](../prototype/Sources/LedgerPreferenceStorage.swift)、[LedgerReimbursementDisplay.swift](../prototype/Sources/LedgerReimbursementDisplay.swift) |
| 修改 | 统计与展示 | [LedgerStatistics.swift](../prototype/Sources/LedgerStatistics.swift)、[LedgerStatisticsDisplay.swift](../prototype/Sources/LedgerStatisticsDisplay.swift) |
| 修改 | Mac 复用共享接口 | [ReplicaCategoryStatistics.swift](../prototype/Sources/ReplicaCategoryStatistics.swift)、[ReplicaSearch.swift](../prototype/Sources/ReplicaSearch.swift)、[ReplicaStatisticsSettings.swift](../prototype/Sources/ReplicaStatisticsSettings.swift) |
