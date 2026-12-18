---
title: ApolloCost Phase 3B 存钱计划、模板、小票、全量统计与批量检索验收记录
domain: 财务产品
source_bot: Antigravity
type: 工程验收记录
status: 历史快照
date: 2026-12-08
---

# ApolloCost Phase 3B 存钱计划、模板、小票、全量统计与批量检索

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 3B 提交前基于合成账本的阶段性验证结果；最新架构（含第 1–2 站 IA 重塑）与全量门禁请以 [docs/v1.0/README.md](../docs/v1.0/README.md) 为准。

## 交付与验收入口

| 从哪里进入 | 可以验收什么 |
|---|---|
| 账本首页 → 右上角 `…` 菜单 → **存钱计划**；我的 → **存钱计划** | 仅限人民币且可写账本。展示虚拟目标进度条、目标与已存/剩余金额、参考账户绑定/变更、存入/取出记录及明细列表；页面显式声明「仅更新存钱计划进度，不生成真实资金流水、不改变账户余额」，并严格拦截超额取出、非 CNY 账本及并发写入冲突。 |
| 账本首页 → 长按「记一笔」（或 `…` 菜单）→ **记账模板**；我的 → **记账模板**；账单详情 → **存为模板** | 按支出 / 收入 / 转账三组折叠展示，实时读取当前分类最新名称与图标。支持新建、编辑、删除（重名校验与 ≤60 字限制）；套用时捕获不可变快照（删模板不影响已打开草稿）。开启「模板记账保存后返回首页」时，普通保存自动退回首页，「保存再记」留在录入页连续记账。 |
| 账本首页 → `…` 菜单 → **记账小票**（承接首页当前月份）；我的 → **记账小票** | 复用 `store.receiptSummary(for:display:categoryID:)`，支持切换日期、全部/支出/收入口径、一级/二级分类筛选、自定义副标题（默认「不止记账，更是生活方式」），展示 `No.yyyyMMddHHmmss` 单号与条形码，并通过 `ImageRenderer`（2× 强制浅色）配合系统 `ShareLink` 分享导出图片。 |
| 底部导航 → **统计**；统计右上角 → **筛选 / 卡片排序与设置**；分类详情列表点击任意分类 | 支持周 / 月 / 年 / 全部 / 自定义范围 5 种周期（后两者受 `allowsCustomStatisticsRange` 控制）；支持标签多选（任意/全部匹配）、多账本、多账户筛选与重置；按 `LedgerStatisticsSection` 用户持久化顺序展示全部 7 张统计卡片（收支 8 项、分类环图/排行/同比环比、账单汇总表、收支趋势、资产趋势、流转 6 项、报销 4 项）。点击普通分类或 3 种系统派生分类（`transfer-fee` / `transfer-discount` / `refund-excess`）下钻查看 4 项 KPI、趋势气泡、按日折叠明细与纯账单排序，跨本账单临时切本打开详情并在关闭后自动还原原账本。 |
| 账本首页 → 搜索图标 / 我的 → **搜索账单**；账本首页 `…` → **批量编辑**；搜索右上角 → **批量** | 支持 20 条持久化搜索历史（单删/清空）、13 个快捷建议词、时间（含自定义）/金额（6 档预设+自定义）/标签（任一或全部）/多账本/多账户 4 维筛选、5 种排序、`LedgerPriceSearchPolicy` 精确与模糊金额切换、`LedgerRetainedSearchFilter` 筛选条件记忆与并发冲突检测；顶部横滑展示 12 项精确汇总卡与超额退款双行投影；点击跨本账单详情关闭后自动切回。首页与搜索共用底部批量浮条，严格过滤不可批量凭证行，支持 8 项批量改写（账户/账本/分类/备注/时间/标签/货币/标记）与闭环快照保护的安全删除。 |

---

## 关键核算与保护边界

- **存钱计划虚拟边界**：所有存入/取出仅更新 `LedgerSavingsPlan` 自身进度，不生成 `LedgerEntry` 流水且不改变任何账户余额；参考账户只做关联展示，账户切换或并发变更立即拒绝写入。
- **批量编辑与闭环快照保护**：批量换账户限同币种单账户收支；跨账本迁移自动复制目标账本缺失分类并共享标签，同时保留私有账户隔离权限；批量删除在打开确认面板前与落盘提交前均执行 `LedgerSearchBatchSelection` 全图闭环快照校验，关联退款、报销凭证或任意差额凭证被并发修改时零落盘拒绝提交。
- **模板独立快照与返回路径**：模板应用时已捕获独立草稿快照，中途删除模板后原草稿仍可正常入账；从首页或「我的 → 记账模板」套用保存时，开启 `returnsHomeAfterTemplateEntry` 会通过 `onReturnToLedger` 同步收起弹层并切回首页「账本」Tab（「保存再记」则留在录入页继续录入）。

