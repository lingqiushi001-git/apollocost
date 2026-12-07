---
title: ApolloCost iOS 1.0 原型设计说明（方案 A · 清瓷液态玻璃定版）
domain: 财务产品
source_bot: Antigravity
type: 界面设计说明
status: 已定版
date: 2026-12-07
---

# ApolloCost iOS 1.0 界面设计说明（定版基线）

## 1. 定选方案与产品约束

- **唯一设计基线**：**方案 A「清瓷液态玻璃 · Liquid Celadon」**（主文件：[design-a-celadon-glass.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-a-celadon-glass.html)，共享全功能状态内核：[shared-core.js](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/shared-core.js)）。
- **选型依据**：在方案 A（清瓷液态玻璃）、[方案 B（晴光金融工作台）](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-b-finance-desk.html) 与 [方案 C（墨玉多币账阁）](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/compare/design-c-obsidian-wallet.html) 的真机尺寸（`393×852pt`）横向比对后，由用户拍板选定方案 A 并完成多配色、夜间模式、交互图表与一/二级自定义分类补齐验收。
- **全量功能承接原则**：iOS 1.0 界面保持低密度、国内 3 秒单手速记习惯，但业务能力与 Mac `v0.9-baseline` **100% 全量对等**（复杂分期、周期调度、多币种折算、CSV/OCR 导入及 31 项设置通过抽屉与二级页渐进披露，不做业务能力裁剪）。
- **历史与对比留存说明**：早期单文件探索稿 [ios-prototype/index.html](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/index.html)（存储键 `apollocost_ios_v2_state`）与对比稿方案 B/C 保留作视觉演变参考，不再作为后续工程实现基线。

---

## 2. 视觉系统：4 套主题配色 × 浅/深夜间模式 × 3 套语义色

### 2.1 四套主题配色矩阵（已于 `design-a-celadon-glass.html` 实装验收）

| 配色代号 | 中文命名 | 浅色画布 / 卡片 / 主强调 (`--bg` / `--card` / `--accent`) | 夜间画布 / 卡片 / 主强调 (`data-theme="dark"`) |
|---|---|---|---|
| `celadon`（默认） | **清瓷玉绿** | `#F3F6F5` / `#FFFFFF` / `#158073` | `#0D1110` / `#161D1C` / `#26C6B3` |
| `cobalt` | **晴光金融蓝** | `#F3F6FA` / `#FFFFFF` / `#1B6EF3` | `#0C1017` / `#141B26` / `#5294FF` |
| `warmtea` | **暖杏茶褐** | `#FAF7F2` / `#FFFDF9` / `#8C5A37` | `#14100D` / `#1E1814` / `#D49A6A` |
| `graphite` | **极简石墨** | `#F4F5F7` / `#FFFFFF` / `#2D3748` | `#0D0E10` / `#17191C` / `#D1D5DB` |

### 2.2 语义色隔离与双轨字体

