---
title: ApolloCost Phase 2 原生 iOS 专业交易、预算与资产验收记录
domain: 财务产品
source_bot: Codex
type: 工程验收记录
status: 历史快照
date: 2026-12-08
---

# Phase 2 工程验收

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 2 完成时的合成验证结果；后续 1.0 规则演进（含 Schema v45 与 iOS IA 重塑）及最新口径请以 [docs/v1.0/README.md](../docs/v1.0/README.md) 为准。

## 功能范围

| 阶段 | 入口 | 可验收行为 |
| --- | --- | --- |
| 2A 特殊交易 | 记一笔、账单详情 | 转账可指定手续费与优惠账户，查看或单独删除派生项。人民币支出支持组合付款。部分、多次、跨月及跨币退款按原单分配，超额部分可单独控制是否计入收支。 |
| 2A 报销与预算 | 账本、统计、我的 | 报销中心支持单笔与批量收款、少收结案或留待报销、超额差额、跨本只读与撤销。预算中心支持周/月/年、分类预算、结余和超支结转及起算日。 |
| 2B 资产总览 | 资产；统计 → 资产趋势 | 净资产、总资产、总负债和分组余额支持隐私遮盖。「仅统计至今日」默认开启，资产页和趋势图共享该偏好及归属口径。关闭后可查看已录入的未来流水。启用归属展示且有多个账本时，仅展示当前归属及全账本账户。 |
| 2B 分组、归档与排序 | 资产 → 资产管理；速记 → 账户菜单 | 六个默认分组及可新增的自定义分组支持折叠、分组改名、删除、移动成员和拖动排序。删除自定义组后成员回默认组。归档列表可修改资产计入状态并恢复。记账顺序按账本单独保存，重置后恢复原顺序，切账本会使旧排序页失效。 |
| 2B 开户与账户生命周期 | 资产 → 新建账户 → 账户详情 | 9 类入口覆盖 Core 的 80 个子类型。储蓄卡、信用卡可从 491 个不同银行名称中选择，支持常用银行、字母索引、搜索和自定义银行。无银行字段的类型直接填写资料。支持原币、估值、信用额度、账期、余额调整及期初编辑/删除。有流水的账户提示归档，空账户删除需精确输入当次随机四位码。 |
| 2B 信用卡 | 账户详情 → 信用账单 | 已出和未出页分别列出相应周期流水。支持月末截账、账单日当日归属、固定日期或账后 N 天还款。还本期账单时预填剩余应还额，确认付款账户后复核金额并写入真实转账。提醒时间可保存，当前应用不发送到期通知。 |
| 2B 借入借出 | 资产 → 待还/待收本金，或资产管理 → 借入借出 | 借入、借出可分别设置是否展示在资产首页。可新建、编辑、归档、恢复合同，核对起始本金、到期日、资金账户与关联流水。收还款支持本金、利息、日期、备注及最多三张照片。含隐藏合同或无法安全汇总时显示具体原因。 |

资产入口默认开启，可在「我的」关闭。普通新建速记在打开时固定转账选项；历史转账编辑保留其交易上下文。界面复用方案 A 的主题色、金额字体、卡片与原生表单。[冻结设计规范](../ios-prototype/DESIGN_SPEC.md)

## 核算与持久化证据

| 合成场景 | 断言 |
| --- | --- |
| 月末账单 | 闰年 2 月账单日设为 31。排除出账日时，2 月 29 日的支出进入 3 月；包含当日时归入 2 月。固定 12 日还款与账后 5 天分别得到 3 月 12 日和 3 月 5 日。 |
| 已出 100 元，已还 20 元，未出 30 元 | 一键还款写入一笔 80 元转账，重复确认被拒绝。重开后本期应还 0 元，未出仍为 30 元，总额度 1,000 元时可用额度 970 元。 |
| 期初与对账 | 将期初 10 元改为 15 元再删除。余额单独调至 20 元，随后两次调整计入收支，最终余额 23 元，只产生收入 5 元、支出 2 元。两种归档口径、恢复、错误校验码及有关联流水的拒删均有断言。 |
| 本息与凭证 | 借入、借出分别将起始本金从 100 元改为 120 元，再收还本金 30 元、利息 2 元。重开后待还/待收本金均为 90 元，利息独立记入支出/收入并绑定合同。三张合成凭证可读回，选择第四张时本金和利息均未入账。 |
| 估值与截止 | 隐藏合同返回不可汇总原因。两个账本各自合法但合计超过整数上界时，全局汇总显示不可用，单本仍可计算。今日最后一秒的支出计入今日资产，次日零点的支出仅在关闭截止后计入；趋势采用同一排他上界。 |
| 分组与权限 | 排序后重新打开账本验证拖动顺序。归属筛选之外的隐藏、已归档成员仍参与全局操作的写权限检查。507 个自定义组加六个默认组的顺序经重开、切本、删组和再次重排验证。 |

