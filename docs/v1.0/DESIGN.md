---
title: ApolloCost iOS 1.0 项目级设计规范与源码契约（DESIGN.md）
domain: product/apollocost
source_bot: Codex
type: design-spec
status: 待验收
date: 2026-12-25
---

# ApolloCost iOS 1.0 项目级设计规范（DESIGN.md）

> [!IMPORTANT]
> 本文件与 [LedgerTheme.swift](../../ios-app/ApolloCostiOS/Theme/LedgerTheme.swift)、[IOS_1.0_IA_AND_UX_REDESIGN.md](./IOS_1.0_IA_AND_UX_REDESIGN.md) 及 Apollo 个人审美宪章对齐，作为 iOS 1.0 视觉打磨（含 `a9fde13` 与 P7-B）与后续版本走查的唯一项目级审美与源码契约总控。

---

## 1. 产品视觉北极星与赛道定级

| 维度 | 锁定口径 |
| :--- | :--- |
| **赛道定位** | **赛道 B：Personal C 端工具（商业化就绪）**，存量原生 SwiftUI 精修 |
| **门禁等级** | **L2 标准级**（日常打磨与功能迭代）；对外 TestFlight / App Store 发布时升 **L3 严控级** |
| **视觉北极星** | **清瓷液态玻璃 · Liquid Celadon** —— 明快清透、温润克制、久看零压迫的个人财务工作台 |
| **核心北极星动作** | **「3 秒记一笔」** —— 在首页任意滚动位置可展开速记菜单，选择语音、截图或手工记账 |
| **架构底线** | 视图层零核算逻辑泄漏，严格维持 **Schema v45** 与既有 17 项核心财务规则（P01–P02、R01–R15） |

### 六条核心审美铁律

1. **明快清透底色优先**：默认以低饱和浅色画布（玉绿灰 `#F3F6F5`）+ 纯白浮卡 + 柔和中性投影建立层次，深色模式完整映射。
2. **中性底隔离原则**：金额、KPI、流水与图表容器一律使用纯白/深墨中性表面，不在高饱和彩色底板上直接叠加收支数字；主强调色面积控制在 `≤ 10%`。
3. **双轨数字排版**：大额 KPI 主数字与算式金额使用 `ICDIN-Bold`（支持 8 种数字字体切换），明细、表格与日期强制 `.monospacedDigit()` 等宽对齐。
4. **表层低密度 + 复杂内核渐进披露**：首屏克制留白（单行顶栏〔账本胶囊 + 年月导航 + 搜索按钮〕+ 1 张核心摘要卡 + 默认折叠日历条 + 流水明细 + 常驻悬浮 `+ 记一笔`），长按账单进入批量勾选，分期、报销与分享通过抽屉与二级页披露。
5. **语义清晰、颜色不单飞**：状态表达同时具备颜色 + 文字标签或图标（如 `截至今日`、`免费完整版`、`Phase 5` / `Backlog`）；支持 3 套收支语义色切换。
6. **反 AI Slop 硬黑名单**：严禁卡片嵌套卡片（`nested-cards`）、严禁彩色发光阴影（`dark-glow`）、严禁装饰性紫蓝渐变/呼吸灯/Emoji 图标、严禁开发占位文案（如 `日常演示账本`、`Schema v45` 直接裸露在面向用户的常规卡片副标题）。

---

## 2. Token 契约（与 `LedgerTheme.swift` 逐项对齐）

### 2.1 四套主题色板（浅色 / 深色）

