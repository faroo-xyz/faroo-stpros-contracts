> 本版依用户最新指示，仅将先前4小时方案的间隔改为3小时30分钟（12600秒）；六个执行者和其他权限范围完全沿用此前已授权方案。此前组合4h操作当前未排队。

# 有限执行者授权与三小时三十分上报间隔：治理策略修订

状态：用户在当前聊天明确授权准备；尚未签名、排队或执行本修订。生产源码和历史架构文档不改。

## 原策略与本次变更

冻结 R1-final/A1 及当前 GOV 文档仅将 Timelock EXECUTOR_ROLE 授给 GOV Safe。用户现在明确要求同时允许该 Safe 当前每位成员、以及脚本地址 `0x8Ce84E9Fa0101D317D8956D73610ad3e0E219d41` 各自独立执行到期操作，并将 Oracle 最小上报间隔改为三小时三十分，单次80,000 PROS不变。

采用现有 OZ Timelock AccessControl 多成员执行角色，不升级代码、不授予零地址。原GOV执行权限保留，Timelock自身管理角色、GOV提案权限与已有取消权限不变。具体授权对象以本包固定区块 getOwners() 返回的五个地址和用户提供的脚本地址为准，去重后冻结为六个地址；不从任何本地凭据推导身份。

## 方案比较与决定

| 方案 | 权限 | 决定 |
|---|---|---|
| 保持仅GOV执行 | 每次执行仍需3/5 | 不满足本次用户要求 |
| EXECUTOR_ROLE授给address(0) | 任何人可执行到期操作 | 不采用，用户选择指定成员和脚本 |
| EXECUTOR_ROLE授给当前五成员及脚本 | 六个固定地址中任意一个可执行，GOV保留 | 采用，符合用户具体要求 |

依据：生产vendored TimelockController onlyRoleOrOpenRole和AccessControl多成员映射；现有部署的role-admin是DEFAULT_ADMIN_ROLE，Timelock自身持有该角色，GOV和本次六个接收者未持有。因此本包每次grantRole通过Timelock self-call排队并执行；本次不声称已完整重放全历史角色集合。公开接口能力和角色解释见OpenZeppelin Governance/AccessControl官方文档，实际身份以仓库部署hash与公开RPC绑定，不以最新网页替代部署证据。

## 执行与边界

- 原50%/20h操作保留，新组合操作predecessor绑定它，防止原操作后执行改回20小时。
- 新Safe#27只scheduleBatch；原操作预期#28执行；新组合操作预期#29 executeBatch。新操作有独立86400秒延迟。
- 新组合批次为Oracle.setUpdateLimits(80,000e18,12600)和六次Timelock.grantRole(EXECUTOR_ROLE,address)，全部value0。
- 本次组合执行前，新授权对象不能依靠尚未生效的grant自授权执行此批次，仍由当前GOV执行。执行成功后六个对象可独立触发任意已Ready、依赖已Done且未取消/未完成的Timelock操作。
- 放宽的是所有Timelock操作的执行触发者，包含以后升级、参数等已批准操作；他们不能创建提案、改写已排队payload、提前执行、获得admin或取消权。
- 到期后任一执行者可能立即执行，不能再依赖GOV暂缓第二轮签名延迟执行。取消仍由现有canceller在操作执行前完成。
- 授权对象是固定地址快照。以后Safe增删成员不会自动同步executor；移除成员后需另行经Timelock撤销其执行角色。不得声称动态跟随Safe成员。
- Oracle账本、佣金、lastUpdateAt、协议资金流、实现与minDelay不变。参数/权限只在最终execute成功时生效，不会自动上报Reward。

## 验证和后续恢复

风险HIGH（治理/Oracle权限），按CES要求C独立执行验证。针对实际部署Safe→Timelock→Oracle，验证固定接收人集合、原依赖、新24h、bootstrap拒绝、七调用原子性/重放、每个执行者可执行但无新提案/管理权、未授权地址拒绝及资金/账本不变。无代码/存储升级，形式化和升级迁移pipeline不作为本次准备必要项，未运行明确NOT RUN；不声称主网或人类最终批准。

后续撤权使用独立治理revokeRole，遵循当时延迟；本包不自动执行任何撤销。若新公开只读检查发现成员/nonce/权限或原操作状态变化，停止沿用固定包并重新核对。不自动取消旧操作，不变更原文件、不签名/提交服务/广播/部署/commit/push。