普通账户使用通用期初编辑接口。旧信用卡入口沿用既有适用范围，未知银行也仅在显式选择自定义时允许写入。

常规分组顺序沿用同目录的 `ledger.asset-groups.json`。当排序超过旧格式容量时，顺序随对应账本原子保存，其他账本各自保留原序。快捷记账使用独立的账本级顺序。开户页将定期存款和其他资产分别列入储蓄和其他入口，保留既有账本中子类型的财务记账口径。

## 验证环境与结果

沙盒使用 Xcode 27.2（27B52）、Apple Swift 6.4.2 和 iPhone Simulator SDK 27.2，部署目标为 iOS 17.0。执行账本及构建、模块缓存均位于本轮独立的 `/tmp` 目录。运行测试只使用合成数据。

| 检查 | 证据 |
| --- | --- |
| Swift 包构建及完整测试 | `swift build` 通过。13 项 XCTest 与 28 项 Swift Testing 通过，共 41 项，失败 0 项。其中 2B 新增 11 项测试，借入与借出分别运行参数化用例。 |
| Core 历史回归 | 原版 `zsh prototype/scripts/run-core-regression.sh` 五套全部通过。同日开户与跨币余额 18 项、跨币转账 265 项、信用卡币种 64 项、账户分组 146 项，以及首页退款与报销显隐隔离。 |
| iOS 本地存储冒烟 | `zsh ios-app/Verification/run-local-store-smoke.sh` 通过。实际控制器与速记提交入口验证了账本首建、三币汇率、重开、陈旧写入拒绝、完整银行目录读取，以及资产分组、信用期初和借贷本息入账。 |
| 原生编译与链接 | 使用 `xcrun --sdk iphonesimulator swiftc`，从 `prototype/Package.swift` 的目标源文件清单构建同一份 Core，再编译并链接应用目录中的全部 25 个 Swift 文件。`vtool -show-build` 读出 IOSSIMULATOR、最低 17.0、SDK 27.2。工程配置及 Info.plist 均通过 `plutil -lint`。 |
| 资产专项历史脚本 | `verify-loans.sh` 的 54 项借贷检查、`verify-asset-group-order.sh` 的 27 项分组顺序与持久化检查均通过。 |

Swift 包测试使用独立 `--scratch-path` 和模块缓存、`--manifest-cache local`、`--build-system native`，以及命令行工具 Testing 框架的编译和链接参数。完整参数见 [Phase 1 的包测试命令](PHASE1_VERIFICATION.md)。两套历史专项的既有失败记录见 [Phase 2A 验收记录](PHASE2A_VERIFICATION.md)，本轮未重跑那两项额外检查。

## 文件变更

| 范围 | 文件 |
| --- | --- |
| 2B 新增页面 | [AccountCreationSheet.swift](ApolloCostiOS/Views/AccountCreationSheet.swift)、[AccountDetailView.swift](ApolloCostiOS/Views/AccountDetailView.swift)、[AccountGroupsAndSortView.swift](ApolloCostiOS/Views/AccountGroupsAndSortView.swift)、[BorrowManagerView.swift](ApolloCostiOS/Views/BorrowManagerView.swift) |
| 2B 资产与设置 | [AssetsView.swift](ApolloCostiOS/Views/AssetsView.swift)、[StatsView.swift](ApolloCostiOS/Views/StatsView.swift)、[ApolloCostiOSApp.swift](ApolloCostiOS/App/ApolloCostiOSApp.swift)、[SettingsView.swift](ApolloCostiOS/Views/SettingsView.swift) |
| 2B 速记、关联流水及附件 | [LedgerHomeView.swift](ApolloCostiOS/Views/LedgerHomeView.swift)、[QuickRecordSheet.swift](ApolloCostiOS/Views/QuickRecordSheet.swift)、[SpecialPaymentOptions.swift](ApolloCostiOS/Views/SpecialPaymentOptions.swift)、[LedgerSearchView.swift](ApolloCostiOS/Views/LedgerSearchView.swift) |
| 2B Core | [FinanceModels.swift](../prototype/Sources/FinanceModels.swift)、[LedgerModels.swift](../prototype/Sources/LedgerModels.swift)、[LedgerStore.swift](../prototype/Sources/LedgerStore.swift) |
| 2B 测试与记录 | [Phase2AssetsAndBorrowTests.swift](../prototype/Tests/ApolloCostCoreTests/Phase2AssetsAndBorrowTests.swift)、本记录 |
| 2A 完整明细 | 2A 的 9 个新增文件、20 个修改文件及历史专项证据逐项列于 [Phase 2A 文件清单](PHASE2A_VERIFICATION.md#文件清单)。 |

## 设备验收

本轮沙盒查询 CoreSimulator 服务返回连接拒绝（错误 61）。可执行文件已完成 SDK 编译链接，屏幕渲染及触控操作待设备验收。建议在合成账本上走一遍银行索引开户、拖动排序、账单还款、四位码删除及三张照片的选择与回看，核对大字号、深色模式和键盘遮挡。