| 配色代号 | 中文名 | 模式下 | `background` | `card` | `soft` | `accent` | `accentText` | `accentForeground` | `hairline` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `celadon`（默认） | 清瓷玉绿 | 浅色 | `#F3F6F5` | `#FFFFFF` | `#E9F4F2` | `#158073` | `#11665B` | `#FFFFFF` | `#E6ECEA` |
| `celadon` | 清瓷玉绿 | 深色 | `#0D1110` | `#161D1C` | `#14332F` | `#26C6B3` | `#56E3D2` | `#071A17` | `#232D2B` |
| `cobalt` | 晴光金融蓝 | 浅色 | `#F3F6FA` | `#FFFFFF` | `#EAF1FF` | `#1B6EF3` | `#1454BE` | `#FFFFFF` | `#E6ECEA` |
| `cobalt` | 晴光金融蓝 | 深色 | `#0C1017` | `#141B26` | `#162640` | `#5294FF` | `#82B3FF` | `#07162E` | `#212C3D` |
| `warmtea` | 暖杏茶褐 | 浅色 | `#FAF7F2` | `#FFFDF9` | `#F3EAE0` | `#8C5A37` | `#734829` | `#FFFFFF` | `#EDE5DA` |
| `warmtea` | 暖杏茶褐 | 深色 | `#14100D` | `#1E1814` | `#2E2219` | `#D49A6A` | `#E8B88E` | `#1C120B` | `#2E251F` |
| `graphite` | 极简石墨 | 浅色 | `#F4F5F7` | `#FFFFFF` | `#EAECEF` | `#2D3748` | `#1F2937` | `#FFFFFF` | `#E6ECEA` |
| `graphite` | 极简石墨 | 深色 | `#0D0E10` | `#17191C` | `#252930` | `#D1D5DB` | `#E5E7EB` | `#111317` | `#262A30` |

- **文字色阶**：浅色正文 `#131B1A`（`warmtea` `#271E17`）、弱化 `#4E5D5A`（`warmtea` `#685B51`）；深色正文 `#EFF4F3`、弱化 `#98A8A5`。
- **破坏性操作警示红（`LedgerTheme.destructive`）**：独立只读语义色，浅色 `#D64535` / 深色 `#FF6B5B`，**不随 `LedgerColorMode`（红支绿收 / 绿支红收 / 橙支蓝收）变化**。因祖先容器 `LedgerPresentationPreferences` 与 `LedgerForm` 统一设置 `.foregroundStyle(theme.text)`，所有涉及删除/撤销/还原数据的按钮必须显式叠加 `.foregroundStyle(theme.destructive)`（禁用态 `theme.muted`），且不可逆删除必须经 `.confirmationDialog` 二次确认。

### 2.2 财务语义色（3 套可切换）

| 模式 (`LedgerColorMode`) | 说明 | 支出（浅 / 深） | 收入（浅 / 深） | 转账（浅 / 深） |
| :--- | :--- | :--- | :--- | :--- |
| `.redExpense`（默认） | 红支绿收 | `#D64535` / `#FF6B5B` | `#16854C` / `#3CD083` | `#1D75D6` / `#69ADFF` |
| `.greenExpense` | 绿支红收 | `#16854C` / `#3CD083` | `#D64535` / `#FF6B5B` | `#1D75D6` / `#69ADFF` |
| `.orangeExpense` | 橙支蓝收 | `#D96818` / `#FF9C47` | `#1D75D6` / `#69ADFF` | `#1D75D6` / `#69ADFF` |

### 2.3 字体、圆角、阴影与动效

| 维度 | 规范值 |
| :--- | :--- |
| **大额 KPI / 金额数字** | `ICDIN-Bold`（默认，支持 8 种数字字体切换），`baselineOffset` 按 `ScaledMetric` 缩放 |
| **流水明细 / 日期 / 标签** | 系统 SF Pro + `.monospacedDigit()`，右对齐 |
| **圆角体系** | 主分组卡 `18pt`（`ledgerCard()`）；日历单元 `8pt` continuous；工具徽标 `11pt`；操作条/底栏/标签 `Capsule()` |
| **投影体系** | 中性黑柔影：卡片 `black.opacity(dark ? 0.14 : 0.045), radius: 6, y: 2`；底栏 `black.opacity(0.12), radius: 10, y: 5`；悬浮主按钮 `black.opacity(dark ? 0.28 : 0.14), radius: 10, y: 4`（禁彩色发光） |
| **分类图标渲染** | `LedgerCategoryGlyph` 统一 `.renderingMode(.template)`；深色态经 `ledgerCategoryTint(_:dark:)` 将原色通道向白提亮 35%，底块透明度深色 `0.22` / 浅色 `0.12` |
| **触觉反馈分级** | 键盘/分类/月份切换用 `UIImpactFeedbackGenerator(.light)`；分段/二级分类切换用 `UISelectionFeedbackGenerator`；保存结果用 `UINotificationFeedbackGenerator(.success / .warning)` |
| **分段胶囊组件** | `StatisticsChoicePicker` 常规字号使用主题自适应双/三/四段胶囊（浅色白卡+柔影，深色 `theme.soft` + `accent 0.35` 细边，`180ms easeOut`）；**全站 100% 原生 `.segmented` 已清零**；AX 大字号自动降级为原生 `.menu` |
| **表单舒展基建** | `LedgerForm` 全局内置 `defaultMinListRowHeight: 48` + `listSectionSpacing: 16`（统一覆盖全 App 63 个表单调用点）；其余裸 `List` / `Form` 均显式对齐 `theme.card` / `theme.background` / `theme.accentText` |
| **微交互时长** | 展开/收起、状态切换 `180–220ms`（`.easeOut` / `.easeInOut`）；抽屉 `220–300ms`；**禁止 > 400ms** 慢动画阻塞连续记账 |

