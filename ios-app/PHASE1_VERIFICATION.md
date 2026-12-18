---
title: ApolloCost Phase 1 原生 iOS 工程验收记录
domain: 财务产品
source_bot: Codex
type: 工程验收记录
status: 历史快照
date: 2026-12-08
---

# Phase 1 验收记录

> [!NOTE]
> **历史阶段验收快照**：本文件记录当时 Phase 1（当时最低基线及早先规则背景）下使用合成账本执行的编译与回归结果，不代表当前最新主干状态；最新规则、架构与验证口径请以 [docs/v1.0/README.md](../docs/v1.0/README.md) 为准。

原生应用直接链接本地 Swift 包 `ApolloCostCore`。iOS 模拟器目标的编译和链接、macOS 便携预览构建及核心回归已通过。模拟器启动、真实界面截图和 Vision 成功识别的设备体验仍待验收。

## 构建与检查

| 项目 | 结果 |
| --- | --- |
| 工具链 | Xcode 27.2（27B52），iPhoneSimulator27.2.sdk，Swift 5 语言模式，最低部署版本 iOS 17.0。 |
| Xcode 工程 | `project.pbxproj` 与 `Info.plist` 通过 `plutil`；共享 scheme 的目标 ID、本地包路径、产品依赖、资源构建阶段、两套构建配置和源目录成员均经解析核对。 |
| 指定的 `xcodebuild` | 退出 74。默认缓存不可写；切换为临时缓存后，Swift 包清单的嵌套沙盒仍被宿主拒绝。CoreSimulator 服务同时报告连接被拒绝（错误 61）。沙盒外构建请求返回 `approval request failed`。 |
| iOS SDK 独立构建 | `xcrun --sdk iphonesimulator swiftc` 从包清单指定的真实源码生成 Core 模块和 arm64 对象，再与全部 14 个应用源文件编译链接，退出 0。Apple 内置宏使用 `-Xfrontend -disable-sandbox`，宿主沙盒保持生效。`vtool` 读出平台 IOSSIMULATOR、最低版本 17.0、SDK 27.2。可执行文件链接 Charts、Vision、PhotosUI、SwiftUI。 |
| Swift 包 | 按指定 HOME、TMPDIR、Clang 模块缓存执行 `swift build --disable-sandbox --package-path prototype`，退出 0。原生测试使用命令行工具的 Testing 框架及链接器参数。13 项 XCTest 和 3 项 Swift Testing 测试通过，失败 0 项。 |
| macOS 核心回归 | `zsh prototype/scripts/run-core-regression.sh` 五套通过，包括同日开户、265 项跨币转账、64 项信用卡币种、146 项账户分组及首页退款／报销显示规则。 |
| 独立脚本兼容性 | 静态核对 74 个 `verify-*.sh` 的源码清单。针对偏好迁移脚本漏列搜索策略文件的问题，账单解码所需的持久化类型和校验归入模型层。原版偏好迁移脚本通过 32 项，搜索脚本通过 53 项。合成旧格式数据也验证了缺省元数据、尾零精确搜索以及坏元数据拒绝。74 个脚本未全部逐个运行。 |
| macOS 便携预览 | 指定路径构建和最终源码的隔离复建均退出 0，两次 `codesign --verify --strict` 均通过。最终复建的临时目录已自动清理。执行器拒绝了指定路径的递归删除命令（`approval request failed`），较早的成品仍在 `/tmp/ApolloCost-Phase1Check.app`，首次中断的构建在 `/tmp/apollo-phase1-aborted-build/`。预览包未启动。 |

运行原生包测试所用参数如下。以下换行可在 zsh 中直接执行。

```zsh
HOME=/tmp/apollo-swiftpm-cache/home TMPDIR=/tmp/apollo-swiftpm-cache \
CLANG_MODULE_CACHE_PATH=/tmp/apollo-swiftpm-cache/clang \
swift test --disable-sandbox --build-system native --package-path prototype \
  --scratch-path /tmp/apollo-phase1-native \
  -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xswiftc -I/Library/Developer/CommandLineTools/usr/lib/swift/macosx \
  -Xswiftc -Xfrontend -Xswiftc -disable-sandbox \
  -Xlinker -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -L/Library/Developer/CommandLineTools/usr/lib \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/usr/lib
```

## 功能验收证据

