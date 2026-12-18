---
title: ApolloCost v1.0 Wave 3A（R13/R06/R05 多端离线同步前置演练）实证验收记录
domain: product/apollocost
source_bot: antigravity
type: verification
status: 待验收
date: 2026-12-14
---

# ApolloCost v1.0 Wave 3A（R13/R06/R05 多端离线同步前置演练）实证验收记录

> [!NOTE]
> **基线与演练边界声明（2026-12-14）**：本记录对应 `main` @ `385fb46`（基于 Wave 2 全量验收固化基线 `28d4090`），全程保持 **Schema v45** 与既有 17 项核心业务规则不变。Wave 3A 全部测试均在**隔离临时目录中使用合成账本**执行，仅覆盖 `ApolloCostCore` 纯值同步合并与冲突隔离前置逻辑；**尚未接入真实 CloudKit / `CKSyncEngine`、真实 iCloud 账号、真实用户账本、真机 UI 交互、P02 商业化或远端推送**。

---

## 一、三片交付与当时本地提交清单（后续已于 `0f36fea` 推至 `origin/main`）

| 切片 | 覆盖规则 | 本地 Commit | Codex 实施回执 | 新增 / 修改文件 | 单测增量 |
|---|---|---|---|---|---|
| **Slice 1** | **R13 周期双端离线并发补记合并与去重** | `e0c03de` | `codex_ae95ff0663ead2ef` / `batch_ded6b409bd82ba56`（`gpt-6.3-astra` / `high`） | [Package.swift](../../prototype/Package.swift)、[LedgerRecurring.swift](../../prototype/Sources/LedgerRecurring.swift)（放宽 2 个纯排期函数为 `internal`）、[LedgerRecurringSyncMerge.swift](../../prototype/Sources/LedgerRecurringSyncMerge.swift)、[Wave3R13SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R13SyncMergeTests.swift) | `121 → 130`（+M1–M9，9 项） |
| **Slice 2** | **R06 付款组乱序暂存、共享字段/删改/锚点移交冲突** | `01e8efb` | `codex_8564c8931ba66ac8` / `batch_e4aff344a889e4a0`（`gpt-6.3-astra` / `high`） | [Package.swift](../../prototype/Package.swift)、[LedgerSplitGroupSyncMerge.swift](../../prototype/Sources/LedgerSplitGroupSyncMerge.swift)、[Wave3R06SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R06SyncMergeTests.swift) | `130 → 138`（+S1–S8，8 项） |
| **Slice 3** | **R05 报销凭证并发核销与可核销余量冲突隔离** | `385fb46` | `codex_27f3fdd709d410e3` / `batch_32fd8c65eae1327a`（`gpt-6.3-astra` / `high`） | [Package.swift](../../prototype/Package.swift)、[LedgerReimbursementSyncMerge.swift](../../prototype/Sources/LedgerReimbursementSyncMerge.swift)、[Wave3R05SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R05SyncMergeTests.swift) | `138 → 146`（+R1–R7，8 项） |

---

## 二、各切片实证演练范围

### 1. Slice 1 · R13 周期双端离线并发补记（[LedgerRecurringSyncMerge.swift](../../prototype/Sources/LedgerRecurringSyncMerge.swift)）
- **对称与非对称去重（M1–M3）**：按 `(planID, scheduledDayKey)` 与确定性 UUIDv8 `occurrence.id` / `entry.id` 对齐去重，双端离线补记后只保留 1 条期次与 1 条托管流水，重算 `sequence` / `nextDueAt` / `pendingOccurrenceID`（严禁相加 `completedCount`），满足交换律、重合并幂等及多已授权账本 + v3 备份隔离恢复。
- **单调执行时间链与审计（M4）**：双端交错时间补记时选取满足 `LedgerRecurringDomain.validateGraph` 的单调非减 `postedAt` 链，审计记录双端执行时间与选定来源；不可调和逆序触发 `.nonMonotonic` 冲突隔离。
- **冲突隔离边界（M5–M9）**：覆盖外币执行汇率分歧（`.exchangeRate`）、语义修订或计划定义分歧（`.semanticRevision` / `.planDefinition`）、暂停跳期 vs 离线补记（`.skippedPeriods`）、同日开户截止影响不一致（`.openingCutoff`，覆盖支出与转账 4 类账户角色）以及删除墓碑阻断离线重放（`.deletedPlanReplay`，保留已解除托管的历史流水）。

