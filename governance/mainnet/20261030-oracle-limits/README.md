# 主网 Oracle 收益上报参数：50% APR / 80,000 PROS / 20 小时

用户于 2026-10-30 明确授权准备本参数调整的多签交易。两份 Safe Transaction Builder JSON 均未签名、未提交 Safe 服务、未广播；本目录不证明操作已上链。

## 导入和执行顺序

网络为 **Pharos Mainnet（chainId 1672）**，两笔都在 GOV Safe **`0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`** 中导入。每份文件只有一条对 Timelock 的普通 CALL，value 为 0。

1. 导入 **`01-schedule.safe.json`**，由 GOV 多签批准并执行。这笔仅排队，Oracle 参数此时不变。
2. 第一笔成功上链后，等待 Timelock 操作达到 Ready。此包排队延迟为 **86,400 秒（24 小时）**，实际到期时间以 `getTimestamp(operationId)` 为准，不从文件创建时间或签名时间起算。
3. 到期后导入 **`02-execute.safe.json`**，由 GOV 多签批准并执行。两项参数调用原子完成；任意一项失败则整个批次回滚。

**20 小时是两次收益上报的最小间隔，24 小时是本次治理交易的等待时间。** 两笔治理交易本身都不领取、不上报、不转移质押收益。

## 唯一业务变更

Oracle：`0x051713fd66845a13bf23baca008c5c22c27ccb58`。

| 顺序 | 方法 | 参数 | 效果 |
|---|---|---|---|
| 1 | `setMaxAprPpm(uint256)` | `500000` | 将上报年化限额从 30% APR 提高至代码已有硬上限 50% APR |
| 2 | `setUpdateLimits(uint256,uint256)` | `80000000000000000000000`, `72000` | 明确设定单次最多 80,000 PROS、最少间隔 20 小时；与准备时链上值相同 |

APR 上限约束的是**扣除 Faroo 佣金前的实际上报奖励**，并非设置 Pharos 原生质押收益率或向用户承诺 APY。实际单次额度仍为：

```text
min(80,000 PROS, Oracle账面池子资产 × 50% × min(距上次成功上报时间, 7天) / 365天)
```

每次成功上报后重新开始计时。修改参数本身不重置 `lastUpdateAt`，也不会自动计入或补发收益。10% 佣金、收款账户、池子账本、权限、治理延迟、实现地址及原生质押参数均不在本批次的调用范围内。

## 固定交易身份

| 项目 | 值 |
|---|---|
| Timelock / 两份文件的收款目标 | `0xc30db0543412c6881a543390d2c21fbbff42805b` |
| Operation ID | `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9` |
| predecessor | 全零 bytes32 |
| 准备区块 | `21657930` |
| 区块 hash | `0x228cd219d18fc54a8f0e7b8b54b59b50510ed84399b49c7a1f87f85accafb361` |
| 快照北京时间 | 2026-10-30 14:38:34（UTC+8） |
| 当时 GOV Safe 门槛 / nonce | 3/5；nonce 25 |

完整 salt、两个内层 calldata 和两份外层 calldata 均在 `decoded-plan.json`。它保留生成时的证据状态；后续分叉和复核的最终结果以 `verification.json` 为准。JSON 中没有锁定 Safe nonce；最终 Safe 交易 nonce、gas 和交易 hash 由实际导入/提议时的 Safe 确认。**不要把排队和执行作为同一笔 Safe 交易合并执行。**

导入第一笔前复核 GOV Safe 地址、网络、当前 owners/threshold/nonce、Timelock 延迟、Oracle owner 和本 operation 尚未排队；检查现有 Safe/Timelock 队列中是否有冲突的 Oracle 参数或升级操作。执行第二笔前复核同一 operation 的 payload、Ready/未取消/未完成状态、权限与实现地址。本包不声称已完整盘点所有其他待签或排队操作。

## 验证与范围

公共 RPC `https://rpc.pharos.xyz` 的固定区块读取已验证 Oracle owner、参数、GOV 的 proposer/executor 权限、CAN canceller 权限、3/5 门槛及 nonce。Oracle 实现和 Timelock 运行时代码 hash 与仓库部署记录一致；链上 `hashOperationBatch` 与本 operation ID 一致。以 GOV 为 from 的只读 `eth_call` 已验证排队调用可接受，调用后 operation 仍为 Unset。

实际部署 Safe→Timelock→Oracle 的主网分叉验证使用本地 owner impersonation 和 `approveHash`/`v=1`；它验证执行机制，不代表真实签名、持有人批准或独立 Safe 代码身份认证。详细执行结果、独立复核和限制见同级 `verification.json`。代码不变，不涉及部署或升级。

交付时仍是**未签名参数准备包**，并未改变主网状态。执行后应只读核对 `maxAprPpm()==500000`、`maxUpdateAmount()==80000000000000000000000`、`updateInterval()==72000` 和 `isOperationDone(operationId)==true`。
