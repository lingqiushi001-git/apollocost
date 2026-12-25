---
title: ApolloCost 共同记账 / 共享账本（Shared Ledger）Zero-Decision 规格与实施计划
domain: product/apollocost
source_bot: antigravity
type: design-spec
status: 待验收
date: 2026-12-26
---

# ApolloCost 共同记账 / 共享账本（Shared Ledger）Zero-Decision 规格与实施计划

> [!IMPORTANT]
> **文档定位与基线声明**：本文档基于 `Apollo-Cost` `main` @ `e7e411a`（`ApolloCostCore` **Schema v45**，17 项核心财务规则 P01–P02、R01–R15 全量签收，P02 配置化会员体系与「我的」4 组 8 一级目录已收口）编写，完整固化用户于 **2026-12-26** 拍板的 6 项核心决策，作为后续 **Stage S1–S4** 实施的 Zero-Decision 唯一依据。
> - **平台红线**：未获用户主动开启 Mac 端前，**严禁修改、编译或打包任何 iOS 移动端以外的版本**（禁止运行 `prototype/scripts/build.sh` 或触碰 `Replica*.swift` / `LedgerViews.swift` / `ApolloCostApp.swift`）。
> - **本轮边界**：本文档定案后，仅在用户确认启动对应阶段时进入编码；`Stage S1` 零云账号依赖，可率先落地验证。

---

## 一、已锁定决策总表（6 项定案口径）

| 编号 | 决策主题 | 锁定口径（2026-12-26 拍板） | 架构与体验意义 |
| :--- | :--- | :--- | :--- |
| **D1** | **推进节奏与云底座** | **先核后云**：`Stage S1` 先完成 `ApolloCostCore` 纯值共享内核 + 合成多端离线演练 + 本地可演示交互原型；Phase 5 首期云底座锁定 **Apple CloudKit `CKShare`**（零自建服务器运维与备案负担，与个人 iCloud 私有同步一并推进）。 | 通过传输无关协议 `SharedLedgerTransport` 解耦 `ApolloCostCore` 与具体云通道，未来如需支持跨平台（安卓/Web 邀请）可平滑替换适配器。 |
| **D2** | **个人私有账户脱敏粒度** | **极致隐私 A**：个人私有账户（`LedgerAccount` 的 ID、卡名、银行名、余额、授信额度）**绝对不进入共享同步区**。其他成员仅见「由 XX 付款」（除非用户主动选择显式创建的共用资金池 `SharedPoolAccount`）。 | 从数据模型层杜绝因共同记账泄露个人全部存款与负债的风险。 |
| **D3** | **阶段一流水编辑权限** | **严格「谁记谁改」（单作者所有权）**：一阶段仅允许每笔普通流水的创建者（`createdByActorID == currentActorID`）编辑或删除该笔流水；所有者/管理员聚焦账本级治理（成员、分类、预算、共用池、归档/解散）。 | 与 CloudKit `CKShare` 协同度极高，大幅降低服务端细粒度写权限依赖与多成员互相改写冲突；同时保留 `revision` + `pendingConflicts` 冲突隔离队列，用于兜底**同一账号多设备离线并发编辑**及二阶段扩展。 |
| **D4** | **P02 商业化边界** | **口碑尝鲜方案 A**：受邀加入共享账本**无限免费**；免费用户可创建 **1 个共享账本（最多 2 人）**体验双人/夫妻记账；Pro 解锁**无限个共享账本 + 单账本最多 6 人**；预留远期 Family Tier。 | 严守 [LedgerMonetization.swift](../../prototype/Sources/LedgerMonetization.swift) 既有 8 条 `LedgerHardFreeInvariant` 硬免费红线；明确 **Pro 到期降级保护**：永不锁死历史只读浏览与 AA 结算，仅限制继续新增超额共享账本或扩招成员。 |
| **D5** | **本地存储隔离与 Schema 兼容** | 主文件 `ledger.json` **100% 保持 Schema v45 兼容不变**；共享账本数据、成员花名册、同步游标、冲突队列与本机私账映射独立存放于同目录 `shared-ledgers/` 子目录。 | 彻底隔离对既有 57 项 v3 完整本地备份恢复、偏好迁移 32 项与 5 套核心财务回归脚本的冲击。 |
| **D6** | **交付顺序** | **先出文档定案，再按 S1 → S2 → S3 → S4 分阶段实施**。 | 每阶段独立可验证、可回退，避免未定契约直接大面积改码。 |