### 2.4 品牌 App 图标与冷启动底色（`Assets.xcassets`）

- **三态 1024×1024 全出血 RGB 图标（`AppIcon.appiconset`）**：采用「清瓷玉账 · Celadon Ledger Wallet」像素级重合几何（后层错位页卡 + 前层清瓷账本钱包 + 右侧磁吸搭扣宝石 + 左侧几何 Apollo `"A"` 徽记），零透明通道（`hasAlpha: no`），无手动圆角遮罩：
  - `AppIcon-Light.png`（默认）：清瓷玉绿渐变 `#1D9D8E → #158073 → #0B584E` + 纯白浮卡；
  - `AppIcon-Dark.png`（`luminosity: dark`）：深墨清瓷底 `#1B2926 → #0D1110 → #060908` + 深玉磨砂玻璃 + `#56E3D2` 徽记；
  - `AppIcon-Tinted.png`（`luminosity: tinted`）：严格中性灰度（`R=G=B`）适配 iOS 18+ 着色模式。
- **启动过渡底色（`LaunchBackground.colorset`）**：浅色 `#F3F6F5` / 深色 `#0D1110`，与 `LedgerTheme.celadon.background` 逐像素一致，经 `Info.plist` `UILaunchScreen.UIColorName` 绑定消除冷启动白屏闪烁。

---

## 3. 信息架构与组件边界

### 3.1 全局底部液态玻璃导航坞（`ApolloCostiOSApp.dock`）
- 承载 4 个默认主 Tab（`账本` / `统计` / `资产` / `我的`），支持个性化排序与溢出 `更多` 菜单。
- **底部渐隐承托层**：外层铺设从 `theme.background.opacity(0)` → `0.88` → `1.0` 的全宽 `LinearGradient` ，根布局独立预留导航坞实际高度（`allowsHitTesting(false)`），避免列表滚动时在胶囊底栏下方透出半行文字造成穿帮。

### 3.2 核心域布局与交互（以 `a9fde13` 为准）

