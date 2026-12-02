# 保留原操作，Safe #27 先排队 4 小时方案

按用户最终澄清：**不取消原来已排队的 50% APR / 20 小时操作**。用新的“4 小时排队交易”替换尚未执行的 Safe #27；到期后再分别执行原操作和新操作。此前取消重排草稿已撤回，不得使用；没有执行任何真实取消。

网络：Pharos Mainnet，chainId **1672**。GOV Safe：`0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`，读取时 3/5、当前 nonce27。本目录仅为未签名准备包，不代表提案已提交或上链。

## 三步执行顺序

| 步骤 | 无其他交易插入时的 Safe nonce | 文件 | 执行后的参数 |
|---|---|---|---|
| 现在先排队新 4 小时操作 | **27**，替换旧 Safe #27 | `01-schedule-4h-nonce27.safe.json` | 仍为当前 **30% APR / 20 小时** |
| 原操作到期后执行原 50% 方案 | **28**，原 executeBatch 需以此新 nonce 重新签名 | `original-50pct-execute-nonce28.safe.json`（与原目录执行文件逐字节相同） | **50% APR / 20 小时** |
| 新操作到期后执行 4 小时设置 | **29** | `02-execute-4h-after-delay.safe.json` | **50% APR / 4 小时** |

单次最大金额全程为 **80,000 PROS**。

原操作在准备时链上 Ready 时间为 **2026-10-31 15:14:42（北京时间）**，本包不改变这个时间。

**新 4 小时操作独立等待 86,400 秒，从新 Safe #27 成功上链排队的时间起算。** 例如 #27 于 10 月 30 日 21:00 成功上链，新操作最早于 10 月 31 日 21:00 Ready。不能复用原操作的等待时间。两份新文件都只有一条向 Timelock 的普通 CALL，value=0，不需要把它们合并成同一笔 Safe 交易。

今天能先执行的是排队交易。新操作真正 execute 成功的那笔交易中，参数才立即生效；不等下一轮 epoch。参数生效不会自动更新汇率、领取/上报奖励，也不会重置 `lastUpdateAt`。后续仍由 keeper 在额度、最小间隔及完整模拟满足后上报。

## 新操作的唯一调用

```solidity
Oracle.setUpdateLimits(80000000000000000000000, 14400);
```

本新操作**不调用 APR setter，不取消旧操作**。50% APR 沿用原操作。手续费、国库、权限、池子账本、份额、实现地址和上次上报时间均不在新操作修改范围。

新操作的 `predecessor` 绑定原操作 ID，因此即使新操作已经到期，原操作尚未完成时仍不能执行。这保证先执行原 20 小时设置、后执行新 4 小时设置，避免被原操作覆盖回 20 小时。

| 项目 | 值 |
|---|---|
| Oracle | `0x051713fd66845a13bf23baca008c5c22c27ccb58` |
| Timelock | `0xc30db0543412c6881a543390d2c21fbbff42805b` |
| 新 operation ID | `0x3911cf3e44f6d88249b3f14697b71906121275bf7cf8c6f6b0c4db2325e61650` |
| predecessor / 原 operation ID | `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9` |
| 准备区块 | `21678497` |
| 区块 hash | `0x650a6bcaccb9c52f59ca8b018b055f08d61127e65e9b3a0a5bd62146fcce36e7` |

完整 salt、内外层 calldata 及原操作 executeBatch 在 `decoded-plan.json`。实际 SafeTxHash 与 Timelock operation ID 不同。

## 签名与执行核对

第一份文件导入时，明确将新 Safe 交易 nonce 设为 **27**，重新收集 3/5 签名。创建同 nonce 新提案并不会立即撤销旧签名；哪笔 #27 先成功执行，哪笔消耗该 nonce。原 Safe #27 的签名既不能用于这笔新排队交易，也不能在原执行交易改为 #28 后继续使用。

Safe Builder JSON 本身不锁定 nonce。#28/#29 是无其他交易插入时的预期顺序，签名前复核真实 Safe 队列、nonce、owners/threshold、网络和完整调用内容。原操作已完成时不要重复执行；若原操作被取消，依赖它的新操作不能执行，需要重新核对方案。

第二份文件执行前，确认新操作 Ready、未取消、未完成，且 predecessor Done；检查 Oracle owner/实现、Timelock 权限和其他冲突治理。全过程不自动转账或上报收益。

验证结果见 `verification.json`、`independent-review.md`。实际 GUI 导入、完整 Safe/Timelock 队列、独立 Safe 代码身份认证及真实人类签名不由本包证明。未签名、未提交 Safe 服务、未广播、未部署、未提交 Git 或 push。

## 可复制的提案说明

新增 Oracle 最小上报间隔调整提案：单次最大金额保持 80,000 PROS，将最小间隔从 20 小时改为 4 小时。本笔使用 Safe nonce27，先将新操作排入 Timelock，保留已排队的原50% APR操作。新操作独立等待24小时，并依赖原操作完成；到期后先执行原50%/20小时操作，再执行本4小时操作。此新提案仅调用setUpdateLimits，不取消旧操作、不修改APR、手续费、国库、权限、账本或实现地址。参数只在新操作最终execute成功时生效，上报仍需满足实际额度及执行条件。
