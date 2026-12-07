# ApolloCost Mac 重装迁移交接

更新于 2026 年 11 月 24 日（太平洋时间）。本对话关联项目当前已暂停。恢复目标是完成核心与外围前端的原版对照，以及本地功能和数据可靠性。达到目标后再集中验收。

## 重装前先保存

把本交接文档、`ApolloCost-Mac-20261124-接续包.zip` 和同名 `.sha256` 复制到重装不会擦除的位置，例如外置盘。接续包保留最新源码、资源、脚本、四份历史 ZIP、关键进度和验证记录，以及最后一版独立候选与虚构账本。接续包在旧机本地生成，外置盘或云端备份需要在抹盘前确认。

要保留完整研发历史，另复制整个旧项目目录。当前约 9 GB，主要是历次实窗证据、中间候选和构建缓存。快速接续可先用 ZIP，补查不在包里的历史证据时再取完整目录。

```text
/Users/apollo/.codex/.chatgpt-projects/g-p-6aa6af7a96c08191824503b0f79493ec/deliverables/icost-personal-mvp
```

源目录未发现 Git 工作树。需要把实际文件复制走。Codex 对话同步范围和本地工程文件是两回事，本次也未核验新机可见哪些对话。

如已在日常使用 ApolloCost，另行安全备份安装版数据目录 `~/Library/Application Support/ApolloCost/` 及其中附件和偏好。接续包只使用虚构账本，不读取或迁移日常账目，也不含 iCost 的真实账务、账户凭据或系统权限配置。原版 iCost 保持 iCloud 关闭。

## 工作产物

以下路径相对于接续包解压后的 `ApolloCost-Mac-20261124/`。

| 产物 | 位置 | 用途 |
|---|---|---|
| 最新可编辑工程 | [prototype](prototype/) 下的 `Sources/`、`Resources/` 和 `scripts/` | macOS 原生 SwiftUI 界面、账务模型、持久化和定向检查。 |
| 项目计划和状态 | [项目进度](PROJECT_PROGRESS_CURRENT.md)、[阶段技术计划](MAC_FEATURE_IMPLEMENTATION_PLAN.md)、[功能覆盖](MAC_FEATURE_COVERAGE.md) | 先看项目进度开头的最新结果，再看技术阶段 0–7 和覆盖矩阵。 |
| 续作断点与验收范围 | [续作断点](stage3-work/RESUME_CURRENT.md)、[验收范围](stage3-work/FRONTEND_ACCEPTANCE_SCOPE_20261116.md) | 已配对、待复测及仍缺依据的场景。旧 `PAUSED_CURRENT.md` 仅供历史参考。 |
| 冻结统一验收包 | [ApolloCost 下一版集中复测.zip](stage3-work/unified-review-20261122/ApolloCost%20下一版集中复测.zip)、[实窗回执](stage3-work/unified-review-20261122/native-20261123-N1bRmfGM/实窗复测记录.md) | 同一虚构副本五组 Mac 实窗通过，保留为验收基线。 |
| 三份此前预览与增量包 | `stage3-work/portable-preview-20261122/`、`stage3-work/next-local-20261122/`、`stage3-work/csv-review-20261122/` | 可回查本机预览、下一版离线验证和 CSV 核对。四份 ZIP 校验均与原记录一致。 |
| 最新增量候选和虚构复测数据 | [resume-fixtures/claim-refund-delta](resume-fixtures/claim-refund-delta/) | 最终签名 App、与 App 并排的 `ApolloCost Preview Data/`、账本检查点及构建记录。仅用于续测。 |
| 当前专项证据 | [两次退款和撤销](stage3-work/claim-refund-delta-20261124/验证记录.md)、[美元与储蓄卡](stage3-work/usd-cny-savings-transfer-20261124/验证记录.md)、[首页批量](stage3-work/overview-batch-native-20261124/验证记录.md)、[跨本详情](stage3-work/detail-crossbook-return-20261124/验证记录.md) | 清楚区分已录的原版表现、候选实窗、账本落盘及待验证差异。 |

完整旧工程另含 UI 决策、REA 静态证据、早期 DMG、前后对照图和阶段一至三的历次回执。快速接续包有意跳过旧构建缓存、旁路候选及大批历史截图。引用落在缺省历史目录时，从完整备份补取。

## 对照总体阶段规划

| 工作包 | 截至暂停 | 剩余工作 |
|---|---|---|
| 1 核心前端 | 转账、支出、收入、首页、账单详情和共用组件有 46/46 组历史执行记录。增量补齐首页批量、跨账本详情落点、双窗口隔离、储蓄卡银行名。 | 补剩余同主题、同窗口宽度、同账务场景的视觉和交互证据，定向复测最终候选。 |
| 2 外围前端与设置 | 历史固定清单至少 34/37，约 92%。其后另有账本、预算、资产、搜索、批量、设置与导航回执。 | 归并新旧清单，补深层设置、管理分支、适用的浅色与窗口宽度。两个原版阻碍继续单列。 |
| 3 本地功能与数据可靠性 | 冻结统一包实窗 5/5，依序为分期与账本切换、截图导入、CSV、外币退款、备份恢复。外观切换按要求跳过。后续有批量迁移、周期、报销、资产截止、升级及写入范围等增量实证。 | 补非现金账户、先退款后报销的剩余分支、周期附加金额等组合。收敛到同一独立签名候选，仅回归受影响路径。 |
| 4 同步与正式交付 | ApolloCost 已确定 iCloud 方向。可搬移本机预览、独立位置首次启动及旧数据版本保护已有证据。 | 双设备真实同步、断网和冲突恢复、正式安装升级与分发单独排期。 |

