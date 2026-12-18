---
title: ApolloCost 1.0 iOS IA 第 1 站落地与第 2 站定案交接摘要（2026-12-14）
domain: 财务产品
source_bot: Antigravity
type: 阶段交接摘要
status: 历史归档（第 2 站已于 2026-12-15 完成落地，详见 `794f43f` 前提交与 `docs/v1.0/README.md`）
date: 2026-12-14
---

# [历史归档] ApolloCost 1.0 iOS IA 第 1 站落地与第 2 站定案交接摘要（2026-12-14）

> [!NOTE]
> **已归档声明（2026-12-18）**：下文第 3 节与第 6 节的「待落地第 2 站」派单指令已于 2026-12-15 执行完毕（第 2 站 3 秒速记抽屉已合入 `main`）；新对话请勿按下文第 6 节重新编码第 2 站，最新基线请直接查阅 [docs/v1.0/README.md](./README.md) 与 [EGM_AUDIT_REPORT_20261217.md](./EGM_AUDIT_REPORT_20261217.md)。
>
> 原摘要说明：本文档汇总截至 `2026-12-14` 的最新仓库基线、**iOS 1.0 IA 重塑第 1 站（L0 + L1）**代码落地实证结果、以及已拍板的**第 2 站（3 秒速记抽屉 L2–L3）**定案口径。

---

## 一、当前 Git 基线与提交链（`main`）

- **远端状态**：`origin` 已绑定为 `https://github.com/lingqiushi001-git/apollocost.git`，当前 `origin/main` 停留在 `0f36fea`；本轮新增本地提交均**仅固化在本地 `main`，尚未 `git push`**。
- **数据模型版本**：严格保持 **Schema v45** 与 17 项已签收核心规则（P01–P02、R01–R15）不变。

| 提交哈希 | 定位与内容 | 状态 |
|---|---|---|
| **本轮收口提交** | 固化第 2 站（3 秒速记抽屉）定案、更新索引与本交接文档 | 本地待 `push` |
| `b04d800` | `feat(ios,docs): deliver Station 1 Slice 2`（L1 账本首页减法、月历热力图、长按批量、左滑确认删除、4 形态分享中心） | 本地待 `push` |
| `86c3a6e` | `feat(core,ios): deliver Station 1 Slice 1`（Core 偏好与 Markdown 格式化、L0 全自定义底栏与个性化设置） | 本地待 `push` |
| `0f36fea` (`origin/main`) | `docs(v1.0): record Wave 3A verification and update index` | 已在 `origin/main` |
| `385fb46` / `01e8efb` / `e0c03de` | Wave 3A Slice 1–3（R13/R06/R05 离线多端同步合并与冲突隔离） | 已在 `origin/main` |
| `28d4090` | Wave 2 Slice 1–5（Schema v45 / R05 / R06 / R12 / R13 / R03-R11 聚合与回归门禁） | 已在 `origin/main` |

---

## 二、本轮已完成并验证的交付（第 1 站 L0 + L1）

### 1. 代码交付范围
- **Core 层（`ApolloCostCore`）**：
  - [LedgerIOSPreferences.swift](../../prototype/Sources/LedgerIOSPreferences.swift)：定义 `LedgerIOSDockItem`（7 模块，`book`/`settings` 必显）、`LedgerIOSDockAssistantPlacement`（右浮/左浮/内嵌）、`LedgerIOSDockConfiguration`（默认 4 模块不含 `✦`、>5 项自动溢出「更多」）及 `LedgerHomeSummaryMetric`（支出/收入/结余）。
  - [LedgerShareFormatter.swift](../../prototype/Sources/LedgerShareFormatter.swift)：周期报告与单条记录 Markdown 格式化与表格转义。
  - [LedgerLocalPreferences.swift](../../prototype/Sources/LedgerLocalPreferences.swift)：新增 6 个向后兼容可选字段（`iosDockOrder`、`iosDockVisibleItems`、`iosDockAssistantPlacement`、`showsHomeCalendarHeatmap`、`homeSummaryPrimaryMetric`、`showsHomePendingReimbursement`）与自包含校验。
  - [LedgerCalendarCellDisplay.swift](../../prototype/Sources/LedgerCalendarCellDisplay.swift)、[LedgerReceipt.swift](../../prototype/Sources/LedgerReceipt.swift)、[Package.swift](../../prototype/Package.swift)、[build.sh](../../prototype/scripts/build.sh) 及单测 [IOSStation1IARedesignTests.swift](../../prototype/Tests/ApolloCostCoreTests/IOSStation1IARedesignTests.swift)。
