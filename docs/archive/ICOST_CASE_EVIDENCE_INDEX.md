# iCost 账务用例证据索引

范围：此前对 iCost 4.7.1 的虚构测试账本执行结果；本轮仅整理现有结果，未重跑 iCost 或 ApolloCost。旧计划中的 not_run 为计划编写时状态，以后续 results.json 为执行状态来源。

| 用例 | 原计划名称 | iCost 结果 | 证据文件（本地） | ApolloCost 逐项对照 |
|---|---|---|---|---|
| B01 | 基准前补记 | 核心检查通过 | `B01-after-url-local.json`、`B01-balances-local.json` | 待逐项复核 |
| B02 | 基准后补记 | 核心检查通过 | `B02-after-url-local.json`、`B02-balances-local.json` | 待逐项复核 |
| B03 | 不计收支与余额分离 | 核心检查通过 | `B03-after-url-local.json`、`B03-balances-local.json` | 待逐项复核 |
| B04 | 不计预算 | 核心检查通过 | `B04-after-url-local.json`、`B04-balances-local.json` | 待逐项复核 |
| B05 | 持久化与同步 | 部分完成 | `B05-before-restart-local.json`、`B05-reopened-initial-local.json` | 待逐项复核 |
| R01 | 部分退款 | 核心检查通过 | `R01-pad-confirmed-local.json`、`R01-refunded-balances-assets-local.json` | 待逐项复核 |
| R02 | 全额退款 | 核心检查通过 | `R02-full-refund-form-local.json`、`R02-balances-assets-local.json` | 待逐项复核 |
| R03 | 跨账户退款 | 核心检查通过 | `R03-account-b-selected-local.json`、`R03-balances-assets-local.json` | 待逐项复核 |
| R04 | 多次退款 | 核心检查通过 | `R01-refunded-balances-assets-local.json`、`R04-pad-confirmed-local.json` | 待逐项复核 |
| R05 | 退款边界 | 探索性观察 | `R05-zero-submit-local.json`、`R05-over-submit-local.json` | 待逐项复核 |
| R06 | 有优惠时的退款口径 | 核心检查通过 | `R06-90-final-before-refund-assets-local.json`、`R06-90-balances-assets-local.json` | 待逐项复核 |
| R07 | 跨月退款 | 核心检查通过 | `R07-anchor-september-picker-local.json`、`R07-before-refund-local.json` | 待逐项复核 |
| R08 | 取消或删除关联 | 核心检查通过 | `R08-after-cancel-assets-local.json`、`R08-after-edit-assets-local.json` | 待逐项复核 |
| T01 | 普通同币转账 | 核心检查通过 | `T01-explicit-date-balances-local.json`、`T01-after-url-local.json` | 待逐项复核 |
| T02 | 手续费从转出账户扣除 | 核心检查通过 | `T02-balances-local.json` | 待逐项复核 |
| T03 | 优惠计入转入账户 | 核心检查通过 | `T03-discount-options-local.json`、`T03-discount-account-b-local.json` | 待逐项复核 |
| T04 | 手续费与优惠使用不同账户 | 核心检查通过 | `T04-fee-account-b-local.json`、`T04-discount-account-a-local.json` | 待逐项复核 |
| T05 | 修改本金 | 核心检查通过 | `T05-before-edit-detail-local.json`、`T05-amount-entered-local.json` | 待逐项复核 |
| T06 | 删除测试转账 | 核心检查通过 | `T06-delete-transfer-with-fee-balances-local.json`、`T06-delete-transfer-with-fee-confirm-local.json` | 待逐项复核 |
| T07 | 相同转出转入账户 | 探索性观察 | `T07-same-account-detail-local.json`、`T07-balances-local.json` | 待逐项复核 |
| T08 | 接口契约差异 | 探索性观察 | `T08-missing-to-detail-local.json`、`T08-shortcut-detail-local.json` | 待逐项复核 |

证据文件位于 `../icost-macos-phase2/`；`*-local` 可能包含个人信息，仅限本地受控查阅。表中通过不等于覆盖全部边界，也不等于 ApolloCost 已通过同一测试。某些探索性用例与初始预期不同，应以结果详情和用户后续决定为准。