---

## 二、两大核心场景与财务核算规则

### 2.1 单一共享底座 + 双场景模式（`SharedBookMode`）

避免拆出两套割裂账本，所有共享账本共用同一数据底座，仅通过 `mode` 切换交互侧重与默认规则：

| 维度 | 模式 A：家庭长期模式（`.family`） | 模式 B：出游 / 团建 / 合租专项（`.activity`） |
| :--- | :--- | :--- |
| **核心目标** | 夫妻/家人共同记录日常花销，实时查看共同预算进度与分类统计 | 多人轮流代付、按人灵活分摊、活动结束或按月一键清算 |
| **记账条默认心智** | 极简优先：与单人记账一致，自动写入 `createdByActorID` 与 `payerActorID` | 轻显 `付款人（默认本人）` + `分摊（默认全员均摊）` |
| **预算与统计重点** | 共同月/分类预算进度 + 成员支出占比卡 | 累计总花费 + 人均花费 + **每人应收/应付净额卡** |
| **AA 分摊与最小笔数清算** | 默认关闭（可在账本设置按需开启） | **默认开启**：一键生成最小转账路径并标记结清 |
| **共用资金池支持** | 可选：如「家庭共同小荷包 / 生活费卡」 | 可选：如「日本旅游公费池」 |

> [!CAUTION]
> **与既有 17 项核心财务规则的隔离红线**：
> 共享账本的 AA 分摊与结清必须使用本规格定义的独立结构（`SharedSplitAllocation` / `SharedEntryKind.settlement`），**严禁复用** R06 的 `LedgerEntry.splitGroupID`（单人多账户组合付款）或 R05 的 `LedgerEntry.isReimbursable`（公司报销核销），确保现有 197 项 Core 单测与财务核算语义零污染。

### 2.2 `Int64` 整数分 AA 分摊引擎规范

所有共享金额运算一律基于 `Int64` 最小货币单位（分，minor units），**严禁使用 `Double` / `Float` 参与金额计算或余数分配**。

1. **4 种分摊方式（`SharedSplitMode`）**：
   - `.equalAll`：**全员均摊**（覆盖参与分摊时的全部活跃成员 `.active`）。
   - `.equalSelected(actorIDs: [String])`：**指定成员均摊**（至少 1 名有效成员，去重后按 `actorID` 字典序排列）。
   - `.weighted(shares: [SharedMemberShare])`：**按权重/份数**（`weight: Int`，必须 `> 0`，例如大人 `2`、小孩 `1` 以避免小数权重）。
   - `.exactAmounts(items: [SharedExactAllocation])`：**按精确金额指定**（每项 `amountMinor >= 0`，校验 $\sum \text{amountMinor} \equiv \text{netAmountMinor}$）。
2. **余数零误差分配规则（最大余数法 + 确定性平局裁决）**：
   - 设待分摊净额为 `totalMinor: Int64`（`>= 0`），总权重为 $W = \sum w_i$（均摊时每名参与者 $w_i = 1$）。
   - 先算基础整数商 $q_i = \lfloor \text{totalMinor} \times w_i / W \rfloor$（中间乘法使用 `Int128` 替代或溢出安全 `Decimal` 计算，避免超大金额 `Int64` 乘法溢出），以及余数 $r_i = (\text{totalMinor} \times w_i) \bmod W$。
   - 待分配尾差 $R = \text{totalMinor} - \sum q_i$（满足 $0 \le R < n$）。
   - 将参与者按 `(remainder DESC, actorID ASC)` 确定性全序排序，前 $R$ 名各加 `1` 分。
   - **恒等不变量**：任意合法分摊结果必须满足 $\sum \text{allocatedMinor}_i \equiv \text{totalMinor}$，且分摊详情 UI 明确标注「余数已按确定性规则分配（±¥0.01）」。

### 2.3 最小转账路径化简算法（Debt Simplification）

