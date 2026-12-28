---
title: ApolloCost 共同记账 / 共享账本（Shared Ledger）v3.0 审计收口与一期 MVP 闭环规格
domain: product/apollocost
source_bot: antigravity
type: design-spec
status: 一期上线标准整改收口
date: 2026-12-28
---

# ApolloCost 共同记账 / 共享账本（Shared Ledger）v3.0 审计收口与一期 MVP 闭环规格

> [!IMPORTANT]
> **文档定位与基线声明**：本文档基于 2026-12-27 独立对抗性深度审计结论与产品负责人拍板（**1C / 2A / 3A / 4B / 5A** 全量同意）升级为 **v3.0 最终定案**。
> - **平台红线**：未获用户主动开启 Mac 端前，**严禁修改、编译或打包任何 iOS 移动端以外的版本**（禁止运行 `prototype/scripts/build.sh` 或触碰 `Replica*.swift` / `LedgerViews.swift` / `ApolloCostApp.swift`）。
> - **存储红线**：主本地账本 `ledger.json` **100% 保持 Schema v45 兼容不变**；共享账本数据、成员花名册、审计日志、冲突队列、本机镜像中介表与待认领回执独立存放于 `shared-ledgers/` 子目录。
> - **目录守卫**：严守 **「我的」4 组 8 一级目录零新增**。

---

## 一、v3.0 拍板总表（审计收口 5 项核心决策）

| 编号 | 决策主题 | v3.0 最终锁定口径（2026-12-27 拍板） |
| :--- | :--- | :--- |
| **1C** | **付款人权责与代记** | 对已加入的实名成员坚持 **「支付人 = 记账人」**（不联动/不篡改他人私账）；同时允许添加免装 App 的 **离线托管成员（`identityKind = .guest`）**，总务/管理员可代记付款与分摊，同伴装 App 入本后一键认领（`claimGuestMember`）无缝接管历史账目。登记结清（`.settlement`）仅相关方（收/付方）或管理员可操作。 |
| **2A** | **家庭共享极简透明** | 家庭共享账本收敛为 **「所有者/管理员 vs 普通成员」2 档操作层级**，取消「账户 × 成员」4 档 RBAC 矩阵与假隐藏 `none` 账户（因 CloudKit `CKShare` 单 Zone 无服务端行级 ACL）；放入家庭共享账本的账户**全员可见、成员可记并改删本人、管理员可管理**；私密资金留在个人账本或另建共享本。底层模型统一收敛为 `SharedPoolAccount(defaultMemberPermission, memberPermissions)` 单一原语。 |
| **3A** | **AA 私账彻底脱敏与镜像边界** | **一期彻底移除 AA 私账 3 档披露与 `nameAndLiveBalance` 实时余额同步**（消除差分侧信道泄密、换机僵尸公开与粘滞泄露），付款人永远仅显示 **「由 XX 付款」**。本人端通过 `shared-ledgers/local-links.json` 升级后的 `LocalSharedAccountLink`（增持 `personalBookID / personalRecordID / syncedAmountMinor / syncedKind / isDetached`）+ 幂等调和环联动个人 `LedgerStore`（不改 Schema v45）；他人退余款在本机落地 **待认领回执（`SharedPendingRefundClaim`）** 由本人选卡入账，绝不代写他人私账。 |
| **4B** | **P02 有效核销额度与降级真值表** | Free 限 1 本 AA 改为 **「有效核销额度」**：未邀真实成员（`< 2`）且有效流水 `< 5` 笔且未结清/归档的草稿本，删除时 **100% 退还额度**；一旦触发真实使用则写入 `consumedLifetimeGroupAAIDs` 永久核销。Free 单本 AA 活跃成员上限放宽至 **6 人**（Pro 为 **12 人**）。积分兑换的限时体验卡（`promotionalPro`）不可用于创建家庭共享账本。客户端离线 FNV-1a 兑换码校验仅限 `#if DEBUG`。 |
| **5A** | **单本单币种与一期范围瘦身** | 共享账本创建时锁定 `baseCurrencyCode`（独立 `SharedLedgerCurrency` 支持 `CNY / USD / HKD / GBP / EUR / JPY / KRW`，其中 `JPY/KRW` 0 位小数，**不触碰主 App `LedgerRateValidation.codes`**）；共享池强制同币种。一期统一清瓷标准列表（延后双侧时间轴）、取消预算周期创建锁死、公费池退余款收敛为 **2 档（按出资多退少补·水桶削峰 / 手动指定）**、隐藏单机冲突 UI 与首页顶栏审计时钟（详情底展示创建/修改留痕，完整变动记录收口至设置二级页）。 |

