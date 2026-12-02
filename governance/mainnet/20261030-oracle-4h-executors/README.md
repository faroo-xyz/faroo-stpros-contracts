# 合并提案：四小时上报间隔及六个指定执行者

本包根据用户最终授权准备：将先前尚未上链的4小时提案扩充为本组合提案，保留已排队的原50%APR操作。**无取消操作、无合约升级、无公开执行角色。** 当前包仅未签名文件，未提交Safe服务或广播。

网络：Pharos Mainnet，chainId **1672**。GOV Safe：`0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`，快照门槛3/5、nonce27。

## 顺序与何时生效

| Safe nonce（无其他交易插入时） | 文件/动作 | 执行后的效果 |
|---|---|---|
| **27**，替换此前尚未执行的排队/执行提案 | `01-schedule-4h-executors-nonce27.safe.json`：现在排队新的组合操作 | 参数和执行权限均不变；原50%操作继续保留 |
| **28** | `original-50pct-execute-nonce28.safe.json`：原操作到期后重新签名并执行 | 50%APR / 20小时；原操作Done |
| **29** | `02-execute-4h-executors-after-delay.safe.json`：新操作Ready且原操作Done后，由当前GOV多签执行 | 同一笔原子生效：50%APR / 4小时 / 单次80,000 PROS；六个地址取得独立执行权 |

新组合操作独立等待 **86,400秒（24小时）**，从新#27成功上链排队时起算，不从文件创建、签名凑齐或原操作排队起算。原50%操作准备时的Ready时间为 **2026-10-31 15:14:42（北京时间）**，本包不改变该时间。

**本次授权生效前，六个接收者尚不能单独执行这份授权自身，最后的#29仍需现有GOV达到3/5签名执行。** #29成功上链后，六人中的任意一个才可通过自己的地址直接调用Timelock.execute/executeBatch，支付Gas并执行满足条件的提案，不需要Safe第二轮签名。GOV自身的EXECUTOR_ROLE保留。

参数和角色在#29成功交易当笔立即生效。不会自动调用Reward上报、改变汇率或重置lastUpdateAt；收益上报仍保留原白名单及额度检查。

## 本次新增执行者：固定五位当前成员＋脚本

成员来自准备区块的GOV `getOwners()`，脚本为用户明确提供地址。六个地址均未持有Executor/Admin/Proposer/Canceller（准备快照），本包只增加Executor：

| 来源 | 授权地址 |
|---|---|
| GOV成员1 | `0x4597c97a43dfbb4a398e2b16aa9ce61f90d801dd` |
| GOV成员2 | `0xee27bbebce601c882d6778a3352ffff95289493f` |
| GOV成员3 | `0xb65e3faba1277bf5b9de6bebfe584457935384ac` |
| GOV成员4 | `0x83171829db02890e9696951baa2e43500292b921` |
| GOV成员5 | `0x06d2ab1ed0c25b0629d277afd6fd928d232d41b2` |
| 用户脚本 | `0x8Ce84E9Fa0101D317D8956D73610ad3e0E219d41` |

这六个是**固定地址快照**，不自动跟随Safe成员变化。以后Safe移除某位成员，不会自动撤销其执行权；需另行通过Timelock增删角色。签名及执行前应核对名单仍符合用户意图。

## 七个有序内部调用

1. Oracle `setUpdateLimits(80000000000000000000000,14400)`。
2. 至7. Timelock对自身分别调用 `grantRole(EXECUTOR_ROLE,上述地址)`，每个地址一次。

所有内部value均为0，七条通过Timelock.executeBatch原子执行，任意一条失败则本批次账本/角色变更回滚。新操作不调用APR setter，50%APR由原操作设置；不授予address(0)、DEFAULT_ADMIN_ROLE、PROPOSER_ROLE或CANCELLER_ROLE，不撤销GOV既有执行权，也不改变时间锁延迟、取消权限、国库、手续费、账本、份额或实现。

## 独立执行权限的范围

授权成功后，这些地址可各自执行**所有满足条件的Timelock操作**，不仅限Oracle或这次提案，包括已批准且到期的其他参数/升级等操作。必须使用已经排队的完整目标、value、payload、predecessor、salt，并满足Ready、前置依赖Done、未取消、未完成。

他们不能因此自行提案、排队、取消、管理角色、修改已批准内容或提前执行。到期后其中任何一人都可能立即触发执行，不能再依赖GOV暂缓第二次签名延后生效。执行不是自动任务，仍需发送交易；原GOV3/5提案和排队机制保持。

## 固定身份、签名和旧文件

- Oracle：`0x051713fd66845a13bf23baca008c5c22c27ccb58`。
- Timelock：`0xc30db0543412c6881a543390d2c21fbbff42805b`。
- 新组合operation ID：`0xb06c8f0ad772df1df9279a805f837bfd1d46876624f92282c44a0ed6ce909258`。
- predecessor / 原50%操作：`0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`。
- 准备区块：`21680674`，hash `0xd5c593b36c21f98dcfc38ceff79c96fa40c3407c4435847da8635326f48f8844`。
- 原4小时单独操作 `0x3911cf3e44f6d88249b3f14697b71906121275bf7cf8c6f6b0c4db2325e61650` 准备时仍Unset；本包使用新的salt/operation。**请使用本组合包，不要同时提交旧4小时单独包。**原50%执行文件逐字节保持不变。

Builder JSON本身不锁nonce或最终SafeTxHash，导入时核对27/28/29及队列。新的#27内容需重新签名；旧#27签名不能沿用，原执行交易改成#28也需重新签名。仅创建竞争提案不会撤销旧签名，实际哪笔#27先执行才消耗nonce。操作状态、owners/threshold、权限、Oracle owner/代码身份及冲突队列变化时应停止沿用本固定包并重新核对。

最后执行前核对新操作自己的Ready与原操作Done。这里仍以Safe普通CALL执行引导授权；不能提前用尚未获权的脚本地址执行本次授权。生效后才切换到个人或脚本执行已排队操作。

## 验证与提案说明

验证结果和限制见 `verification.json` 与 `independent-review.md`。主网实际执行、真实持有人批准、完整待签/排队队列、GUI导入、独立Safe身份认证不由本文件证明。相关冻结策略修订依据为本包随附的 `DESIGN-AMENDMENT.md`，仅记录本次准备授权，不冒充已上链。

可复制说明：

> 将Oracle最小收益上报间隔从20小时调整为4小时，单次80,000 PROS不变；同时向当前GOV多签的五位成员和指定脚本地址分别授予Timelock EXECUTOR_ROLE，GOV原执行权限保留。原50%APR提案保留，新组合提案依赖原操作完成，并独立等待24小时后由现有GOV3/5执行生效。生效后六个固定地址可单独执行已排队、到期且满足依赖的所有Timelock操作；不新增提案、取消或管理员权限，不开放给所有人。成员变化不自动同步执行者名单。参数及授权仅在最后execute成功时生效，不自动上报Reward或改变汇率。