- **中性底隔离原则**：所有承载收支金额的月度摘要浮卡、流水明细卡与图表卡片均采用纯白/深墨中性表面，不在高饱和色底板上直接叠加收支数字；支持兼容 Mac [LedgerAppearance.swift](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype/Sources/LedgerAppearance.swift) 的 **3 套收支语义色切换**（默认红支绿收 `#D64535 / #16854C`、绿支红收 `data-color-mode="1"`、橙支蓝收 `data-color-mode="2"`；夜间模式下同步提亮至高对比色阶），转账统一使用 `#1D75D6`（夜间 `#69ADFF`）。
- **字体双轨排版**：大额 KPI 主数字、总资产与计算器大键盘采用本地 [ICDIN-Bold.ttf](file:///Users/apollo/Workspace/apps/Apollo-Cost/ios-prototype/fonts/ICDIN-Bold.ttf)；中小字号账单流水、日期及图表刻度统一采用系统 `tabular-nums`（等宽数字），兼顾辨识张力与扫读精度。

---

## 3. iOS 26 液态玻璃（Liquid Glass）导航架构与全页设计

严格贴合 `393×852pt` 物理安全区（顶部灵动岛状态栏 + 底部 Home Indicator，适配暗色模式下深色半透明毛玻璃底座 `--glass-pill` / `--glass-border`）：

1. **底部液态玻璃导航坞（`.lg-dock`）**：
   - **左侧 4-Tab 半透明悬浮胶囊（`.lg-pill`）**：`账本` / `统计` / `资产` / `我的`（选中项以主题轻胶囊 `--glass-active` 高亮）。
   - **右侧独立圆形悬浮按钮（`.lg-ai-fab`）**：独立 `✦` 星芒图标按钮，点击呼出 `AI 财务助手` 全屏占位页（`#ai-overlay`，明确标注 **Phase 6 远期预留、现阶段暂缓**，规划自然语言检索、对话记账与智能统计分析）。
   - **速记触发**：账本页核心区配备悬浮记账入口与模板/导入/OCR 快捷入口，配合顶栏多账本切换、多币种切换（`CNY`/`USD`/`HKD`/`GBP`）及搜索入口。
2. **统计 Tab（3 大可交互 SVG 矢量图表，对应 Mac 端 `ReplicaStatistics.swift` 等引擎）**：
   - **收支趋势图**：支持柱状图 / 折线图一键切换，支持切换支出/收入/结余口径，配备均值参考线与可点击节点。
   - **分类占比环形图（Donut Chart）**：多色环形弧段配中心净额汇总，支持点击分类下钻与一/二级分类占比排行联动。
   - **资产趋势折线面积图**：支持净资产/总资产/总负债切换，「截至今天」实线与未来虚线分段展示，完整对应 Phase 3 工程实现。
3. **3 秒速记抽屉与自定义一/二级分类体系（对应 Mac `ReplicaCategories.swift`）**：
   - 全屏速记抽屉（`#record-overlay`）：分段切换「支出 / 收入 / 转账」、多币种汇率实时换算提示（`= ¥...`）、分类网格、独立算式金额 Hero 区、账户与备注栏、4×4 四则运算键盘（含 `再记` 与 `完成`）。
   - **二级分类无缝选择**：带子分类的一级分类图标角标显示 `…` 指示，点击后即时展开二级分类胶囊选择条，并内置 `+ 加二级` 快捷按钮。
   - **自定义分类管理器（`openCategoryManager`）**：支持直接从速记网格 `+ 自定义` 或设置入口进入，自定义名称、图标、配色、收支类型与归属一级/二级层级，即时持久化并同步可选。
4. **高优先导入、OCR、多币与完整专业功能域（由 `shared-core.js` 驱动）**：
   - 覆盖 4 币种（`CNY`/`USD`/`HKD`/`GBP`）原币/折算/三向汇率面板、模板 CSV/XLSX 导入与导入历史、微信 CSV 解析、12 图离线 Vision OCR 批次确认与手动补录、分期/周期/借贷/存钱目标/预算结转抽屉，以及 31 项系统设置目录全覆盖。

---

## 4. 实拍验收记录（升级版方案 A · `a-upgraded`）

- **静态语法校验**：`shared-core.js` 经 `node --check` 零语法错误，持久化键名为 `apollocost_compare_v3`。
- **5 态实拍验收（`393×852pt`，截图留存于 [a-upgraded/](file:///Users/apollo/Workspace/apps/Apollo-Cost/.oil-ui/ios-compare-v3/shots/a-upgraded)）**：
  1. `stats-charts`（统计页 3 大 SVG 图表联动）；
  2. `record-subcat`（速记抽屉一级 `…` 徽标与二级分类展开条）；
  3. `custom-cat`（自定义分类管理器新增与落地）；
  4. `dark-mode`（夜间模式 + 深色 Liquid Glass 底栏）；
  5. `palette-warmtea`（暖杏茶褐多配色切换）。
- **验收指标**：全部 5 态截图实测 **0 控制台错误、0 横向溢出、0 破图、0 可读性检查警告**，正式作为 Phase 1–4 原生 SwiftUI 开发视觉与交互定版参考。