下一步：逐条核对 ApolloCost 现有自动化测试与这些 iCost 用例的初始状态、执行入口、余额、统计周期和关联流水，保留未验证标记，不以测试数量代替一一对应。

## 余额对照进度

- 已按 T01–T04 的虚构初始余额、转账金额及手续费/优惠账户构造 ApolloCost 自动检查；四个场景的 A、B 期末余额与既有 iCost 测试记录一致。完整隔离测试套件输出 `PASS: 330 isolated checks`。
- 该批只验证保存成功和两个账户余额；手续费/优惠在 iCost 中的独立关联流水、统计口径、界面和删除行为未由此证明一致，21 项全量对照仍未完成。
- 后续新增 T05 转账金额修改、T06 删除含手续费转账、T07 同账户转账，以及 T08 缺失单侧账户的隔离余额检查，测试套件输出 `PASS: 340 isolated checks`。T08 入账测试选用 A 而原记录选用 B，属于等价账户角色检查而非逐字复刻；URL Scheme、快捷指令入口、关联流水呈现及其他账务统计仍未对照。
- R01–R04 部分、全额、跨账户及多次退款，R05 超额退款，以及 R06 两种优惠退款金额，使用虚构源消费重建后核对账户余额、收入及支出，与现存 iCost 记录相符。测试套件输出 `PASS: 362 isolated checks`。这是数据层结果对照；R05 零金额/过早日期和界面行为、R07–R08 的完整场景仍未由本批检查覆盖，源消费直接构造而非经界面录入。
- R07 使用虚构跨月消费和退款，验证余额与两个月收支；结果与既有 iCost 样本一致。套件输出 `PASS: 365 isolated checks`。同一测试发现重要差异：ApolloCost 阻止删除有关联退款的原消费，而 iCost 既有记录中曾整体删除原消费及多笔退款；尚需按 iCost 删除提示、事务及回滚语义补充对照后实现，不能称为一致。
- 后续源码已修改为删除原支出时同时删除关联退款，若存在关联报销收入仍阻止删除；确认弹窗说明关联退款会被删除。`PASS: 368 isolated checks` 覆盖跨账户多退款、无关记录保留、重新加载以及写入失败时内存回滚。应用构建通过；尚未用新版界面验收，iCost 删除弹窗文案和报销混合场景尚未逐项对照；未构建新版 DMG 或安装。
- 后续构建 0.3.3 DMG，镜像校验通过；未安装或完成新版界面验收。原型账本文件哈希与之前一致。
- 隔离版 0.3.3 界面验收：以一笔虚构支出及另一账户的关联退款测试，删除原支出时确认提示明确列出退款连带删除；确认后两账户显示初始余额、列表为空，独立读取隔离账本确认 0 条流水。真实原型账本哈希不变。仅覆盖这一种界面样本，报销混合及 iCost 原提示文案仍待对照。
- 新增 R05 零金额与较早日期不写入，以及 R08 退款撤销、原支出修改、删除后的余额检查；`PASS: 374 isolated checks`。iCost 的较早日期证据是选择器不能选到更早日，ApolloCost 则在保存时拒绝，两者交互尚不能称为一致；这批数据层检查也不覆盖重启或用户界面。
- B01–B04 以虚构余额基准前/后支出和独立统计标记核对余额、收支及预算金额；B05 测试 1 元转账后重新读取数据，余额与旧 iCost 记录的本地部分相符。套件输出 `PASS: 384 isolated checks`。B01–B04 的流水直接构造，B05 是重新实例化存储而非重启 Mac 应用；跨设备同步仍未验证。
- 在同时有关联退款及报销收入的虚构支出上，核验 ApolloCost 现有保护：删除被阻止，内存与磁盘中各记录均保留；套件输出 `PASS: 386 isolated checks`。这只确认 ApolloCost 当前保护，不代表与 iCost 混合场景一致。
- iCost 专用测试账本当前打开的记账表单存在未提交输入；为避免干扰用户，保留当前状态，不继续执行依赖该表单的界面操作。
- 继续对 T01–T04 的 ApolloCost 虚构场景检查收支：当前实现将手续费计入支出，但不将转账优惠计入收入（`PASS: 390 isolated checks`）。第一轮研究引用的 iCost 官方说明称转账手续费/优惠分别产生支出/收入，这是**潜在差异**，原 T01–T04 留存结果主要核对账户余额，尚不能证明同条件下 iCost Mac 的收支统计口径；需在独立测试数据上补充实测，不能仅凭文档改变账务规则。
- 用户随后明确要求参照 iCost；已将转账优惠计入收入和收入分类，手续费仍计入支出；影响既有转账记录的历史统计。`PASS: 404 isolated checks` 覆盖账户余额、收入/支出、分类合计、月趋势、预算及排除统计标记；iCost Mac 运行口径与 ApolloCost 界面仍待对照，收入分类“转账优惠”是暂定展示名称。0.3.4 DMG 构建并校验通过，尚未安装。
- REA 本轮重新导入既有 18 条完整函数证据，并查看 `ICRecordBatchDataManager::syncTransferRelatedRecordWithPKey:...`（原证据 `ev_2f1146771f1ad389ad2769053eec794a12c0896c82f6b6131ab8f1f3d00b5594`）的完整伪代码视图。静态观察显示该函数按相关记录键、类型及账户标识检查并更新关联账户，且记录已修改对象；间接调用及类型语义存在反编译限制。它不证明转账优惠的统计分类、收入归属或实际运行结果，相关 Mac 行为仍待隔离实测。证据目标为 arm64 切片 SHA-256 `16850478ea7788ed5f89e117a4d070264d58c982c0767ee5d50c9c99eaf23871`，与完整主程序哈希不是同一对象。
- 新增 ApolloCost 转账优惠生命周期隔离测试：变更优惠金额与归属账户后重新读取，核对余额及收支；删除转账后本金、手续费、优惠及统计一并回滚。`PASS: 408 isolated checks`。这是 ApolloCost 逻辑验证，并非 iCost 对等场景实测；UI 和关联独立流水呈现仍待对照。
- 使用洛杉矶时区的虚构跨年转账补充月度、日历及收入分类合计检查，`PASS: 412 isolated checks`；这是 ApolloCost 自身日期归属验证，不证明 iCost Mac 具备相同归属规则。
- 对 iCost 优惠统计的隔离界面测试进行中：已核对测试账本与 A/B 账户，设置优惠 1 元归 B 并输入实验备注；转账金额输入过程中 Computer Use 超时，随后重新连接也超时。最后可见金额为 1 元，追加 0 的操作结果未知，尚未执行提交。不得盲目重试或假定未写入，须先恢复连接并重新读取当前窗口及账本状态；在状态确认前不能声称获得统计结果。
- 后续恢复界面后，iCost 重新打开为空白转账表单，重新选择 A、B，并打开优惠账户选择器，显示 B 已选；该次未输入金额或提交。操作中断后本轮 Computer Use 工具未出现在可用工具目录，当前页面状态未复核。恢复连接后应先重新读取窗口和测试账本状态，再决定是否继续，避免重复提交。
- 本轮重新运行 ApolloCost 隔离财务检查，结果 `PASS: 412 isolated checks`；未改动应用代码，也未获得 iCost 优惠统计的新实测结果。
- 2026-11-01 使用 Computer Use 在 iCost 4.7.1 的虚构账本 `实验iCost1024` 实测：A（原余额 1000）向 B（原余额 500）转账 2 元，优惠 1 元入 B，备注 `实验-转账优惠统计-20261101`，当日保存一次。页面显示 A 998、B 503；2026 年 11 月总支出 0、总收入 1、结余 1；当日流水分列转账 2 元和“转账优惠”收入 1 元，收入分类为“转账优惠”、1 笔、1 元。账户标为“不计入”，因此资产总额显示 0，不应用于判断账户余额计算。本观察确认该特定场景下的月度统计、分类与独立流水呈现；不证明其他标记、删除和跨月场景或 ApolloCost 界面一致。该虚构记录保留，后续不得重复提交。
