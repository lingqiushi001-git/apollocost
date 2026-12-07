---
title: ApolloCost 前三阶段验收与迁移交接
domain: 财务产品
source_bot: Codex
type: 项目交接
authority: 项目当前执行断点
status: 待验收
date: 2026-12-07
---

# ApolloCost 交接：先验证同日开户余额修复

本交接记录截至 2026-12-07 本次暂停点。任务是沿用 [阶段执行计划](STAGE_EXECUTION_PLAN.md)，持续完成 ApolloCost **前三阶段**的复刻和验收，最终交付可复验候选及逐项验收表。以 [当前验收表](recovery-20261205/前三阶段验收表_当前.md) 和各批回执为证据；本文件补充该表最后一条之后的构建结果。表中按时间追加的旧“当前候选”和计划中较早授权均须结合日期阅读，不覆盖本交接的最新约束。

**范围与红线：**只用独立候选和合成账本；不打开原版 iCost，不访问真实账本、iCloud 或修改系统权限，不进入第四阶段。关键桌面流程要实际操作；编译、源码检查、自动回归、旧哈希结果均不能算新哈希实窗通过。无原版同条件材料或规则未定就记为「待验」，不宣称 1:1。每项记录候选哈希、样本、实际结果与下一项；同一时间只运行一个批次；已有当前版本有效证据不重测，哈希变化后关键流程须对新版本重新实测。遇材料或权限阻碍，记录具体原因并继续独立事项。

## 当前版本与安全断点

| 身份 | 状态及 SHA-256 | 证据口径 |
|---|---|---|
| 现有验收候选 `026410` | 执行文件 `0264101461b099ae2c8bc8aa93f49d15a5c3f8ba7d6970e64947407a385a9f8f` | 下述实窗结果只属于此哈希及相应样本；跨币目标余额有明确失败。 |
| 新同日开户修复候选 `0ee632` | 执行文件 `0ee632d84f56b7924c1bb159ac9db97bd544f43486a7a59f21aa9c176fcf26d6` | 2026-12-07 构建已完成、签名校验成功；**尚未启动、尚无实窗通过证据**。其同级尚无数据目录，暂不提升为已验候选。 |
| 自动回归 | 修复源码的目标回归 18 项通过；相关跨币转账 265、信用币种 64、账户分组 146 项通过 | 这是隔离源码自动结果，不能算 `0ee632` 桌面通过。详见 [修复回归](recovery-20261205/flow-performance-fix-20261206/same-day-cutoff-fix-20261206/相关回归.md) 和 [红测记录](recovery-20261205/flow-performance-fix-20261206/same-day-cutoff-fix-20261206/红测记录.md)。 |

中断时构建进程已自然结束，返回码 0；本次核查没有发现 ApolloCost、iCost 或 Swift 编译进程。验收表末尾写“新候选尚未构建”是构建前的历史状态，以本段为最新断点。独立修复源码在 [same-day-cutoff-fix-20261206/prototype](recovery-20261205/flow-performance-fix-20261206/same-day-cutoff-fix-20261206/prototype/)；项目根的 `prototype/` 是历史源码，不能直接当作最新修复源。

### 第一项：用新哈希实窗验证跨币缺陷

1. 迁移完成后先只读核对下方路径、候选哈希和合成账本哈希，确认无其他候选占用桌面。不要直接启动缺少同级数据的新包：便携预览可能自动创建空账本，导致误验。
2. 将下方 `zero-026-20261206/ApolloCost Preview Data` **完整复制为新的、与 `0ee632` App 同级的独立数据目录**，保留隐藏标记和所有伴随文件；复制前后核对 `ledger.json` 的 `b6c432…` 哈希，保留原样本，不能覆盖旧候选数据。迁移目的地由后续实际工作区决定；本次未复制。
3. 用原生桌面工具按 App **完整路径**启动新副本，核对旧异常样本：虚构银行卡转出 ¥8，流水已有目标 $1；旧候选显示银行卡 ¥60.34、美元钱包 $0、净资产 -¥194.09。按修复预期应看到美元钱包 $1、以测试汇率 8 折算后净资产 -¥186.09；这些是**待验证预期**，并非当前实窗结果。核对两端余额、账户明细、流水 ID／外币快照、资产与统计，正常重启再核对。详见 [旧候选异常回执](recovery-20261205/flow-performance-fix-20261206/foreign-transfer-native-026-20261206/验收记录.md)。
4. 再在新版本的合成账本中实窗新建当天账户及跨币转账，覆盖用户确认的规则与重启；记录新 App 哈希、样本、实际结果和下一项。新版本余额逻辑影响较广，还需逐项复验普通收支／转账、预算、退款报销、账户、周期、导入及其他关键流程，不能沿用 `026410` 通过结论。

