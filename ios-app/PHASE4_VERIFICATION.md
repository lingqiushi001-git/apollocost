---
title: ApolloCost Phase 4 深度设置、3 表 Excel 导出、v3 备份恢复与外链验收记录
domain: 财务产品
source_bot: Antigravity
type: 工程验收记录
status: 历史快照
date: 2026-12-09
---

# ApolloCost Phase 4 深度设置、3 表 Excel 导出、v3 备份恢复与外链

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 4 提交前基于合成账本的阶段性验证结果；当前活跃偏好契约与导出路径请以 [docs/v1.0/README.md](../docs/v1.0/README.md) 及源码为准。

## 交付与验收入口

| 从哪里进入 | 可以验收什么 |
|---|---|
| 底部导航 → **我的**（12 组 31 项完整对齐） | 完整呈现安全与云（密码保护、iCloud 云同步只读说明页）、数据进出（账单导入 / Excel 导出 / 截图导入）、账务模块 7 项（周期、分期、分类、标签、预算、报销、货币汇率）、核心偏好 9 项（资产 12 项设置、统计设置、模板、退款设置、多账本、存钱计划、记账位置只读说明页、账单图片、时间设置）、记账地图只读说明页、备份与恢复、体验增强 3 项（效率 / 个性化 / 外观与系统图标）、帮助与语言 5 项（常见问题 / 使用指南 / 意见反馈草稿 / 分享应用 / 语言设置）。右上角菜单支持直达搜索账单、记账小票及本地演示数据重置。 |
| 我的 → **外观与系统图标**；**个性化设置**；**语言设置** | 支持系统/浅色/深色外观、4 套配色、3 套收支色、8 种记账数字字体（实时预览与基线校准）、账单金额着色、热力日历、23 个系统衍生角色图标定制（全局线性/浅底彩色、`ColorPicker`/HEX 改色、`PhotosPicker` 导入 PNG/JPEG/HEIC/TIFF、一键还原）；个性化 16 项、5 角色主导航拖拽排序与重置、标准选项条 6 项排序与显隐、跟随系统/简中/英文动态切换 `\.locale`。 |
| 速记表单 → **日期时间胶囊** | 按打开时的偏好快照启用 4 种时间选择面板：① 月历样式（含 24h `1234` 瞬译与 12h `13→3` 容错）、② 日期滚轮、③ 24h 精确时间轴（367 天动态滑动窗口）、④ 12h 6 段中文灵活时间轴（凌晨/早上/上午/中午/下午/晚上，跨段自动反算）。 |
| 我的 → **Excel 导出** | 调用 `LedgerExcelExport` 只读快照生成「流水（25 列）」「账户（8 列）」「账本（4 列）」三表 `.xlsx`（唯一临时文件名防覆写、超 15 位数字按文本防失真），支持通过 `ShareLink` 分享导出。 |
| 我的 → **备份与恢复** | 支持导出 **v3 完整备份包**（账务、筛选、模板、全量附件载荷、分组顺序、完整本地偏好快照）；支持通过 `.fileImporter` 执行 `preview` 全结构与缺失引用预检；二次确认后恢复至**独立副本**（自动清除 `automaticRecurringExecution` 防未授权入账），顶部展示「正在查看恢复副本」横幅并提供「返回主账本」按钮。 |
| 外部唤起 **`apollocost://quick_record`** | 通过 `Info.plist` `CFBundleURLTypes` 注册 `apollocost` Scheme，接入 `ExternalEntryURLCoordinator` + `LedgerExternalEntryURL`；冷启动请求排队等待账本就绪、仅打开内存确认草稿绝不自动入账、草稿互斥防覆盖、会话及持久化 `request_id` 防重放，查看恢复副本时禁止外链接收并提示。 |

---

## 关键安全与核算边界

- **外链防静默入账与防重放**：`apollocost://quick_record` 仅填充内存草稿等待用户手动点击保存，绝不自动写入账本；带 `request_id` 写入已入账单后，重启仍拒绝同 `request_id` 重放；在查看独立恢复副本期间统一拦截外链接收。
- **独立恢复副本隔离**：恢复副本写入独立临时目录并自动清理 `automaticRecurringExecution`，且主账本缺失时保留当前副本不误覆盖；切回主账本时重建 `AppLedgerController` 的 `objectWillChange` 订阅。
- **Excel 导出与长数字精度**：只读快照导出不触发账本改写，超过 15 位有效数字的金额/标识按文本单元格保存，避免浮点失真。

---

## 本轮双端实测结果（基于最新工作树）