- **iOS 1.0 客户端（`ApolloCostiOS`）**：
  - L0 自定义底栏与个性化：[ApolloCostiOSApp.swift](../../ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift)、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（新增「账本首页」设置与 `IOSDockCustomizationView` 实时预览+拖拽排序+显隐+`✦` 位置）。
  - L1 账本首页减法与升级：[LedgerHomeView.swift](../../ios-app/ApolloCostiOS/Views/LedgerHomeView.swift)、[HomeCalendarHeatmapView.swift](../../ios-app/ApolloCostiOS/Views/HomeCalendarHeatmapView.swift)、[LedgerShareHubView.swift](../../ios-app/ApolloCostiOS/Views/LedgerShareHubView.swift)、[BatchEditSupport.swift](../../ios-app/ApolloCostiOS/Views/BatchEditSupport.swift)、[TransactionProjection.swift](../../ios-app/ApolloCostiOS/Views/TransactionProjection.swift)、[AppLedgerController.swift](../../ios-app/ApolloCostiOS/State/AppLedgerController.swift)（目录锁内只读范围 Excel 导出）、[Info.plist](../../ios-app/ApolloCostiOS/Info.plist)（相册写入权限描述），并联动 [LedgerSearchView.swift](../../ios-app/ApolloCostiOS/Views/LedgerSearchView.swift)、[ReimbursementCenterView.swift](../../ios-app/ApolloCostiOS/Views/ReimbursementCenterView.swift)、[BudgetCenterView.swift](../../ios-app/ApolloCostiOS/Views/BudgetCenterView.swift)。

### 2. 本机独立实证门禁结果（全部于 `b04d800` 最终源码态实测通过）
- **Core 全量单测**：`151/151` 通过，0 失败（XCTest `13/13` + Swift Testing `138/138`，16 Suites）；
- **核心回归门禁**（`run-core-regression.sh`）：**5/5 通过**；
- **偏好迁移检查**（`verify-preference-migration.sh`）：**32 项通过**；
- **完整本地备份检查**（`verify-complete-local-backup.sh`）：**57 项通过**；
- **iOS 本地存储冒烟**（`run-local-store-smoke.sh`）：**7/7 组通过**；
- **Mac 应用构建**（`build.sh`）：成功产出并签名 `ApolloCost.app`；
- **iOS 17 模拟器全源码 typecheck**：`IOS_TYPECHECK_PASS`（0 错误、0 警告）。

---

## 三、[历史已完结 · 禁止重新派单] 第 2 站定案摘要（3 秒速记抽屉 L2–L3）