---

## 二、账本类型、账户归属与权限模型对照

| 维度 | 日常账本（`.personal`） | 家庭共享（`.familyShared`） | AA 共享（`.groupAA`） |
| :--- | :--- | :--- | :--- |
| **默认预算方式** | 个人既有周期预算 | `月度预算`（可选留空，可随时修改周期/金额） | `活动预算`（可选留空，可随时修改周期/金额） |
| **账户归属与币种** | 个人资产池（自由共用，多币种） | 家庭共用账户单归属本账本，与账本同币种 | 公费池单归属本账本（禁非零期初余额），与账本同币种 |
| **账户/余额可见性** | 仅本人可见 | 放入即全员可见（私密资金留个人账本） | 公费池全员透明；个人私账永远仅显示「由 XX 付款」 |
| **流水编辑/删除权** | 仅本人 | 共享账户流水：`record` 仅改删本人，`edit`（管理员）可管理；私卡代付仅本人 | 个人私账流水**永远仅记账人本人**（离线 Guest 认领前归创建者/管理员）；`.settlement` / `.poolRefund` **不可编辑，仅可撤销软删** |
| **成员上限（P02）** | 不限 | 仅付费/买断 Pro 可创建（体验卡不可建），Pro 上限 12 人 | Free 限 1 本有效核销本（上限 6 人）；Pro 无限本（上限 12 人）；受邀永久免费 |

---

## 三、核心核算不变量与两阶段零和清账

1. **货币精度（`SharedLedgerCurrency`）**：全整数最小单位（`Int64`）运算；`CNY/USD/HKD/GBP/EUR` 为 2 位小数，`JPY/KRW` 为 0 位小数。严禁 `Double`/`Float` 参与分摊与退余款。
2. **公费池与成员净额零和守恒**：
   - AA 公费池**禁止无主非零期初余额**（统一经 `.poolTransfer` 注资记账归属出资人）。
   - 入公费池的 `.income`（退款/返现）按 `splitAllocations`（若空则按活跃非 `.viewer` 成员均分）冲减成员应摊额，杜绝无主资金导致退余款后全员变负净额锁死退群。
   - **恒等式**：$\sum_m \text{netMinor}(m) \equiv \sum_{p \in \text{publicPools}} \text{poolBalance}(p)$；当公费池余额归零时，严格满足 $\sum_m \text{netMinor}(m) == 0$。
3. **两阶段清账流程**：
   - **第 1 步（处理公费池）**：余款 `> 0` 时按「按出资多退少补（水桶削峰法，优先拉平最高净注资者且不反向造债）」或「手动指定金额」退回；余额 `< 0`（透支）时提示先指定成员补足公费池。
   - **第 2 步（成员间最小转账路径）**：对公费池结平后的零和成员净额运行贪心最大债权/债务匹配，输出最多 $N-1$ 笔转账。
4. **预算口径与溢出守卫**：
   - 仅计 `.expense`，严格排除 `.poolTransfer / .poolRefund / .settlement`。
   - `dividingFullWidth` 前强判 `product.high >= UInt64(budgetMinor)`，防止超大支出/极小预算崩溃。
   - AA 人均参考分母严格排除 `.viewer`。
5. **双边镜像与待认领回执**：
   - 个人侧使用 `LedgerStore` 现有公开 API 写入标记 `excludeFromIncomeExpense = true` & `excludeFromBudget = true` 的资金划拨记录（或按普通支出记私账消费），仅存于 `shared-ledgers/local-links.json` 维护 `personalRecordID` 关联，**零修改 Schema v45**。
   - 删除顺序强制：**先原子写盘 `state.json` 成功，再联动删除/清理个人镜像与 `local-links.json`**。

---

## 四、P02 商业化门禁与 Pro 到期动作真值表

| 操作动作 | Free（限 1 本有效 AA） | Pro 到期后（存量家庭 / 超额 AA） | 受邀普通成员 |
| :--- | :---: | :---: | :---: |
| 只读浏览 / 统计 / 搜索 / 变动记录 | ✅ 允许 | ✅ 永久允许 | ✅ 永久允许 |
| 清账结算 / 公费池退余款 | ✅ 允许 | ✅ 永久允许 | ✅ 永久允许 |
| 归档账本 / 移出成员 / 主动退出 | ✅ 允许 | ✅ 永久允许 | ✅ 永久允许 |
| 存量活跃账本继续记账 / 改删本人流水 | ✅ 允许 | ✅ 温和允许（不绑架数据） | ✅ 允许 |
| 新建共享账本（第 2 本 AA / 家庭共享） | ❌ 拦截（弹升级提示） | ❌ 拦截 | 受邀免费加入 |
| 邀请新成员（超出免费 6 人上限） | ❌ 拦截（按 Owner 权益） | ❌ 拦截（冻结扩容） | 仅管理员可邀 |
| 新增共享账户 / 公费池 | ✅ 允许（单本内） | ❌ 拦截（冻结扩容） | 仅管理员可建 |
| 取消归档超额账本（家庭 / 第 2+ 本 AA） | ❌ 拦截 | ❌ 拦截 | 仅所有者可恢复 |