- **存储与首启**。应用只打开本机 `Documents/ApolloCost/ledger.json`，账本用文件锁与修订摘要保护，外币自定义汇率和活跃账本使用同目录的文件偏好。在 macOS 宿主上使用正式 iOS 控制器执行的独立回归覆盖首建 1 本、5 个账户、14 笔合成账单、三种外币汇率、保存后重开、清空再载入、陈旧写入拒绝及损坏文件原样保留。运行入口为 `zsh ios-app/Verification/run-local-store-smoke.sh`。
- **速记**。通过与界面相同的保存入口验证 17 项合成断言，涵盖零金额和同账户拦截、二级分类、再记、三种外币、计算表达式、最多三张图片、编辑、重开及删除。按 7.20 的汇率输入 USD 8 × 3.25，预览与入账均为 CNY 187.20。重选同一币种或账户后保留旧账单成交汇率。
- **文件导入**。`synthetic-026.xlsx`、`fictional-wechat-026.csv`、`synthetic-linked-refund.csv` 各新增 2 笔，第二次预览分别识别并跳过 2 笔。重开后共 6 笔、3 个导入批次。新增回归覆盖账户／分类映射、重叠行、微信交易单号、退款来源绑定和历史删除。原 CSV 验证程序的临时跨模块版本另有 435 项检查通过。
- **截图识别**。页面把最多 12 张选中图片交给 Core 会话和设备本地 Vision，识别后可逐行核对，再一次性入账。会话原有 19 项断言通过，包括取消、更换选择与重试。合成批次通过回滚、回执持久化及防重测试。宿主 Vision 对合成 PNG 返回识别失败；同一图片的手动补录 12.34、入账和重开回执已验证。
- **视觉与资源**。以冻结 HTML 的 CSS 为基准，核对 4 种配色 × 浅深色的 7 个主要表面色值，以及 24 种组合用到的语义色。SwiftUI 视图采用中性卡面、ICDIN 主金额、等宽列表数字、四项浮动胶囊与独立 AI 全屏入口。两款字体的注册名与字体内部名称相符。资源构建阶段的 5 个引用指向既有源文件或目录，原始图标目录含 3,508 个文件。
- **统计与资产**。账本和统计共用当前账本及月份。收支柱／线趋势、均值线、分类环图和一／二级排行读取 Core 统计快照。资产页与趋势图今天的节点均取当日日终截止；虚线使用已记入的未来流水。四个标签、速记和两种导入流程经过独立源码核查。
- **数据边界**。全部运行验证使用临时目录与纯合成数据。未访问个人账本，未配置 iCloud，也未执行 Git 提交或推送。`prototype/scripts/`、macOS 视图和 Swift 包清单与本轮开始时一致。

## 完整变更清单

新增 21 个文件，含本验收记录。

| 目录 | 文件 |
| --- | --- |
| `ios-app/ApolloCostiOS/App/` | [ApolloCostiOSApp.swift](ApolloCostiOS/App/ApolloCostiOSApp.swift) |
| `ios-app/ApolloCostiOS/` | [Info.plist](ApolloCostiOS/Info.plist) |
| `ios-app/ApolloCostiOS/State/` | [AppLedgerController.swift](ApolloCostiOS/State/AppLedgerController.swift) |
| `ios-app/ApolloCostiOS/Theme/` | [LedgerTheme.swift](ApolloCostiOS/Theme/LedgerTheme.swift) |
| `ios-app/ApolloCostiOS/Views/` | [AssetsView.swift](ApolloCostiOS/Views/AssetsView.swift)、[CategoryManagerSheet.swift](ApolloCostiOS/Views/CategoryManagerSheet.swift)、[CurrencySettingsView.swift](ApolloCostiOS/Views/CurrencySettingsView.swift)、[ImportCenterView.swift](ApolloCostiOS/Views/ImportCenterView.swift)、[LedgerHomeView.swift](ApolloCostiOS/Views/LedgerHomeView.swift)、[LedgerSearchView.swift](ApolloCostiOS/Views/LedgerSearchView.swift)、[QuickRecordCommit.swift](ApolloCostiOS/Views/QuickRecordCommit.swift)、[QuickRecordSheet.swift](ApolloCostiOS/Views/QuickRecordSheet.swift)、[ScreenshotOCRView.swift](ApolloCostiOS/Views/ScreenshotOCRView.swift)、[SettingsView.swift](ApolloCostiOS/Views/SettingsView.swift)、[StatsView.swift](ApolloCostiOS/Views/StatsView.swift) |
| `ios-app/ApolloCostiOS.xcodeproj/` | [project.pbxproj](ApolloCostiOS.xcodeproj/project.pbxproj) |
| `ios-app/ApolloCostiOS.xcodeproj/xcshareddata/xcschemes/` | [ApolloCostiOS.xcscheme](ApolloCostiOS.xcodeproj/xcshareddata/xcschemes/ApolloCostiOS.xcscheme) |
| `ios-app/` | [PHASE1_VERIFICATION.md](PHASE1_VERIFICATION.md) |
| `ios-app/Verification/` | [LocalStoreSmoke.swift](Verification/LocalStoreSmoke.swift)、[run-local-store-smoke.sh](Verification/run-local-store-smoke.sh) |
| `prototype/Tests/ApolloCostCoreTests/` | [ImportReviewTests.swift](../prototype/Tests/ApolloCostCoreTests/ImportReviewTests.swift) |

