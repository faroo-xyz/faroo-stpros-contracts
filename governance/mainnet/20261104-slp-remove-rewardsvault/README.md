# 主网 SlpDistributor 白名单：移除 RewardsVault

用户于 2026-11-04 明确授权准备本白名单调整的治理交易。本包只有一份未签名的排队文件（`01-schedule-remove-rewardsvault.safe.json`）；按用户同日指示，Timelock 执行权限已授予用户侧地址，到期后的执行由授权执行者地址直接向 Timelock 发送 `executeBatch`，**本包不包含 02-execute.safe.json**。所有文件未签名、未提交 Safe 服务、未广播；本目录不证明操作已上链。

## 导入和执行顺序

网络为 **Pharos Mainnet（chainId 1672）**，排队交易在 GOV Safe **`0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`** 中导入，只有一条对 Timelock 的普通 CALL，value 为 0。

1. 导入 **`01-schedule-remove-rewardsvault.safe.json`**，由 GOV 多签（3/5）批准并执行。这笔仅排队，白名单此时不变。
2. 第一笔成功上链后，等待 Timelock 操作达到 Ready。此包排队延迟为 **86,400 秒（24 小时）**，实际到期时间以 `getTimestamp(operationId)` 为准，不从文件创建时间或签名时间起算。
3. 到期后由任一持有 `EXECUTOR_ROLE` 的地址**直接向 Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b` 发送交易**：value 为 0，data 为 `decoded-plan.json` 中的 `executeCalldata`（`0xe38335e5…`）。`executeBatch` 的 calldata 对任何授权执行者完全相同。已验证持有执行权的地址记录在 `decoded-plan.json` 的 `directExecute.executorsVerifiedAtPin`（用户脚本地址 `0x8Ce84E9Fa0101D317D8956D73610ad3e0E219d41`、GOV Safe 及五位当前成员）。早于 Ready 或重复执行会回滚。本仓库工具链只做只读验证与准备，不代为广播，执行交易由执行者自己的钱包/脚本发出。

## 唯一业务变更

SlpDistributor：`0xf772b375f93650f798bf724ce7a9a45c9e7a579f`。

准备区块快照的白名单（4 项，与 V4 发布记录一致）：

| 顺序 | 地址 | 身份 | 执行后 |
|---|---|---|---|
| 1 | `0xEC1d6163e05B3F5D0FB8F354881F6c8B793ad612` | SLP 执行合约 #1 | 保留 |
| 2 | `0xc53D2c9DD1e488E23Ff77E219Ca68d8138F90C2C` | SLP 执行合约 #2 | 保留 |
| 3 | `0xF1dF1CB080256f48e8702c24149136E4A6dec25E` | BridgeVault | 保留 |
| 4 | `0xd0C44d3079e97fF285dd7A3e4E0246320a9487e5` | SlpPharosRewardsVault（Oracle reporter） | **移除** |

| 方法 | 参数 | 效果 |
|---|---|---|
| `setSlps(address[],bool)` | `[0xd0C4…87e5]`, `false` | 恰好一条 `SlpWhitelistUpdated(RewardsVault, false)`；其余 3 项不变 |

**执行后的运营后果：** keeper 将不能再把分配合约余额 `distribute` 到 RewardsVault，任何包含该地址的分发批次整体回滚 `SlpNotWhitelisted`。间接奖励路径（SlpPharosProxy → `transferBack` → SlpDistributor → keeper `distribute` → RewardsVault，见 `docs/SLP-STAKING.md`）随之停用；此后经 `transferBack` 回流的资金只会累积在分配合约，直到治理重新加回该地址或改发到其余白名单地址。直接领取路径 `claimRewardToRewardsVault` 不经过分配合约，不受影响。分配合约在准备区块持有约 **13,468.98 PROS** 原生余额（RewardsVault 自身余额为 0），移除不影响该余额，只是收窄了可分发目标。

本操作不改 Oracle 上报者（`slp()` 仍为该 RewardsVault 地址，其 `notifyOracle` 路径不变）、不改 keeper、暂停状态、Oracle 参数、Timelock 延迟、任何角色或实现地址，也不触碰 RewardsVault 合约本身及其 SLP 管理员。重新加回 RewardsVault 需要另行授权并再走一次 Timelock。

## 固定交易身份

| 项目 | 值 |
|---|---|
| Timelock / 排队文件收款目标 | `0xc30db0543412c6881a543390d2c21fbbff42805b` |
| Operation ID | `0x8e4832bd29d7a3437b4fe43f6ad4966254dcb9ab0dbe7902b53af0c0d614238f` |
| predecessor | 全零 bytes32 |
| 准备区块 | `22060866` |
| 区块 hash | `0x300f393bcac3978ab8d1e4a5cf48309eba81487f94a592283dc586e94fab2349` |
| 快照北京时间 | 2026-11-04 11:04:49（UTC+8） |
| 当时 GOV Safe 门槛 / nonce | 3/5；nonce 30 |
| 排队延迟 | 86,400 秒 |

完整 salt、内外层 calldata、六个执行者地址和执行前拒绝模拟都在 `decoded-plan.json`。它保留生成时的证据状态；后续分叉演练和复核的最终结果以 `verification.json` 为准。JSON 中没有锁定 Safe nonce；最终 Safe 交易 nonce、gas 和交易 hash 由实际导入/提议时的 Safe 确定。

导入排队交易前复核 GOV Safe 地址、网络、当前 owners/threshold/nonce、Timelock 延迟、SlpDistributor owner 和实现地址、RewardsVault 仍在白名单、本 operation 尚未排队/未取消/未完成；检查现有 Safe/Timelock 队列中是否有冲突操作。本包不声称已完整盘点所有其他待签或排队操作。

## 验证与范围

公共 RPC `https://rpc.pharos.xyz` 的固定区块读取已验证：SlpDistributor owner 为 Timelock、白名单等于发布记录的 4 项（RewardsVault 在列）、未暂停、Timelock 延迟 86,400 秒、GOV 为 proposer/executor 且 CAN 为 canceller、用户脚本地址与五位 GOV 成员均持有 `EXECUTOR_ROLE`、本 operation Unset、链上 `hashOperationBatch` 与本 operation ID 一致、以 GOV 为 from 的只读 `eth_call` 排队调用可接受、以 Timelock 为 from 的 `setSlps` 调用可接受、未到期与无角色的 `executeBatch` 均被拒绝（该节点不返回 revert 明细，仅记录拒绝事实）。

本地主网分叉演练（pin 区块 22060866、批准导出内 Anvil、空环境、零生成账户、对三个模拟账户仅注入本地测试资金）完整走通：非提案者排队被拒 → GOV 排队（Ready = 排队区块时间 + 86,400 秒）→ 未到期执行被拒 → 时间推进到期后由 `0x8Ce8…9d41` 直接 `executeBatch` 成功 → 恰好一条 `SlpWhitelistUpdated(RewardsVault, false)`、剩余白名单 3 项、operation Done、分配合约余额与 owner/keeper 不变。它验证执行机制与直接执行路径，不代表真实签名、持有人批准或独立 Safe 代码身份认证。详细执行结果与限制见同级 `verification.json`。代码不变，不涉及部署或升级。

交付时仍是**未签名参数准备包**，并未改变主网状态。执行后应只读核对 `isSlp(0xd0C4…87e5) == false`、`getSlps()` 为其余 3 项、`isOperationDone(operationId) == true`。
