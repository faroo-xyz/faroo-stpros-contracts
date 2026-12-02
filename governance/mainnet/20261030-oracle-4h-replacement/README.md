> 已作废，不得导入或执行：用户明确保留原 #27，要求另起 4 小时治理。本取消重排草稿已撤回，Safe JSON 改为 .disabled，仅保留研究记录。未执行任何真实取消或广播。

# 替换 GOV Safe #27：50% APR / 80,000 PROS / 4 小时

本包由用户于 2026-10-30 授权准备，用于替换原 #27（原为旧 50% APR / 20 小时操作的 executeBatch）。仅准备文件，未签名、未提交 Safe 服务、未广播。#27 的原提案内容依据用户说明；未独立读取 Safe 服务的待签载荷或签名。

网络 **Pharos Mainnet，chainId 1672**。GOV Safe **`0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`**，读取时门槛为 **3/5**、当前 nonce 为 **27**。

## 两份文件与生效时机

| 文件 | 预期 Safe nonce | 动作 | 参数何时变化 |
|---|---|---|---|
| `01-replace-nonce27-cancel-and-schedule.safe.json` | **27**，明确替换旧 #27 | 一笔原子批量：取消旧 50%/20h Timelock 操作，再排队新的 50%/4h 操作，delay=86400 | **不改变 Oracle 参数** |
| `02-execute-after-delay.safe.json` | 无其他交易插入时为 **28** | 在新操作 Ready 后 executeBatch | **本笔成功上链时立即生效** |

第一份文件两条子调用必须在同一笔 Safe 原子批量中执行，不要拆开。标准外层是对 MultiSendCallOnly `0x9641d764fc13c8b624c04430c7356c1c7c8102e2` 的 DELEGATECALL（operation=1），里面两条都是向 Timelock 的 CALL、value=0。这样新排队失败时，取消旧操作也会回滚。

**新提案重新等待 24 小时，从替换版 #27 真正成功上链开始计时。** 原操作的 2026-10-31 15:14:42（北京时间）到期时间不适用于新操作。例如替换版 #27 在 10 月 30 日 21:00 成功排队，则新操作最早在 10 月 31 日 21:00 Ready；真实时间以 `getTimestamp(新operationId)` 为准。

创建提案、签名、第一笔取消并排队，都不会使 4 小时设置生效。只有第二笔成功执行后，参数才变成：

```text
maxAprPpm      = 500000                      （50% APR，保留此前授权的目标）
maxUpdateAmount = 80000000000000000000000     （80,000 PROS）
updateInterval = 14400                        （最少 4 小时）
```

参数生效不会自动领取/上报奖励，也不会自动改变汇率或重置 `lastUpdateAt`。随后仍由有权限的 keeper，按 Reward 全部余额、实际累计额度和执行模拟结果调用 `notifyOracle()`。4 小时是最小间隔，正常上报本身仍受年化额度、单次金额和最多 7 天累计时间约束。

## 固定操作身份

- Oracle：`0x051713fd66845a13bf23baca008c5c22c27ccb58`。
- Timelock：`0xc30db0543412c6881a543390d2c21fbbff42805b`。
- 被取消的旧操作：`0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`。
- 新操作：`0x11e884092c0021553dc1ae7b817b5a976ad2b2fa01f142f4b0693c0531e2ce20`。
- 新 predecessor 为全零；旧操作被明确取消，不再依赖旧操作先执行。
- 准备区块：`21678183`，hash `0xadb481f816b200cf73fafb4e208a53d9c1515d1ef8e25e53d435a5845d73960f`。

完整 salt、两个 Oracle setter 的 calldata、取消/排队/执行 calldata 和标准外层 envelope 均见 `decoded-plan.json`。

## 提议与签名核对

导入第一份文件时，在 Safe 将 nonce 明确设置为 **27**，并重新收集本笔的 3/5 签名。旧 #27 的签名不能沿用。Safe Builder JSON 本身不锁定 nonce，必须在最终 Safe 交易里核对。实际 SafeTxHash 取决于最终 nonce、外层目标/data/operation 和 gas/refund 字段；Timelock operation ID 不是 SafeTxHash。

仅创建一个竞争的 #27 提案，不会使旧签名立即失效。替换版 #27 成功执行、Safe nonce 前进后，旧 Safe #27 才不能再执行；它同时取消了旧 Timelock 操作。不要再执行旧的 20 小时文件。若原 #27 已先执行、nonce 已变化或旧操作已完成，本包应停止使用并重新核对，不能硬改 nonce 继续执行取消动作。

第二笔执行前读取新操作的 timestamp/Ready/未取消/未完成状态，再核对 Safe 当前 nonce、owners/threshold、GOV Timelock 权限、Oracle owner/实现，以及有无冲突的其他治理操作。如果没有其他交易插入，第二笔 nonce 为 28；有插入时应按真实队列安排，不能占用别人的 nonce。

本包不改变手续费、国库、权限、池子资产/份额、上次上报时间或实现地址；不安排收益上报和资金转账。新目标采用现有参数 setter，无需升级合约。

验证明细见 `verification.json` 和 `independent-review.md`；历史旧文件保持原样。主网真实执行、人类签名批准、Safe/Timelock 完整队列盘点及实际 GUI 导入不由本准备包证明。

## 可复制的提案说明

替换原 GOV Safe #27：原子取消已排队的 50% APR / 20 小时 Oracle 参数操作，并重新排队 50% APR / 4 小时方案，单次最大上报金额保持 80,000 PROS。新操作需从本笔成功上链起重新等待 24 小时，再由后续多签 executeBatch 生效。50% 为毛收益上报 APR 限额，不代表承诺收益率。本笔排队不修改 Oracle 当前参数，不领取或转移收益，不调整手续费、国库、权限或合约实现。
