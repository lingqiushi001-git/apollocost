---
title: ApolloCost 1.0 双端产品与工程总览
domain: 财务产品
source_bot: Antigravity
type: 项目总览
status: 已校准
date: 2026-12-18
---

# ApolloCost（macOS + iOS 1.0 自主双端个人记账应用）

**ApolloCost** 是一套以 Swift / SwiftUI 打造的原生双端个人记账与财务管理应用。项目已由早期 Mac `v0.9-baseline` 演进为 **Mac + iOS 共享核心引擎（`ApolloCostCore`，Schema v45）** 的自主双端架构；当前仓库包含独立 Core Swift Package 与 Mac 原型源码（`prototype/Sources/`、`prototype/Tests/`）及原生 iOS 1.0 客户端（`ios-app/ApolloCostiOS/`，已完成第 1–2 站主体交互重塑，第 3–5 站与 Phase 5 CloudKit/安全尚未启动）。

> [!NOTE]
> **活跃文档入口**：当前项目的单一真相源（SSOT）索引与规则状态请以 [docs/v1.0/README.md](docs/v1.0/README.md) 为准。

---

## 目录结构

| 目录 / 文件 | 用途说明 | Git 追踪 |
|---|---|---|
| [prototype/](prototype) | 共享内核 `ApolloCostCore` Swift Package（`Package.swift` / `Tests/`）与 Mac 原型视图层 | 是 |
| [ios-app/](ios-app) | 原生 iOS 1.0 客户端工程（`ApolloCostiOS/`）与本地存储冒烟验证脚本 | 是 |
| [fixtures/synthetic/](fixtures/synthetic) | 纯合成测试夹具（同日开户跨币快照、微信/模板 CSV、XLSX、识别测试图） | 是 |
| [docs/v1.0/](docs/v1.0) | 1.0 活跃文档索引、规则详设、iOS IA 重塑定案、Wave 2/3A 验收与 EGM 审计归档 | 是 |
| [PRODUCT_RULES_DECISION_LIST.md](PRODUCT_RULES_DECISION_LIST.md) | 17 项核心产品与财务规则定稿清单（P01–P02、R01–R15） | 是 |
| [ios-prototype/](ios-prototype) | iOS 1.0 定选视觉基线原型 **方案 A（[design-a-celadon-glass.html](ios-prototype/compare/design-a-celadon-glass.html)）** 与设计规范 [DESIGN_SPEC.md](ios-prototype/DESIGN_SPEC.md) | 是 |
| [docs/archive/](docs/archive) | 历史交接、阶段执行计划、覆盖基线与验收总表快照 | 是 |
| `ApolloCost-QA/` | 本地独立测试构建包与合成预览账本 | 否（`.gitignore`） |
| `archive/` | 历史全量恢复包与本地冷备 | 否（`.gitignore`） |

---

## 常用工程命令

### 1. Core 单元测试（`ApolloCostCore`，沙箱推荐参数）

```zsh
CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local
```

### 2. 核心财务内核回归 & 本地偏好/备份专项校验

```zsh
zsh prototype/scripts/run-core-regression.sh
zsh prototype/scripts/verify-preference-migration.sh
zsh prototype/scripts/verify-complete-local-backup.sh
```

### 3. iOS 本地存储与控制器冒烟

```zsh
zsh ios-app/Verification/run-local-store-smoke.sh
```

### 4. 构建独立隔离预览 `.app`（macOS）

```zsh
zsh prototype/scripts/build.sh --portable-preview /abs/path/ApolloCost.app
```

> 便携预览应用会读取同级目录的 `ApolloCost Preview Data/ledger.json`；若无该目录直接启动会新建空账本，实测前请确认数据目录完整。

---

## 产品研发与安全红线

1. **验证方式切换**：财务逻辑正确性由 `swift test`、`prototype/scripts/run-core-regression.sh` 与 `ios-app/Verification/run-local-store-smoke.sh` 自动化门禁兜底；UI 与 VoiceOver 交互需结合实机/模拟器清单点检。
2. **数据隔离红线**：开发与回归全程仅使用纯合成数据（`fixtures/synthetic/` 或独立临时目录），**禁止读取真实个人账本、禁止启用未立项的 iCloud 同步、禁止修改系统权限**。
3. **实施门禁红线**：iOS 第 3–5 站、Wave 3B（商业化 P02）、Phase 5（CloudKit/安全）与 Mac 1.0 自主重构在补齐零决策详设前禁止直接派单编码（详见 [EGM 审计报告](docs/v1.0/EGM_AUDIT_REPORT_20261217.md)）。