---

## 本轮双端实测结果（基于最新工作树）

| 验证维度 | 执行方法 | 实测结果 |
|---|---|---|
| **真实 iOS 模拟器 Core 全套单测** | `cd prototype && xcodebuild -scheme ApolloCostCore -destination "id=FE96BB99-47BA-4011-95D9-23BFAE7E0994" -derivedDataPath /tmp/apollo-xcode-dd test` | **`** TEST SUCCEEDED **`** — **13 项 `XCTest`** + **7 个 `Swift Testing` 套件 46 项用例** = **59 / 59 全部通过** |
| **真实 iOS 模拟器 App 编译、安装、启动与实屏截屏** | `xcodebuild -project ios-app/ApolloCostiOS.xcodeproj -scheme ApolloCostiOS -destination "id=FE96BB99-47BA-4011-95D9-23BFAE7E0994" CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/apollo-ios-app-dd-3b build` 后安装拉起（PID `46789`） | **`** BUILD SUCCEEDED **`**；模拟器首页实屏截图见 [.oil-ui/ios-sim-phase3b/home.png](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-sim-phase3b/home.png)（Phase 3A 基线快检截图同步留存为 [.oil-ui/ios-sim-phase3a/home.png](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-sim-phase3a/home.png)） |
| **Mac 核心 5 套财务回归** | `zsh prototype/scripts/run-core-regression.sh` | **`ALL 5 CORE REGRESSION SUITES PASSED`**（同日开户与跨币余额 0 failures、跨币转账 265 项、信用卡与多币种 64 项、账户分组 146 项、首页退款/报销开关隔离全部通过） |
| **iOS 本地存储与 Phase 3B 增量冒烟** | `zsh ios-app/Verification/run-local-store-smoke.sh` | **全部 5 组冒烟通过**（覆盖 Phase 1–2 既有流程、存钱计划虚拟边界、模板快照、小票汇总、统计 7 卡顺序与单分类下钻、搜索 12 汇总、8 项批量改写及退款/报销闭环快照零落盘保护） |

### 尚待人工交互点检边界
- 全部自动化测试与模拟器截图均基于合成账本；以下真机/模拟器手动交互细节仍待人工顺手点检：统计 7 卡排序拖拽手感、小票系统 `ShareLink` 分享面板拉起、大字号（Accessibility Dynamic Type）下批量编辑弹窗与筛选抽屉的滚动及键盘避让。

---

## 完整变更清单

| 操作 | 模块 / 用途 | 文件 |
|---|---|---|
| 新增 | iOS 存钱计划 | [SavingsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/SavingsView.swift) |
| 新增 | iOS 记账模板与「存为模板」 | [TemplatesView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/TemplatesView.swift) |
| 新增 | iOS 记账小票生成与分享 | [ReceiptShareView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/ReceiptShareView.swift) |
| 新增 | iOS 单分类深度统计下钻 | [CategoryStatsDetailView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/CategoryStatsDetailView.swift) |
| 新增 | iOS 统计卡排序与偏好设置 | [StatisticsSettingsSheet.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/StatisticsSettingsSheet.swift) |
| 新增 | iOS 首页/搜索共享批量编辑与安全删除 | [BatchEditSupport.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/BatchEditSupport.swift) |
| 修改 | iOS 统计主视图（5 周期/筛选/7 卡） | [StatsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/StatsView.swift) |
| 修改 | iOS 全局搜索 12 汇总、筛选记忆与详情「存为模板」 | [LedgerSearchView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/LedgerSearchView.swift) |
| 修改 | iOS 首页批量模式、模板/小票/存钱入口收口 | [LedgerHomeView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/LedgerHomeView.swift) |
| 修改 | iOS 速记标准保存回调、「我的」入口与根视图切回账本 | [QuickRecordSheet.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[SettingsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/SettingsView.swift)、[ApolloCostiOSApp.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift) |
| 修改 | Phase 3B 增量冒烟验证 | [LocalStoreSmoke.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/Verification/LocalStoreSmoke.swift) |
| 修改 | Core 最小 `public` 透出与存钱计划编辑/删除接口 | [FinanceModels.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/FinanceModels.swift)、[LedgerLocalPreferences.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerLocalPreferences.swift)、[LedgerPreferenceStorage.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPreferenceStorage.swift)、[LedgerStore.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStore.swift) |
| 新增 | Phase 3B 验收记录 | [PHASE3B_VERIFICATION.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/PHASE3B_VERIFICATION.md) |
