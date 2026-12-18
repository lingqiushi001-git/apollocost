---
title: Apollo-Cost 设计与源码一致性漂移审计报告（2026-12-17）
domain: product/apollocost
source_bot: antigravity
type: drift_report
status: 待验收
date: 2026-12-17
---

# Apollo-Cost 设计与源码一致性漂移审计报告（2026-12-17）

- **审计基线**：`HEAD 794f43f`（分支 `main`，领先 `origin/main` `0f36fea` 4 个提交）
- **核验范围**：根目录与 `docs/v1.0/` 规范及交接文档、`ios-app/PHASE1–4_VERIFICATION.md`、`prototype/Package.swift`、`prototype/Sources/`（59 Core + 50 Mac Replica + 1 `.orig`）、`prototype/scripts/`、`ios-app/ApolloCostiOS/`
- **格式说明**：严格遵循 `egm-drift-report` 规范，按目标文档分组并按优先级 `High → Medium → Low` 排列，仅报告已实盘核验存在差异的条目。

---

## README.md

*   **[High] Unexplained deviation**: 根目录入口将仓库描述为仅 Mac 原型与 `v0.9-baseline`（96 文件 / 49,561 行 / Schema v44），遗漏活跃 `ios-app/`、Swift Package 入口、测试目录与 Schema v45 现状，且仍将已定稿的 `PRODUCT_RULES_DECISION_LIST.md` 标为“待拍板”。
    *   Design: `README.md:10-29`（标题、基线数据、目录结构表）
    *   Code: `prototype/Sources/FinanceModels.swift:358-359`（`currentSchemaVersion = wave2RulesSchemaVersion = 45`）；`prototype/Package.swift:15-127`（59 个 Core + 50 个排除的 Mac `.swift` + `LedgerViews.swift.orig`）；`ios-app/ApolloCostiOS/`（49 个 iOS Swift 文件）；`prototype/Tests/ApolloCostCoreTests/`（17 个测试文件）
    *   Priority: 新协作者或会话从仓库首页进入即会获取过时的项目范围、文件数、架构层级与验证命令。
    *   Proposed action: Design correction

*   **[Medium] Unexplained deviation**: 工程命令与验证红线遗漏 `swift test --package-path prototype` 与 `ios-app/Verification/run-local-store-smoke.sh`，且目录表使用 10 处仅本机有效的 `file:///Users/apollo/...` 绝对链接。
    *   Design: `README.md:20-29,33-55`
    *   Code: `prototype/Package.swift:129-133`；`ios-app/Verification/run-local-store-smoke.sh`
    *   Priority: 远端克隆或非当前主机用户无法直接通过 README 链接定位目录与核心单元测试入口。
    *   Proposed action: Design correction

---

## PRODUCT_RULES_DECISION_LIST.md

*   **[High] Unexplained deviation**: 规则 R06（逐子单手填退/报金额）与 R13（彻底静默不弹提示）的签收表述已被 Wave 2 锁定方案修订，且基线文件数/Schema 口径过期。
    *   Design: `PRODUCT_RULES_DECISION_LIST.md:12,14,23,44,65`
    *   Code: `prototype/Sources/FinanceModels.swift:358-359`（Schema v45）；`prototype/Sources/LedgerReimbursementAllocation.swift:48` & `prototype/Sources/LedgerStore.swift:2310-2311,2568,2604`（批报统一走 R05 自动分配与 `.closeRemainder`）；`ios-app/ApolloCostiOS/Views/PlanDueBanners.swift:34-42`（R13 失败或触限时仍显示首页横幅与「继续补记」）
    *   Priority: 该文件自称为“唯一权威口径”，但其 R06/R13 与当前代码实现直接冲突，会导致按文档验收或继续开发时出现口径误判。
    *   Proposed action: Design correction