| 页面域 | 核心布局与职责 | 关键状态覆盖 |
| :--- | :--- | :--- |
| **账本首页（`LedgerHomeView`）** | 单行顶栏（账本胶囊 + `< 年月 >` + 搜索按钮，AX 大字号自动折双行且账本名不省略）→ 月度收支/预算 Hero 卡（AX 档标题与底行自动纵排）→ 默认折叠的 `消费日历`（收起态显示 `N 天有记录`，AX 档自动上下纵排不折词）→ 按日分组、逐笔独立账单卡，钱包置于右下金额下方并去掉重复币种 → 悬浮操作按钮（FAB）弹簧展开语音、截图、手工记账（保留底栏/悬浮自定义双形态与底部滚动安全边距） | 空月态、选中单日筛选态、超支态、无相机降级态（OCR）、恢复副本只读横幅、AX 超大字号无省略/断词折行 |
| **速记工作台（`QuickRecordSheet`）** | 清瓷双/三段胶囊顶栏（`StatisticsChoicePicker`，关闭圆钮带轻柔阴影）→ 一级分类网格（`…` 徽标指示子分类）→ 二级分类原地展开条（`+ 加二级` 为 `theme.soft` 柔底胶囊）→ 金额 Hero 框 → 选项胶囊条（**全量统一 SF Symbols 线框符号**，未选中补 `0.5pt` `theme.hairline` 细边）→ 备注与时间 → 带 `× ÷` 微条的 4×4 算式键盘；全部抽屉表单统一 `defaultMinListRowHeight: 48` + `listSectionSpacing: 16`，组合付款配平条接入 `ledgerMoneyDisplay` | 普通记账、跨币折算与双向反算、R06 组合付款配平、外链草稿确认（禁自动入账）、浅/深色图标提亮 |
| **统计与闭环（`StatsView`）** | 周期切换栏 → 收支卡次指标单行展示 → 分类按行手风琴展开并支持 R11 净额下钻。账单汇总表铺满卡宽，大字号可横滚。淡化柱状/折线切换，保留 R15 口径标题，模块可排序和隐藏 | 退款抵减净额对照、无数据空态、归档账本只读筛选（R09） |
| **资产与账户详情（`AssetsView` / `AccountDetailView`）** | 资产首页：净资产总览卡（只读 `截至今日` / `含未来流水` 胶囊 + 隐私眼睛）→ `自定义分组 / 按账户类型` 双视图分段切换与自定义分组筛选胶囊（已移除默认借贷双白卡，借入/借出收归 `…` 菜单）→ 外置分组头 + 每账户独立卡（类型、币种、备注可配置）。总览可选折算币种，关闭折算后按原币分别汇总；账户详情：清瓷摘要卡（`36×36` 类型图标 + 轻量化胶囊快捷操作条）+ 信用账单主题胶囊卡 + 外置浅灰月份头（右侧右对齐 **当月 `净变动` 小计**，溢出安全、隐私遮罩 `净变动 ••••` 且 VoiceOver 朗读「净变动已隐藏」、AX 超大字号纵排）/ 纯白容器卡（`34×34` 分类图标 + 左侧分类名〔随 `LedgerCategoryDisplayStyle`〕与日期/备注 + 右侧变动金额与右对齐 `余额` 快照 + `0.5pt` 左缩进细线 + R04 独立 `汇率` 胶囊）+ 右上角 `管理` 抽屉（删除空账户含校验码、红色主按钮与 `.confirmationDialog` 最终二次确认） | 无自定义分组自动回退按账户类型、空分组引导去新建、单分组筛选、隐私遮罩态（含 VoiceOver 播报全遮罩）、信用卡当期应还/逾期警示、归档账户只读、月份净变动小计、AX 超大字号纵排 |
| **L2 高频工具页（`BudgetCenterView` / `LedgerSearchView` / `LedgerBillDetail`）** | 预算中心：主题自适应 `周/月/年` 分段胶囊 + 单行紧凑日期 + 未设分类预算零红字/零空条（仅 `本期支出 ¥X · 未设预算`）+ 顶栏 `…` 去配置开关；搜索账单：纯粹检索工具条（无 `…` 设置开关）+ 快捷搜索清瓷卡 + 柔和投影汇总卡 + `insetGrouped` 清瓷结果卡（舒展行内距 `top/bottom: 8pt`、`LedgerBillRow` 内部 `spacing: 12pt/4pt`）；账单/统计筛选抽屉：`defaultMinListRowHeight: 48`、`listSectionSpacing: 16`、统一 `checkmark.circle.fill / circle` 勾选行（`minHeight: 36pt` + `padding(.vertical, 2)`，实际触控行高 ~54–69pt）；账单详情：统一 `theme.card` 表面（修复深色 `#1C1C1E` 漂移）+ `44×44` 分类图标 Hero 抬头 + 零退款支出单行轻量「登记退款」+ 红色「删除账单」；全站分类名按 `LedgerCategoryDisplayStyle`（`一级 + 二级 / 仅一级分类 / 仅二级分类`）统一渲染 | 已设/未设预算双态、零退款/有退款双态、跨币折算与汇率快照、浅/深色表面完全一致、三种分类展示层级即时切换 |
| **6 大专项中心（分期 / 报销 / 周期 / 存钱 / 模板 / 导入）** | 全部统一 `.inline` 顶栏 + 左置「关闭」+ 清瓷分段胶囊（报销/分期归档）+ 21 处表单/列表 `defaultMinListRowHeight: 48` / `listSectionSpacing: 16`；`ImportCenterView` 四层页面全量补 `theme.card` 消除深色系统灰漂移；`ReimbursementCenterView` / `RecurringView` / `TemplatesView` 全量接入 `LedgerCategoryDisplayStyle`；6 中心统一接入 `ledgerMoneyDisplay`（分期 `.milles` 保留 2–3 位高精度）；`SavingsView` 顶部柔底提示条 + 带触感清瓷操作胶囊；批量撤销报销使用 `theme.destructive` | 空态引导、深浅色一致表面、个性金额格式与三级分类展示、破坏性操作红化与二次确认 |
| **我的工作台（`SettingsView`）** | 本地头像、昵称与账本摘要组成个人名片。账本管理、数据安全、个性偏好、帮助关于四组共十项，一级中文目录均为四字、无副标 | 密码保护在「备份同步」内，云端同步保留 Phase 5，记账地图保留 Backlog |

