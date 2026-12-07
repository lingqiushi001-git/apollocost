# 阶段四：本地可靠性与 CloudKit 接续（2026-11-29）

## 当前结论

ApolloCost 当前设置页的 iCloud 开关为固定关闭，候选源码中未发现 CloudKit 同步实现；本次没有开启原版 iCost iCloud、访问云容器或读取真实账本。阶段四未完成。

Apple 说明 CloudKit 开发与生产环境分离，开发环境可用测试记录；遇到 serverRecordChanged 时需以服务器版本及其 change tag 处理合并并按需重试：[开发环境](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema)、[冲突处理](https://developer.apple.com/documentation/cloudkit/ckerror/code/serverrecordchanged)、[容器环境 entitlement](https://developer.apple.com/documentation/cloudkit/ckcontainer)。本次未创建或配置 Apple 容器、账号或 entitlement；开发环境不是自动证明本机或双机已接通。

## 本地独立虚构账本实证

- `zsh prototype/scripts/verify-ledger-write-conflict.sh`：退出 0，17 项 PASS；旧会话保存拒绝、锁竞争、重新打开的账单与余额、备份均有断言。[输出](write-conflict.log)
- `zsh prototype/scripts/verify-complete-local-backup.sh`：退出 0，57 项 PASS；含双账本及附件恢复、损坏备份拒绝、失败不发布局部结果、旧版本读取。编译有两条测试文件的 unused-result 警告。[输出](backup-restore.log)
- `zsh prototype/scripts/verify-ledger-write-conflict.sh prototype/Sources --book-lifecycle`：退出 0，24 项 PASS；覆盖测试副本删除、删除前备份和重开。[输出](book-lifecycle.log)
- 将上述三项封装为 `zsh stage4-work/run-local-reliability.sh /absolute/path/NewEvidenceDirectory`，要求目标目录不存在，顺序执行并分别保存输出；2026-11-29 已完整复跑，三项均退出 0。复跑日志位于 `/private/tmp/apollocost-stage4-repeat-20261129/`，本目录保存独立首次执行日志。

这些测试使用本机临时虚构账本，不调用 CloudKit；它们没有切断系统网络，不能证明断网队列、云端冲突、跨设备删除传播或恢复行为。

## 签名与设备现状

- `xcode-select -p` 返回 `/Library/Developer/CommandLineTools`；未证实完整 Xcode 开发目录。
- `security find-identity -v -p codesigning` 返回 `0 valid identities found`；不据此推断账户成员资格或其他机器状态。
- 构建脚本使用临时签名 `codesign --sign -`；这不等于具备 CloudKit 开发 entitlement 的签名包。未检查或修改用户 Apple 账号、容器和第二设备。

## 未完成及下一步

1. 先确定候选独立的同步数据模型、离线变更日志、删除标记、冲突与恢复规则，做可重复的本地模拟；当前尚无同步引擎，本轮本地检查不是同步模拟。
2. 具备独立开发容器、正确签名与受控测试账号后，在 Apple 开发环境使用虚构账本，验证单设备离线重连、变更标记冲突、部分失败和删除恢复。
3. 使用第二台受控设备按同一测试矩阵核实同步及重启，不把单机或模拟代替双机实测。
4. 准备版本化安装包，隔离验证安装、升级、备份恢复和回滚；生产容器及原版 iCost iCloud 不在本次范围。

本次用户明确授权忽略周额度暂停线一次；后续新自动轮仍需核对 Codex 10080 分钟周额度，低于 10% 或读不到不得开始，正好 10% 可继续。建议 GPT-6.1 Terra Medium；若同步、跨窗口冲突存在可复现且常规定位无法解释的异常，建议 Sol Medium 集中诊断后返回 Terra。实际模型、推理强度和速度未独立核实。