*   **[Medium] Unexplained deviation**: 标注 `status: 已定版` 却保留“待拍板”标题与面向个人的 `0ee632` 实机摸底待办附录，且含 19 处指向 `.gitignore` 忽略目录（`archive/` 与 `ApolloCost-QA/`）的 `file://` 绝对路径。
    *   Design: `PRODUCT_RULES_DECISION_LIST.md:2,6,10,32-35,43-45,53-56,64-67,81-104`
    *   Code: `.gitignore` 与 `README.md:28-29`（`archive/`、`ApolloCost-QA/` 均不纳入 Git 追踪）
    *   Priority: 过程态待办文案与死链削弱正式规则基线的权威性，并在干净仓库克隆中全部失效。
    *   Proposed action: Design correction

---

## docs/v1.0/README.md

*   **[Medium] Unexplained deviation**: Phase 6 `✦` AI 助手状态描述滞后（仍写“当前仅保留底部右侧 `✦` 占位入口”），且 Frontmatter 日期停留在 `2026-12-14`（正文第 45 行已记录 `2026-12-15` 第 2 站交付）。
    *   Design: `docs/v1.0/README.md:7,36,45`
    *   Code: `prototype/Sources/LedgerIOSPreferences.swift:13,94-110` & `ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift:303`（默认 4 项底栏为 `[.book, .trend, .asset, .settings]`，`.assistant` 默认隐藏且支持右浮/左浮/内嵌 3 种位置）
    *   Priority: 索引文档对默认界面的描述与第 1 站已落地代码不符，易让后续评审误判默认底栏包含 `✦`。
    *   Proposed action: Design correction

---

## docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md

*   **[High] Unexplained deviation**: 蓝图第四章 iOS 全局导航（`总览/统计/(+)/资产/设置` 与居中悬浮 `+` 按钮）及首页原型中的 R13 待确认横幅已被第 1 站重塑推翻，但文件仍标 `status: 已定版` 且无替代标注。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md:6,40,67,231-238,256-272`
    *   Code: `ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift:261-310`（采用自定义底栏 `账本/统计/资产/我的`，无居中 `+` 按钮）；`ios-app/ApolloCostiOS/Views/PlanDueBanners.swift:34-42` & `prototype/Sources/LedgerStore+Recurring.swift:485-513`（正常补记静默，仅失败或触限展示提示）
    *   Priority: 标为已定版的蓝图第四章与当前运行代码完全背离，是文档体系内最主要的导航与首页交互误导源。
    *   Proposed action: Design correction

*   **[High] Unexplained deviation**: 蓝图 §5.3 CloudKit 记录模型设计存在 3 处与 Schema v45 / Wave 3A 代码直接冲突（要求 `ACEntry` 序列化已删除的 `splitLines`、声明并发 LWW 覆盖、将禁止同步的偏好放入 `ACSharedPreferences`），且缺失多个核心实体映射。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md:157-161,218,385-408`
    *   Code: `prototype/Sources/LedgerModels.swift:687-693`（遇非空 `splitLines` 直接抛 `DecodingError`）；`prototype/Sources/LedgerSplitGroupSyncMerge.swift:334`（明确拒绝时间 LWW 裁决）；`prototype/Sources/LedgerRecurringPlan`（模型无 `executorDeviceID` 字段，仅 `LedgerStore+Recurring.swift:328-331` 本地路径偏好）
    *   Priority: 直接按蓝图 §5.3 实施 Phase 5 会破坏 Schema v45 约束与 Wave 3A 既定冲突隔离语义。
    *   Proposed action: Design correction