- **有效核销判定**：满足 `真实注册成员 ≥ 2` **或** `有效流水 ≥ 5 笔` **或** `已执行清账` **或** `已归档` 时，首次写入 `index.consumedLifetimeGroupAAIDs` 永久核销；未达标草稿删除时退还免费额度。
- **演示数据隔离**：「载入共享演示账本」绝不写入 `consumedLifetimeGroupAAIDs`。

---

## 五、UI 规范、无障碍与存储边界（iOS 1.0）

1. **文案去工程黑话**：面向用户的 UI 严禁出现 `方案 A`、`R08`、`CRUD`、`Schema v45`、`双边镜像注资`、`按净注资差额`、`确定性规则 ±¥0.01`；统一使用生活化表达（`转入公费`、`存钱进家用卡`、`退回剩余公费`、`分不尽的零头会自动配平`、`封存归档`）。
2. **首页周期联动**：`.event`（活动预算）隐藏翻月导航、显示「活动总支出」；`.monthly` 显示 `< YYYY年M月 >` 与「本月支出」；`.yearly` 显示 `< YYYY年 >` 与「本年支出」，确保摘要卡与列表严格同周期。
3. **统计清晰双视角**：AA 账本提供 **「看团队花费」** 与 **「只看我的花费」** 2 选 1 切换；切至「只看我的花费」时隐藏成员筛选器，消除交叉口径冲突。
4. **AX 超大字号降级**：`dynamicTypeSize.isAccessibilitySize` 时，摘要卡、双列速览卡、变动记录抬头及净额明细自动切换为单列纵排。
5. **本地备份与只读恢复隔离**：
   - 全部附属映射（`local-links.json`、`local-invitations.json`、`pending-claims.json`）统一收口至 `SharedLedgerLocalStore` 原子写（`NSRecursiveLock` + 关闭 `.prettyPrinted` + `completeUntilFirstUserAuthentication` 文件保护）。
   - 单本 `state.json` 损坏时隔离跳过，不拖垮其他账本加载。
   - 当主账本处于 `isViewingRestoredCopy == true`（只读恢复副本模式）时，共享账本全局禁止一切写操作。
   - 一期备份提示：v3 完整备份当前仅含主日常账本（`shared-ledgers/` 随 Phase 5 `CKShare` 同步或后续 v4 备份纳入）。

- **2026-12-28 方案 A 公开发布定位**：在 Phase 5 接入 CloudKit `CKShare` 之前，一期公开发布定位锁定为 **「本机多人协同 / 聚会出游代记版」**——Release 版隐藏跨设备邀请码加入入口、明确标注「多设备云端邀请：暂未开放」，主推添加协同成员（免装 App，支持代记支出与转入公费）。
- **2026-12-28 审计整改收口（6 P0 + 5 P1 + 3 P2）**：已完成 Pro 到期真值表全接入、协同成员人数配额门禁、资产页 JPY/KRW 零小数余额与 Core 币种感知错误文案修复、公费退回款跨币防静默丢单（支持「仅标记已收款」）、`SharedLedgerMirrorReconciler` 对账环接入、v3 备份页不含共享账本声明、`StatsView` 恢复副本只读一致性、`LedgerBookPicker` 权限显隐、统计页周期翻页与 AX 纵排、清账关联同币种私卡、以及付费墙精准上下文提示。

---

## 六、分阶段实施与验证门禁

- **Core 与 iOS 验证命令**：
  1. `swift test --package-path prototype`（0 失败）
  2. `zsh prototype/scripts/run-core-regression.sh`（全过）
  3. `zsh prototype/scripts/verify-preference-migration.sh`（全过）
  4. `zsh prototype/scripts/verify-complete-local-backup.sh`（全过）
  5. `xcodebuild` 编译 `ApolloCostiOS` 模拟器目标（0 错误）
  6. 红线检查：确认未触碰 Mac 文件与无关脏文件，UI 无工程黑话残留。