**已确定的业务规则：**同日账单按录入时刻与开户时刻判断：开户后录入计入，开户前已存在的同日流水不重复计入。修复源码还对同日有效流水采用录入时刻排序及日内截止；非同日仍按账单日期。特别验证非零期初、真正前一日、余额调整顺序、历史截止、共享账本和溢出拒写，避免丢账或重复计入。

## 三阶段证据与待验

以下回执均位于 [flow-performance-fix-20261206](recovery-20261205/flow-performance-fix-20261206/)；相对链接指向本项目内证据。表格是范围索引，完整样本和变化以 [验收表](recovery-20261205/前三阶段验收表_当前.md) 及单项回执为准。

| 阶段 | `026410` 已实际操作的样本 | 尚待验证 |
|---|---|---|
| 一：转账、支出、收入、首页、账单详情 | 五页候选侧截图及辅助树；普通收支、转账保存再记、取消草稿及冷启动；手续费／优惠增删；收支图周月年、选点及刷新。见 [五页候选截图](recovery-20261205/flow-performance-fix-20261206/five-pages-native-026-20261206/验收记录.md)、[普通收支](recovery-20261205/flow-performance-fix-20261206/ordinary-next-native-026-20261206/验收记录.md)、[转账](recovery-20261205/flow-performance-fix-20261206/transfer-next-native-026-20261206/验收记录.md)、[图表](recovery-20261205/flow-performance-fix-20261206/chart-native-026-20261206/验收记录.md)。 | 五页的原版与候选同数据、同窗口、同主题、同缩放配对、叠图及其余状态；新哈希全部待重新实窗。候选图不能当原版对照。 |
| 二：设置、预算、退款报销、账户及其他页面 | 月预算超支／零／正；部分、多次退款和部分报销；跨账本只读、批量少报、分类归档、标签分组；账户归档、信用卡及借贷；合成存钱样本。见 [预算](recovery-20261205/flow-performance-fix-20261206/budget-three-native-026-20261206/验收记录.md)、[部分报销](recovery-20261205/flow-performance-fix-20261206/partial-claim-native-026-20261206/验收记录.md)、[批量报销](recovery-20261205/flow-performance-fix-20261206/claim-batch-native-026-20261206/验收记录.md)、[存钱](recovery-20261205/flow-performance-fix-20261206/savings-native-026-20261206/验收记录.md)。 | 跨币余额缺陷的新版本实窗；其余页面、边界、账户／统计关联及原版规则；真实 VoiceOver（旁白）未验，辅助树不等同实际朗读。 |
| 三：模板、周期、分期、导入导出、备份、持久化、升级 | 模板编辑应用及重启；当天周期自动执行、漏期手动补记及重启去重；两期分期及还款；微信长编号 CSV、模板 CSV／退款、单表 XLSX、重放；Excel 导出、JSON 备份预检／文件比较；合成 schema 43→44 与重启。见 [模板](recovery-20261205/flow-performance-fix-20261206/template-edit-native-026-20261206/验收记录.md)、[周期对照](recovery-20261205/flow-performance-fix-20261206/recurring-overdue-active-native-026-20261206/验收记录.md)、[分期](recovery-20261205/flow-performance-fix-20261206/installment-native-026-20261206/验收记录.md)、[微信 CSV](recovery-20261205/flow-performance-fix-20261206/wechat-native-026-20261206/验收记录.md)、[导出备份](recovery-20261205/flow-performance-fix-20261206/export-backup-native-026-20261206/验收记录.md)、[升级](recovery-20261205/flow-performance-fix-20261206/upgrade43-native-026-20261206/验收记录.md)。 | 恢复副本独立实窗写入、真实进程中断／断电回滚、更多导入格式及升级版本、周期并发与其他分期；原版格式和规则。导入写入失败、备份发布前失败目前另有[自动故障注入](recovery-20261205/flow-performance-fix-20261206/import-write-failure-026-20261206/验收记录.md)及[自动备份回归](recovery-20261205/flow-performance-fix-20261206/synthetic-backup-failure-026-20261206/验收记录.md)，不能代替实窗中断。 |