*   **[Medium] Unexplained deviation**: §5.2 将已完成的 `ApolloCostCore` 抽离和 4 处 macOS 依赖解耦仍描述为待清理阻塞点，且引用的源码行号与外部依赖选型（`ZIPFoundation`）均已失效。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md:12,14,374-384`
    *   Code: `prototype/Package.swift:6`（`.macOS(.v14), .iOS(.v17)`）；`prototype/Sources/LedgerZipArchive.swift`（自研基于 `Compression` 的纯 Swift ZIP）；`prototype/Sources/LedgerCSVImport.swift:1175-1199`；`prototype/Sources/LedgerExcelExport.swift:36`；`prototype/Sources/LedgerAttachments.swift:2-7`；`prototype/Sources/SystemIconPreferences.swift:3-7`
    *   Priority: 将已解决事项列为未决阻塞会误导新工程人员重复调研第三方依赖或定位错误代码行。
    *   Proposed action: Design correction

*   **[Medium] Unexplained deviation**: 里程碑顺序（M2 CloudKit 排在 M3 iOS 之前）与定位表述（“个人自用” vs P02“商业化运营”）在文内前后自相矛盾。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md:21,43,54,417-433`
    *   Code: `ios-app/ApolloCostiOS/`（Phase 1–4 已先于 Phase 5 CloudKit 落地）；`docs/v1.0/README.md:27-36`
    *   Priority: 内部里程碑顺序反转会让新读者误解当前工程阶段与前置依赖。
    *   Proposed action: Design correction

---

## docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md

*   **[High] Unexplained deviation**: 详设正文第 1–4 章与附录 C（Wave 2 已锁定）及现行 Schema v45 代码存在 4 处核心冲突（旧 `splitLines` 双轨迁移、组合手填+自动池混合批报、R13 首页成功横幅、R13 暂停恢复默认补全），且正文 §1.2 源码现状与行号大面积失效。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:26-28,38-70,103-138,185,215,351,386,399,434,543,550` vs `555-573`
    *   Code: `prototype/Sources/FinanceModels.swift:358-359`（Schema v45）；`prototype/Sources/LedgerModels.swift:510,531-532,687-693`；`prototype/Sources/LedgerReimbursementAllocation.swift:48`；`prototype/Sources/LedgerRecurring.swift:758-770,818-827`；`prototype/Sources/LedgerStore+Recurring.swift:501-511`
    *   Priority: 按正文而非附录 C 阅读会导致工程师实现已被否决的旧单迁移与混合批报引擎，并依据错误行号排查问题。
    *   Proposed action: Design correction

*   **[High] Missing implementation**: R06 组合付款成员在 Mac 端内联修改金额/账户时绕过已核销重算预览确认门禁。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:101,134`（修改已关联退款或报销的消费金额须先展示重算影响预览并经用户确认）
    *   Code: `prototype/Sources/LedgerStore.swift:4619-4629`（`if let existing, !editingGroup` 跳过了 `confirming: preview` 校验）；`prototype/Sources/LedgerStore+BatchOperations.swift:220-226`（`save(draft)` 传 `confirming: nil`）；`prototype/Sources/LedgerViews.swift:2335-2339,2687-2699`
    *   Priority: Mac 用户修改已有报销/退款的组合付款金额时无确认弹窗即静默重算并改写已核销差额凭证，存在误改历史账务风险。
    *   Proposed action: Code change

