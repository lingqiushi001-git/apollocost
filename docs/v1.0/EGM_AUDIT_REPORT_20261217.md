---
title: Apollo-Cost 独立全面审计汇总报告（EGM 五阶段 + 漂移检测）
domain: product/apollocost
source_bot: antigravity
type: audit_report
status: 待验收
date: 2026-12-17
---

# Apollo-Cost 独立全面审计汇总报告（EGM 五阶段 + 漂移检测）

- **审计对象**：`Apollo-Cost`（分支 `main`，基线 `794f43f`，领先 `origin/main` `0f36fea` 4 个提交）
- **审计日期**：2026-12-17
- **执行方式**：严格只读独立审计（未改动仓库任何代码、文档或工程配置），按 `model-advisor` 额度探针路由（Codex 7d 剩余 `0% < 15%`、Grok 周已用 `100.0% >= 85%`），由 Antigravity 内置 Gemini 协调 **11 位独立零历史上下文 Goldfish（金鱼）审查员**完成 Stage 5–9 全流程，并由本机实跑全量测试/回归与逐条磁盘源码复核兜底。
- **原始分阶段报告**：
  - Stage 5（初轮全局精简与 TRIZ 矛盾审计）：`zoom_out_report.md`（独立审计会话制品）
  - Stage 6（零背景理解盲区测试）：`comprehension_report.md`（独立审计会话制品）
  - Stage 7（设计批判、文档结构、文风与声明校准）：`critic_report.md`（独立审计会话制品）
  - Stage 8（中期全局精简与反过度设计裁决）：`intermediate_zoom_out_report.md`（独立审计会话制品）
  - Stage 9（实施就绪度、Core/Mac/iOS 代码细节与验收校准）：`implementation_readiness_report.md`（独立审计会话制品）
  - 设计与源码漂移专项报告：[2026-12-17_DRIFT_REPORT.md](./2026-12-17_DRIFT_REPORT.md)

---

## 一、审计结论与分域健康度评级

**总体结论：核心财务算法与单元测试基线扎实，但当前项目存在「高危并发/持久化漏洞、跨时区锁死账本隐患、iOS 设置双写丢状态、Mac 构建脚本与规则缺口、以及严重的跨文档单一真相源（SSOT）撕裂」。当前不具备直接启动 iOS 第 3–5 站、Wave 3B（商业化）、Phase 5（CloudKit）或 Mac 1.0 重构编码的实施就绪条件；必须先完成 P0 止血修复与活跃文档 SSOT 瘦身收口。**

| 审计维度 | 当前评级 | 核心判定依据 |
|---|---|---|
| **Core 财务核算与隔离测试** | **B+** | `swift test` **156/156** 全通、`run-core-regression.sh` **5/5** 全通、`verify-preference-migration.sh` **32/32**、`verify-complete-local-backup.sh` **57/57**；但存在 `Calendar.current` 跨时区解码陷阱、删本未清导入历史、组合改期破坏 `sourceSecond`、以及主线程三编解码与 `O(E²)` 统计热点。 |
| **iOS 1.0 客户端（第 1–2 站）** | **C+** | 第 1/2 站主路径代码已落地且本地冒烟 **7/7** 全通；但 `@AppStorage` 与 `LedgerLocalPreferences` 双写静默丢状态、6A 写脏 Mac `inlineCategories`、旧底栏死设置残留、热力日历三重脱节、且多处核算/无溢出保护 `Int64` 算术泄漏进视图层。 |
| **Mac 构建链与 Replica 层** | **C** | `build.sh` 仍定标 `macos13.0` 且遗漏 3 个 Wave 3A `*SyncMerge.swift`；Mac UI 存在组合付款内联改额绕过确认、`.partial` 报销无撤销入口、跨币退款缺汇率按钮及概览横幅被吞 4 项实质缺口。 |
| **文档 SSOT 与实施就绪度** | **D** | 三份标 `已定版` 的旧文档与实际代码/附录 C/IA 重塑直接冲突；根 `README.md` 与 `2026-12-14` 交接指南严重滞后；iOS 第 3–5 站、Wave 3B、Phase 5、Mac 1.0 全部缺少零决策实施详设，**禁止直接派单编码**。 |

---

## 二、实证门禁基线实测表（2026-12-17 实跑）

