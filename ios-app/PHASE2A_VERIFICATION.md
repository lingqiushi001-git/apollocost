---
title: ApolloCost Phase 2A 特殊交易与多周期预算验收记录
domain: 财务产品
source_bot: Codex
type: 工程验收记录
status: 历史快照
date: 2026-12-08
---

# Phase 2A 验收记录

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 2A 提交前使用合成账本执行的验证结果（其中第 49 行提及的 `verify-grouped-claim-edit.sh` 与 `verify-batch-boundaries.sh` 历史失败已于后续 Wave 2 阶段修复通过，详见 [WAVE2_EXECUTION_PLAN.md](../docs/v1.0/WAVE2_EXECUTION_PLAN.md#L115)）；最新口径以 [docs/v1.0/README.md](../docs/v1.0/README.md) 为准。

## 交付范围

| 入口 | 本轮交付 |
| --- | --- |
| 记一笔 → 转账／支出 | 转账手续费和优惠分别选择金额与账户。人民币支出可设置多账户分摊并为一个账户指定优惠。保存时校验分摊行、账户、金额及合计。 |
| 账本／搜索 → 账单详情 | 派生行可回到原转账，手续费和优惠可单侧删除。支出可编辑组合付款、登记多次退款和撤销退款。首页可隐藏普通退款凭证，超额收入可单独排除出收支。 |
| 账本／统计／我的 → 报销中心 | 原单标记待报销，单笔少额可拆单留待报销或直接结案，超额生成收入差额。批量预览及入账共用逐秒贪心分摊。支持修改实收凭证、重算差额、整组撤销和跨本只读浏览。 |
| 首页月预算条／统计／我的 → 预算中心 | 周、月、年可分别设置总额、默认值、分类预算、结余与超支结转。支持修改起算日、查看结转明细、二级合计回写及恢复排除的分类。 |
| Phase 2B 核心接口 | 开放资产显示策略、归属过滤、分组、账户排序、银行目录、信用账单周期、期初与余额调整、借贷本金和利息读写入口。iOS 主机冒烟直接从模块外调用这些接口。 |

## 核算样例

- 美元支出 USD 10.00 按 7.00 入账，先退 USD 4.00，跨月再退 CNY 56.00 到港元账户。港元到账 HKD 64.00，人民币超额收入为 14.00。撤销首笔后，原支出尚可退 CNY 14.00，超额行消失。
- 人民币账户发生 USD 0.02 的报销支出，汇率 7.25。两次各退 USD 0.01 后，剩余待报销为零。状态、管理列表与统计均依据原币依次冲抵。
- 三笔批量报销覆盖实收不足导致末笔分摊为零、后续改为超额及整组撤销。旧编辑快照和非当前账本均有拒写断言。
- 调整起始日后，用同一存储锚点读回历史预算。周、月、年分别测试结余与超支，不同账本独立。旧格式组合开关启用时继续允许双向结转。

## 验证环境

Xcode 27.2（27B52），Apple Swift 6.4.2，iPhone Simulator SDK 27.2。Swift 包使用独立的临时构建与模块缓存、命令行工具的 Testing 框架和链接参数。iOS 检查从本地包清单编译真实 Core 模块，将 21 个应用 Swift 源文件编译并链接为 arm64 模拟器可执行文件。产物的最低系统版本为 iOS 17.0。

所有执行验证使用合成账本。四种配色、浅深色、三种收支语义及 ICDIN 字体已与冻结设计和项目资源核对。模拟器服务在沙盒内返回连接拒绝，沙盒外查询的自动审批返回 `approval request failed`。触控操作、软键盘遮挡、动态字号和实机渲染仍待设备验收。

## 验证结果

| 检查 | 结果 |
| --- | --- |
| Swift 包构建与测试 | `swift build` 通过。13 项 XCTest 与 17 项 Swift Testing 通过，共 30 项，失败 0 项。其中本轮新增 14 项。 |
| iOS 控制器与首页投影 | `zsh ios-app/Verification/run-local-store-smoke.sh` 通过。覆盖应用实际速记提交、组合付款、派生行身份、单侧删除、超额退款显隐、预算重开以及跨本写保护。模块外调用还验证了完整银行目录、资产分组、信用期初与借贷本息余额。 |
| iOS 全源码编译与链接 | `xcrun --sdk iphonesimulator swiftc` 通过。`vtool` 读出 IOSSIMULATOR、最低版本 17.0 和 SDK 27.2。工程与 Info.plist 均通过 `plutil`。 |
| macOS 便携预览 | 原 `prototype/scripts/build.sh --portable-preview` 构建通过，`codesign --verify --strict` 通过。 |
| 核心回归脚本 | `zsh prototype/scripts/run-core-regression.sh` 五套全部通过。覆盖同日开户与跨币余额、265 项跨币转账、64 项信用卡币种、146 项账户分组及首页退款／报销显隐独立性。 |
| 导入兼容性 | 原 `verify-csv-import.sh` 通过 435 项检查，涵盖外币与第三币种退款快照、微额舍入与重开。 |
| 报销专项 | `verify-claims.sh` 的 120 项报销检查通过。 |
| 预算专项 | 原预算周期检查 67 项、跨年结转检查 15 项通过。 |
| 并发保护专项 | 批量选择快照 25 项、报销写入范围 13 项通过。 |

两条额外历史检查在本轮工作区和修改前的 `5b67285` 上均失败。`verify-grouped-claim-edit.sh` 在跨账本迁移后的共享账户余额断言停止；无参数的 `verify-batch-boundaries.sh` 在极值日期基线夹具载入断言停止。两条都使用临时合成账本复核，记录为既有问题。

## 文件清单

本轮新增 9 个文件，修改 20 个文件。

| 操作 | 文件 |
| --- | --- |
| 新增 | [ios-app/ApolloCostiOS/State/TransactionRow.swift](ApolloCostiOS/State/TransactionRow.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/BudgetCenterView.swift](ApolloCostiOS/Views/BudgetCenterView.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/BudgetEditors.swift](ApolloCostiOS/Views/BudgetEditors.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/RefundSheet.swift](ApolloCostiOS/Views/RefundSheet.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift](ApolloCostiOS/Views/ReimbursementCenterView.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift](ApolloCostiOS/Views/SpecialPaymentOptions.swift) |
| 新增 | [ios-app/ApolloCostiOS/Views/TransactionProjection.swift](ApolloCostiOS/Views/TransactionProjection.swift) |
| 新增 | [ios-app/PHASE2A_VERIFICATION.md](PHASE2A_VERIFICATION.md) |
| 新增 | [prototype/Tests/ApolloCostCoreTests/Phase2TransactionsAndBudgetTests.swift](../prototype/Tests/ApolloCostCoreTests/Phase2TransactionsAndBudgetTests.swift) |
| 修改 | [ios-app/ApolloCostiOS/State/AppLedgerController.swift](ApolloCostiOS/State/AppLedgerController.swift) |
| 修改 | [ios-app/ApolloCostiOS/Theme/LedgerTheme.swift](ApolloCostiOS/Theme/LedgerTheme.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/LedgerHomeView.swift](ApolloCostiOS/Views/LedgerHomeView.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/LedgerSearchView.swift](ApolloCostiOS/Views/LedgerSearchView.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/QuickRecordCommit.swift](ApolloCostiOS/Views/QuickRecordCommit.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift](ApolloCostiOS/Views/QuickRecordSheet.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/SettingsView.swift](ApolloCostiOS/Views/SettingsView.swift) |
| 修改 | [ios-app/ApolloCostiOS/Views/StatsView.swift](ApolloCostiOS/Views/StatsView.swift) |
| 修改 | [ios-app/Verification/LocalStoreSmoke.swift](Verification/LocalStoreSmoke.swift) |
| 修改 | [ios-app/Verification/run-local-store-smoke.sh](Verification/run-local-store-smoke.sh) |
| 修改 | [prototype/Sources/FinanceModels.swift](../prototype/Sources/FinanceModels.swift) |
| 修改 | [prototype/Sources/LedgerAssetOwnerDisplay.swift](../prototype/Sources/LedgerAssetOwnerDisplay.swift) |
| 修改 | [prototype/Sources/LedgerAssetsUIPolicy.swift](../prototype/Sources/LedgerAssetsUIPolicy.swift) |
| 修改 | [prototype/Sources/LedgerCSVImport.swift](../prototype/Sources/LedgerCSVImport.swift) |
| 修改 | [prototype/Sources/LedgerCurrency.swift](../prototype/Sources/LedgerCurrency.swift) |
| 修改 | [prototype/Sources/LedgerModels.swift](../prototype/Sources/LedgerModels.swift) |
| 修改 | [prototype/Sources/LedgerReimbursementDisplay.swift](../prototype/Sources/LedgerReimbursementDisplay.swift) |
| 修改 | [prototype/Sources/LedgerSearch.swift](../prototype/Sources/LedgerSearch.swift) |
| 修改 | [prototype/Sources/LedgerStatistics.swift](../prototype/Sources/LedgerStatistics.swift) |
| 修改 | [prototype/Sources/LedgerStore.swift](../prototype/Sources/LedgerStore.swift) |