*   **[High] Unexplained deviation**: 持久化解码路径与同步合并图校验依赖宿主设备可变时区 `Calendar.current` 校验跨日退款，存在跨时区重开直接抛 `DecodingError` 锁死整本账本的风险。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:364-366`（跨时区行为一致性原则）
    *   Code: `prototype/Sources/LedgerSplitGroup.swift:64`（`Calendar.current.startOfDay(for:)`）；`prototype/Sources/FinanceModels.swift:435`（在 `LedgerDocument.init(from:)` 中直接调用）；`prototype/Sources/LedgerReimbursementSyncMerge.swift:104`
    *   Priority: 跨时区旅行或双端不同时区同步可能导致原本合法的当日支出+退款在解码阶段校验失败，导致整本账本无法打开。
    *   Proposed action: Code change

*   **[High] Missing implementation**: R04 跨币种退款与外币消费在 Mac 账户明细中缺失「汇率」换算过程按钮；R05/R06 部分报销（`.partial`）在 Mac 端无法在详情页或报销管理页直接撤销。
    *   Design: `PRODUCT_RULES_DECISION_LIST.md:35` & `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:217,532`
    *   Code: `prototype/Sources/LedgerCurrency.swift:22-26`（`LedgerTransferCalculation` 仅处理 `entry.kind == .transfer`）；`prototype/Sources/ReplicaAccountDetail.swift:730-733,840-842`；`prototype/Sources/LedgerViews.swift:2414-2415`（撤销条件硬编码 `[.completed, .closed]`）；`prototype/Sources/LedgerReimbursementDisplay.swift:109-110`
    *   Priority: Mac 端在部分报销与跨币种退款两个核心财务规则上缺失闭环交互入口。
    *   Proposed action: Code change

*   **[High] Unexplained deviation**: `LedgerStore.deleteBook` 删本未清理 `importHistory` 与 `screenshotImportReceipts`；`prepareSplitRows` 改早组合付款日期不同步或拦截 `sourceSecond`，可破坏 R05 快照闭环导致同步合并永久失败。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:221,303`
    *   Code: `prototype/Sources/LedgerStore.swift:592-601`（未清理导入历史与截图回执）；`prototype/Sources/LedgerStore+BatchOperations.swift:732`（允许提前组合付款日期）vs `prototype/Sources/LedgerReimbursementSyncMerge.swift:127`（强制校验 `source.date` 秒级等于 `line.sourceSecond`）
    *   Priority: 删本遗留脏记录会永久占用 10,000 批上限并锁死原截图跨本重导，组合改期会触发不可恢复的合并冲突。
    *   Proposed action: Code change

*   **[Medium] Unexplained deviation**: R13 自动补记、`RecurringSession` 计数、Mac 概览横幅、R15 附件/系统分类清理及 `updateReplicaReimbursementReceipt` 编辑校验存在局部实现偏离。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:216-217,393-400,549,561`
    *   Code: `prototype/Sources/LedgerViews.swift:1818-1848`（`storageMessage` 分支吞掉 `recurringExecutionMessage`）；`prototype/Sources/LedgerStore+Recurring.swift:20-28,497-500`（30 秒重试消耗 30 次上限误触限且全局静态字典跨实例残留）；`prototype/Sources/LedgerPersistence.swift:1153-1179`（`replacingEntireLedger: true` 跳过附件清理）；`prototype/Sources/LedgerStore.swift:775,2097-2151,5030-5033`
    *   Priority: 会引起提示被遮挡、单期失败误报触限、替换账本遗留孤儿附件及含标签优惠报销凭证编辑被拒。
    *   Proposed action: Code change

*   **[Low] Intentional deviation**: P02 StoreKit 2 会员体系与密码/iCloud/位置/地图保留禁用占位，尚未接入实现。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md` §5（L421-520）
    *   Code: `prototype/Sources/ReplicaSettings.swift`；`prototype/Sources/LedgerViews.swift:1526-1531`；`ios-app/ApolloCostiOS/Views/SettingsView.swift:180-191`
    *   Record: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:424`、`WAVE2_EXECUTION_PLAN.md:14`、`WAVE3A_VERIFICATION.md:14` 均明示本阶段不开发 StoreKit/CloudKit。
    *   Priority: 属于明确签收的分阶段范围控制，无当前功能阻断。
    *   Proposed action: Accept deviation

*   **[Low] Unexplained deviation**: `deleteImportHistory` 对“批内普通支出 + 批外引用退款”的混合批次整批拒绝撤销，但规范 3.4 未记录该拦截前提；`applyReimbursement` 参数名 `splitsPendingRemainder` 保留旧语义但内部承担多条隐式约束。
    *   Design: `docs/v1.0/APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md:290`
    *   Code: `prototype/Sources/LedgerStore.swift:739-748,2314,2346,2352`
    *   Priority: 仅影响边界情况可解释性与代码可维护性，不构成资金计算错误。
    *   Proposed action: Design correction

---

## docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md

*   **[High] Unexplained deviation**: `docs/v1.0/README.md:21` 与本文 §1 宣称 iOS 端仅做视图呈现与状态桥接、不泄漏核算逻辑，但实际在 8 处 iOS 视图/控制器中存在财务算术、图闭包、账单期过滤与业务校验泄漏。
    *   Design: `docs/v1.0/README.md:21` & `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:21`
    *   Code: `ios-app/ApolloCostiOS/Views/AssetsView.swift:208-217`（分组资产汇总与口径判断）；`ios-app/ApolloCostiOS/State/AppLedgerController.swift:49-118,238-251`（单遍非传递导出闭包与分组排序解码）；`ios-app/ApolloCostiOS/Views/AccountDetailView.swift:93,150-163`；`ios-app/ApolloCostiOS/Views/LedgerSearchView.swift:321-396`；`ios-app/ApolloCostiOS/Views/CategoryStatsDetailView.swift:269` & `LedgerHomeView.swift:343`（无溢出保护 `Int64` 加减）；`ios-app/ApolloCostiOS/Views/StatsView.swift:30-55,75-81,273-293`；`ios-app/ApolloCostiOS/Views/SavingsView.swift:259-261`
    *   Priority: 核算逻辑分散至视图层会导致双端口径分裂，且无溢出保护 `Int64` 运算存在极值崩溃风险。
    *   Proposed action: Code change

*   **[High] Unexplained deviation**: L0 自定义底栏与旧 Phase 4 导航控件并存，且第 2 站 6A 二级分类样式开关写入污染 Mac 共享偏好字段 `inlineCategories`。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:30-31,101,105`
    *   Code: `ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift:164-179,417-484`（`MainNavigationOrderEditor`、`savingsEnabled`、`recordEntryInNavigation` 成为死开关且带 Mac“放置侧栏”文案）；`PersonalizationSettingsView.swift:133`（`$0.iosInlineCategories = value; $0.inlineCategories = value` 同时写脏 Mac 字段）
    *   Priority: 用户在设置页操作无效控件产生困惑，且修改 iOS 分类样式会破坏跨端偏好隔离契约。
    *   Proposed action: Code change