1. **成员净额公式**（同一账本基准币种下，按 `Int64` 分计算）：
   $$\text{netMinor}(m) = \text{paidMinor}(m) - \text{owedMinor}(m) + \text{settlementSentMinor}(m) - \text{settlementReceivedMinor}(m)$$
   - `paidMinor(m)`：成员 $m$ 作为 `payerActorID` 支付的全部有效支出（`.expense`）金额之和；**不含**由共用资金池（`sharedPoolID != nil`）支付的支出。
   - `owedMinor(m)`：成员 $m$ 在全部有效支出分摊明细中应承担的 `allocatedMinor` 之和（含公费池支出按需分摊或标记不计个人 AA 的规则；默认公费池支出若参与均摊则只冲减公费池余额而不产生个人垫付债权）。
   - `settlementSentMinor(m)`：成员 $m$ 作为付款方（`fromActorID`）已登记的 `.settlement` 结清金额。
   - `settlementReceivedMinor(m)`：成员 $m$ 作为收款方（`toActorID`）已登记的 `.settlement` 结清金额。
   - 正数 `netMinor(m) > 0` 表示**应收（债权人）**；负数 `netMinor(m) < 0` 表示**应付（债务人）**。
   - **零和校验**：无共用池未分配余额时，全员 $\sum \text{netMinor}(m) \equiv 0$。
2. **双向贪心匹配与确定性输出**：
   - 将 `netMinor > 0` 放入债权队列 `creditors`，按 `(amount DESC, actorID ASC)` 排序；
   - 将 `netMinor < 0`（取绝对值）放入债务队列 `debtors`，按 `(amount DESC, actorID ASC)` 排序；
   - 每轮取队首债权人 $c$ 与债务人 $d$，生成转账建议 `(from: d.actorID, to: c.actorID, amountMinor: min(c.amount, d.amount))`，双方余额同减，归零者出队，直至队列清空；
   - 最多生成 $N - 1$ 笔转账（$N$ 为非零净额成员数），结果完全确定、幂等、可复现。

### 2.4 `settlement` 结清记录语义

- 登记结清生成 `SharedEntryKind.settlement` 记录（包含 `fromActorID`、`toActorID`、`amountMinor`、`currencyCode`、`date`）。
- **统计与预算隔离**：`.settlement` **严禁计入**共享账本的支出统计、收入统计或预算消耗；仅参与冲抵两人应收/应付净额。
- **双端独立私账映射**：付款方 $A$ 与收款方 $B$ 可各自独立通过 `LocalSharedAccountLink` 将该笔结清记录绑定至本人本机私有账户（例如 $A$ 绑定微信钱包扣减余额，$B$ 绑定招行储蓄卡增加余额），互不可见对方账户信息。

---

## 三、三层隐私隔离架构与精确数据模型契约（Stage S1 Core 接口）

### 3.1 共享区 vs 本机私有区隔离架构

```text
┌───────────────────────────── 共享账本同步区（成员可见 / CloudKit Shared DB） ─────────────────────────┐
│  SharedLedgerBook（元数据 / 模式 / 成员上限 / 修订版本号）                                             │
│  SharedLedgerMember（actorID / 昵称快照 / 头像标识 / 角色 / 活跃或退出墓碑状态）                      │
│  SharedPoolAccount（仅限显式创建的“共用资金池”，余额仅由本账本流水算得）                               │
│  SharedLedgerEntry（金额 / 币种 / 分类 / 备注 / createdByActorID / payerActorID / AA分摊 / revision） │
└──────────────────────────────────────────────┬───────────────────────────────────────────────────────┘
                                               │ 仅以 (sharedBookID, sharedEntryID) 单向本机关联，绝不上云
┌───────────────────────────── 本机私有区（仅本人设备可见，绝不共享） ───────────────────────────────────┐
│  LocalSharedAccountLink: (sharedBookID, sharedEntryID) ──▶ personalAccountID (LedgerAccount.id)      │
│  个人主账本 ledger.json（Schema v45 保持不变）—— 私有账户余额、卡名、授信额度 100% 留存本机            │
└──────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

### 3.2 本地独立目录结构（`shared-ledgers/`，零侵入 `ledger.json`）

与主文件 `ledger.json` 同级新建 `shared-ledgers/` 目录：

```text
<AppData>/
├── ledger.json                        # Schema v45 保持 100% 不变
├── ledger.preferences.json            # 本地偏好（不变）
└── shared-ledgers/
    ├── index.json                     # 已加入/创建的共享账本摘要索引 + currentLocalActorID
    ├── local-links.json               # 仅本机保存：sharedEntryID -> personalAccountID 映射表
    └── <sharedBookID>/
        ├── state.json                 # SharedLedgerStateSnapshot（元数据/成员/分类/预算/资金池/流水）
        ├── sync-cursor.json           # 同步游标、baseSnapshots（三路合并基准）与待上传队列
        └── conflicts.json             # 待核对冲突隔离队列 [SharedEntryConflict]
