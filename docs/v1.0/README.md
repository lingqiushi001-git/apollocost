---
title: ApolloCost v1.0 文档与验收总览索引
domain: product/apollocost
source_bot: Codex
type: index
status: 待验收
date: 2026-12-28
---

# ApolloCost v1.0 文档与验收总览

> [!IMPORTANT]
> **单一真相源（SSOT）分级治理口径（2026-12-18 收口）**：
> - **活跃权威文档（仅 3 份，下游实施唯一依据）**：本索引（`docs/v1.0/README.md`）、[PRODUCT_RULES_DECISION_LIST.md](../../PRODUCT_RULES_DECISION_LIST.md)（配合 [WAVE2_EXECUTION_PLAN.md](./WAVE2_EXECUTION_PLAN.md) 锁定口径）以及 [IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md)。
> - **其余文档定位**：产品蓝图、规则详设正文（以附录 C 为准）、功能盘点与历史交接/Phase 1–4 验收均降级为**背景参考或历史快照**，存在冲突时以上述 3 份活跃文档与当前源码为准。
> - **Zero-Decision 编码门禁**：Wave 3B（P02 实际付费）、Phase 5（CloudKit、加密备份与 iCloud 设备锁）与 Mac 1.0 自主重构在补齐含精确文件白名单与断言的定案计划前，**禁止直接派单编码**（详见 [EGM_AUDIT_REPORT_20261217.md](./EGM_AUDIT_REPORT_20261217.md)）。
> - **平台红线**：未获用户主动指令开启 Mac 端前，**禁止修改、编译或打包任何 iOS 移动端以外的版本**（不再执行 `prototype/scripts/build.sh`）。

本索引用于汇总 ApolloCost v1.0 阶段的产品蓝图、功能清单、双端共享架构及各阶段实证验收记录，便于在多阶段交接与端到端复核时快速定位权威状态。

---

## 一、架构概览

| 模块 / 目录 | 定位与职责 | 核心入口 |
| :--- | :--- | :--- |
| **`ApolloCostCore`**（[prototype/Package.swift](../../prototype/Package.swift)） | 跨平台共享核心 Swift Package（macOS 14+ / iOS 17+），统一承载账本模型、Schema v45 兼容编解码、持久化锁、报销/分期/周期引擎、统计快照、搜索、Excel 导出、v3 备份、外链协调器及 R13/R06/R05 离线同步冲突合并演练模块。 | [LedgerStore.swift](../../prototype/Sources/LedgerStore.swift) |
| **`ApolloCostiOS`**（[ios-app/ApolloCostiOS.xcodeproj](../../ios-app/ApolloCostiOS.xcodeproj)） | 原生 iOS 1.0 客户端（iOS 17+ / Theme A 清瓷液态玻璃），仅承担 SwiftUI 视图呈现、会话状态管理与系统能力桥接，不向视图层泄漏核算逻辑。 | [ApolloCostiOSApp.swift](../../ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift)、[AppLedgerController.swift](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift) |

---

## 二、Phase 0–6 推进与验收状态