*   **[High] Unexplained deviation**: `HomeCalendarHeatmapView` 忽略「热力日历」开关、忽略自定义月起始日且忽略首页外币切换；R08 取消归档规则在分组管理页被违背。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:42,78`；`PRODUCT_RULES_DECISION_LIST.md:39`（R08）
    *   Code: `ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift:9,25,106,136,171-194`（硬编码 `usesHeatmap: true`、固定自然月、忽略 `currencyCode`）；`ios-app/ApolloCostiOS/Views/AccountGroupsAndSortView.swift:421-423`（提供「恢复并计入资产」按钮传入 `includesInAssets: true`）
    *   Priority: 直接造成首页热力图账期与摘要错位、币种不一致，以及 R08 业务规则在分组入口失效。
    *   Proposed action: Code change

*   **[High] Missing implementation**: R13 自动静默补记默认需每本账本手工开启授权，新账本默认仍在首页/资产页弹出手动补记横幅。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:51`（自动静默补记，不弹提示）
    *   Code: `prototype/Sources/LedgerStore+Recurring.swift:384-394` & `ios-app/ApolloCostiOS/Views/PlanDueBanners.swift:26-29,43-45`
    *   Priority: 默认状态下未落实 R13 自动静默补记体验，仍退回旧版手动提示横幅。
    *   Proposed action: Code change

