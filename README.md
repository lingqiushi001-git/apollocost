---
title: ApolloCost v0.9 产品基线总览
domain: 财务产品
source_bot: Antigravity
type: 项目总览
status: 待验收
date: 2026-12-07
---

# ApolloCost（macOS 原生记账应用）

**ApolloCost** 是一套以 Swift / SwiftUI 打造的原生 macOS 个人记账与财务管理应用。本项目现已正式结束“原版 1:1 复刻刷屏回归”阶段，冻结为 **`v0.9-baseline` 产品基线**（96 个 Swift 源码文件，49,561 行代码，数据模型 Schema v44），全面转向 **1.0 自主双端研发（Mac + iOS 全量对等 + CloudKit 同步）**。

---

## 目录结构

| 目录 / 文件 | 用途说明 | Git 追踪 |
|---|---|---|
| [prototype/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype) | 唯一活跃主干源码（已升格自 `same-day-cutoff-fix-20261206` 修复版），含 `Sources/`、`Resources/`、`scripts/` | 是 |
| [fixtures/synthetic/](file:///Users/apollo/Workspace/apps/Apollo-Cost/fixtures/synthetic) | 5 个纯合成测试夹具（同日开户跨币快照、微信/模板 CSV、XLSX、识别测试图） | 是 |
| [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) | 转向 1.0 自主设计的待拍板财务与产品规则清单（17 项决策 + `0ee632` 实机摸底指南） | 是 |
| [docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_1.0_PRODUCT_BLUEPRINT.md) | ApolloCost 1.0 产品需求、六大核心业务流程与双端架构蓝图 | 是 |
| [docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md) | 全量 96 文件功能盘点与定版 Phase 0–6 分阶段实现规划（`已定版`） | 是 |
| [docs/v1.0/SESSION_SUMMARY_20261207.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/SESSION_SUMMARY_20261207.md) | 2026-12-07 阶段工作压缩摘要与跨端接续指南 | 是 |
| [ios-prototype/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype) | iOS 1.0 定选基线原型 **方案 A（[design-a-celadon-glass.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-a-celadon-glass.html)）**、对比方案 B/C 与定版设计规范 [DESIGN_SPEC.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/DESIGN_SPEC.md) | 是 |
| [docs/archive/](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive) | 历史交接、阶段执行计划、覆盖基线与 298 批验收总表快照 | 是 |
| [ApolloCost-QA/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ApolloCost-QA) | 本地独立构建包（含最新 `0ee632` 及合成预览账本），保留原路径供随时手动实机体验 | 否（`.gitignore`） |
| [archive/](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive) | 历史全量恢复包 `recovery-20261205`（约 6.9 GB）、旧版 `prototype/` 及旧校验清单本地冷备 | 否（`.gitignore`） |

---

## 常用工程命令

### 1. 运行核心财务内核回归（隔离源码编译运行，不碰任何真实账本）

```zsh
zsh prototype/scripts/run-core-regression.sh
```

覆盖 5 套核心回归：同日开户跨币余额规则（18 项）、跨币转账（265 项）、信用卡与币种（64 项）、账户分组（146 项）、首页退款/报销开关隔离。

### 2. 构建独立隔离预览 `.app`

```zsh
zsh prototype/scripts/build.sh --portable-preview /abs/path/ApolloCost.app
```

> 便携预览应用会读取同级目录的 `ApolloCost Preview Data/ledger.json`；若无该目录直接启动会新建空账本，实测前请确认数据目录完整。

---

## 产品研发与安全红线

1. **验证方式切换**：停止 Computer Use 自动化模拟点击长跑；财务逻辑正确性由 `scripts/` 自动化回归兜底，UI 与交互体验由人工按需实机启动体验。
2. **数据隔离红线**：开发与回归全程仅使用纯合成数据（`fixtures/synthetic/` 或独立 `ApolloCost Preview Data/`），**禁止读取真实个人账本、禁止启用 iCloud 同步、禁止修改系统权限**。
3. **版本基线**：`v0.9-baseline` 标签对应冻结时的干净主干状态；后续所有 1.0 规则调整与 UI 重构均基于此基线分步提交。