### 2. Slice 2 · R06 付款组同步暂存与并发冲突（[LedgerSplitGroupSyncMerge.swift](../../prototype/Sources/LedgerSplitGroupSyncMerge.swift)）
- **半组乱序与缺成员暂存（S1）**：`LedgerSplitGroupSyncStaging` 在预期成员未到齐前仅将成员与关联退款/报销留存暂存区，确保核算账本、余额、统计与预算零写入；凑齐并经 `LedgerSplitGroup.validate`、`LedgerReimbursementAllocationSnapshot.validate` 与账本引用闭环校验后一次性原子释放，非法组拒绝释放。
- **并发修改与删除语义（S2–S8）**：
  - 共享字段（账本/日期/分类/备注/标签/预算与收支排除/地点）并发修改触发 `.sharedFieldDivergence` 冲突隔离，单侧修改可交换合并；
  - 一端删成员或整组 vs 另一端核销（退款/报销）触发 `.deleteVsSettlement` 冲突隔离；
  - 单侧删除锚点成员（`splitLineIndex == 0`）时将 `attachmentPaths` 移交新首成员并连续重排索引，剩 1 笔自动解组保留原 `id` 与附件；仅当全库（含组外独立流水）引用清零时才返回 `orphanedAttachmentPaths` 清理候选；
  - 双方独立新增退款并发合并后保留全部退款并正确重算 R03×R06 净额与超退收入；成员金额/优惠/账户/顺序分歧（`.memberDivergence`）与跨本搬迁 vs 原账本修改/退款（`.crossBookDivergence`）均隔离保留双方候选；落盘重开与 v3 备份恢复全绿。

### 3. Slice 3 · R05 报销凭证并发核销与余量冲突（[LedgerReimbursementSyncMerge.swift](../../prototype/Sources/LedgerReimbursementSyncMerge.swift)）
- **独立来源与偏好隔离（R1、R6）**：仅合并已确认的凭证事实、冻结 `reimbursementAllocationSnapshot` 与统计差额调整，不改写或同步两端本地 `BatchReimbursementAllocationPolicy`；支持互不相交来源（含 R06 组合子单混选普通支出）在等比例与 FIFO 等不同偏好下的可交换、幂等合并及 v3 备份恢复。
- **并发与闭环冲突隔离（R2–R5、R7）**：
  - 同源并发核销（超余量 `.eligibleRemainderExceeded`、未超余量 `.concurrentClaimOnSameSource`、留待报 vs 结清自付 `.remainderPolicyDivergence`）均隔离保留双方候选；
  - 源支出退款、改低原额或取消待报标记 vs 离线核销触发 `.sourceEligibleDivergence`；
  - 前置凭证撤销/改额 vs `priorReceiptIDs` 后续依赖触发 `.receiptDependencyConflict`，同凭证并发修改触发 `.receiptRevisionDivergence`；
  - 缺源支出、缺差额调整、坏快照或来源状态不一致半包触发 `.incompleteClaimClosure`，零写盘。

---

## 三、本机独立验收实测记录（全部在对应切片交回后执行）

### 1. 合成账本 Core 全量单测（`385fb46` 终态实测）
- **实测结果**：**146/146 通过，0 失败**（XCTest `13/13` + Swift Testing `133/133`，15 Suites；其中 Wave 3A 合成账本同步演练测试共计 **25 项**：R13 `M1–M9` 9 项 + R06 `S1–S8` 8 项 + R05 `R1–R7` 8 项）。

### 2. 专项回归、冒烟与双端编译门禁实测