```

**原子写入与备份隔离**：
- 所有 `shared-ledgers/` JSON 写入沿用临时文件写入 + `fsync` + 原子重命名（`rename`）语义，文件权限遵循 iOS `completeUntilFirstUserAuthentication`。
- **v3 完整本地备份边界**：现有 `verify-complete-local-backup.sh` 57 项门禁保持 100% 不变；后续如需支持共享账本导出留档，仅可附加为**只读审计快照**，恢复至恢复副本后强制锁定只读且**永不自动向 CloudKit 重放旧状态**。
- **统计页与资产页隔离**：
  - 共享账本统计页**自动隐藏个人全局净资产趋势卡**；仅汇总本账本内流水（若存在共用资金池，仅显示该资金池余额走势）。
  - 个人资产页（`AssetsView`）净资产汇总**严禁混入**共享资金池；若用户加入了含共用资金池的共享账本，在底部独立分组「共用资金池（不计入个人净资产）」展示。

### 3.3 Core 纯值 Swift 数据契约（`ApolloCostCore`，**严禁 `import CloudKit`**）

以下类型作为 Stage S1 新增文件的精确契约：

```swift
public enum SharedBookMode: String, Codable, CaseIterable, Sendable {
    case family     // 家庭长期记账
    case activity   // 出游搭子 / 团建 / 合租专项 AA
}

public enum SharedBookRole: String, Codable, CaseIterable, Sendable {
    case owner      // 所有者：治理/邀请/解散/转让
    case admin      // 管理员：治理分类/预算/共用池/邀人/移出普通成员
    case member     // 普通成员：记账、仅改删本人创建流水（阶段一）
    case viewer     // 只读成员：仅查看与导出
}

public enum SharedMemberStatus: String, Codable, Sendable {
    case active     // 活跃成员
    case left       // 主动退出（保留墓碑快照）
    case removed    // 被移出（保留墓碑快照）
}

public struct SharedLedgerMember: Codable, Identifiable, Equatable, Sendable {
    public var id: String { actorID }
    public let actorID: String
    public var displayNameSnapshot: String
    public var avatarTokenSnapshot: String?
    public var role: SharedBookRole
    public var status: SharedMemberStatus
    public var joinedAt: Date
    public var leftAt: Date?
}

public struct SharedPoolAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public var name: String
    public var currencyCode: String
    public var openingBalanceMinor: Int64
    public var isArchived: Bool
    public var createdAt: Date
    public var updatedAt: Date
}

public enum SharedEntryKind: String, Codable, CaseIterable, Sendable {
    case expense      // 支出
    case income       // 收入（如公费池充值/退款收入）
    case poolTransfer // 公费池互转/注资
    case settlement   // AA 结清转账（不计入支出统计与预算）
}

public enum SharedSplitMode: Codable, Equatable, Sendable {
    case equalAll
    case equalSelected(actorIDs: [String])
    case weighted(shares: [SharedMemberShare])
    case exactAmounts(items: [SharedExactAllocation])
}

public struct SharedMemberShare: Codable, Equatable, Sendable {
    public let actorID: String
    public let weight: Int // 必须 > 0
}

public struct SharedExactAllocation: Codable, Equatable, Sendable {
    public let actorID: String
    public let amountMinor: Int64 // 必须 >= 0
}

public struct SharedSplitAllocation: Codable, Equatable, Sendable {
    public let actorID: String
    public let amountMinor: Int64
}

