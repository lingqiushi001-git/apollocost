---
title: ApolloCost 待拍板财务与产品规则清单（v0.9 转向 1.0 基线）
domain: 财务产品
source_bot: Antigravity
type: 产品决策清单
status: 待验收
date: 2026-12-07
---

# ApolloCost 待拍板财务与产品规则清单（v0.9 → 1.0）

本文档用于在终止“原版 1:1 复刻刷屏回归”后，将现有 **v0.9 财务原型（97 个 Swift 文件 / 约 49,561 行代码 / Schema v44）**正式收敛为 **ApolloCost 1.0 自主产品基线**。

- **使用方式**：请你先按文末指南完成 `0ee632` 实机 10 分钟摸底，再逐项勾选下方各决策项的 `[ ]`，补充备注即可作为后续 PRD（产品需求文档）与工程改造输入。
- **状态口径**：表中“当前 v0.9 已验证行为”均基于既有合成账本实窗回执或源码回归记录，尚待你拍板定稿。

---

## 一、产品定位与路线切换（P01–P02）

| 编号与主题 | 当前 v0.9 已验证行为 / 现状 | 备选方案 | 财务产品视角建议 | 你的拍板 |
|---|---|---|---|---|
| **P01**<br>放弃“原版 1:1 视觉复刻”并冻结 v0.9 基线 | 当前主干源码已升格至 [prototype/](file:///Users/apollo/Workspace/apps/Apollo-Cost/prototype)（原 `same-day-cutoff-fix-20261206/prototype`，97 个 Swift 文件，约 49,561 行，Schema v44）；工作区缺少原版五页同条件配对图且不打开原版（见 [HANDOFF.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/HANDOFF.md)）。 | A. 正式冻结为 v0.9 基线：放弃视觉 1:1，将最新修复源码升格为唯一主干、初始化 Git 并归档历史回执。<br>B. 继续寻找旧归档中的原版配对图，维持 1:1 视觉对齐目标。 | **选 A**：底层重财务引擎已打穿，再追求像素级 1:1 边际收益极低，应立刻收口工程基线转向自主产品设计。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **P02**<br>Mac 1.0 功能边界与发力重点 | 基础记账、多账本/多币种/汇率、预算结转、退款报销、模板周期分期、导入导出与带附件备份恢复已具备雏形；定位/地图、Touch ID、会员付费、跨设备 iCloud 同步未完成或暂缓（见 [MAC_FEATURE_COVERAGE.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/MAC_FEATURE_COVERAGE.md) 与 [STAGE_EXECUTION_PLAN.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/STAGE_EXECUTION_PLAN.md)）。 | A. **极简原生 Mac 记账体验优先**：1.0 暂缓定位/地图、Touch ID、会员与 iCloud 同步，先打磨高频记账、对账、统计体验。<br>B. **AI 财务工作台优先**：在稳定基础记账上，重点投入截图/账单智能识别、自动分类对账与财务洞察。<br>C. 先做 iCloud 多端同步再谈体验与 AI。 | **选 A+B 渐进**：1.0 先砍掉重包袱（位置/地图/会员/复杂同步），用“顺滑桌面交互 + 智能导入/对账”建立个人核心价值。 | `[ ] A`<br>`[ ] B`<br>`[ ] A+B（推荐）`<br>`[ ] C`<br>备注： |

---

## 二、账务核心与收支边界（R01–R04）

| 编号与主题 | 当前 v0.9 已验证行为 | 备选方案 | 财务产品视角建议 | 你的拍板 |
|---|---|---|---|---|
| **R01**<br>零金额收支 / 转账 | 当前允许保存 `¥0` 的普通支出、收入和转账，账户余额不变，重启可搜索（见 [entry-zero 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/entry-zero-native-026-20261206/验收记录.md)）。 | A. 表单强校验，禁止保存 `0` 金额普通收支与转账。<br>B. 保持允许 `0` 金额保存（用于打卡/占位）。<br>C. 仅允许免费赠品类的 `0` 元收支，禁止 `0` 元转账。 | **选 A**：财务记账应杜绝无效零额流水污染列表与均值统计，误点保存更应及时拦截。 | `[ ] A（推荐）`<br>`[ ] B`<br>`[ ] C`<br>备注： |
| **R02**<br>同账户转账 | 当前允许转出与转入同时选择同一账户并保存成功，账户余额和收支汇总不变（见 [transfer-swap 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/transfer-swap-native-026-20261206/验收记录.md)）。 | A. 表单直接拦截“同账户互转”，提示选择不同转入账户。<br>B. 保持允许同账户转账（仅当有内部手续费/优惠记录需求时可用）。 | **选 A**：同账户自转在绝大部分情况下属于用户误选，直接拦截可避免无意义流水。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R03**<br>超额退款与原支出改低边界 | 1) `¥2.20` 支出已退 `¥1` 后再退 `¥1.50`（累计 `¥2.50`）可保存，多出 `¥0.30` 计为退款收入（见 [refund-over 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/refund-over-native-026-20261206/验收记录.md)）。<br>2) 允许将已退款的原支出金额改低至低于已退款额（曾出现 `¥1` 支出关联 `¥2` 退款时辅助树显示 `-¥0.00` 的展示异常，见 [refund-edit 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/refund-edit-native-026-20261206/验收记录.md) 与 [前三阶段验收表](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/前三阶段验收表_历史快照_20261207.md#L168)）。 | A. 禁止改低原支出至低于累计已退金额；若实际发生超额赔付/退运费，引导将超出部分记为独立“其他收入/赔付收入”或显式确认转为退款净收入。<br>B. 允许超额退款直接净抵并计入退款收入，但修复“实际收入”符号展示，禁止负支出显示为 `-¥0.00`。 | **选 A（或 B 配合严格展示修正）**：编辑原单据时必须拦截“原额 < 已退额”以防账务倒挂；退款超额部分建议单独归类为赔付/其他收入更清晰。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R04**<br>跨币转账账户明细展示口径 | CNY 银行卡转 `¥8` 至 USD 钱包（汇率 8，目标 `$1`）后，美元钱包明细行显示 `+¥8.00` 而非目标账户原币 `+$1.00`（见 [foreign-transfer 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/foreign-transfer-native-026-20261206/验收记录.md)）；美元支出人民币退款后，原流水行仍显示 `-$1`（见 [foreign-refund 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/foreign-refund-native-026-20261206/验收记录.md)）。 | A. **账户视角优先**：账户明细行主金额统一显示**该账户自身币种**（如美元钱包显示 `+$1.00`），副文案标注原始金额与折算汇率（`来自 ¥8.00 @ 8.0`）。<br>B. 维持展示流水主币种 `+¥8.00`。 | **选 A**：对账时用户核对美元账户流水看的是美元入账额与美元余额递推，主金额用源币种会导致无法心算核对。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |

---

## 三、报销与组合付款（R05–R07）

| 编号与主题 | 当前 v0.9 已验证行为 | 备选方案 | 财务产品视角建议 | 你的拍板 |
|---|---|---|---|---|
| **R05**<br>批量短款报销分配与结清 | 两笔待报合计 `¥12`（`¥10 + ¥2`）实收 `¥9` 时，自动结清两笔并生成 `¥3` 差额支出；分摊记录为 `¥10` 得 `¥9`、`¥2` 得 `¥0`（见 [claim-batch 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/claim-batch-native-026-20261206/验收记录.md)）。 | A. 结案前让用户二选一：**“差额转为个人承担（直接结案）”** 或 **“保留余量继续待报”**；直接结案时按比例分摊或显式列示每笔实收与自付差额。<br>B. 维持当前顺序核销并直接结清。 | **选 A**：按顺序把后一笔分摊成 `¥0` 结案容易在后续单笔回溯或退款时引发歧义，增加二选一开关与清晰明细可彻底消除黑盒感。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R06**<br>组合付款（多账户共付）部分报销 | 支持组合付款全额报销与少报直接结案，**禁止**“部分报销 + 差额留待报”，尝试时会明确弹出分账限制提示并阻止写入（见 [split-claim 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/split-claim-native-026-20261206/验收记录.md)）。 | A. 1.0 维持该限制（组合付款仅支持全额报销或一次少报结案）。<br>B. 投入开发组合付款的多账户按比例部分报销拆分与撤销回算。 | **选 A**：组合付款叠加多次部分报销的状态机与撤销回滚复杂度极高、真实场景极少，1.0 保持边界清晰更稳妥。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R07**<br>跨账本待报销操作权限 | 在主账本按全部/指定隔离账本查看统计进入报销管理时，跨账本待报条目仅只读展示，提示切换至对应账本处理（见 [claim-crossbook 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/claim-crossbook-native-026-20261206/验收记录.md)）。 | A. 保持“跨账本只读 + 一键跳转切换目标账本后再报销”。<br>B. 允许在当前视图直接跨账本核销入账。 | **选 A**：避免报销入账误入当前活动账本的账户导致跨账本串账。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |

---

## 四、账户、账本与资产统计（R08–R11）

| 编号与主题 | 当前 v0.9 已验证行为 | 备选方案 | 财务产品视角建议 | 你的拍板 |
|---|---|---|---|---|
| **R08**<br>归档账户与资产统计联动 | 归档账户时可同时勾选“排除资产统计”；但**取消归档时不会自动恢复计入资产**，需用户另行手动开启（见 [account-archive-exclude 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/account-archive-exclude-native-026-20261206/验收记录.md)）。 | A. 取消归档时弹窗询问“是否同时恢复计入总资产/净资产”，或记录归档前状态自动恢复。<br>B. 保持取消归档后仍需用户手动去开关“计入资产”。 | **选 A**：恢复使用的账户默认应该参与资产核算，否则极易漏算净资产且用户不易察觉。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R09**<br>已归档账本是否计入全局统计 | 隔离账本归档后不再出现在活动账本列表，但“全部账本”年度收支统计仍包含该已归档账本的流水（见 [book-archive 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/book-archive-native-026-20261206/验收记录.md)）。 | A. 全局统计默认包含已归档账本（保证个人历史收支连续），并在筛选器提供“排除已归档账本”开关。<br>B. 归档账本默认从全局统计排除，仅查历史专项时勾选包含。 | **选 A**：账本归档通常是“专项/旧年结束封存”，历史全年统计应保留完整事实，加一个过滤开关即可兼顾。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R10**<br>存钱计划与真实账户联动 | 存钱计划存入/取出仅更新计划进度（`¥10 → ¥7`），**不生成常规流水，也不增减关联银行卡余额**；界面有明确说明仅更新进度（见 [savings 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/savings-native-026-20261206/验收记录.md)）。 | A. 1.0 保持虚拟心愿/存钱进度条（不搅动真实账户余额），优化说明文案避免误解。<br>B. 接入真实账户资金划转或冻结额度扣减。 | **选 A**：个人记账中“存钱目标”多为心理预算锚点，强绑定真实账户极易和银行卡对账冲突；1.0 保持轻量即可。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R11**<br>统计分类钻取的列表金额口径 | 含部分退款的支出（如原支出 `¥12.30`、退 `¥2.00`），统计分类汇总为净额 `¥10.30`，但钻取进入的流水列表行辅助/展示仍为原金额 `-¥12.30`（见 [statistics 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/statistics-native-026-20261206/验收记录.md)）。 | A. 在统计分类钻取视图中，列表行主金额统一显示**净支出 `-¥10.30`**，并在副标标注 `原 ¥12.30 · 已退 ¥2.00`。<br>B. 维持列表行显示原流水发生额 `-¥12.30`。 | **选 A**：统计页最忌“上方汇总与下方明细加总对不上”，净额展示加原额副标是最标准的财务钻取体验。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |

---

## 五、导入、周期、分期与细节技术债（R12–R15）

| 编号与主题 | 当前 v0.9 已验证行为 | 备选方案 | 财务产品视角建议 | 你的拍板 |
|---|---|---|---|---|
| **R12**<br>导入部分重叠处理与换行兼容 | 1) 微信 CSV 若同时包含“已导入编号”和“新编号”，整批只读、无法提交新行（见 [wechat-overlap 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/wechat-overlap-native-026-20261206/验收记录.md)）。<br>2) 模板 CSV 曾出现拒绝 LF 行尾、仅接受 CRLF 的情况（见 [csv-refund 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/csv-refund-native-026-20261206/验收记录.md)）。 | A. 改为**“标记重复行并默认跳过，允许勾选导入其余新行”**，同时全面兼容 LF / CRLF 行尾与 UTF-8 BOM。<br>B. 维持整批严格拒绝（用户需自行裁剪 CSV）。 | **选 A**：用户从微信/支付宝导出的月度账单天然有日期重叠，不能只因为重复了一天就卡死整批导入。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R13**<br>周期自动执行与漏期策略 | 当前仅在应用处于前台激活时自动入账**当天**到期计划；历史漏期（如昨日）保持待手动补记，防止无感补记造成混乱；另编辑未入账计划会重置期次 ID（见 [recurring-overdue-active 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/recurring-overdue-active-native-026-20261206/验收记录.md) 与 [recurring-edit 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/recurring-edit-native-026-20261206/验收记录.md)）。 | A. 保持“当天自动入账 + 历史漏期明确角标提示后手动补记”；优化编辑计划时的期次防重标识。<br>B. 启动时静默补记所有历史漏期。 | **选 A**：跨月/长期未开 App 后静默补记几十笔账单极易惊吓用户，漏期走人工确认更安全。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R14**<br>分期还款关联与消费转分期 | 分期计划入账生成的支出流水与计划双向关联，但还款转账不携带分期关联字段（见 [installment 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/installment-native-026-20261206/验收记录.md)）；“已入账普通消费后续转为分期”规则未定（见 [HANDOFF_NEW_CHAT_20261204.md](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/HANDOFF_NEW_CHAT_20261204.md)）。 | A. 1.0 保持分期按期生成信用卡消费、按信用卡总账单统一还款；“已入账消费转分期”排入 v1.1+。<br>B. 1.0 即设计消费转分期（作废/冲销原消费并拆本金利息计划）。 | **选 A**：信用卡还款在现实中往往是整张账单合还，不必硬绑单笔分期；消费转分期等 v1.0 上手后再定。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |
| **R15**<br>已知工程细节债务清理 | 1) 资产趋势切换总资产/负债时，辅助树标题仍为「净资产趋势图」（见 [asset-chart 回执](file:///Users/apollo/Workspace/apps/Apollo-Cost/archive/recovery-20261205/flow-performance-fix-20261206/asset-chart-native-026-20261206/验收记录.md)）。<br>2) 从账单移除图片附件后，无引用的物理文件仍留在 `attachments/` 未回收。<br>3) 清空分类预算后账本留存零额记录；部分报销/借贷测试会残留空的系统分类（见 [前三阶段验收表](file:///Users/apollo/Workspace/apps/Apollo-Cost/docs/archive/前三阶段验收表_历史快照_20261207.md#L104)）。 | A. 冻结 v0.9 基线后，列为 1.0 首轮低风险体验打磨清单统一清理。<br>B. 暂不处理，待功能大改时顺带处理。 | **选 A**：标题同步与孤立附件清理成本低、收益明确，适合放在第一轮代码收口顺手解决。 | `[ ] A（推荐）`<br>`[ ] B`<br>备注： |

---

## 附：`0ee632` 本人 10 分钟实机摸底核对指南

> **环境状态（已就绪）**：独立异常合成账本已完整复制到 `0ee632` 同级目录（SHA-256 与原异常样本一致为 `b6c432…`，原样本未受任何修改）。启动前请确认没有其他旧版 `ApolloCost` 进程正在运行。

### 1. 应用路径（请直接从 Finder 或终端打开此路径）
`/Users/apollo/Workspace/apps/Apollo-Cost/ApolloCost-QA/same-day-cutoff-20261207/ApolloCost.app`

### 2. 第一步：30 秒验证同日开户跨币修复（最关键）
* **旧版 `026410` 异常表现**：虚构银行卡转出 `¥8.00` 至当天新建零余额「026隔离美元钱包」（测试汇率 `1 USD = 8 CNY`），显示 `银行卡 ¥60.34`、`美元钱包 $0.00`、`净资产 -¥194.09`。
* **本次 `0ee632` 预期表现**（待你实机确认）：
  1. 进入**资产**页：应看到「026隔离美元钱包」余额恢复为 **`$1.00`**，银行卡仍为 `¥60.34`，全局**净资产由 `-¥194.09` 恢复为 `-¥186.09`**。
  2. 点开美元钱包查看**账户明细**：确认那笔 `¥8` 跨币转入记录存在且金额显示情况（可顺便对照上方 **R04** 决策）。
  3. **冷启动复核**：完全退出 App（`Cmd+Q`）后再次打开，确认 `$1.00` 与 `-¥186.09` 保持不变。

### 3. 第二步：2 分钟新建同日场景验证
* 在该测试账本中，新建一个今日期初余额为 `¥0`（或非零）的账户，立刻记一笔今日转账或收支，确认首页与资产页余额即时刷新且重启不丢失。

### 4. 第三步：5 分钟真实产品手感摸底（请记下你的真实感受）
以**真实财务产品设计师 & 日常使用者**身份逛一遍以下界面，无需对照原版，只记录“哪些地方让你觉得卡手/别扭/多余”：
* 记一笔（支出 / 收入 / 转账）的表单顺序、计算器键盘与快捷选项；
* 首页总览与日历的视觉密度、信息主次；
* 统计钻取、预算进度、报销管理与设置页的层级结构。

> 摸底完成后，只需把 **3–5 个最直观的体验槽点**连同上方 **P01–P02、R01–R15** 的勾选结论发回，我们即可基于 `v0.9-baseline` 分步输出 ApolloCost 1.0 产品规划与设计改造方案。
