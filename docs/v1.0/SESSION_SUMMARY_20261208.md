---
title: ApolloCost 1.0 Phase 0-1 工程收口摘要与 Phase 2 接续指南（2026-12-08）
domain: 财务产品
source_bot: Antigravity
type: 阶段工作摘要
status: 待验收
date: 2026-12-08
---

# ApolloCost 1.0 Phase 0-1 工程收口摘要与 Phase 2 接续指南（2026-12-08）

> [!NOTE]
> 本文档汇总截至 `2026-12-08` 的全部阶段成果与已验证工程事实，作为后续压缩上下文（`/compact`）及启动 **iOS 模拟器实机预览 / Phase 2 复杂账务闭环研发** 的唯一接续基线。

---

## 一、核心结论与当前工程节点

ApolloCost 现已完成从 **设计定稿 → Phase 0 跨平台内核抽离 → Xcode 工具链激活 → Phase 1 原生 iOS 工程落地** 的完整一轮工程闭环，关键基线全部锁入本地 Git `main` 分支（暂未 `push` 至远端）：

| 提交次序 | Git Commit | 里程碑内容 | 对应核心产物 |
|---|---|---|---|
| **基线标签** | `ce8b4fa`（`v0.9-baseline`） | Mac 原版 96 文件（49,561 行 / Schema 数据模型 v44）冻结与 5 套回归兜底 | [prototype/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype) |
| **Commit 1** | `0be6f96` | 冻结 iOS **方案 A（清瓷液态玻璃）**规范与 `1.0` 全量功能分阶段规划（Phase 0–6） | [DESIGN_SPEC.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/DESIGN_SPEC.md)、[APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md) |
| **Commit 2** | `f965a03` | **Phase 0**：抽离跨平台 Swift Package（Swift 包管理器）`ApolloCostCore`，解耦 4 处 macOS 独占阻塞（纯 Swift ZIP 引擎与 `XMLParser`、`ImageIO` 图标/附件），补充 13 项核心单测与 9 脚本引用 | [Package.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Package.swift)、[LedgerZipArchive.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerZipArchive.swift) |
| **历史清理** | `35b8eea` | 归档 17 个过时硬编码验证脚本（保持仓库脚本整洁） | [prototype/scripts/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/scripts) |
| **Commit 3（最新）** | **`74c3430`** | **Phase 1**：开放 `ApolloCostCore` 31 个源文件 `public` 跨模块 API，搭建原生 iOS 17+ SwiftUI 工程 `ios-app/`（52 个文件变更、`+4876/-1040` 行） | [ApolloCostiOS.xcodeproj](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS.xcodeproj)、[PHASE1_VERIFICATION.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/PHASE1_VERIFICATION.md) |

---

## 二、已锁定的产品、视觉与模型调度约定

### 2.1 产品与界面硬约束（已拍板）
1. **双端 100% 全量功能对等**：iOS 1.0 与 Mac 端共同以 `ApolloCostCore` 作为唯一账务真相源，完整承接全部 12 个现有功能域（不缩水复杂分期、周期、退款报销与 31 项设置），同时前端保持国内 3 秒单手速记的低密度体验。
2. **高优先级前置落地（已在 Phase 1 接线）**：**4 币种管理（`CNY`/`USD`/`HKD`/`GBP`）**、**模板 CSV/XLSX 与微信 CSV 导入**、**12 图本机离线 Vision OCR（光学字符识别）** 全部在 Phase 1 首屏与一级入口实装。
3. **定选方案 A 与导航结构**：采用 **Liquid Glass（液态玻璃）底部导航**——左侧 4-Tab 半透明悬浮胶囊（账本 / 统计 / 资产 / 我的）+ 右侧独立圆形悬浮 `✦` AI 按钮；支持 **4 套配色**（`celadon` 青瓷玉绿、`cobalt` 晴光金融蓝、`warmtea` 暖杏茶褐、`graphite` 极简石墨）× **浅/深夜间模式** × **3 套收支语义色**，配备统计页 3 大图表与速记一级/二级及自定义分类管理。
4. **AI 模块边界（Phase 6 暂缓）**：仅保留右侧独立 `✦` 按钮与“AI 财务助手（远期预留）”占位页，现阶段**不展开 AI 对话交互与模型调用实现**。

### 2.2 Codex 算力调度临时约定（待用户通知恢复）
- **当前生效规则**：在您未主动通知恢复常规档位前，本工作流调用本机 **Codex** 一律使用最高档位 **`codex::gpt-6.2-astra` + `serviceTier: "priority"`（Fast 模式） + `reasoningEffort: "ultra"`**。
- **恢复后建议**：当您的额度重置完毕且恢复常规节省配比后，可切回 `model-advisor` 常规策略——高风险核心并发/分期/CloudKit 算法用 `Astra (High)`，规格明确的批量 SwiftUI 页面与单测用 `Sol (Medium/High)`，规划/原型/验收/Git 由 Antigravity 承接（0 消耗 Codex 额度）。

---

## 三、本阶段已验证事实与尚待验证边界

### 3.1 Antigravity 独立复验通过清单（Commit 3 落地前全部实测）