| 验证入口 | 文档常见宣称 | 本轮独立实测结果（HEAD `794f43f`） | 核验差异与风险披露 |
|---|---|---|---|
| `swift test --package-path prototype` | `156/156` 通过 | **PASS**：XCTest `13/13` + Swift Testing `143/143`（17 Suites），0 失败 | 与文档数字一致；可作为可靠核心基线。 |
| `zsh prototype/scripts/run-core-regression.sh` | `5/5` 通过（常被概括为 0 警告） | **PASS**：5/5 套件全通（同日 18、转账 265、信用币种 64、分组 146、开关隔离） | **每套均稳定输出 6 条 Swift 6 错误级警告**（`UUID: Comparable` 仅限 macOS 14+，见 `LedgerReimbursementSyncMerge.swift:250,310,327` 与 `LedgerSplitGroupSyncMerge.swift:193,293,339`）。 |
| `zsh prototype/scripts/verify-preference-migration.sh` | `32/32` 通过 | **PASS**：`32` 项断言通过 | 同上输出 **6 条 UUID 警告**。 |
| `zsh prototype/scripts/verify-complete-local-backup.sh` | `57/57` 通过 | **PASS**：`57` 项断言通过 | 输出 **6 条 UUID 警告** + `verify-complete-local-backup.swift:242,252` **2 条 `expectThrows` 未使用返回值警告**。 |
| `zsh ios-app/Verification/run-local-store-smoke.sh` | `7/7` 组通过 | **PASS**：全部 7 组冒烟通过 | 纯 Core 驱动冒烟通过；未覆盖真机 SwiftUI 手势、VoiceOver 与 `.fileExporter`/宽屏配置边界。 |
| `prototype/scripts/build.sh` 与遗留脚本 | 宣称作为 Mac 构建与 Wave 3A 门禁 | 未直接重构 `.app`；静态比对脚本清单 | `build.sh:33` 仍用 `macos13.0` 且**遗漏 3 个 Wave 3A `*SyncMerge.swift`**；另有 6 个历史脚本因缺 `stage3-work/` 或 `fixture/ledger.json` 已失效。 |

---

## 三、优先级整改清单（经 Stage 8 Zoom-Out 精简过滤）

> [!IMPORTANT]
> 本清单已由 Stage 8（`egm-zoom-out`）完成反过度设计过滤：保留全部高收益真缺陷与精简结构修复；将重型基础设施建设与过度文档翻新剥离至文末「延后与拒绝清单」。

### 🔴 Blocker（必须立即止血，阻断后续功能扩展与发布）

