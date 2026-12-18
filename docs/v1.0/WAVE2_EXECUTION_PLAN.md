---
title: ApolloCost 1.0 Wave 2 锁定设计与分片执行计划（R05/R06/R12/R13）
domain: product/apollocost
source_bot: antigravity
type: execution_plan
status: 已完成（Slice 1–5 全部独立实证验收通过，待用户终审）
date: 2026-12-14
---

# ApolloCost 1.0 Wave 2 锁定设计与分片执行计划（R05/R06/R12/R13）

> [!NOTE]
> **执行状态声明（2026-12-14）**：本方案已根据用户对 [核心业务规则详设附录 C](./APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md#附录-c--六项新增取舍拍板定案wave-2-已锁定) 第 1–5 项的拍板正式锁定并完成全部 5 个切片的实施与独立实证验收。**Slice 1–2（Schema v45 + R05 + R06）**固化于 `5976638`，**Slice 3（R12）**固化于 `8c6fae4`，**Slice 4（R13）**固化于 `d7d8016`，**Slice 5（R03/R11 聚合复核 + 全量回归门禁）**已在本端全绿放行并随终审提交固化。

---

## 一、Wave 2 锁定决策总表

| 维度 / 编号 | 锁定口径（2026-12-13 拍板） | 相比详设初稿的收口优化 |
|---|---|---|
| **全局基线** | **零历史旧数据双轨兼容**（产品未上线无旧生产数据）：R05 / R06 / R12 / R13 均不保留双轨读取兼容或人工归属迁移路径，直接升版 **Schema v45** 并同步刷新测试夹具与回归脚本 | 消除旧单据双态分支，大幅压缩代码改动面与回归组合爆炸 |
| **决策 1 · R06 模型** | **同级关联子单（Sibling Linked Group）**：每笔分摊生成独立 `.expense` 子单，通过 `splitGroupID: UUID?`、`splitLineIndex: Int?` 及非金额组元数据关联，绝不生成 0 元父单；移除 `LedgerEntry.splitLines` 旧双轨（`LedgerTemplate` 保留草稿分行用于新建套用） | 彻底杜绝 0 元父单导致的余额/统计双计风险与历史迁移复杂代码 |
| **决策 2 · R06 × R05 退/报极简模型** | **子单视同普通独立子账目**：组合付款落账后即为互相关联的多笔单账户子支出——<br>• **退款**：直接在对应子账目下走标准单笔退款（天然支持多次退款、不同到账户与 R03 超退）；<br>• **单笔报销**：保留子单原额，多凭证累加核销，可选「余款留待报」或「差额自付结清」；<br>• **批量报销**：多笔（含组合子单或混选普通单）**统一走 R05 分摊引擎**，普通批量短款默认按规则分摊后差额自付结清 | 取消多行组合退款复杂弹窗与“组合手填 + 普通自动池”混合引擎，大幅降低用户理解成本与状态机复杂度 |
| **决策 3 · R05 分摊与作用域** | 默认 **时间正序 FIFO**；支持 **等比例（最大余数法整数分）** 与 **FIFO 2×2 组合（时间/待报金额 × 正序/倒序，确定性全序）**。配置存 `LedgerLocalPreferenceSnapshot.RecordValues`（本机目录共享，随 v3 备份恢复），**未来 Phase 5 只同步凭证规则与分配事实快照，不同步偏好**，确认页明示本次规则 | 既兼容既有默认顺序，又保证历史凭证不受偏好修改影响 |
| **决策 4 · R12 导入去重与全量副本** | **强通道（微信交易单号）优先**：不同可信交易单号即使同金额同时间也不计入重复 K（仅提示相似）；无单号时走字段指纹。重复弹窗允许「重复 · 仅导 N−K 条」或「不重复 · 全量导 N 条」（含 K = N）。全量副本生成**确定性 UUIDv8**，`LedgerImportHistory` 记录来源键与实际 ID 映射，撤销严格按本批实际 ID 回算（支持仅本批退款引用批外消费时的专用撤销） | 守住全库流水 ID 唯一性铁律，同时实现“导 99 或 100 自主可控、撤销新批次不伤旧账” |
| **决策 5 · R13 自动补记、静默口径与暂停恢复** | 扫描当前资料目录下**全部已授权未归档账本**（不切本），每次前台全库 **100 期 / 每计划 30 期**（每 5 笔让出主线程），外币取**执行时参考汇率**（记录来源）。统一干净日期口径：`entry.date = scheduledAt`，`createdAt = updatedAt = postedAt = floor(now)`，前置 `scheduledDayKey` + 确定性 UUIDv8 幂等。<br>• **5a = B（彻底静默）**：成功时不弹窗、不挂首页成功横幅（仅计划历史可查）；**仅失败或触及 100/30 上限时出非阻塞轻提示条**；<br>• **5b = B（暂停恢复二选一）**：恢复暂停计划时，提供**「补齐暂停期间到期账单」**或**「从下一个未来到期日起续排」**（写入 `skippedPeriods` 审计记录跳过暂停期间并纳入图校验） | 成功零打扰，契合已签收 R13 静默定案；恢复可选跳过停订期，避免“停订 3 个月恢复时被连扣 3 笔”的体验坑 |
| **决策 6 · P02 商业化** | 延后待定，不纳入 Wave 2 | 聚焦核心账务与双端闭环 |

---

## 二、统一 Schema v45 升级与基线约定

1. **版本常量**：在 [FinanceModels.swift](../../prototype/Sources/FinanceModels.swift#L346-L358) 新增 `static let wave2RulesSchemaVersion = 45`，并将 `currentSchemaVersion = wave2RulesSchemaVersion`（由 `44` 升至 `45`），旧端低于读写门槛时拒绝覆写。
2. **零双轨升级原则**：
   - 取消 `LedgerDocument` 中针对旧版 `LedgerEntry.splitLines`、旧版 `entry.date == occurrence.postedAt`、旧版无快照批量报销的兼容转换与人工迁移向导。
   - 测试夹具、合成账本与 `prototype/scripts/` 验证脚本随切片同步更新至 Schema v45 口径；保留的安全边界校验（防同户自转、防跨本串账、全图一致性、目录锁原子提交）全部继续强制执行。
3. **跨切片持久化字段增量**：
   - **偏好层**（`LedgerLocalPreferences.swift` `RecordValues`）：`batchReimbursementAllocationMode`（`fifo` / `proportional`）、`batchReimbursementFIFODimension`（`date` / `eligibleAmount`）、`batchReimbursementFIFOOrder`（`ascending` / `descending`）。
   - **凭证与关联层**（`LedgerModels.swift`）：R05 凭证算法与逐源分配快照；R06 `splitGroupID` / `splitLineIndex` 及组元数据（含共享附件锚点指针）。
   - **导入历史层**（`FinanceModels.swift` `LedgerImportHistory` + 流水来源键）：原文件 SHA-256、用户决策、N/K、逐行来源键/指纹/逻辑序号/原候选 ID/实际 ID/冲突计数/副本标志及大批量成组操作 ID。
   - **周期层**（`LedgerRecurring.swift`）：`scheduledDayKey`、确定性 UUIDv8 派生辅助、`skippedPeriods`（跳过区间审计数组，记录暂停恢复跳过起止日与操作时刻）。

---

## 三、五切片实施路线与验收门槛

### Slice 1 · Schema v45 升版 + R05 批量短款报销分摊（✅ 已验收固化）
- **目标**：率先落盘 Schema v45 入口与 R05 纯整数分摊引擎、本地偏好存储、凭证快照及双端设置/报销界面。
- **核心改动文件**：
  - Core：`prototype/Sources/FinanceModels.swift`、`prototype/Sources/LedgerLocalPreferences.swift`、`prototype/Sources/LedgerPreferenceStorage.swift`、`prototype/Sources/LedgerModels.swift`、`prototype/Sources/LedgerStore.swift`
  - UI（Mac / iOS）：`prototype/Sources/ReplicaPersonalizationSettings.swift`、`prototype/Sources/LedgerViews.swift`（或相关报销视图）、`ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift`、`ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift`
  - 测试：`prototype/Tests/ApolloCostCoreTests/Phase2TransactionsAndBudgetTests.swift`、`prototype/scripts/verify-grouped-claim-edit.sh`
- **验收门槛**：通过详设第二章 **A 矩阵（A1–A6）**——等比例最大余数法无浮点误差且尾差按余数与确定性平局键分配；FIFO 2×2 四种排序全序稳定；单来源维持 `sourceExpenseID` 单笔形状；改偏好不改写历史凭证；金额修改按凭证原快照重算并预览。

### Slice 2 · R06 组合付款同级关联子单（极简模型）（✅ 已验收固化）
- **目标**：实现组合付款落账为同级关联子单，彻底清理 `LedgerEntry.splitLines` 旧双轨，打通首页/日历/搜索/统计折叠净额投影及子账目直通单笔退/报与 R05 批量报销。
- **核心改动文件**：
  - Core：`prototype/Sources/LedgerModels.swift`、`prototype/Sources/LedgerStore.swift`、`prototype/Sources/LedgerStore+BatchOperations.swift`、`prototype/Sources/LedgerStore+Templates.swift`、`prototype/Sources/LedgerStore+Installments.swift`、`prototype/Sources/LedgerInstallmentLedger.swift`、`prototype/Sources/LedgerRecurringLedger.swift`、`prototype/Sources/LedgerCurrency.swift`、`prototype/Sources/LedgerPersistence.swift`、`prototype/Sources/LedgerSearch.swift`、`prototype/Sources/LedgerCSVImport.swift`、`prototype/Sources/LedgerExcelExport.swift`、`prototype/Sources/LedgerStatistics.swift`、`prototype/Sources/LedgerReceipt.swift`
  - UI（iOS / Mac）：`ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift`、`SpecialPaymentOptions.swift`、`RefundSheet.swift`、`ReimbursementCenterView.swift`、`LedgerSearchView.swift`、`BatchEditSupport.swift`、`TemplatesView.swift`；`prototype/Sources/LedgerViews.swift`、`ReplicaCategories.swift`、`ReplicaEntryCopy.swift`、`ReplicaOverview.swift`、`ReplicaSearch.swift`（排除 `LedgerViews.swift.orig`）
  - 测试：`prototype/Tests/ApolloCostCoreTests/Phase2TransactionsAndBudgetTests.swift` 及相关组测试
- **验收门槛**：通过 **G 矩阵（适配极简子账目模型）**——余额逐户一致，0 父单零双计；组合卡片折叠前后统计/预算/小票总额恒等；子账目可独立多次退款与单笔/批量报销；整组共享字段同步修改、整组跨本全过或全拒；删至剩 1 笔自动解组并保留其 ID，删锚点先移交共享附件。

### Slice 3 · R12 多源导入重复确认与确定性副本 ID（✅ 已验收固化）
- **目标**：打通严格路径与复核路径同源解析，实现完整候选集展示「重复 · 仅导 N−K」与「不重复 · 全量导 N」弹窗、确定性 UUIDv8 副本派生、导入历史映射及精确按批撤销。
- **核心改动文件**：
  - Core：`prototype/Sources/LedgerCSVImport.swift`、`prototype/Sources/LedgerWechatFile.swift`、`prototype/Sources/FinanceModels.swift`、`prototype/Sources/LedgerStore.swift`
  - UI（Mac / iOS）：`prototype/Sources/ReplicaCSVImport.swift`、`ios-app/ApolloCostiOS/Views/ImportCenterView.swift`
  - 测试：`prototype/Tests/ApolloCostCoreTests/ImportReviewTests.swift`、`prototype/scripts/verify-csv-import.sh`、`prototype/scripts/verify-wechat-file.sh`
- **验收门槛**：通过详设第三章 **D 矩阵（D1–D7）**——LF/CRLF/CR 混合及 BOM 兼容一致；100 条重复 1 条分别选导 99 / 100 / 取消全部准确；全重时仍可选全量导入，选“重复”则提示无新记录且不建空批次；副本 ID 冲突递增且可复算；删除新批次不伤旧账且支持批内退款对批外原单的回算撤销。

### Slice 4 · R13 前台静默自动补记与暂停恢复（✅ 已验收固化）
- **目标**：升级周期图与入账日期校验，实现多授权账本后台静默补齐、单轮 100/30 限额、执行时参考汇率冻结、确定性 `scheduledDayKey` + UUIDv8 防重、5a 静默仅异常提示、5b 恢复二选一。
- **核心改动文件**：
  - Core：`prototype/Sources/LedgerRecurring.swift`、`prototype/Sources/LedgerRecurringLedger.swift`、`prototype/Sources/LedgerStore+Recurring.swift`、`prototype/Sources/LedgerPersistence.swift`
  - UI（Mac / iOS）：`prototype/Sources/ApolloCostApp.swift`、`prototype/Sources/ReplicaRecurring.swift`、`ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift`、`ios-app/ApolloCostiOS/State/AppLedgerController.swift`、`ios-app/ApolloCostiOS/Views/PlanDueBanners.swift`、`ios-app/ApolloCostiOS/Views/RecurringView.swift`
  - 测试：`prototype/Tests/ApolloCostCoreTests/Phase3PlansTests.swift`、`prototype/scripts/verify-recurring-domain.sh`、`prototype/scripts/verify-recurring-store.sh`
- **验收门槛**：通过详设第四章 **C 矩阵（C1–C7，含 5a/5b 定案断言）**——跨月漏期归回原 `scheduledAt`、创建与执行时间为 `floor(now)`；多授权未归档账本均可补记且不切本；单轮 100/30 限额防卡死可续跑；成功完成时首页无横幅/弹窗，失败或触限出轻提示条；暂停恢复「从下一个未来到期日起续排」通过 `skippedPeriods` 审计且重开/重放均通过 `validateGraph`。

### Slice 5 · R03/R11 聚合复核 + 全量双端回归门禁（✅ 已验收固化）
- **目标**：复核 R03（超额退款、原额改低、零值去负号）与 R11（统计分类钻取净额主显）在 R06 关联子单与 R05 多次部分报销场景下的一致性，完成全仓构建与自动化回归放行。
- **核心验证命令**：
  - `swift test --package-path prototype`
  - `zsh prototype/scripts/run-core-regression.sh`
  - `zsh ios-app/Verification/run-local-store-smoke.sh`
  - 各专项 `prototype/scripts/verify-*.sh` 脚本及 Mac / iOS 构建编译检查

---

## 四、已知架构红线与 Codex 实施避坑备忘

1. **`LedgerRecurringDomain.validateGraph` 连续性红线**（见 [LedgerRecurring.swift](../../prototype/Sources/LedgerRecurring.swift#L590-L637)）：图校验逐期检查 `scheduledAt` 严格接续上一期 `nextScheduledDate`。落实 **5b「从下一个未来到期日起续排」** 时，必须通过显式持久化 `skippedPeriods`（跳过区间列表）向 `nextScheduledDate` / `validateGraph` 声明合法跳过跨度，并在恢复变更重放校验中锁定该区间；**严禁直接修改 `nextDueAt` 留下隐式断档**。
2. **R06 极简退/报与删除锚点守卫**：单笔子账目走标准退/报，但批量操作、跨本搬迁、模板复制及删除仍必须识别 `splitGroupID`——删除子单仅剩 1 笔时自动清除其 `splitGroupID` 并保留原流水 `id`；删除共享附件锚点成员前先将附件归属移交给同组留存成员，无其他引用后才物理清理文件。
3. **R05 单来源与多来源凭证形状**：仅选中 1 个来源（含单笔组合子单）时沿用 `sourceExpenseID` 单笔凭证形状并附带本次分配快照，避免写入单键 `reimbursementAllocations` 后落入旧单笔与多来源双重校验的缝隙。
4. **R12 严禁绕过严格提交校验**：`commitOrdinaryImport` 的身份唯一性、字段指纹与有效性校验不得全局关闭；确认“不重复 · 全量导入”的副本必须严格由核心按冻结决策重算确定性 UUIDv8 并校验批次映射一致，禁止靠清空 `sourceTransactionIDs` 伪装成模板行。

---

## 五、阶段进度、实证验收记录与新对话接续指南

### 5.1 切片状态与核心产物清单

| 切片 | 状态 | 核心新增 / 改造落点 | 验收依据 |
|---|---|---|---|
| **Slice 1 · Schema v45 + R05** | **✅ 已验收固化** | `prototype/Sources/LedgerReimbursementAllocation.swift`、`FinanceModels.swift`（`wave2RulesSchemaVersion = 45`）、`LedgerLocalPreferences.swift`、`LedgerStore.swift`、`Wave2R05AllocationTests.swift` 及双端设置/报销 UI | A 矩阵（11 项新单测）+ `verify-grouped-claim-edit.sh`（200 项）等通过 |
| **Slice 2 · R06 极简关联子单** | **✅ 已验收固化** | `prototype/Sources/LedgerSplitGroup.swift`、`LedgerModels.swift`（新增 `splitGroupID` / `splitLineIndex`、彻底移除 `LedgerEntry.splitLines` 且旧非空 JSON 报错拒读）、`Wave2R06SplitGroupTests.swift`、全量 Core/iOS/Mac/夹具/脚本收口 | G 矩阵（7 项新单测）+ 5 套核心回归 + iOS/Mac 编译通过 |
| **Slice 3 · R12 导入确认与副本 ID** | **✅ 已验收固化**（`8c6fae4`） | `prototype/Sources/LedgerImportDecision.swift`、`LedgerCSVImport.swift`、`LedgerWechatFile.swift`、`FinanceModels.swift`、`LedgerModels.swift`、`LedgerStore.swift`、`ReplicaCSVImport.swift`、`ImportCenterView.swift`、`Wave2R12ImportTests.swift` | D 矩阵（D1–D7）+ 8 套导入/会话脚本 + 完整备份验证通过 |
| **Slice 4 · R13 静默补记与恢复** | **✅ 已验收固化**（`d7d8016`） | `prototype/Sources/LedgerRecurring.swift`、`LedgerRecurringLedger.swift`、`LedgerStore+Recurring.swift`、`PlanDueBanners.swift`、`RecurringView.swift`、`ReplicaRecurring.swift`、`Wave2R13RecurringTests.swift` 及 `same-day-cross-currency-snapshot.json` | C 矩阵（C1–C7，含 5a=B / 5b=B）+ 5 套周期专项脚本 + 核心回归 5/5 通过 |
| **Slice 5 · R03/R11 + 全量门禁** | **✅ 已验收固化** | `LedgerMoneyDisplay.swift`、`LedgerStatistics.swift`、`LedgerReceipt.swift`、`LedgerReimbursementAllocation.swift`、`LedgerSearch.swift`、`LedgerStore.swift`、双端分类钻取/退款/编辑视图、`Wave2R03R11AggregationTests.swift` | R03×R05×R06 与 R11×(R05/R06/R12/R13) 10 项测试函数（13 组用例）+ 全量双端回归门禁全绿 |

### 5.2 Slice 1–5 叠加态全量实证验收记录（2026-12-14）

- **Core 单元测试**：`121/121` 全部通过（XCTest `13/13` + Swift Testing `108/108`，12 Suites，完整覆盖 R05 A1–A6、R06 G1–G6、R12 D1–D7、R13 C1–C7 及 R03/R11 聚合复核）。
- **核心回归与 iOS 冒烟**：`zsh prototype/scripts/run-core-regression.sh` 全部 **5 套通过**（同日开户跨币 18 项、跨币转账 265 项、信用卡多币种 64 项、账户分组 146 项、首页退报开关隔离）；`zsh ios-app/Verification/run-local-store-smoke.sh` 全部 **7 组通过**。
- **Wave 2 全量关联专项脚本（21 套全部通过）**：
  - 报销/批改/跨本/统计/备份/偏好：`verify-grouped-claim-edit.sh`（200 项）、`verify-batch-boundaries.sh`（40 项）、`verify-book-move.sh`（184 项）、`verify-refund-book-move.sh`（72 项）、`verify-claims.sh`（120 项）、`verify-statistics.sh`（65 项）、`verify-complete-local-backup.sh`（57 项）、`verify-preference-migration.sh`（32 项）。
  - 多源导入与会话：`verify-csv-import.sh`（436 项）、`verify-wechat-file.sh`（5 组编码夹具与拒绝检查）、`verify-wechat-preview-identity-20261129.sh`、`verify-wechat-refund-boundary-20261129.sh`、`verify-wechat-refund-import-20261129.sh`、`verify-xlsx-import.sh`（60 项）、`verify-import-write-failure-d75.sh`、`verify-screenshot-session.sh`（19 项）。
  - 周期计划与补记：`verify-recurring-domain.sh`（122 项）、`verify-recurring-store.sh`（10 组专项）、`verify-recurring-metadata-GN-domain.sh`（27 项）、`verify-recurring-rules-GA.sh`（62 项）、`verify-recurring-rules-store-GA.sh`（62 项）。
- **双端编译验证**：`zsh prototype/scripts/build.sh` 成功产出并签名 `prototype/.build/ApolloCost.app`；iOS 17 模拟器（`arm64-apple-ios17.0-simulator`）`ApolloCostCore` 编译及 `ApolloCostiOS` 全源码类型检查通过（`IOS_TYPECHECK_PASS`）；`git diff --check prototype/ ios-app/` 零异常；Excel 导出维持 25/8/4 列约定不变。
- **历史/外部依赖脚本披露（非 Wave 2 阻塞项）**：仓库另有 7 个历史/外部夹具依赖脚本未纳入自动全绿放行（`verify-installment-interest-GD.sh` 原草稿缺失、用现行分期源码替代跑通 73 项；`verify-installment-precision-GE.sh` 与 `verify-installment-preview-GE.sh` 原草稿缺失且含已淘汰的拒三位小数旧断言；`verify-screenshot-recognition.sh` 缺少冻结 PNG 夹具；`verify-screenshot-recognition-order-orientation.sh` 受沙箱 Vision 执行与自动审批拒绝限制；`verify-overview-latency.sh` 含已停用的旧 `splitLines` 字段；`verify-stage1-fixture.sh` 缺少第一阶段冻结样本）。此外，双端实际 UI 点击展开/折叠与 VoiceOver 朗读仍需真机或模拟器交互点检。

### 5.3 新对话沙箱验证命令备忘（避坑）

1. **Core 全量测试**（避免沙箱下 `~/Library/org.swift.swiftpm` 与默认 Clang ModuleCache 权限报错）：
   `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`
2. **iOS 17 模拟器全源码类型检查**（避免沙箱下 `swift-plugin-server` 宏展开报 `Operation not permitted`，注意 `ios-app/ApolloCostiOS/**/*.swift` 中的 `SwiftUIMacros` 需附加 `-Xfrontend -disable-sandbox`）：
   - 先用 `xcrun --sdk iphonesimulator swiftc ... -emit-module -module-name ApolloCostCore ...` 编译 `prototype/Package.swift` 中列出的 Core 源文件；
   - 再用 `xcrun --sdk iphonesimulator swiftc -sdk "$SDK" -target arm64-apple-ios17.0-simulator -module-cache-path /tmp/ios-check/mc -Xfrontend -disable-sandbox -I /tmp/ios-check -typecheck ios-app/ApolloCostiOS/**/*.swift`。

### 5.4 [历史归档] 原 Wave 2 分片编排与派单接续规范

> [!NOTE]
> **已停用（2026-12-14 完成 Slice 1–5 固化）**：以下为 Slice 1–2 固化后的历史续跑派单规范，Slice 3–5 均已合入主干；新对话严禁再按此节重启 Slice 3（R12），请改读 [docs/v1.0/README.md](./README.md) 与 [EGM_AUDIT_REPORT_20261217.md](./EGM_AUDIT_REPORT_20261217.md)。

1. **接续起点**：新对话先读取 [docs/v1.0/README.md](./README.md)、本文档及 `git log -n 2`，确认当前基线已固化 Slice 1–2，直接从 **Slice 3（R12）** 启动。
2. **派单方式（`agy-powertools_external` / `external_worker_run`）**：
   - 先调用 `external_list_workers` 确认 Codex 可用；派单时**省略 `target` 与 `reasoningEffort`**（自动继承配置 `codex::gpt-6.3-astra` / `high`），传 `cwd: "/Users/apollo/Workspace/apps/Apollo-Cost"`、`permission: "workspace-write"`、`async: true`、`notifyOnComplete: true`、`timeoutMs: 1800000`。
   - 返回 `stillRunning: true` 且 `wakeArmed: true` 时**立即停止轮询并结束回合**，等待原生唤醒后收集结果并跑本机独立验证，逐片审查通过后再派发下一片（Slice 3 → Slice 4 → Slice 5）。