46/46、34/37、5/5 各自对应不同清单和构建。整体目标完成率待按统一分母重算。此前估计的 25–50 个有效工时仅覆盖可排程工作，取决于 Mac 窗口通道和原版参考可用性。此次迁移未重新估工，未将外部等待或正式同步纳入该区间。

## 新机恢复步骤

1. 在解压前核对外层 ZIP 和旁边的摘要。将文件解压到自己的可写工作目录，例如 `~/Documents/Codex`。本地可写位置可自行选择。
2. 用 Codex 打开解压目录。如还能访问原对话，可在原对话指出新的绝对路径；否则用本页末尾的恢复指令。旧机对话标识 `01a16ef2-2ab5-7f60-8447-5ec2eb7c9933`。
3. 本机开发使用 Apple Silicon 和包含 SwiftUI SDK 的 Xcode 或命令行工具。旧机为 arm64，最后构建使用 Apple Swift 6.4.2。脚本目标为 `arm64-apple-macos13.0`，新机的工具链兼容性以新机实测为准。
4. 只对复测资料的副本做写入，保留包内初始版本。使用原版参考时先确认应用确实处于「实验iCost1024」且窗口只含虚构数据，再打开相关面板。若原版实验本未迁移，先建立等效的独立虚构样本，原版 iCloud 继续关闭。
5. 电脑工具不可用时，记录卡在应用识别、窗口读取还是具体操作，并继续安全的本地工作。延续既有约定，无需为此要求反复重启或修改权限。重装后如恢复旧心跳或定时任务，先以本对话暂停状态为准，避免启动两路执行。

验包与构建可运行以下命令。第一条在 ZIP 所在目录执行，其余在解压后的项目根目录执行。

```sh
shasum -a 256 -c ApolloCost-Mac-20261124-接续包.zip.sha256

shasum -a 256 -c SHA256SUMS
uname -m
xcode-select -p
xcrun swift --version

scratch="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-resume.XXXXXXXX")"
zsh prototype/scripts/build.sh --portable-preview "$scratch/ApolloCost 独立续测.app"
codesign --verify --strict --verbose=2 "$scratch/ApolloCost 独立续测.app"
```

复测最新报销断点时，把 `resume-fixtures/claim-refund-delta/最终候选/` 下的 App 和 `ApolloCost Preview Data` **一起**复制到新的试验目录。隐藏的 `.apollocost-preview-scope`、`ledger.preferences-scope.json`、`ledger.preferences.json` 均须保留。也可把完整数据目录复制到新构建 App 旁边，再打开该副本。预览 App 是临时签名构建，系统对它的放行情况以新机为准。构建或启动被限制时，记录限制并沿用源码及回执。

该样本日期为 2026 年 11 月 24 日。新机首次打开若显示其他月份，切换到 2026 年 11 月；需要固定日期时，在**新编译或复制出的试验 App**上设置 `ApolloCostPreviewDate` 为 ISO 8601 日期。主题键为 `ApolloCostPreviewAppearance`，深色值为小写 `dark`。改动试验副本的应用信息后，对该副本重新临时签名。

旧机最后候选保留原样以便追溯，其主题值为 `Dark`，日期键为 `ApolloCostPreviewClock`。这两个值无法按原意固定深色和日期，应先从界面确认实际状态。既有文本与账务回执仍可沿用。

## 从哪里继续

1. **复测最后两处显示。** 在「虚构迁移甲」的 `ClaimDelta1124` 上查看 ¥1 报销收入行是否显示「服饰 · ClaimDelta1124」，并确认少额报销弹窗的差额显示 `4.00`。可用 ¥6 的「虚构集中垫付甲」试填 ¥2，确认内容后取消并检查账本无写入。最后候选已通过构建和严格签名。暂停前窗口读取一直未完成，未取得两处最终实窗回执。其独立账本与启动前逐字节一致。
2. **沿用已通过的账务链。** ¥10 支出实收 ¥6 并结案，先退 ¥2 再退 ¥3，报销支出 ¥4 变为 ¥2，再转为 ¥1 报销收入。撤销两笔退款后恢复 ¥4 差额，实收仍为 ¥6。双端已验证，候选原收据和五笔未选历史保持。原版样本已清理，实验 A/B 为 ¥998／¥503。无需重复这条链和冻结包五组已通过检查。
3. **进入下一分支。** 从同一笔先退款后报销的剩余派生和撤销继续，先查已有回执再确定缺口。随后补非现金端点、周期附加金额，以及剩余的高频视觉与设置问题。阶段内自行推进，阶段目标达到后再集中验收。

两个独立阻碍沿用 [原版依赖记录](stage2-work/DEFERRED_DEPENDENCIES.json)。

- `C01-GLOBAL-STYLE`　原版全局图标样式入口无响应。
- `C01-SHARE-IMPORT`　原版分类分享导入返回 HTTP 401，非空流程还有云开启前置。保留已验证的本地样本和错误状态。

正式签名、系统级权限、真实双设备同步和正式安装分别验证，原版 iCloud 保持关闭。

## 可直接粘贴给新机 Codex

> 继续同一个 ApolloCost Mac 项目。先读项目根目录的 ApolloCost-Mac迁移交接.md、PROJECT_PROGRESS_CURRENT.md 和 stage3-work/RESUME_CURRENT.md。沿用源码、四份冻结包和既有验证回执。先用独立候选副本核对 ClaimDelta1124 的 ¥1 报销收入分类备注和 ¥4.00 少额报销确认，再做先退款后报销的剩余分支。只用虚构账本，原版 iCloud 保持关闭，两个旧阻碍单列。继续核心与外围前端和本地可靠性，段内自动推进，避免重复已通过检查，完成后再集中验收。先以新机实际可用的路径和窗口工具为准。