## 已知问题、参考与操作边界

- **跨币重大金额缺陷：** `026410` 对当天新建零余额 USD 账户，从 CNY 转 ¥8 时保存了目标 $1，但 USD 余额仍 $0、净资产少 ¥8，重启保留。新源码已按上述用户规则修改，`0ee632` 实窗仍待验。账户明细转入行显示 `+¥8`，其原币展示口径也待原版核对。
- **启动问题须区分：**此前项目原位置的历史 `bc166e` 与 `87f604` 进程曾卡在 `LedgerPortablePreview.prepare → Data(contentsOf:) → __open`，无窗口；标记可只读、未发现明确权限拒绝，根因未证实，见 [诊断](recovery-20261205/refund-display-fix-20261206/诊断.md)。独立 QA 目录中的 `026410` 已多次启动并完成实窗测试；另一轮 `319f2e` 首次读取超时与首页计算热点相关，不能据此解释前述 `__open`。新 `0ee632` 尚未启动，不能宣称所有启动问题已解决。不得改权限、删除标记或绕过校验。
- **原版材料缺口：**快速迁移包省略大批历史截图；项目内有历史矩阵与少量原版辅助树，但未找到可确认的五页同条件原版配对图。查找已授权的完整旧工程对照档案，不打开原版或访问项目外可能含个人信息的 `*-local`。见 [参考材料核查](recovery-20261205/flow-performance-fix-20261206/reference-evidence-audit-20261206/核查记录.md)。
- 批量报销 ¥12 实收 ¥9 时候选自动结清两笔，¥2 那笔分配 ¥0；组合付款部分报销有明确限制提示，具体规则待验。资产趋势切换总资产／负债后标题仍写“净资产趋势图”，视觉及旁白规则待验。恢复副本会产生同路径第二实例，现有工具无法可靠区分时不要操作，独立副本写入保持待验。见 [批量报销](recovery-20261205/flow-performance-fix-20261206/claim-batch-native-026-20261206/验收记录.md)、[趋势](recovery-20261205/flow-performance-fix-20261206/asset-chart-native-026-20261206/验收记录.md)、[备份](recovery-20261205/flow-performance-fix-20261206/export-backup-native-026-20261206/验收记录.md)。
- 原生窗口点击与 `Raise` 在独立诊断包中没有使应用处于前台；原生 `Tab` 激活后当天周期入账一次，未埋点 `026410` 同哈希隔离副本也复验成功并重启去重。具体条件、日志与适用边界见 [诊断](recovery-20261205/flow-performance-fix-20261206/recurring-trace-diagnostic-20261206/验收记录.md) 和 [实窗](recovery-20261205/flow-performance-fix-20261206/recurring-auto-active-native-026-20261206/验收记录.md)。
- 原任务的停止条件：用户要求停止、Codex 周剩余额度低于 10%（恰好 10% 可继续）、无法可靠读取周额度时不启动新批次，或所有剩余项确实受阻；全阶段达标后才集中验收。迁移到 AGY 后先确认该额度约束在新运行环境的适用和可读取性，不假定额度充足。

## 项目外资产：迁移时需一起保留

下列为本机**实际路径**，均为独立候选和合成数据；本次没有移动或复制。迁移项目时，应按实际目标位置由执行者复制，不覆盖原件。旧 `026410` 的各组数据有不同样本，不能混当同一账本。