| 阶段 | 覆盖范围 | 当前状态 | 验收与设计依据 |
| :--- | :--- | :--- | :--- |
| **Phase 0–1** | 共享 Package 抽取、本地脱敏示例账本、主列表与基础快捷记账骨架 | **已完成（待真机复核）** | [PHASE1_VERIFICATION.md](../../ios-app/PHASE1_VERIFICATION.md) |
| **Phase 2A** | 专项交易（组合分摊/退款/借贷收还款）与核心账本入口完善 | **已完成** | [PHASE2A_VERIFICATION.md](../../ios-app/PHASE2A_VERIFICATION.md) |
| **Phase 2B** | 多周期预算、完整资产页、信用账户账单日周期与银行开户索引 | **已完成** | [PHASE2_VERIFICATION.md](../../ios-app/PHASE2_VERIFICATION.md) |
| **Phase 3A** | 消费分期引擎、周期记账后台执行与 Phase 3B Core API 共享准备 | **已完成** | [PHASE3A_VERIFICATION.md](../../ios-app/PHASE3A_VERIFICATION.md) |
| **Phase 3B** | 存钱计划、记账模板、记账小票、7 张统计卡、12 汇总检索与共享批量编辑 | **已完成** | [PHASE3B_VERIFICATION.md](../../ios-app/PHASE3B_VERIFICATION.md) |
| **Phase 4** | 全量设置项对齐（4 主题/8 数字字体/23 衍生图标/个性化导航）、3-Sheet Excel、v3 备份恢复与 `apollocost://` 短链 | **已完成** | [PHASE4_VERIFICATION.md](../../ios-app/PHASE4_VERIFICATION.md) |
| **Phase 5** | CloudKit 私有同步（`CKSyncEngine`）、加密备份与 iCloud 设备锁 | **未开始（需付费 Apple 开发者账号；Wave 3A 纯 Core 合成账本同步前置演练已完成）** | [WAVE3A_VERIFICATION.md](./WAVE3A_VERIFICATION.md) |
| **iOS P7-B** | 本机面容 ID、触控 ID 或设备密码保护，切换应用时遮挡金额 | **本地门禁 7/7，待真机复核**。独立于 Phase 5 云服务 | [交互定案第十六节](./IOS_1.0_IA_AND_UX_REDESIGN.md) |
| **iOS P8** | 高频记账效率包（自动归类规则、语音速记 v2、OCR/导入建议、再来一笔、账户详情卡片化，`896fc1a`） | **已完成（已推送）** | [交互定案第十七节](./IOS_1.0_IA_AND_UX_REDESIGN.md) |
| **iOS P9 v2** | 统一卡片式「周期管理」（默认可视化/列表切换、全类型叠卡与提醒、12 个月预测 `支出/收入` 轻切换，`721311e`） | **已完成（已推送）** | [交互定案第十七节](./IOS_1.0_IA_AND_UX_REDESIGN.md) |
| **「我的」目录重构** | 精简为 4 组 8 一级（均四字、无副标），拆分记账体验与首页显示，批量分摊归入报销规则，系统图标更名账单图标（`c4e714e`） | **已完成（已推送）** | [交互定案第十八节](./IOS_1.0_IA_AND_UX_REDESIGN.md) |
| **iOS P02** | 配置化会员体系、StoreKit 2 清瓷付费墙（¥4.9/月·¥29.9/年·¥59.9 永久）、本地任务中心、兑换码激活、4 配色桌面图标与全站 `免费 / Pro` 标记 | **已完成（本地门禁全绿 + `Apollo Cost` 6 屏验收）** | [交互定案第十八节](./IOS_1.0_IA_AND_UX_REDESIGN.md) |
| **Shared Ledger v3.0 一期 MVP** | 共同记账 / 共享账本（家庭共享 + AA 共享）、离线 Guest 托管与一键认领、AA 私账脱敏、单本单币种（7 币种含 JPY/KRW 0 位小数）、两阶段零和清账与独立 `shared-ledgers/` 存储（不改 Schema v45） | **本地闭环已落地，待发布上线标准走查与真机/实屏验收**（2026-12-28：Core `13 XCTest + 263 Swift Testing / 29 suites`、核心回归 1–4 `18/265/64/146`、迁移 `32/32`、备份 `57/57`、冒烟 `7/7`、`ApolloCostiOS` Debug 模拟器 `BUILD SUCCEEDED`） | [SHARED_LEDGER_DESIGN_SPEC.md](./SHARED_LEDGER_DESIGN_SPEC.md) |
| **Phase 6** | AI 对话助手 / 智能分析（iOS 1.0 底栏与设置已按定案暂时隐藏 `✦` 入口，保留 Core 字段兼容） | **明确延后** | — |

> 注：Phase 3 验收按交付切片拆分为 `PHASE3A_VERIFICATION.md` 与 `PHASE3B_VERIFICATION.md`，无独立的 `PHASE3_VERIFICATION.md`。

---

## 三、关键设计与交接文档