| ID | 问题摘要 | 可核查证据（文件路径与位置） | 精简整改要求 |
|---|---|---|---|
| **ACT-B1** | **持久化快照校验失效、锁序反转及并发竞态** | [AppLedgerController.swift#L224-L236](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L224-L236)、[L123-L136](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L123-L136)、[LedgerPersistence.swift#L1055-L1093](../../prototype/Sources/LedgerPersistence.swift#L1055-L1093)、[LedgerStore.swift#L1495-L1500](../../prototype/Sources/LedgerStore.swift#L1495-L1500) | ① `withLedgerSnapshot` 复用 `store.persistence`（消除 `loadedRevision == nil` 空操作）；② `exportBackupPackage` 遵守「先锁偏好、后锁目录」或复用 `verifyRevisionTokenUnderDirectoryLock`；③ `loadOrSeed` 补 `LOCK_SH`；④ 将 `createBackup`（含升版自动备份）统一收敛进 `LedgerPersistence.save()` 目录锁内，消除 `LedgerStore+Recurring.swift:159,299,556` 与 `updateSavingsPlans` 的遗漏/锁外备份。 |
| **ACT-B2** | **iOS `@AppStorage` 与 `LedgerLocalPreferences` 双写分裂，导致资产/借贷开关被静默回退且丢备份** | [AssetsView.swift#L19-L23](../../ios-app/ApolloCostiOS/Views/AssetsView.swift#L19-L23)、[L92](../../ios-app/ApolloCostiOS/Views/AssetsView.swift#L92)、[L142](../../ios-app/ApolloCostiOS/Views/AssetsView.swift#L142)、[BorrowManagerView.swift#L16-L18](../../ios-app/ApolloCostiOS/Views/BorrowManagerView.swift#L16-L18)、[LedgerTheme.swift#L202-L205](../../ios-app/ApolloCostiOS/Theme/LedgerTheme.swift#L202-L205) | 移除 `UserDefaults` `@AppStorage` 旁路与 `syncLegacyDefaults` 覆盖胶水；所有资产/借贷/统计/配色偏好统一通过 `store.updateRecordPreferences` 落盘 `preferences.json`，纳入 v3 备份。 |
| **ACT-B3** | **L0 新旧底栏配置共存导致死开关，且 6A 开关污染 Mac `inlineCategories`** | [PersonalizationSettingsView.swift#L133](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift#L133)、[L164-L179](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift#L164-L179)、[L417-L484](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift#L417-L484) | ① 删除 `PersonalizationSettingsView:133` 中的 `$0.inlineCategories = value`，仅写 `iosInlineCategories`；② 删除失效的「在导航中显示存钱」「记账按钮样式」「底部导航排序（`MainNavigationOrderEditor`）」，统一由 `IOSDockCustomizationView` 接管。 |
| **ACT-B4** | **Mac `build.sh` 与 `Package.swift` 漂移：目标 `macos13.0` 且遗漏 3 个 Wave 3A `*SyncMerge.swift`** | [build.sh#L30-L150](../../prototype/scripts/build.sh#L30-L150)、[Package.swift#L6](../../prototype/Package.swift#L6)、[L104-L109](../../prototype/Package.swift#L104-L109)、[LedgerSplitGroupSyncMerge.swift#L193](../../prototype/Sources/LedgerSplitGroupSyncMerge.swift#L193) | 将 `build.sh` 目标版本升为 `arm64-apple-macos14.0` / `LSMinimumSystemVersion 14.0`，补全 3 个 SyncMerge 文件并增加清单防漂移校验；同时将 6 处 `UUID <` 排序改为 `.uuidString <` 消除独立脚本编译警告。 |
| **ACT-B5** | **持久化解码与合并校验依赖 `Calendar.current`，存在跨时区锁死整本账本风险** | [LedgerSplitGroup.swift#L64](../../prototype/Sources/LedgerSplitGroup.swift#L64)、[FinanceModels.swift#L435](../../prototype/Sources/FinanceModels.swift#L435)、[LedgerReimbursementSyncMerge.swift#L104](../../prototype/Sources/LedgerReimbursementSyncMerge.swift#L104) | 在 `Decodable` 与同步合并不变量校验中移除设备可变 `Calendar.current`，改为确定性绝对边界或持久化记账日历键，并新增跨时区回归测试。 |
| **ACT-B6** | **Mac 端 R06/R04 存在 2 处核心规则缺口（组合改额绕过确认、跨币退款缺汇率按钮）** | [LedgerStore.swift#L4619-L4629](../../prototype/Sources/LedgerStore.swift#L4619-L4629)、[LedgerStore+BatchOperations.swift#L220-L226](../../prototype/Sources/LedgerStore+BatchOperations.swift#L220-L226)、[LedgerCurrency.swift#L22-L26](../../prototype/Sources/LedgerCurrency.swift#L22-L26)、[ReplicaAccountDetail.swift#L730-L733](../../prototype/Sources/ReplicaAccountDetail.swift#L730-L733) | ① Core 对 `editingGroup` 同样强制 `confirming: preview` 校验，Mac `ReplicaSplitAccountsPanel` 弹窗二次确认；② 扩展 `LedgerTransferCalculation` 支持跨币种退款/外币消费，并在 `ReplicaAccountDetail` 显示「汇率」按钮。 |
| **ACT-B7** | **iOS 视图与控制器泄漏核算逻辑（含无溢出保护 `Int64` 算术及非传递导出闭包）** | [AssetsView.swift#L208-L217](../../ios-app/ApolloCostiOS/Views/AssetsView.swift#L208-L217)、[AppLedgerController.swift#L49-L118](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L49-L118)、[CategoryStatsDetailView.swift#L269](../../ios-app/ApolloCostiOS/Views/CategoryStatsDetailView.swift#L269)、[LedgerHomeView.swift#L343](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift#L343)、[AccountDetailView.swift#L150-L163](../../ios-app/ApolloCostiOS/Views/AccountDetailView.swift#L150-L163)、[LedgerSearchView.swift#L321-L396](../../ios-app/ApolloCostiOS/Views/LedgerSearchView.swift#L321-L396) | 将分组余额、范围导出传递闭包、账单期行过滤、搜索拆分件过滤、日汇总及结余溢出保护减法统一下沉至 `ApolloCostCore`。 |
| **ACT-B8** | **跨文档 SSOT 冲突与权威倒挂（旧 `已定版` 文档 vs 附录 C / IA 重塑 / 现状）** | [README.md#L10-L29](../../README.md#L10-L29)、[PRODUCT_RULES_DECISION_LIST.md#L14](../../PRODUCT_RULES_DECISION_LIST.md#L14)、[APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md#L231-L272](./APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md#L231-L272)、[APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L103-L215](./APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L103-L215)、[APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md#L38](./APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md#L38) | **精简收口（不做官僚式全文翻修）**：确立 3 份活跃权威文档（`docs/v1.0/README.md`、`PRODUCT_RULES_DECISION_LIST.md`、`IOS_1.0_IA_AND_UX_REDESIGN.md`）；刷新根 `README.md` 至双端 + Schema v45；在 `CORE_RULES` 正文清理/标废已被附录 C 否决的旧稿；在蓝图 §4/§5.2/§5.3 及 `FEATURE_INVENTORY` 顶部加盖“已被替代/基线锚点”声明；移除 `PRODUCT_RULES_DECISION_LIST.md` 末尾 `0ee632` 指南。 |
| **ACT-B9** | **过时交接指令与虚报的验收能力** | [SESSION_SUMMARY_20261214_HANDOFF.md#L56-L97](./SESSION_SUMMARY_20261214_HANDOFF.md#L56-L97)、[WAVE2_EXECUTION_PLAN.md#L129-L134](./WAVE2_EXECUTION_PLAN.md#L129-L134)、[PHASE4_VERIFICATION.md#L19](../../ios-app/PHASE4_VERIFICATION.md#L19)、[PHASE3B_VERIFICATION.md#L19](../../ios-app/PHASE3B_VERIFICATION.md#L19) | 删除或加注 `[历史归档]` 拦截过时开场/Slice 3 派单指令；从 `PHASE4_VERIFICATION.md` 删去不存在的 `.fileExporter`；从 `PHASE3B_VERIFICATION.md` 删去当前竖屏 iPhone 构建不可达的「宽屏自适应双列」；为 6 份 `PHASE*_VERIFICATION.md` 加注历史快照声明与失效警示澄清。 |
| **ACT-B10** | **四大后续工程路线均未达到实施就绪（Zero-Decision Rule FAIL）** | [IOS_1.0_IA_AND_UX_REDESIGN.md#L55-L64](./IOS_1.0_IA_AND_UX_REDESIGN.md#L55-L64)、[APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L421-L520](./APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L421-L520)、[APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md#L237](./APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md#L237)、[docs/v1.0/README.md#L74](./README.md#L74) | 严禁对 iOS 第 3–5 站、Wave 3B（P02）、Phase 5（CloudKit/安全）与 Mac 1.0 直接派单编码；必须逐站/逐期先补齐含精确文件白名单与断言的定案计划再开工。 |

---

### 🟡 Major（应于进入下一开发站点前或并行收口）

| ID | 问题摘要 | 可核查证据（文件路径与位置） | 精简整改要求 |
|---|---|---|---|
| **ACT-M1** | **领域数据完整性缺陷（删本遗留脏历史、组合改期破快照、报销编辑过度拦截）** | [LedgerStore.swift#L592-L601](../../prototype/Sources/LedgerStore.swift#L592-L601)、[L2097-L2151](../../prototype/Sources/LedgerStore.swift#L2097-L2151)、[LedgerStore+BatchOperations.swift#L732](../../prototype/Sources/LedgerStore+BatchOperations.swift#L732)、[LedgerReimbursementSyncMerge.swift#L127](../../prototype/Sources/LedgerReimbursementSyncMerge.swift#L127) | `deleteBook` 原子清理 `importHistory` 与 `screenshotImportReceipts`；`prepareSplitRows` 限制已报销组合付款改期或同步更新 `sourceSecond`；统一 `updateReplicaReimbursementReceipt` 至支持快照重算的路径；对齐 R15 `clearBudget` 口径。 |
| **ACT-M2** | **低成本安全、隐私与演示数据隔离缺口** | [AppLedgerController.swift#L31-L33](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L31-L33)、[L185-L197](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L185-L197)、[L274-L282](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L274-L282)、[SettingsView.swift#L136-L147](../../ios-app/ApolloCostiOS/Views/SettingsView.swift#L136-L147)、[LedgerPersistence.swift#L1271-L1291](../../prototype/Sources/LedgerPersistence.swift#L1271-L1291) | 用 `#if DEBUG` 隔离 `SyntheticLedger` 自动注入与清空重装菜单；iOS 账本目录应用 `.completeFileProtectionUntilFirstUserAuthentication`；启动清理 `tmp/ApolloCostExports/`；`createBackup` 滚动保留最近 N 份；`apollocost://` 草稿顶部标明外部链接来源警告。 |
| **ACT-M3** | **极简性能与 OOM 止血（消 `O(E²)`、消主线程双遍重解码、消位图全解码）** | [LedgerStore.swift#L1714-L1780](../../prototype/Sources/LedgerStore.swift#L1714-L1780)、[LedgerHomeView.swift#L172-L175](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift#L172-L175)、[LedgerPersistence.swift#L1126-L1142](../../prototype/Sources/LedgerPersistence.swift#L1126-L1142)、[LedgerBackupAssets.swift#L374-L377](../../prototype/Sources/LedgerBackupAssets.swift#L374-L377) | ① 统计函数内部用局部瞬时 `[UUID: [LedgerEntry]]` 字典消除 `O(E²)`，且 `LedgerHomeView` 复用当月日汇总（禁建跨变更缓存）；② R13 补记改为单轮单次 `save()`；③ 入口构造截断秒级后移除 `save()` 的全库重解码；④ `validateImage` 改元数据校验或 `autoreleasepool` 释放解码帧。 |
| **ACT-M4** | **Mac 端 `.partial` 报销无法撤销 & R13 横幅被吞 / 重试耗尽配额** | [LedgerViews.swift#L1818-L1848](../../prototype/Sources/LedgerViews.swift#L1818-L1848)、[L2414-L2415](../../prototype/Sources/LedgerViews.swift#L2414-L2415)、[LedgerReimbursementDisplay.swift#L109-L110](../../prototype/Sources/LedgerReimbursementDisplay.swift#L109-L110)、[LedgerStore+Recurring.swift#L20-L28](../../prototype/Sources/LedgerStore+Recurring.swift#L20-L28) | 补齐 `.partial` 消费撤销/查看收款入口；Mac 概览页外置周期横幅使其不与 `storageMessage` 互斥；拆分 R13 失败退避重试与 30 次单轮触限计数，避免单期配置错导致 15 分钟后误报触限。 |
| **ACT-M5** | **iOS 热力日历三重脱节 & R08 分组页复原违背** | [HomeCalendarHeatmapView.swift#L9-L194](../../ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift#L9-L194)、[AccountGroupsAndSortView.swift#L421-L423](../../ios-app/ApolloCostiOS/Views/AccountGroupsAndSortView.swift#L421-L423) | 读取 `usesHeatmapCalendar`、与 `periodRules` 账期对齐、格内金额与播报同步支持切换币种；在 `AccountGroupsAndSortView` 删除「恢复并计入资产」选项以符合 R08。 |
| **ACT-M6** | **iOS R13 默认未自动静默补记 & 分享/第 2 站遗留缺口** | [PlanDueBanners.swift#L25-L45](../../ios-app/ApolloCostiOS/Views/PlanDueBanners.swift#L25-L45)、[LedgerStore+Recurring.swift#L384-L394](../../prototype/Sources/LedgerStore+Recurring.swift#L384-L394)、[SettingsView.swift#L139](../../ios-app/ApolloCostiOS/Views/SettingsView.swift#L139)、[LedgerShareHubView.swift#L192](../../ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift#L192)、[QuickRecordSheet.swift#L473-L481](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift#L473-L481) | 拍板并落实 iOS 单机主账本是否默认启用自动静默补记；「我的」分享入口切至 `LedgerShareHubView` 并提示 60 条上限；校准 `CNY -> USD` 汇率编辑与 `showsMultiply` 设置入口边界。 |
| **ACT-M7** | **iOS 多项外观/金额偏好为死开关或被绕过** | [LedgerTheme.swift#L119](../../ios-app/ApolloCostiOS/Theme/LedgerTheme.swift#L119)、[PersonalizationSettingsView.swift#L674](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift#L674)、[LedgerSearchView.swift#L685](../../ios-app/ApolloCostiOS/Views/LedgerSearchView.swift#L685)、[TransactionProjection.swift#L14](../../ios-app/ApolloCostiOS/Views/TransactionProjection.swift#L14) | 接入 `theme.billAmountColor(for:)`、`showsBillImages` 与 `@Environment(\.ledgerMoneyDisplay)`。 |
| **ACT-M8** | **R15 整库替换/撤导入清理遗漏 & `@unchecked Sendable` 隐患** | [LedgerPersistence.swift#L1153-L1179](../../prototype/Sources/LedgerPersistence.swift#L1153-L1179)、[LedgerStore.swift#L775](../../prototype/Sources/LedgerStore.swift#L775)、[L5030-L5033](../../prototype/Sources/LedgerStore.swift#L5030-L5033)、[LedgerCSVImport.swift#L116](../../prototype/Sources/LedgerCSVImport.swift#L116) | 补齐整库替换附件清理与撤导入系统分类清理；为核心模型补 `Sendable` 消除 `@unchecked Sendable`。 |
| **ACT-M9** | **架构分层污染 & 延后特性过度超前建设（`✦` AI 助手与 Wave 3A）** | [LedgerIOSPreferences.swift#L4-L49](../../prototype/Sources/LedgerIOSPreferences.swift#L4-L49)、[L280-L369](../../prototype/Sources/LedgerIOSPreferences.swift#L280-L369)、[PersonalizationSettingsView.swift#L265-L367](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift#L265-L367)、[LedgerRecurringSyncMerge.swift](../../prototype/Sources/LedgerRecurringSyncMerge.swift) | **立即冻结** `✦` AI 助手偏好/UI 扩展及 Wave 3A 合并模块扩张（直至 Phase 5 正式立项）；逐步将 iOS 专属 UI 字符串/SF Symbols 与中文文案从 `ApolloCostCore` 剥离回端层。 |
| **ACT-M10** | **仓库卫生与失效旧脚本清理** | [LedgerViews.swift.orig](../../prototype/Sources/LedgerViews.swift.orig)、[Package.swift#L18](../../prototype/Package.swift#L18)、`prototype/scripts/`（6 个失效脚本）、[Info.plist#L26](../../ios-app/ApolloCostiOS/Info.plist#L26) | 删除 `LedgerViews.swift.orig` 及无效 exclude；归档或删除 6 个引用已消失 `stage3-work/` 的旧脚本；清理未被引用的 `Quicksand-Bold.ttf` 资源与过期 `schemaVersion: 11` 合成夹具；为 `WAVE3A_VERIFICATION.md` 校准 `origin/main` 推送状态。 |
| **ACT-M11** | **第 1–2 站实机交互 & VoiceOver 可执行 QA 清单缺失** | [IOS_1.0_IA_AND_UX_REDESIGN.md#L85](./IOS_1.0_IA_AND_UX_REDESIGN.md#L85)、[L115](./IOS_1.0_IA_AND_UX_REDESIGN.md#L115) | 补写结构化手工/真机点检清单（含长按批量、相册权限、VoiceOver 朗读与动态字号断言）。 |

---

### 🟢 Nit（可随手修或纳入对应站点重构）

- **ACT-N1**：清理文档中主被动语态混杂、营销修辞（`3 秒`、`零噪音`、`彻底`）、未定义缩写（`辅助树`、`单端外部转账`、`L4`）及 `CORE_RULES` H1→H3 标题跳级（[APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L23](./APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#L23)）。
- **ACT-N2**：统一修复 `ClaimAllocationPanel` 按钮动态汇总文案与延迟报错窗口丢失输入、高级编辑器空金额归零、取消归档文案与固定高度 `104` 裁切、`ReplicaRecurring` 恢复弹窗 Esc 拦截与本地化。
- **ACT-N3**：明确记录 `deleteImportHistory` 对混合批内消费+批外退款的拦截边界，并将 `QuickRecordSheet` `[.medium, .large]` 上拉展开行为同步写入第 2 站文档。
- **ACT-N4**：清理 `prototype/Tests/ApolloCostCoreTests/` 7 个测试文件中重复手写的 `fixture`/`cleanup`/`open`/`ok` 辅助模板（局部抽离公共测试工具）。

---

### 🛑 Stage 8 精简裁决：明确延后与拒绝（YAGNI，避免过度工程）

| 类别 | 被裁减的原审计建议（来源） | 裁剪依据 |
|---|---|---|
| **延后至 Phase 5 立项** (`DEFER-1`) | 完整分布式 `Sync Architecture Spec`、SQLite (WAL) 存储重写、流式 ZIP v4 备份容器、MAS Sandbox vs 直发分发冻结与 StoreKit 2 权益落地（Stage 7a #2/#3/#6/#7） | 当前无付费苹果开发者账号、无真实线上用户，且核心瓶颈（双遍 JSON 解码、全分辨率位图解压、`O(E²)`）可通过不到百行的局部优化消除 90%+ 损耗；待 Phase 5 拿到账号时再评估以 `CKSyncEngine` 原生 `serverChangeTag` + 极简元数据实现。 |
| **直接拒绝（纯 YAGNI）** (`REJECT-1`) | 为“零存量用户”开发 v44 `splitLines` 离线 CLI 迁移器（Stage 7a #1） | 未上线且 Wave 2 附录 C 已拍板不做旧单兼容。 |
| **直接拒绝（纯 YAGNI）** (`REJECT-2`) | 为单人私有同步引入向量时钟 / 不可变操作日志 / 分布式租约交接协议（Stage 7a #3） | 属于企业多主数据库方案，直接复用 `CKSyncEngine` 与确定性 UUIDv8 即可。 |
| **直接拒绝（纯 YAGNI）** (`REJECT-3`) | 在 StoreKit 2 未启动前开发 `Keychain + systemUptime + bootUUID` 单调时钟反拨表反作弊（Stage 7a #6） | StoreKit 2 自带本地 JWS 验签；系统重启/升级极易误杀合法用户。 |
| **直接拒绝（过度改造）** (`REJECT-4`) | 把同步写盘 `LedgerStore` 全面重写为后台异步 I/O Actor + 手写 `F_FULLFSYNC`、以及对所有历史文档补齐大厂 RFC 四件套与翻新已完结交接记录（Stage 7a #2/#4, Stage 7b/7c） | 同步模型消除双遍解码后写盘仅毫秒级，异步化会引入大量状态回滚复杂度；文档只需清理活跃 SSOT 冲突与为历史稿加归档头。 |

---

## 四、跨阶段可追溯矩阵（Traceability Matrix）

| 汇总行动项 | Stage 5 (`ZO`/`TRIZ`) | Stage 6 (`COMP`) | Stage 7 (`DES`/`STR`/`STY`) | Stage 8 (`ZO` 裁决) | Stage 9 (`IR`/`CORE`/`IOS`/`STY`) | Drift 关联 |
|---|---|---|---|---|---|---|
| **ACT-B1** (持久化锁/Revision/备份收敛) | `S5-TRIZ-1,5` | — | `S7-DES-1,2` | 保留精简项 #1/#4 | `S9-CORE-M8`, `S9-IOS-F15` | `AppLedgerController` / `LedgerPersistence` |
| **ACT-B2** (`@AppStorage` 双写收口) | `S5-ZO-1` | — | — | 保留精简项 #2 | `S9-IOS-F15` | `AssetsView` / `BorrowManagerView` / `LedgerTheme` |
| **ACT-B3** (旧底栏 & 6A 写脏 Mac) | `S5-ZO-1` | — | — | 保留精简项 #2 | `S9-IOS-F06,F11` | `PersonalizationSettingsView` |
| **ACT-B4** (`build.sh` 漂移 & UUID 警告) | — | — | `S7-DES-8` | — | `S9-IR-5`, `S9-CORE-B2`, `S9-STY-5,7` | `Build & Toolchain` |
| **ACT-B5** (`Calendar.current` 跨时区陷阱) | — | — | `S7-DES-5` | 保留精简项 #3 | `S9-CORE-B4` | `LedgerSplitGroup` / `LedgerReimbursementSyncMerge` |
| **ACT-B6** (Mac R06 确认 & R04 汇率按钮) | — | — | — | — | `S9-CORE-B3,B5` | `LedgerStore` / `ReplicaAccountDetail` |
| **ACT-B7** (iOS 视图/控制器核算泄漏) | `S5-ZO-N1` | — | — | — | `S9-IOS-F01..F05` | `docs/v1.0/README.md` vs iOS |
| **ACT-B8** (活跃文档 SSOT 瘦身收口) | `S5-ZO-2,7`, `S5-TRIZ-4` | `S6-COMP-1..7,10` | `S7-DES-1,4`, `S7-STR-1..8`, `S7-STY-1..12` | 简化后执行 #6 | `S9-IR-6`, `S9-CORE-B1,M2`, `S9-STY-8` | `README` / `DecisionList` / `Blueprint` / `CoreRules` / `FeatureInventory` |
| **ACT-B9** (过时交接指令与虚报能力) | — | `S6-COMP-9` | `S7-STR-8`, `S7-STY-10` | 简化后执行 #6 | `S9-IR-6,8`, `S9-CORE-M3`, `S9-IOS-F10,F17,F18`, `S9-STY-1..4,6,9..11` | `HANDOFF` / `WAVE2` / `WAVE3A` / `PHASE1-4` |
| **ACT-B10** (未来路线未就绪编码门禁) | `S5-ZO-6` | `S6-COMP-3,4,8` | `S7-DES-3` | 延后 #7 | `S9-IR-1..4,7` | `IA_REDESIGN` / `P02` / `Phase5` / `Mac 1.0` |
| **ACT-M1** (删本/组合改期/报销编辑缺陷) | — | — | `S7-DES-5` | 保留精简项 #3 | `S9-CORE-B4` | `LedgerStore` / `BatchOperations` |
| **ACT-M2** (调试菜单隔离与明文保护) | `S5-ZO-8` | — | `S7-DES-6` | 保留精简项 #4 | `S9-IOS-F17` | `AppLedgerController` / `SettingsView` |
| **ACT-M3** (统计 `O(E²)` 与备份止血) | `S5-TRIZ-5`, `S5-ZO-N1` | — | `S7-DES-2,7` | 保留精简项 #5 | — | `LedgerStore` / `LedgerPersistence` / `LedgerBackupAssets` |
| **ACT-M4** (Mac `.partial` 与 R13 横幅/重试) | — | — | — | — | `S9-CORE-M1,M6,M7` | `LedgerViews` / `LedgerStore+Recurring` |
| **ACT-M5** (热力日历与 R08 分组违背) | `S5-ZO-N3` | — | — | — | `S9-IOS-F08,F09` | `HomeCalendarHeatmapView` / `AccountGroupsAndSortView` |
| **ACT-M6** (iOS R13 默认关闭 & 分享/第 2 站) | — | — | — | — | `S9-IOS-F07,F10,F12,F13` | `PlanDueBanners` / `SettingsView` / `QuickRecordSheet` |
| **ACT-M7** (iOS 死开关与格式绕过) | — | — | — | — | `S9-IOS-F16` | `LedgerTheme` / `LedgerSearchView` |
| **ACT-M8** (R15 清理遗漏 & `Sendable`) | — | — | — | — | `S9-CORE-M8,M9` | `LedgerPersistence` / `LedgerCSVImport` |
| **ACT-M9** (`✦` 冻结 & Core/UI 分层剥离) | `S5-ZO-3,4,5`, `S5-TRIZ-3` | `S6-COMP-8` | `S7-DES-3` | 延后 #7 | `S9-IOS-F14` | `LedgerIOSPreferences` / `SyncMerge` |
| **ACT-M10** (`.orig`/失效脚本/冗余资源) | `S5-ZO-N2` | — | `S7-DES-8` | 保留精简项 #4 | `S9-IR-5,8`, `S9-CORE-M4,M5`, `S9-IOS-F17`, `S9-STY-6,7` | `Build & Toolchain` / `PHASE` |
| **ACT-M11** (真机/VO 可执行 QA 清单) | — | — | — | — | `S9-IR-5` | `IOS_1.0_IA_AND_UX_REDESIGN` |
| **DEFER / REJECT** | `S5-TRIZ-1,2,6` | — | `S7-DES-1,2,3,4,6,7`, `S7-STR-1` | **Stage 8 全部裁减项** | — | — |

---

## 五、审查覆盖与透明台账

1. **子智能体完成度**：Stage 5（`egm-zoom-out`、`egm-inventive-catalyst`）、Stage 6（`egm-comprehension`）、Stage 7（`egm-design`、`egm-structural`、`egm-style`）、Stage 8（`egm-zoom-out`）、Stage 9（`egm-implementation-readiness`、`egm-codebase-details` ×2、`egm-style`）共 **11 位独立 Goldfish 审查员 100% 完成**，**`Failed Reviewers: None`**。
2. **明确标注的未核验边界（`unverified`）**：
   - **真机 / 模拟器交互与 VoiceOver 朗读**：本轮严格只读且未启动 iOS 模拟器交互测试，第 1–2 站的手势、动画、动态字号及 VoiceOver 实际行为均为 `unverified`。
   - **StatsView 附属子视图的局部 R15 / R09 视图落点**：`StatsView.swift` 引用的同目录扩展文件（`StatsCardSections.swift` / `StatsSupportingViews.swift`）中「R15 资产趋势标题修复」与「R09 统计筛选器排除已归档账本开关」在本轮未逐行进入子智能体复核，标记为 `unverified`。

---

## 六、分阶段收口路线与待 Apollo 拍板的 5 项决策

### 推荐执行节奏
1. **第 1 步（P0 代码止血切片）**：先做一次只改 bug 不加新功能的加固提交，一次性修复 `ACT-B1`～`ACT-B7`（锁序与快照校验、消除 `@AppStorage` 回退与 6A 写脏、修复 `build.sh` 与 6 处 UUID 警告、移除 `Calendar.current`、补齐 Mac R06/R04 门禁、下沉 iOS 视图层核算与无溢出保护算术）。
2. **第 2 步（P1 缺陷与卫生清理切片）**：修完 `ACT-M1`～`ACT-M8` + `ACT-M10`（`deleteBook` 清理、`SyntheticLedger` `#if DEBUG` 隔离、`O(E²)` 瞬时索引、取消 `save()` 双遍解码、热力日历对齐、删 `.orig` 与 6 个失效旧脚本）。
3. **第 3 步（文档 SSOT 瘦身切片）**：按 Stage 8 极简方案刷新 `README.md`、`docs/v1.0/README.md`，删掉 `CORE_RULES` 已被附录 C 否决的旧稿，清理 `PRODUCT_RULES_DECISION_LIST.md` 尾部待办，给历史交接与 Phase 1–4 验收文件加 `[历史归档]` 头。
4. **第 4 步（解锁下一业务开发）**：补充第 1–2 站真机/VO 验收清单并实测后，再按 Zero-Decision Rule 编制 **iOS 第 3 站（资产与账户详情）** 实施详设并派单编码。

### 需由 Apollo 拍板的 5 项决策
1. **iOS R13 自动静默补记默认开关（`ACT-M6`）**：单机主账本新建/首次打开时，是否改为默认授权自动静默补记（仅恢复副本保持禁用），还是维持当前“需在周期页逐本授权”并修订 R13 文档口径？
2. **Mac 端 `Replica*` 与 R06/R04 投入深度（`ACT-B6` / `ACT-M4`）**：Mac 端即将启动自主 1.0 重构（P01），本轮是否仍先补齐 Mac 组合付款改额确认弹窗、跨币退款汇率按钮与 `.partial` 撤销入口，还是冻结旧 Mac Replica UI 仅修 Core 数据安全漏洞（`Calendar.current` / `deleteBook` / `build.sh`）？
3. **iOS 1.0 是否彻底隐藏 `✦` AI 入口（`ACT-M9`）**：Phase 6 已明确延后，是否暂时从设置页与底栏自定义中隐藏 `✦` 选项（仅保留 Core 字段兼容），避免用户开启后只能看到静态宣传页？
4. **6 个失效历史脚本处置（`ACT-M10`）**：对引用已移除 `stage3-work/` 的 6 个 `verify-*.sh` 脚本，选择直接删除（逻辑已由 `Swift Testing` 覆盖）还是移入 `archive/`？
5. **跨端汇率编辑边界（`ACT-M6` / `F-12`）**：对于 `CNY -> USD` 跨币转账，维持“只允许编辑源币/基准汇率、转入金额按缓存汇率反算”的 Core 约束（修订第 2 站文档），还是同步扩展 Core 允许在抽屉原地改目的币汇率？