**批量勾选方案 B**　首页和搜索共用长按入口，选中当前可编辑账单。未选显示「全选」，部分选中同时显示「全选」「清空」，全选后只显示「清空」。范围限定为当前账本可见且可编辑的记录。

### 3.3 P7-B 本机应用锁

- 「我的 → 备份同步 → 密码保护」显示设备能力与保护状态，开关双向验证。开启后提供立即、1、5、15 分钟四档和立即锁屏测试。
- 失活即在最上层覆盖不透明清瓷渐变与 `.ultraThinMaterial` 毛玻璃，遮住弹窗及草稿中的金额。锁屏展示盾牌锁、ApolloCost、账本已锁定、按设备能力命名的解锁按钮和失败提示。底层禁止交互和辅助功能访问。
- 冷启动首次激活、真正进入后台且达到延时或仍锁定时，各自动验证一次。系统认证面板短暂失活只遮挡，取消后保留手动重试。解锁前暂缓启动速记和外链草稿。
- 仅调用系统设备认证。应用锁保护界面，账本与备份的加密方式维持原状。验证范围见[交互定案第十六节](./IOS_1.0_IA_AND_UX_REDESIGN.md)。

---

## 4. 4 维源码契约核查表

| 验收维度 | 核查内容 | 当前验收状态 |
| :--- | :--- | :--- |
| **1. 视觉与 Token 契约** | `LedgerTheme.swift` 4 配色 × 浅/深表面色值、3 语义色、中性柔影、模板图标深色提亮、分段胶囊、L1/L2 外置浅灰头/`0.5pt` 缩进细线及 `LedgerBillDetail` 统一 `theme.card` 表面均与 `DESIGN.md` 一一对应 | 已通过（P1–P4 核验） |
| **2. 数据与字段契约** | Schema v45 不变，所有金额/汇率/退款/报销/预算/日均收入与 `LedgerIOSAssetGroupingProjection`、`LedgerCategoryDisplayStyle` 均由 `ApolloCostCore` 只读产出，视图层零硬编码假字段 | 已通过（193/193） |
| **3. 状态与行为回归** | 截图记账移入悬浮菜单、首页/日历 AX 无省略/断词、未设预算零误报超支、搜索/预算去配置开关、零退款支出减噪、账户详情独立 `汇率` 胶囊与快照余额右置、全站删除红化与二次确认、筛选舒展行高及 7 项纯 iOS/Core 本地门禁全通过 | P7-B 本地门禁 7/7，设备认证待实机复核 |
| **4. 真实渲染证据** | `iPhone 18 Pro`（iOS 27.2）完成 L0–L1 主干（P1–P3）、L2 高频页（P4/P4.1）、速记工作台 + 6 大专项中心（P5）、全站清瓷收口（P6 + P7-A）与 AppIcon 实屏（P7-C）；专用预览模拟器 `Apollo Cost`（UDID `A37017A6-305D-48E4-A626-354FB8D8ABC6`）完成 P7-B、P8、P9 v2「周期管理」、「我的」4 组 8 一级目录（`c4e714e`）及 **P02 清瓷付费墙、任务中心、兑换码、4 配色桌面图标与全站 `免费 / Pro` 徽标**全部实屏核验 | 以上批次已核验（P7-B 生物识别与 StoreKit 沙盒交易待真机/Scheme 绑定复核） |