- **产品蓝图**：[APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md](./APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md)
- **iOS 1.0 项目级设计规范与源码契约**：[DESIGN.md](./DESIGN.md)（赛道 B · 清瓷液态玻璃审美铁律、4 配色 × 浅/深 Token 契约、组件边界、`a9fde13` 核心页面布局、P7-B 隐私遮罩与 4 维核查表）
- **iOS 1.0 信息架构与交互重塑定案**：[IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md)（第 1–5 站 + Station 5.1 `1b5e17c` + 体验精修 P1 `2df5f67` + P2 `6913d81` + P3 `910b704` + P4 & P4.1 `efa8722` + P5 `50986de` + P6 & P7-A `d53c3e6` + **P7-C〔第十五节，清瓷玉绿三态 AppIcon + 启动底色〕**均已落地并通过本地门禁与 `iPhone 18 Pro` 实屏验收）
- **第十六至十八节更新**汇总 `a9fde13` 三批交互微调、P7-B [本机应用锁](../../ios-app/ApolloCostiOS/Views/AppLockSupport.swift)、P8 高频记账效率包（`896fc1a`）、P9 v2 统一卡片式「周期管理」（`721311e`）、「我的」4 组 8 一级目录收口（`c4e714e`）以及 **P02 配置化会员体系、付费墙、任务中心、兑换码与 4 配色桌面图标**（[LedgerMonetization.swift](../../prototype/Sources/LedgerMonetization.swift)、[ProPaywallView.swift](../../ios-app/ApolloCostiOS/Views/ProPaywallView.swift)、[TaskCenterView.swift](../../ios-app/ApolloCostiOS/Views/TaskCenterView.swift)）的架构与实屏验收基线。
- **核心业务规则、数据模型与商业化详设** [APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md](./APOLLOCOST_1.0_CORE_RULES_AND_MONETIZATION_SPEC.md) 汇总组合付款迁移、短款报销分摊、导入去重、周期补记与会员分层方案，并列出 17 项规则的实施波次与验收条件。
- **Wave 2 锁定设计与分片执行计划**：[WAVE2_EXECUTION_PLAN.md](./WAVE2_EXECUTION_PLAN.md)（Slice 1–5：Schema v45 / R05 / R06 / R12 / R13 / R03-R11 聚合复核与回归门禁已全部独立实证验收固化）
- **Wave 3A 同步前置演练实证验收记录**：[WAVE3A_VERIFICATION.md](./WAVE3A_VERIFICATION.md)（Slice 1–3：R13/R06/R05 合成账本多端离线合并与冲突隔离，Core `146/146`，本地提交 `e0c03de` / `01e8efb` / `385fb46`；不含真实 CloudKit/iCloud 与 P02）
- **远期大版本规划与 Backlog 沉淀**：[APOLLOCOST_FUTURE_ROADMAP_BACKLOG.md](./APOLLOCOST_FUTURE_ROADMAP_BACKLOG.md)（共同记账/共享账本、投资记账与双向资金联动及待办收口）
- **共同记账 / 共享账本 Zero-Decision 规格与实施计划**：[SHARED_LEDGER_DESIGN_SPEC.md](./SHARED_LEDGER_DESIGN_SPEC.md)（**v3.0 审计收口与一期 MVP 闭环规格**：1C 离线 Guest 托管成员与一键认领；2A 家庭共享 2 档极简透明、取消 4 档 RBAC；3A AA 私账彻底脱敏、仅显「由 XX 付款」并配本机双边镜像与待认领回执；4B P02 有效核销额度、Free 限 1 本有效 AA / 6 人、Pro 无限本 / 12 人、体验卡不可建家庭本；5A 单本单币种 7 币种含 JPY/KRW 0 位小数、公费池水桶削峰退余款 + 两阶段零和清账、清瓷列表统一）
- **功能清单与分期规划**：[APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](./APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md)
- **EGM 独立全面审计与源码漂移报告（2026-12-17）**：[EGM_AUDIT_REPORT_20261217.md](./EGM_AUDIT_REPORT_20261217.md)（P0/P1 整改路线、5 项待拍板决策与 YAGNI 裁决） · [2026-12-17_DRIFT_REPORT.md](./2026-12-17_DRIFT_REPORT.md)（设计与源码漂移台账）
- **历史阶段总结与交接（`[历史归档]`，禁止直接作为后续派单入口）**：
  - [SESSION_SUMMARY_20261207.md](./SESSION_SUMMARY_20261207.md)
  - [SESSION_SUMMARY_20261208.md](./SESSION_SUMMARY_20261208.md)
  - [SESSION_SUMMARY_20261208_HANDOFF.md](./SESSION_SUMMARY_20261208_HANDOFF.md)
  - [SESSION_SUMMARY_20261214_HANDOFF.md](./SESSION_SUMMARY_20261214_HANDOFF.md)（第 2 站已落地收口）