| 门禁类别 | 覆盖脚本 / 检查项 | 最近实测节点 | 实测结果 |
|---|---|---|---|
| **周期专项（5 套）** | `verify-recurring-domain.sh`（122 项）、`verify-recurring-store.sh`（10 组专项）、`verify-recurring-rules-GA.sh`（62 项）、`verify-recurring-rules-store-GA.sh`（62 项）、`verify-recurring-metadata-GN-domain.sh`（27 项） | Slice 1 (`e0c03de`) | **5/5 全部通过**（退出码 0） |
| **R06 关联专项（6 套）** | `verify-grouped-claim-edit.sh`（200 项）、`verify-batch-boundaries.sh`（40 项）、`verify-book-move.sh`（184 项）、`verify-refund-book-move.sh`（72 项）、`verify-claims.sh`（120 项）、`verify-complete-local-backup.sh`（57 项） | Slice 2 (`01e8efb`) | **6/6 全部通过**（退出码 0） |
| **R05 关联专项（5 套）** | `verify-grouped-claim-edit.sh`（200 项）、`verify-claims.sh`（120 项）、`verify-preference-migration.sh`（32 项）、`verify-complete-local-backup.sh`（57 项）、`verify-statistics.sh`（65 项） | Slice 3 (`385fb46`) | **5/5 全部通过**（退出码 0） |
| **核心回归门禁** | `zsh prototype/scripts/run-core-regression.sh`（同日开户跨币、跨币转账 265 项、信用卡多币种 64 项、账户分组 146 项、首页退报开关隔离） | Slice 3 (`385fb46`) | **5/5 全部通过** |
| **iOS 本地存储冒烟** | `zsh ios-app/Verification/run-local-store-smoke.sh` | Slice 3 (`385fb46`) | **7/7 组通过** |
| **双端编译与格式** | `zsh prototype/scripts/build.sh`（Mac `.app` 当时基线，尚未纳入 Wave 3A 3 个 `*SyncMerge.swift`）、iOS 17 模拟器全源码 typecheck、`git diff --check prototype/` | Slice 3 (`385fb46`) | **全部通过**（`ApolloCost.app`、`IOS_TYPECHECK_PASS`、0 格式问题） |

> [!NOTE]
> **编译警告透明披露**：在以 macOS 13 为部署目标编译的独立专项脚本中，[LedgerSplitGroupSyncMerge.swift](../../prototype/Sources/LedgerSplitGroupSyncMerge.swift)（`:193,293,339`）与 [LedgerReimbursementSyncMerge.swift](../../prototype/Sources/LedgerReimbursementSyncMerge.swift)（`:250,310,327`）共 **6 处** `UUID <` 直接排序比较会输出面向 Swift 6 的错误级可用性警告（`Package.swift` 目标平台为 macOS 14+ / iOS 17+，全部脚本运行与退出码均为 `0`；P0 已排期修复）。

---

## 四、明确未做与暂未验证范围

以下事项在 Wave 3A **明确未实施、未验证**，不得视为已完成：

1. **真实同步通道与云端账号**：未接入 CloudKit / `CKSyncEngine`，未在真实 iCloud 账号、多台物理设备网络环境下进行端到端同步测试。
2. **真实用户账本与真机交互**：未接触真实个人账本数据；未开展真机 / 模拟器上的冲突选择 UI 交互、语音朗读及视觉点检。
3. **商业化与新范围**：未解锁 Wave 3B / P02（本地权益状态机、免费出口穿透测试、StoreKit 2 购买），未启动 iOS 1.0 IA 重塑编码，未启用 Phase 6 `✦` AI 助手。
4. **发布与基线说明**：`e0c03de`、`01e8efb`、`385fb46` 在 Slice 3 验收时仅固化于本地，后续已推至 `origin/main`（`0f36fea`）；尚未打包对外发布。

---

## 五、可复核入口

- **Core 全量单元测试（沙箱推荐参数）**：
  `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`
- **核心回归与 iOS 本地存储冒烟**：
  `zsh prototype/scripts/run-core-regression.sh`
  `zsh ios-app/Verification/run-local-store-smoke.sh`
- **Wave 3A 专项演练用例文件**：
  - [Wave3R13SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R13SyncMergeTests.swift)
  - [Wave3R06SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R06SyncMergeTests.swift)
  - [Wave3R05SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R05SyncMergeTests.swift)
- **Mac 应用构建与 iOS 17 Typecheck**：
  `zsh prototype/scripts/build.sh`；iOS 17 typecheck 需先将 [Package.swift](../../prototype/Package.swift) 中全部 Core 源文件（含 `LedgerImportDecision.swift`、`LedgerRecurringSyncMerge.swift`、`LedgerSplitGroupSyncMerge.swift`、`LedgerReimbursementSyncMerge.swift`）以 `-emit-module` 编译为 `ApolloCostCore.swiftmodule`，再对 `ios-app/ApolloCostiOS/**/*.swift` 附加 `-Xfrontend -disable-sandbox -I /tmp/ios-check -typecheck`。