| 目录／资产 | 内容及迁移要求 |
|---|---|
| `/Users/apollo/Workspace/ApolloCost-QA/flow-performance-20261206/` | `026410` 已验 App 及其同级完整 `ApolloCost Preview Data/`；当前主合成 `ledger.json` SHA-256 `e98f62e213c4db3aff648c538e4bfa2f2ce9ab831b34094d64b1bae4d2718ac1`。其中 `026合成导出.xlsx`、`026合成备份.json`、`026合成恢复副本/` 是该批导出与恢复样本。 |
| `/Users/apollo/Workspace/ApolloCost-QA/zero-026-20261206/` | 同哈希隔离 App 与**跨币异常**的完整数据目录；`ledger.json` SHA-256 `b6c4326b41506fef9e09af8a47cb1a29e58f3332267523070130d3e6187688d3`。第一项修复实窗需要复制此数据，而不是主账本或项目根下历史数据。 |
| `/Users/apollo/Workspace/ApolloCost-QA/same-day-cutoff-20261207/` | 新 `0ee632` App；**当前没有** `ApolloCost Preview Data/`。需另将上述异常样本复制到新 App 同级独立目录后才能按该样本启动。 |
| `/Users/apollo/Workspace/ApolloCost-QA/fx-income-026-20261206/`、`/Users/apollo/Workspace/ApolloCost-QA/conflict-026-20261206/`、`/Users/apollo/Workspace/ApolloCost-QA/upgrade43-026-20261206/` | 外币收入／存钱、写入冲突、schema 43 升级的独立合成样本及对应 App；如需复验这些批次，保留各自完整目录，不能把账本互换。 |
| `/Users/apollo/Workspace/ApolloCost-QA/recurring-trace-026-20261206/` | 周期前台诊断包、合成数据和日志。它是埋点包，哈希 `13db9143ce2b82911378d3c7cc4ca2d85b81467c364a02adf22aaa64a4d89586`，不是验收候选；日志输出限制绑定原 QA 路径，迁移后不可假定诊断行为相同。 |

对要带走的数据目录，保留整个 `ApolloCost Preview Data/`，包括 `.apollocost-preview-scope`、`ledger.json`、`ledger.preferences.json`、`ledger.preferences-scope.json`、如存在的 `ledger.templates.json`、筛选文件、附件、图片、导入导出样本及恢复副本。部分周期自动执行偏好与账本绝对路径绑定，迁移后须重新检查实际开关和行为，不自行改写标记或假定偏好仍生效。其他旧版 QA 目录若需复核历史证据，应按相应回执另行保留，不转算当前版本。

纯合成导入样本已在项目内，随项目保留：[微信长编号 CSV](recovery-20261205/flow-performance-fix-20261206/wechat-native-026-20261206/fictional-wechat-026.csv)、[模板退款 CSV](recovery-20261205/flow-performance-fix-20261206/csv-refund-native-026-20261206/synthetic-linked-refund.csv)、[单表 XLSX](recovery-20261205/flow-performance-fix-20261206/xlsx-native-026-20261206/synthetic-026.xlsx)、[合成字段图](recovery-20261205/flow-performance-fix-20261206/screenshot-fields-native-026-20261206/合成字段-026.png)。不要用真实账单替代。

**识别正确副本：**便携 App 解析其真实路径同级的 `ApolloCost Preview Data/ledger.json`。迁移后在启动前分别计算 App 内 `Contents/MacOS/ApolloCost` 和同级账本的 SHA-256，并与上表或具体回执比对；确认目录和隐藏标记齐全。`026410` 与 `0ee632` 的 bundle ID 都是 `local.apollo.apollocost.portablepreview`，不能只凭名称或 bundle ID 判断。桌面操作使用明确的 App 完整路径，先确认没有其他同名候选进程；若身份或窗口不能可靠区分，保留现场并标待验。

## 可直接粘贴给 AGY 新对话的启动提示

> 请先读取项目根目录 `HANDOFF.md`、`STAGE_EXECUTION_PLAN.md` 和 `recovery-20261205/前三阶段验收表_当前.md`，核对迁移后的目录、App 执行文件哈希、同级合成账本与隐藏标记。按交接的安全断点，从 `0ee632` 同日开户跨币余额修复的独立实窗验证开始；先保留并复制合成异常样本，别启动未配数据的空预览。只用独立候选和合成账本，不打开原版 iCost、不碰真实账本、iCloud、系统权限或第四阶段。每完成一项记录版本、样本、实际结果与下一项并继续；同一时间只运行一个批次，不重复已有同版本有效证据。旧哈希结果、自动测试及候选侧截图不能算新版本实窗或原版 1:1 通过；缺材料或规则未定标待验。遵守交接中的停止和额度条件，完成前三阶段后再集中验收。