- **产品口径决策清单**：[PRODUCT_RULES_DECISION_LIST.md](../../PRODUCT_RULES_DECISION_LIST.md)（P01–P02、R01–R15 已于 2026-12-13 全部签收定稿）

---

## 四、常规双端验证入口

- **Core 单元测试**：`swift test --package-path prototype` / `xcodebuild test -scheme ApolloCostCore`（含 Wave 3A 合成账本演练 [Wave3R13SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R13SyncMergeTests.swift)、[Wave3R06SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R06SyncMergeTests.swift)、[Wave3R05SyncMergeTests.swift](../../prototype/Tests/ApolloCostCoreTests/Wave3R05SyncMergeTests.swift)、iOS 第 1–5 站演练 [IOSStation1IARedesignTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation1IARedesignTests.swift)、[IOSStation2QuickRecordTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation2QuickRecordTests.swift)、[IOSStation3AssetsTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation3AssetsTests.swift)、[IOSStation4StatsAndClosedLoopsTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation4StatsAndClosedLoopsTests.swift) 与 [IOSStation5SettingsAndP02Tests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation5SettingsAndP02Tests.swift)）
- **iOS 补充单测**见 [IOSStatisticsAndAssetTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStatisticsAndAssetTests.swift)（模块偏好与原币资产）、[IOSProfilePreferencesTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSProfilePreferencesTests.swift)（昵称与头像）、[IOSAppLockPreferencesTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSAppLockPreferencesTests.swift)（旧快照、开关往返及延时白名单）、[IOSP8EfficiencyTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSP8EfficiencyTests.swift)（自动归类与复记草稿）、[IOSP9SubscriptionTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSP9SubscriptionTests.swift)（周期管理统一投影、净现金流不含转账与预测方向隔离）及 [IOSP02MonetizationTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSP02MonetizationTests.swift)（P02 配置化权益、72h 离线宽限、配额门禁、兑换码与任务中心）。
- **纯 iOS/Core 财务回归**按 [run-core-regression.sh](../../prototype/scripts/run-core-regression.sh) 的清单直接运行前四套。第五套在 `/tmp` 使用 Core 和 iOS 的 `TransactionRow.overview` 隔离适配，避免执行原脚本的 Mac 视图分支。
- **本地存储与控制器冒烟**：[run-local-store-smoke.sh](../../ios-app/Verification/run-local-store-smoke.sh)
- **核心专项回归脚本**：`prototype/scripts/` 下 `verify-*.sh`（含 `verify-grouped-claim-edit.sh`、`verify-batch-boundaries.sh` 等）

---

## 五、下一轮产品设计研究方向（2026-12-28 里程碑重排）

结合已签收的 17 项规则定案与最新产品负责人拍板，后续优先级锁定为以下 4 个里程碑（**AI Agent 前置于财富与物品深化**）：

1. **里程碑 1（首要）**：**共享账本（家庭共享 + AA 共享）**功能与设计上线发布标准验收（覆盖边界用例、隐私与权限隔离、P02 配额门禁与清瓷视觉走查）。
2. **里程碑 2**：引入 **AI Agent**（先开展专题头脑风暴，定义能力边界、工具清单、人机确认流与交互形态，排在订阅/资产/物品深化之前）。
3. **里程碑 3**：个人财富与生活资产深化——**订阅管理**优化、**资产 / 投资管理**与新增**物品管理**。
4. **里程碑 4**：**Mac 端与 Web / Windows / Android 多端协同**（视 iOS 端发布表现再决定启动节奏；未获主动开启前严禁触碰 Mac 工程）。