/// 共享同步区核心流水：严禁包含任何个人私有 LedgerAccount ID、卡名或余额字段
public struct SharedLedgerEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public var kind: SharedEntryKind
    public var amountMinor: Int64
    public var currencyCode: String
    public var exchangeRateToBookBase: String?
    public var baseAmountMinor: Int64
    public var date: Date
    public var categoryID: UUID?
    public var categoryName: String
    public var note: String

    // 审计与单作者所有权（D3：阶段一仅 createdByActorID 本人可改删）
    public let createdByActorID: String
    public var lastModifiedByActorID: String
    public var revision: Int64
    public var fieldModifiedAt: [String: Date]
    public var isDeleted: Bool

    // 付款人与共用资金池（极致隐私 D2：无任何个人私有 accountID）
    public var payerActorID: String?
    public var sharedPoolID: UUID?
    public var settlementFromActorID: String?
    public var settlementToActorID: String?

    // AA 分摊快照（非复用 R06 splitGroupID）
    public var splitMode: SharedSplitMode?
    public var splitAllocations: [SharedSplitAllocation]

    public var createdAt: Date
    public var updatedAt: Date
}

/// 仅本机私有存储：绝不上云、绝不对其他成员可见
public struct LocalSharedAccountLink: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID { sharedEntryID }
    public let sharedBookID: UUID
    public let sharedEntryID: UUID
    public let personalAccountID: UUID
    public let updatedAt: Date
}

public enum SharedConflictReason: String, Codable, Sendable {
    case sameFieldAmountOrSplit
    case editVsDelete
    case unauthorizedLateWrite
    case poolReferenceInvalid
}

public struct SharedEntryConflict: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public let entryID: UUID
    public let reason: SharedConflictReason
    public let baseSnapshot: SharedLedgerEntry?
    public let localVersion: SharedLedgerEntry
    public let remoteVersion: SharedLedgerEntry
    public let detectedAt: Date
}

public enum SharedConflictResolution: String, Codable, Sendable {
    case keepLocal
    case acceptRemote
    case keepBothAsCopy
}