*   **[Medium] Unexplained deviation**: 分享入口在「我的」与首页不统一（仍连向旧 `ReceiptShareView`）、`LedgerShareHubView` 单条选择静默截断前 60 条、`LedgerHomeView` 币种胶囊展示全部 4 币种未对齐 `enabledCurrencyCodes`；第 2 站 `CNY -> USD` 转账不可原地改汇率且 `showsMultiply` 无 iOS 设置开关。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:49,96-97`
    *   Code: `ios-app/ApolloCostiOS/Views/SettingsView.swift:139`；`ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift:192`；`ios-app/ApolloCostiOS/Views/LedgerHomeView.swift:453-459`；`ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift:473-481,797`
    *   Priority: 导致同一功能入口体验割裂及部分第 2 站配置项缺乏端内入口。
    *   Proposed action: Code change

*   **[Medium] Unexplained deviation**: 第 1/2 站验收汇总（L14, L84, L114）以“0 错误、0 警告”概括全门禁，未披露独立回归脚本固定输出 6 条 UUID `Comparable` 警告与 2 条 `expectThrows` 警告，也未披露 `build.sh` 未编入 Wave 3A 源码；另第 13 行标注 `iPhone 18 Pro（iOS 27.2）` 与 `iOS 17` 基线冲突。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:13,14,30,84,114`
    *   Code: `prototype/Sources/LedgerReimbursementSyncMerge.swift:250,310,327`、`LedgerSplitGroupSyncMerge.swift:193,293,339`、`verify-complete-local-backup.swift:242,252`、`build.sh:33`、`Package.swift:6`
    *   Priority: 过度概括的门禁表述掩盖了 Swift 6 升级阻断警告和 Mac 构建脚本漏编问题。
    *   Proposed action: Design correction

*   **[Low] Intentional deviation**: 第 2 站选项与组合付款抽屉使用 `[.medium, .large]` 而非仅 `[.medium]`；`StatsView` 保留图标排序面板，而 `AssetsView` 与 `ReimbursementCenterView` 仍保留顶部显示开关（属已排期至第 3–5 站迁移范围）。
    *   Design: `docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md:21,61-63,100`
    *   Code: `ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift:209,227`；`StatsView.swift:100`；`AssetsView.swift:91-94`；`ReimbursementCenterView.swift:119-128`
    *   Record: `IOS_1.0_IA_AND_UX_REDESIGN.md:61-63` 明确第 3–5 站再完成资产、统计与专项页面重塑；多 detent 防止大字号截断。
    *   Priority: 属于可控的渐进交付状态，仅需在文档微调说明。
    *   Proposed action: Accept deviation

---

## docs/v1.0/WAVE2_EXECUTION_PLAN.md

*   **[High] Unexplained deviation**: 文档顶部已宣布 Slice 1–5 全部完成，但 §5.4 仍指示新对话“直接从 Slice 3（R12）启动并逐片派单”。
    *   Design: `docs/v1.0/WAVE2_EXECUTION_PLAN.md:6,13,104-108` vs `129-134`
    *   Code: `prototype/Tests/ApolloCostCoreTests/Wave2R12ImportTests.swift`、`Wave2R13RecurringTests.swift`、`Wave2R03R11AggregationTests.swift` 均已入库（提交 `28d4090`）
    *   Priority: 残留执行指令会直接诱导新会话重复实施已完成工作。
    *   Proposed action: Design correction

---

## docs/v1.0/WAVE3A_VERIFICATION.md

*   **[Medium] Unexplained deviation**: 文档声称 `e0c03de`/`01e8efb`/`385fb46` “均未 `git push`”，但 `origin/main` 已包含这三个提交；同时将未编入 Wave 3A 源码的 `build.sh` 列为通过门禁，并将固定 6 处 Swift 6 错误级警告弱化为“少量警告”。
    *   Design: `docs/v1.0/WAVE3A_VERIFICATION.md:17,66,69,80`
    *   Code: `git log`（`origin/main` 停在 `0f36fea`，已包含该 3 个提交）；`prototype/scripts/build.sh` 未编入 3 个 `*SyncMerge.swift`；`run-core-regression.sh` 每套固定输出 6 条 `UUID: Comparable` 警告（在 Swift 6 下为编译错误）
    *   Priority: 扭曲远端仓库真实同步状态并夸大 `build.sh` 对 Wave 3A 的验证覆盖。
    *   Proposed action: Design correction