详细条款已写入 [IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md#六3-秒速记抽屉l2l3第-2-站逐项拍板定案2026-12-14)，以下为 6 项定案摘要：

1. **1A · 运算符统一与主按钮算式态**：移除金额卡右上角孤立 `× ÷ =` 圆钮；4×4 主键盘保持大按键，键盘最上沿加一行紧凑运算符微条（统一收口 `+ − × ÷`，或主键盘保留 `⌫ + −`、将 `× ÷` 收紧至紧贴键盘上沿），尊重 `showsMultiply` 偏好；待算算式时金额副行实时预演结果，底部主按钮变为 **`=`**（点一次落算结果，再点变为「完成」）。
2. **2B · 外币换算减噪与顶栏币种按需显示**：CNY 记账时完全隐藏金额卡底部常驻 3 币换算与缺失汇率提示；**仅当「货币与汇率」中启用了外币（`enabledCurrencyCodes` 含非 CNY 币种）时，才在顶栏右上角显示币种胶囊**；切换外币或选中外币账户时，金额卡底部展示单行本位币等值换算，点击直接弹出半高汇率编辑抽屉。
3. **转账一键互换与账户卡片**：双账户卡片 + 居中圆形 `⇅` 一键互换按钮（严格保持 R02 同账户拦截），跨币显示单行汇率与到账预览。
4. **R06 组合付款 1 跳直达 + 自动配平**：选项条「账户」菜单底部直增「组合付款（多账户）…」；进入前自动结算待算算式；顶部实时配平状态条；每行提供「填余款」并支持总支出为空时按分摊合计回填；优惠默认折叠为 `+ 优惠` 胶囊。
5. **选项条直切 + 半高抽屉提速**：待报销原地直切开关；账单标记改为轻量 `Menu`；无图时点击图片芯片直拉系统 `PhotosPicker`；标签（流式多选胶囊网格）、优惠、手续费及全量选项改 `.presentationDetents([.medium])` 半高抽屉。
6. **6A · 二级分类默认原地展开**：iOS 端默认使用原地展开二级胶囊条（若用户在「我的 → 个性化设置」显式切回「弹窗样式」则尊重设置，不影响 Mac 端旧默认）。

**主要源码落点**：[QuickRecordSheet.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[SpecialPaymentOptions.swift](../../ios-app/ApolloCostiOS/Views/SpecialPaymentOptions.swift)、[QuickRecordCommit.swift](../../ios-app/ApolloCostiOS/Views/QuickRecordCommit.swift)、[PersonalizationSettingsView.swift](../../ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift)（仅调整 iOS 对 `inlineCategories` 的默认解析口径，保持 Core 模型与 Mac 默认行为不变）。

---

## 四、明确未做与全局待推进路线

1. **真机 / 模拟器交互验收**：第 1 站（自定义底栏、热力日历、长按批量、左滑确认删除、4 形态分享与相册写入权限）及第 2 站落地后的模拟器视觉与 VoiceOver 点检。
2. **iOS 1.0 IA 第 3–5 站逐页评审与编码**：资产与账户详情 → 统计与专项闭环 → 「我的 / 设置」工作台重构与 P02。
3. **Wave 3B / P02**：商业化权益边界拍板（详设附录 C 决策 6）+ 本地权益状态机与 P1–P6 免费出口穿透测试。
4. **Phase 5 & Phase 6**：真实 CloudKit / `CKSyncEngine`（需付费 Apple 开发者账号）及远期 `✦` AI 助手。
5. **远端推送**：当前本地提交尚未 `git push` 至 `origin/main`。

---

## 五、新对话接续规范与验证命令

- **执行引擎分流**：新对话涉及编码任务时，先运行 `node ~/.gemini/config/skills/model-advisor/scripts/codex-quota-check.mjs --json`（沙箱遇 `EPERM` 时提权重跑）按 `Codex → Grok CLI (grok-4.7, --no-memory) → Gemini` 三段分流。
- **Core 全量单元测试**：
  `CLANG_MODULE_CACHE_PATH=/tmp/apollocost-clang-cache swift test --package-path prototype --disable-sandbox --manifest-cache local`
- **全量回归与冒烟**：
  `zsh prototype/scripts/run-core-regression.sh`、`zsh prototype/scripts/verify-preference-migration.sh`、`zsh prototype/scripts/verify-complete-local-backup.sh`、`zsh ios-app/Verification/run-local-store-smoke.sh`、`zsh prototype/scripts/build.sh`
- **iOS 17 模拟器 typecheck**：先用 `prototype/Package.swift` 中全部 Core 源文件 `-emit-module` 至 `/tmp/ios-check`，再对 `ios-app/ApolloCostiOS/**/*.swift` 加 `-Xfrontend -disable-sandbox -I /tmp/ios-check -typecheck`。
- **工作树红线**：严禁改动或 `git add`：`ios-app/ApolloCostiOS.xcodeproj/xcshareddata/xcschemes/ApolloCostiOS.xcscheme`、`.oil-ui/`、`ios-app/ApolloCostiOS.xcodeproj/project.xcworkspace/`、`ios-app/ApolloCostiOS.xcodeproj/xcuserdata/`、`prototype/.swiftpm/`；仅做本地逐文件 commit，推送须经用户明确确认。

---

## 六、[历史归档 · 禁止使用] 原新对话开场指令（第 2 站已落地，请勿复用）

```text
请接续 ApolloCost 项目，先读取 docs/v1.0/README.md、docs/v1.0/SESSION_SUMMARY_20261214_HANDOFF.md 与 docs/v1.0/IOS_1.0_IA_AND_UX_REDESIGN.md（第六节第 2 站定案），核对本地 main 基线后，直接按第 2 站已定案的 6 项口径（1A / 2B / 3 / 4 / 5 / 6A）编码落地 3 秒速记抽屉（QuickRecordSheet.swift / SpecialPaymentOptions.swift / PersonalizationSettingsView.swift 等），并执行全量 Core 测试、回归冒烟、Mac 构建与 iOS 17 typecheck 验证（仅本地 commit，不 push）。
```