/// 传输无关同步协议：S1 使用合成内存/本地模拟实现，S2 接入 CloudKit CKShare
public protocol SharedLedgerTransport: Sendable {
    func createShareInvitation(for bookID: UUID) async throws -> String
    func joinShare(invitationToken: String, memberName: String) async throws -> SharedLedgerBook
    func fetchDelta(bookID: UUID, cursor: String?) async throws -> SharedLedgerDelta
    func pushLocalChanges(bookID: UUID, entries: [SharedLedgerEntry], expectedRevisions: [UUID: Int64]) async throws -> SharedLedgerPushResult
    func updateMemberRole(bookID: UUID, actorID: String, role: SharedBookRole) async throws
    func removeMember(bookID: UUID, actorID: String) async throws
}
```

---

## 四、四级 RBAC 权限矩阵、阶段一「谁记谁改」与成员生命周期

### 4.1 权限矩阵（`SharedLedgerPermissionEvaluator`）

| 操作能力 | `owner` | `admin` | `member` | `viewer` | 阶段一备注 |
| :--- | :---: | :---: | :---: | :---: | :--- |
| 查看流水、统计、预算、AA 结算单、导出 Excel/小票 | ✅ | ✅ | ✅ | ✅ | — |
| 新增流水（支出 / 收入 / 公费池互转 / 结清） | ✅ | ✅ | ✅ | ❌ | 须为 `.active` 成员 |
| **编辑 / 删除本人创建的流水**（`createdByActorID == actorID`） | ✅ | ✅ | ✅ | ❌ | 阶段一核心规则 |
| **编辑 / 删除他人创建的流水** | ❌* | ❌* | ❌* | ❌ | **D3 锁定**：阶段一全员严格「谁记谁改」；模型预留 `allowCrossMemberEdit` 供阶段二评估 |
| 维护共享分类、标签、共同预算、共用资金池 | ✅ | ✅ | ❌ | ❌ | — |
| 邀请新成员 / 移出普通或只读成员 | ✅ | ✅ | ❌ | ❌ | 仍受 P02 单账本人数上限约束 |
| 任命/撤销管理员、移出管理员、切换共享模式 | ✅ | ❌ | ❌ | ❌ | — |
| 归档 / 解散共享账本 / 转让所有权 | ✅ | ❌ | ❌ | ❌ | — |

> *说明：阶段一「谁记谁改」在减少误改纠纷的同时，也使 `CKShare` 场景下无需依赖复杂自定义服务端鉴权规则即可保证数据归属清晰；若未来成员被移出且其历史流水有明显录错，所有者可通过「作废冲销备注」或待二阶段开启管理员治理开关处理。*

### 4.2 衔接现有控制器钩子

- 现有 [AppLedgerController.swift](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift#L217) `canWrite(bookID:)` 继续服务本地个人账本；
- 为共享账本新增纯函数评估器 `SharedLedgerPermissionEvaluator`：
  - `canCreateEntry(actor:member:book:) -> Bool`
  - `canEditEntry(actor:member:entry:book:) -> Bool`（阶段一严格校验 `member.status == .active && member.role != .viewer && entry.createdByActorID == actor.actorID && !book.isArchived`）
  - `canDeleteEntry(actor:member:entry:book:) -> Bool`
  - `canManageBookSettings(actor:member:book:) -> Bool`
  - `canManageMembers(actor:member:target:book:) -> Bool`

### 4.3 成员退出、移出与历史署名保留

1. **Tombstone 墓碑快照**：成员主动退出或被移出时**禁止物理删除记录**；仅将 `status` 更新为 `.left` / `.removed`，写入 `leftAt`，永久冻结 `displayNameSnapshot` 与 `avatarTokenSnapshot`。
2. **历史不断链**：所有由其创建或代付的历史流水继续保留 `createdByActorID` / `payerActorID`，UI 显示 `昵称（已退出）`，分类统计与历史 AA 分摊结果不变。
3. **未结清余额移出拦截**：在 `.activity` 模式下，若待移出成员 `abs(netMinor) > 0`，界面强制提示「该成员尚有 ¥XX 未结清」，阻断直接移出（需先登记结清，或由所有者二次确认「保留未结清记录并移出」）。
4. **被移出成员本机体验**：云端权限回收后，其设备上的该账本自动切换为 **「已退出 · 本地历史只读快照」**，允许浏览、导出 Excel 或从本机移除，杜绝数据无声消失。

---

## 五、并发合并、冲突隔离与离线演练策略（继承 Wave 3A）

严格沿用 [WAVE3A_VERIFICATION.md](./WAVE3A_VERIFICATION.md) 的四条核心不变量：**可交换（Commutative）、幂等（Idempotent）、永不静默覆盖财务金额、非法半包零写盘**。

1. **阶段一并发冲突来源**（虽然不同成员互不改同一笔，仍需兜底以下 4 类场景）：
   - **同账号多设备离线并发编辑**：同一位用户用 iPhone 和 iPad 离线修改自己创建的同一笔账单；
   - **删除 vs 编辑**：一端离线修改某笔自己账单，另一端删掉该笔；
   - **迟到写入拒收**：成员已被降级为 `viewer` 或被移出后，离线队列迟到上报的新增/修改；
   - **配置类并发**：`owner` 与 `admin` 同时新增不同分类或修改同一月度预算。
2. **三档合并策略**：
   - **非财务字段不同侧修改**（如备注 vs 分类）→ 基于 `baseSnapshot` 执行字段级三路自动合并，并保留双方编辑时间审计。
   - **核心财务字段同侧冲突**（`amountMinor`、`currencyCode`、`baseAmountMinor`、`payerActorID`、`splitMode`、`splitAllocations`、`date`）或 **编辑 vs 删除** → 严禁 LWW 静默覆盖，写入 `conflicts.json` 隔离队列；首页顶部弹出清瓷提示条「有 N 笔账单存在编辑冲突，点击核对」，提供并排对比与三选一处置：`保留我的` / `采用对方` / `另存为两笔`。
   - **被降级/移出成员迟到写入** → 以 `unauthorizedLateWrite` 隔离并提示用户，不污染主账本历史。

---

## 六、iOS 1.0 最小侵入交互与清瓷视觉契约（对齐 `DESIGN.md`）

严格维持 [IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md) 与 [DESIGN.md](./DESIGN.md) 的「清瓷液态玻璃」审美体系，**严禁在「我的」新增任何一级目录（保持 4 组 8 一级）**。

| 现有页面 | 最小侵入接入点 |
| :--- | :--- |
| **账本切换弹窗**（`LedgerBookPicker`） | 拆分为「我的账本」「共享账本」两个 Section；共享账本右侧轻标成员数（如 `2人`）；底部提供「新建共享账本」与「加入共享账本」。 |
| **账本首页**（`LedgerHomeView`） | ① 顶栏账本名旁叠放小型成员头像（点按直达成员管理）；② 有未解决冲突时复用 `PlanDueBanners` 样式弹出核对横幅；③ `.activity` 模式摘要卡下方轻展示「AA 结算速览卡」；④ 账单行副标题轻显付款人/分摊摘要（如 `我付 · AA ¥85`）；⑤ 只读成员自动隐藏悬浮 `+` 与左滑写操作；非本人创建的流水左滑隐藏「编辑/删除」。 |
| **速记工作台**（`QuickRecordSheet`） | 仅当前为共享账本时展示：① 账户选择清晰分栏为「共用资金池（共享可见）」「我的私账（仅本机扣款、对外隐藏）」「不记入我账户（他人代付）」；② `.activity` 模式选项条新增「付款人」「分摊方式」胶囊，点击拉起清瓷半高分摊配平抽屉。 |
| **统计页**（`StatsView`） | 共享账本自动屏蔽个人全局净资产趋势卡；新增可排序「成员支出分布」模块卡；筛选抽屉新增「按记账人/付款人」筛选。 |
| **资产页**（`AssetsView`） | 个人净资产保持纯净零污染；若存在共用资金池，在底部以独立分组「共用资金池（不计入个人净资产）」展示。 |
| **我的 → 账本设置 → 账本管理** | 点进共享账本进入管理页：模式切换（仅 owner）、成员列表与邀请、角色调整与移出（红化 + `.confirmationDialog`）、共用资金池管理、退出/解散账本。 |

**清瓷视觉核查红线**：
- 分段切换一律复用 `StatisticsChoicePicker`（维持全站 `.pickerStyle(.segmented)` 0 残留）；
- 严禁卡片嵌套卡片（`nested-cards`）；
- 所有不可逆操作（移出成员、退出账本、解散账本、删除自己流水）统一使用 `theme.destructive` 警示红 + `.confirmationDialog` 二次确认；
- 隐私遮罩开启时，AA 净额、共用资金池余额与成员支出小计一律显示 `••••`，VoiceOver 播报「已隐藏」。

---

## 七、P02 商业化联动规格（对齐 `LedgerMonetization.swift`）

1. **新增枚举与配置项**：
   - 在 `LedgerProFeature` 新增 `.sharedLedgers`（中文标题：「共同记账与共享账本」）；
   - 在 `LedgerMonetizationConfig` 新增共享额度参数（支持未来远端配置热调整，默认值按 D4 锁定）：
     - `freeCreatedSharedBooksLimit = 1`
     - `freeSharedBookMaxMembers = 2`
     - `proSharedBookMaxMembers = 6`
     - `familyTierReservedMaxMembers = 20`（远期预留，首期不售卖）
   - `LedgerHardFreeInvariant` 8 条硬免费红线 **100% 保持不动**。
2. **受邀零门槛与软墙触发时机**：
   - 任何免费用户**受邀加入**共享账本（记账、查看、AA 结算）一律放行；
   - 仅当免费用户尝试创建 **第 2 个**共享账本，或试图向自己创建的共享账本邀请 **第 3 位**活跃成员时，触发上下文清瓷软付费墙（ProPaywallView）。
3. **Pro 到期降级保护**：
   - 绝对禁止因 Pro 到期锁定、删除或隐藏已有共享账本与历史流水；
   - 到期后保留全部历史只读浏览、结算与本人已有账本的基本记账能力，仅禁止新增超额共享账本或扩招成员。

---

## 八、Zero-Decision 分阶段实施路线、文件白名单与验收门禁

### 8.1 Stage S1：`ApolloCostCore` 纯值共享内核与合成离线演练（零云依赖，建议下一冲刺启动）

**精确文件白名单**：
- 修改：`prototype/Package.swift`（仅向 `ApolloCostCore.sources` 注册以下新增文件）
- 修改：`prototype/Sources/LedgerMonetization.swift`（新增 `.sharedLedgers` 与共享额度配置/评估辅助）
- 新增：`prototype/Sources/SharedLedgerModels.swift`（第 3.3 节全部纯值模型、`SharedLedgerTransport` 协议）
- 新增：`prototype/Sources/SharedLedgerPermissions.swift`（4 级 RBAC + 阶段一「谁记谁改」评估器）
- 新增：`prototype/Sources/SharedLedgerSettlement.swift`（4 种 AA 分摊 + 最大余数法 + 最小转账路径化简）
- 新增：`prototype/Sources/SharedLedgerSyncMerge.swift`（三路字段合并 + 冲突隔离 + 迟到写入拦截）
- 新增：`prototype/Sources/SharedLedgerLocalStore.swift`（`shared-ledgers/` 独立目录原子持久化与 `LocalSharedAccountLink` 映射）
- 新增：`prototype/Tests/ApolloCostCoreTests/SharedLedgerCoreTests.swift`（覆盖以下 M/P/A/C/E 五类断言）

**验收断言清单（≥ 40 项纯值合成单测）**：
- **M · 模型与隐私隔离**：验证 `SharedLedgerEntry` 编码 JSON 零出现个人账户 ID/余额字段；验证 `shared-ledgers/` 读写完全不触碰 `ledger.json`（Schema v45 字节不变）。
- **P · 权限与「谁记谁改」**：覆盖 4 角色 × 7 操作矩阵；验证阶段一 `owner`/`admin`/`member` 均不可编辑或删除他人创建的流水；验证 `viewer` 全写操作被拒；验证移出/退出后墓碑快照与历史署名保留；验证 `.activity` 未结清移出拦截。
- **A · AA 精度与最小转账路径**：覆盖 4 种分摊模式；覆盖 `¥100.00 / 3`、`¥0.01 / 3`、超大金额防溢出等边界（恒等零误差）；覆盖 2/3/5/8 人闭环债务化简与 `.settlement` 不计入支出/预算断言。
- **C · 离线合并与冲突隔离**：复刻 Wave 3A——验证可交换性、幂等性、同账号双设备不同字段自动三路合并、同字段财务冲突隔离、`editVsDelete` 隔离、迟到写入拒收及三选一解决流。
- **E · P02 配额与降级保护**：验证免费创建 1 本/2 人上限放行与第 2 本/第 3 人拦截；验证受邀加入零门槛；验证 Pro 6 人上限与到期不锁历史。

### 8.2 Stage S2：Apple CloudKit `CKShare` 传输层适配（Phase 5，待付费 Apple 开发者账号就绪）
- 在 `ios-app/ApolloCostiOS/Sync/` 新增 `CloudKitSharedLedgerTransport.swift` 实现 `SharedLedgerTransport` 协议；
- 映射 `SharedLedgerBook` ↔ `CKRecordZone` + `CKShare`，处理邀请链接接受、静默推送拉取增量、以及 `CKError.serverRecordChanged` 转交 `SharedLedgerSyncMerge`。
- **绝对不将 CloudKit 引入 `ApolloCostCore`**。

### 8.3 Stage S3：iOS 1.0 清瓷 UI 接入与本地双人模拟演示
- 涉及文件：`LedgerHomeView.swift`、`QuickRecordSheet.swift`、`StatsView.swift`、`AssetsView.swift`、`SettingsView.swift`、`AppLedgerController.swift`，以及新增 `SharedLedgerViews/`（成员管理、AA 分摊抽屉、AA 结算单、冲突核对抽屉）；
- 提供 `#if DEBUG` 本机双人视角切换工具，在专用预览模拟器 **`Apollo Cost`（UDID `A37017A6-305D-48E4-A626-354FB8D8ABC6`）** 完成浅/深色、隐私遮罩、AX 超大字号与全链路实屏验收。

### 8.4 Stage S4：多 Apple ID 真机联调与商业化灰度
- 在 ≥ 2 台物理 iOS 设备（不同 Apple ID）上验证 `CKShare` 邀请、断网并发编辑、权限回收只读降级与 Pro 额度提示；
- 补充真机端到端验收记录后方可开启对外发布。

### 8.5 常规纯 iOS/Core 本地回归门禁（零触碰 Mac 端与 `build.sh`）
1. `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`
2. `zsh prototype/scripts/run-core-regression.sh`（前 4 套直接运行，第 5 套按隔离适配执行）
3. `zsh prototype/scripts/verify-preference-migration.sh`
4. `zsh prototype/scripts/verify-complete-local-backup.sh`
5. `zsh ios-app/Verification/run-local-store-smoke.sh`
6. iOS 17 模拟器全源码 `swiftc -typecheck`
7. `plutil -lint` 与 `git diff --check`