---

## docs/v1.0/SESSION_SUMMARY_20261214_HANDOFF.md

*   **[High] Unexplained deviation**: 交接摘要仍将第 2 站（3 秒速记抽屉）列为“待新对话落地”并提供一键启动编码指令，而当前 `HEAD 794f43f` 已完成第 2 站落地并通过 `156/156` Core 单测。
    *   Design: `docs/v1.0/SESSION_SUMMARY_20261214_HANDOFF.md:13,24,46,56-68,93-97`
    *   Code: `ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift`、`SpecialPaymentOptions.swift`、`prototype/Tests/ApolloCostCoreTests/IOSStation2QuickRecordTests.swift`、`git log` (`794f43f`)
    *   Priority: 照搬第 96 行指令会导致重复或覆盖第 2 站已提交实现。
    *   Proposed action: Design correction

---

## docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md

*   **[High] Unexplained deviation**: 标为 `status: 已定版`，却仍保留已被 P02/Wave 2/IA 重塑否决的四项核心口径（排除会员付费、R13 仅提示手动确认、R12 零容忍阻断、R06 仅单笔 `splitLines`），并含 100+ 处本地 `file://` 绝对链接。
    *   Design: `docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md:6,38,82,161,184,211,249,251`
    *   Code: `prototype/Sources/LedgerModels.swift:687-693`（移除 `splitLines`）；`prototype/Sources/LedgerImportDecision.swift`（二选一去重/全量导入）；`prototype/Sources/LedgerStore+Recurring.swift`（R13 自动静默补记）；`prototype/Sources/LedgerIOSPreferences.swift`（默认无独立 `✦`）
    *   Priority: 与当前主线规则与代码直接冲突，却带有最高权威状态标签。
    *   Proposed action: Design correction

---

## ios-app/PHASE1–PHASE4_VERIFICATION.md

*   **[High] Unexplained deviation**: `PHASE4_VERIFICATION.md` 宣称支持 `.fileExporter` 保存至「文件」，`PHASE3B_VERIFICATION.md` 将「宽屏自适应双列」列为可验收行为，经源码与工程配置核验均为不存在或运行时不可达。
    *   Design: `ios-app/PHASE4_VERIFICATION.md:19,46`；`ios-app/PHASE3B_VERIFICATION.md:19`
    *   Code: `ios-app/ApolloCostiOS/` 全目录 grep `.fileExporter` 零匹配（仅使用 `ShareLink`）；`ios-app/ApolloCostiOS.xcodeproj/project.pbxproj:264`（`TARGETED_DEVICE_FAMILY = 1`）与 `ios-app/ApolloCostiOS/Info.plist:27`（仅 `UIInterfaceOrientationPortrait`）
    *   Priority: 验收文件向测试人员承诺了产物中不存在或无法触发的功能。
    *   Proposed action: Design correction

*   **[High] Unexplained deviation**: `@AppStorage` 与 `LedgerLocalPreferences` 双写分裂导致资产/借贷开关被静默回退且游离于 v3 备份之外；多处偏好（`colorsBillAmounts`、`showsBillImages`、`ledgerMoneyDisplay`）未接线或被绕过；生产初始化链直连 `SyntheticLedger` 与清空菜单，且带图 v3 备份存在全分辨率解压缩内存峰值风险。
    *   Design: `ios-app/PHASE4_VERIFICATION.md:17-20`（全偏好生效且完整纳入 v3 备份隔离）
    *   Code: `ios-app/ApolloCostiOS/Views/AssetsView.swift:19-23,92,142`、`BorrowManagerView.swift:16-18,59` & `Theme/LedgerTheme.swift:202-205`（`syncLegacyDefaults` 覆盖回退）；`LedgerTheme.swift:119`（`billAmountColor` 0 调用）；`PersonalizationSettingsView.swift:674`（`showsBillImages` 0 消费者）；`TransactionProjection.swift:14-25` 等 8 处硬调默认 `LedgerMoneyDisplayOptions()`；`AppLedgerController.swift:31-33,120-139,185-197,226,294-355`；`LedgerBackupAssets.swift:374-377`
    *   Priority: 造成用户设置静默丢失、备份导出修订校验失效及临时明文导出文件滞留。
    *   Proposed action: Code change