| 验证维度 | 执行方法 | 实测结果 |
|---|---|---|
| **`Info.plist` 结构校验** | `plutil -lint ios-app/ApolloCostiOS/Info.plist` | **`OK`**（含 `apollocost` URL Scheme 声明） |
| **真实 iOS 模拟器 Core 全套单测** | `cd prototype && xcodebuild -scheme ApolloCostCore -destination "id=FE96BB99-47BA-4011-95D9-23BFAE7E0994" -derivedDataPath /tmp/apollo-xcode-dd test` | **`** TEST SUCCEEDED **`** — **13 项 `XCTest`** + **7 个 `Swift Testing` 套件 46 项用例** = **59 / 59 全部通过** |
| **真实 iOS 模拟器 App 构建与实拍** | `xcodebuild -project ios-app/ApolloCostiOS.xcodeproj -scheme ApolloCostiOS -destination "id=FE96BB99-47BA-4011-95D9-23BFAE7E0994" CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/apollo-ios-app-dd-4 build` 后装包拉起（PID `59608`） | **`** BUILD SUCCEEDED **`**；首页实屏截图见 [.oil-ui/ios-sim-phase4/home.png](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-sim-phase4/home.png) |
| **模拟器 `apollocost://quick_record` 唤起实测** | `xcrun simctl openurl FE96BB99-47BA-4011-95D9-23BFAE7E0994 "apollocost://quick_record"` | 系统成功识别 `apollocost` Scheme 并弹出「在“ApolloCost”中打开？」系统确认框，见 [.oil-ui/ios-sim-phase4/quick_record_url.png](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-sim-phase4/quick_record_url.png) |
| **Mac 核心 5 套财务回归** | `zsh prototype/scripts/run-core-regression.sh` | **`ALL 5 CORE REGRESSION SUITES PASSED`**（同日开户与跨币余额 0 failures、跨币转账 265 项、信用卡与多币种 64 项、账户分组 146 项、首页退款/报销开关隔离全通过） |
| **iOS 本地存储与 Phase 4 增量冒烟** | `zsh ios-app/Verification/run-local-store-smoke.sh` | **全部 6 组冒烟通过**（含 Phase 4 新增：Excel 3 表 25/8/4 列 ZIP/XML 与长数字文本、v3 备份预检/附件/筛选/模板/分组/偏好/隔离恢复与周期授权清零、外链草稿与 `request_id` 防重放、8 字体/23 图标/5 导航/4 日期/3 语言重开读回） |

### 尚待人工交互点检边界
- 在模拟器点击系统弹窗「打开」后的速记草稿弹出动画与交互；
- 5 角色底部导航拖拽排序、8 种数字字体视觉对比、HEIC 样本导入、Excel/v3 备份系统 `ShareLink`/`.fileImporter` 文件选择器交互，以及 Dynamic Type 大字号下的滚动排版。

---

## 本轮 `model-advisor` 省额分流记录

| 阶段 / 切片 | 执行引擎与档位 | 备注 |
|---|---|---|
| **Wave 1｜切片 4A（外观/字体/23 图标/个性化 16 项/4 日期面板）** | `codex exec` · `gpt-6.2-sol` · `high`（标准档） | 一次性交付，未开 `astra` / `ultra` / Fast |
| **Wave 1｜切片 4B（3 表 Excel 导出 / v3 备份预检与独立副本）** | `codex exec` · `gpt-6.2-sol` · `medium`（标准档） | 与 4A 零冲突并行合流编译通过 |
| **Wave 2｜切片 4C（`apollocost://` 外链 / 根视图 / 31 项设置对齐 / 冒烟）** | `codex exec` · `gpt-6.2-sol` · `medium`（标准档） | 一次性集成通过 |
| **门禁、双端全量复验、模拟器实拍与验收收口** | Antigravity 本机（0 Codex 额度） | 59/59 单测、App 构建、Mac 5 套回归、冒烟与双截图 |

---

## 完整变更清单

| 操作 | 模块 / 用途 | 文件 |
|---|---|---|
| 新增 | 外观、8 字体与 23 系统图标设置 | [AppearanceSettingsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/AppearanceSettingsView.swift) |
| 新增 | 个性化 16 项、5 角色导航排序与资产/图片/效率/语言/退款子页 | [PersonalizationSettingsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/PersonalizationSettingsView.swift) |
| 新增 | 4 种时间选择面板 | [RecordDatePanels.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/RecordDatePanels.swift) |
| 新增 | 3 表 Excel 导出视图 | [ExcelExportView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/ExcelExportView.swift) |
| 新增 | v3 完整备份导出、预检与独立副本恢复视图 | [BackupRestoreView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/BackupRestoreView.swift) |
| 新增 | 帮助/使用指南/反馈/分享与只读说明页、标签管理页 | [SettingsHelpViews.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/SettingsHelpViews.swift)、[TagManagerView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/TagManagerView.swift) |
| 修改 | URL Scheme 注册与根视图外链/恢复副本/动态偏好/导航接线 | [Info.plist](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Info.plist)、[ApolloCostiOSApp.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/App/ApolloCostiOSApp.swift) |
| 修改 | 控制器导出/备份/恢复副本切回、主题字体外观、12 组 31 项设置与速记/首页联动 | [AppLedgerController.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/State/AppLedgerController.swift)、[LedgerTheme.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Theme/LedgerTheme.swift)、[SettingsView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/SettingsView.swift)、[QuickRecordSheet.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/QuickRecordSheet.swift)、[LedgerHomeView.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS/Views/LedgerHomeView.swift) |
| 修改 | Phase 4 端到端冒烟验证 | [LocalStoreSmoke.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/Verification/LocalStoreSmoke.swift) |
| 修改 | Core 最小 `public` 透出与外链/恢复副本接口可见性（12 文件，`+163/-117`） | [ExternalEntryURLCoordinator.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/ExternalEntryURLCoordinator.swift)、[LedgerAttachments.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAttachments.swift)、[LedgerBackupGroupOrder.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerBackupGroupOrder.swift)、[LedgerClockDisplay.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerClockDisplay.swift)、[LedgerExternalEntryURL.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerExternalEntryURL.swift)、[LedgerFlexibleDayPeriod.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerFlexibleDayPeriod.swift)、[LedgerLocalPreferences.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerLocalPreferences.swift)、[LedgerMainNavigationOrder.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerMainNavigationOrder.swift)、[LedgerPersistence.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPersistence.swift)、[LedgerPreciseTimelineSelection.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerPreciseTimelineSelection.swift)、[LedgerRecordDateStyle.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerRecordDateStyle.swift)、[LedgerStore.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerStore.swift) |
| 新增 | Phase 4 验收记录 | [PHASE4_VERIFICATION.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/PHASE4_VERIFICATION.md) |