修改 31 个既有文件，均位于 `prototype/Sources/`。

- [FinanceModels.swift](../prototype/Sources/FinanceModels.swift)
- [LedgerAppearance.swift](../prototype/Sources/LedgerAppearance.swift)
- [LedgerAttachments.swift](../prototype/Sources/LedgerAttachments.swift)
- [LedgerBackupAssets.swift](../prototype/Sources/LedgerBackupAssets.swift)
- [LedgerBackupGroupOrder.swift](../prototype/Sources/LedgerBackupGroupOrder.swift)
- [LedgerBackupSupplement.swift](../prototype/Sources/LedgerBackupSupplement.swift)
- [LedgerCSVImport.swift](../prototype/Sources/LedgerCSVImport.swift)
- [LedgerCurrency.swift](../prototype/Sources/LedgerCurrency.swift)
- [LedgerExcelExport.swift](../prototype/Sources/LedgerExcelExport.swift)
- [LedgerLocalPreferences.swift](../prototype/Sources/LedgerLocalPreferences.swift)
- [LedgerModels.swift](../prototype/Sources/LedgerModels.swift)
- [LedgerMoneyDisplay.swift](../prototype/Sources/LedgerMoneyDisplay.swift)
- [LedgerNumberFonts.swift](../prototype/Sources/LedgerNumberFonts.swift)
- [LedgerPersistence.swift](../prototype/Sources/LedgerPersistence.swift)
- [LedgerPreferenceContext.swift](../prototype/Sources/LedgerPreferenceContext.swift)
- [LedgerPreferenceStorage.swift](../prototype/Sources/LedgerPreferenceStorage.swift)
- [LedgerPriceSearchPolicy.swift](../prototype/Sources/LedgerPriceSearchPolicy.swift)
- [LedgerRecordCurrencyPreferences.swift](../prototype/Sources/LedgerRecordCurrencyPreferences.swift)
- [LedgerRecordDateStyle.swift](../prototype/Sources/LedgerRecordDateStyle.swift)
- [LedgerRefundConversion.swift](../prototype/Sources/LedgerRefundConversion.swift)
- [LedgerScreenshotRecognition.swift](../prototype/Sources/LedgerScreenshotRecognition.swift)
- [LedgerScreenshotSession.swift](../prototype/Sources/LedgerScreenshotSession.swift)
- [LedgerSearch.swift](../prototype/Sources/LedgerSearch.swift)
- [LedgerStartup.swift](../prototype/Sources/LedgerStartup.swift)
- [LedgerStatistics.swift](../prototype/Sources/LedgerStatistics.swift)
- [LedgerStatisticsDisplay.swift](../prototype/Sources/LedgerStatisticsDisplay.swift)
- [LedgerStore.swift](../prototype/Sources/LedgerStore.swift)
- [LedgerWechatFile.swift](../prototype/Sources/LedgerWechatFile.swift)
- [LedgerZipArchive.swift](../prototype/Sources/LedgerZipArchive.swift)
- [ReferenceBookPresets.swift](../prototype/Sources/ReferenceBookPresets.swift)
- [SystemIconPreferences.swift](../prototype/Sources/SystemIconPreferences.swift)