*   **[Medium] Unexplained deviation**: 全部 6 份 `PHASE*_VERIFICATION.md` 均缺被测 commit 哈希、保持 `status: 待验收`，混合使用“基于最新工作树”表述并保留已被 v1.0 推翻的规则（如 R01 禁零元、R08 改计入资产）及已修复的旧脚本失败警示（`PHASE2A_VERIFICATION.md:49`）；打包存在未使用的 `Quicksand-Bold.ttf` 字体资源。
    *   Design: `ios-app/PHASE1_VERIFICATION.md:6,46`、`PHASE2A_VERIFICATION.md:6,18,49`、`PHASE2_VERIFICATION.md:6,19,53`、`PHASE3A_VERIFICATION.md:6,20`、`PHASE3B_VERIFICATION.md:32,36,39`、`PHASE4_VERIFICATION.md:33,38,42`
    *   Code: `ios-app/ApolloCostiOS/Info.plist:26` & `prototype/Sources/LedgerNumberFonts.swift:14-23`；`WAVE2_EXECUTION_PLAN.md:115`（已修复 `verify-grouped-claim-edit.sh` 与 `verify-batch-boundaries.sh`）
    *   Priority: 历史阶段快照缺乏版本锚点且保留已失效警示，混淆当前回归健康状态。
    *   Proposed action: Design correction

---

## Build & Toolchain（prototype/Package.swift vs prototype/scripts/build.sh & 遗留脚本）

*   **[High] Unexplained deviation**: `prototype/scripts/build.sh` 与 `Package.swift` 目标系统冲突且遗漏 3 个 Wave 3A 核心 Swift 文件，导致 Mac `.app` 构建产物缺失 Wave 3A 合并模块并掩盖 6 处 macOS 14 `UUID: Comparable` 编译警告。
    *   Design: `README.md:37`；`docs/v1.0/WAVE3A_VERIFICATION.md:66,69`
    *   Code: `prototype/scripts/build.sh:33,30-130,147-149`（`-target arm64-apple-macos13.0`、`LSMinimumSystemVersion 13.0`、`0.3.4`，缺 `LedgerRecurringSyncMerge.swift`/`LedgerSplitGroupSyncMerge.swift`/`LedgerReimbursementSyncMerge.swift`）vs `prototype/Package.swift:6,104,107,109`（`.macOS(.v14)`）
    *   Priority: 现行 Mac 打包命令实际产出的二进制未覆盖最新 Core 源码，且一旦补入会在 `macos13.0` 下触发可用性冲突。
    *   Proposed action: Code change

*   **[Medium] Unexplained deviation**: `prototype/scripts/` 中 6 个历史验证脚本因引用仓库外缺失的 `stage3-work/` / `fixture/ledger.json` 或 `macos13.0` 目标已失效；`prototype/Sources/` 仍保留 5,487 行未参与编译的 `LedgerViews.swift.orig` 备份文件。
    *   Design: `docs/v1.0/WAVE2_EXECUTION_PLAN.md:119`；`prototype/Package.swift:18`
    *   Code: `prototype/scripts/verify-installment-interest-GD.sh:6`、`verify-installment-precision-GE.sh:6`、`verify-installment-preview-GE.sh:6`、`verify-screenshot-recognition.sh:9-37`、`verify-overview-latency.sh:8-14`、`verify-stage1-fixture.sh:7-13`；`prototype/Sources/LedgerViews.swift.orig`
    *   Priority: 失效脚本与废弃 `.orig` 文件持续干扰源码检索、行数统计及新人回归验证判断。
    *   Proposed action: Code change