| 验证维度 | 执行方法 | 实测结果 |
|---|---|---|
| **Xcode 工具链** | `xcodebuild -version` & `xcrun --sdk iphonesimulator --show-sdk-path` | **`Xcode 27.2 (27B52)`** + **`iPhoneSimulator27.2.sdk`** 已激活就绪 |
| **原生 iOS App 编译** | `xcodebuild -project ios-app/ApolloCostiOS.xcodeproj -scheme ApolloCostiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build` | **`** BUILD SUCCEEDED **`**（产物 `ApolloCostiOS.app` 含可执行文件、双字体与 3,508+ 原目录图标引用） |
| **Core iOS Simulator 编译** | `xcodebuild -scheme ApolloCostCore -destination 'generic/platform=iOS Simulator' build` | **`** BUILD SUCCEEDED **`**（47 个核心文件开放 `public` API 后双架构编译零报错） |
| **Xcode 单元测试全集** | `xcodebuild -scheme ApolloCostCore -destination 'platform=macOS' test` | **`** TEST SUCCEEDED **`**（13 项 `XCTest` + 3 项新增 [ImportReviewTests.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Tests/ApolloCostCoreTests/ImportReviewTests.swift) = **16 / 16 全部通过**） |
| **iOS 本地控制器烟雾回归** | [run-local-store-smoke.sh](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/Verification/run-local-store-smoke.sh) | **通过**（真实 `AppLedgerController` 首建合成账本、三币汇率、外币支出、重开、重置与陈旧/损坏文件保护） |
| **Mac 5 套核心回归** | [run-core-regression.sh](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/scripts/run-core-regression.sh) | **5 / 5 全部通过**（同日开户 18、跨币转账 265、信用卡 64、账户分组 146、首页退款开关全过） |
| **Mac 完整 `.app` 便携构建** | `prototype/scripts/build.sh --portable-preview /tmp/ApolloCost-Phase1-MacCheck.app` | **通过**（已清理临时产物） |

### 3.2 尚待验证与待人工确认项（诚实边界）
1. **iOS 模拟器运行时与真机 UI 实测**：`xcrun simctl list runtimes` 实测仍为空（您终端发起的 `iOS 27.2 Simulator (24B8117)` 下载尚未注册完成），因此 **模拟器实际启动、页面手势触控截图、真机/模拟器 Vision OCR 成功提取（合成单色图在宿主测试走了失败手动补录分支），以及 iOS 模拟器运行态 `xcodebuild test`** 仍待运行时就绪后补跑验证。
2. **Mac `0ee632` 隔离沙箱人工目检 & 17 项规则拍板**：[ApolloCost-QA/same-day-cutoff-20261207/](file:///Users/apollo/Workspace/apps/Apollo-Cost/ApolloCost-QA/same-day-cutoff-20261207) `$1.00 / -¥186.09` 视图及 [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md)（`P01–P02`、`R01–R15`）口径仍待按需审定。

---

## 四、核心文件与工程资产索引

| 类别 | 路径 | 职责说明 |
|---|---|---|
| **总览与规范** | [README.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/README.md) | 仓库目录与基线命令总览 |
| **产品规则清单** | [PRODUCT_RULES_DECISION_LIST.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/PRODUCT_RULES_DECISION_LIST.md) | 17 项产品与财务口径决策表 |
| **设计定版规范** | [DESIGN_SPEC.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/DESIGN_SPEC.md) | 方案 A「清瓷液态玻璃」定版规范与 HTML 原型索引 |
| **全量清单与路线** | [APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/v1.0/APOLLOCOST_FEATURE_INVENTORY_AND_PHASES.md) | 96 文件 12+1 功能域全量盘点与 Phase 0–6 规划 |
| **核心 Swift Package** | [prototype/Package.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Package.swift) | 跨 `macOS 14` + `iOS 17` 共享财务引擎包（47 Core 文件） |
| **iOS 原生 Xcode 工程** | [ios-app/ApolloCostiOS.xcodeproj](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/ApolloCostiOS.xcodeproj) | 原生 SwiftUI 应用（14 源文件、方案 A 主题、速记/导入/OCR/统计/资产/我的） |
| **Phase 1 详细验收单** | [ios-app/PHASE1_VERIFICATION.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-app/PHASE1_VERIFICATION.md) | 21 新增 + 31 修改文件完整清单与端侧验证详情 |

---

## 五、下一阶段接续行动指引

1. **模拟器运行时就绪后的第一时间闭环（推荐最先）**：
   - 待 `iOS 27.2 Simulator` 下载安装完成，确认 `xcrun simctl list runtimes` 可见设备后：
     - 用 `xcodebuild -scheme ApolloCostCore -destination 'platform=iOS Simulator,name=...' test` 补跑 iOS 模拟器运行态 `16/16` 测试；
     - 构建安装并启动 `ApolloCostiOS.app` 至 iPhone 模拟器进行实屏截屏与端到端手势体验。
2. **启动 Phase 2（专业财务闭环与完整资产体系）**：
   - 基于 `ApolloCostCore` + `ios-app/` 全量接入：**转账手续费/优惠派生详情、支出组合付款、部分/多次/超额/跨币退款状态机、单笔/批量报销、80+ 账户分类与银行目录、资产自定义分组与排序、信用卡账单周期与一键还款、借入借出合同本息收还、周/月/年多周期结转预算**。
3. **如额度重置状态有变化**：在下一轮随时告知是否取消 Codex `Astra Fast (ultra)` 临时最高档位约定。

---

## 六、数据安全与工程红线备忘

- **严禁触碰原版与真实账本**：不打开原版 iCost，不读取用户真实个人账本，不开启未获授权的真实 iCloud 同步；`ios-app` 沙箱仅写入 App 自身 `Documents/ApolloCost/ledger.json`（纯合成初始数据）。
- **严禁混入非追踪大件**：`.oil-ui/`、`prototype/.build/`、`archive/`、`ApolloCost-QA/` 均被忽略；禁止将活跃 `.git` 仓库或未压缩 `.app` 放入 OneDrive；禁止未确认推送到远端或擅自下载 GitHub 仓库。
