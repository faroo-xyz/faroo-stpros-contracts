# SLP staking

## Purpose

This is the Keeper and indexer integration guide for the deployed SlpPharosProxy and SlpPharosRewardsVault proxies.
Use the ABI and rules for the implementation active at the block being processed. The SLP module uses a separate
Solidity 0.8.28 / OpenZeppelin 5.3.0 / Paris build. See [SLP sources and build verification](../slp/README.md) for
canonical ABI and artifact generation.

## Deployment status

Pharos Pacific mainnet, chain ID **1672**. At finalized block **24,599,892** (2026-12-02), two independent RPCs
agreed on block hash `0x79b9f206a1510354b09d439e1db8938617f40baf30d5eabb74bf864435ec6fca`, the three V1 proxy
bindings, Oracle's 500,000 ppm APR cap and a zero timestamp for the proposed Timelock operation. Both new
implementations were deployed and their creation receipts and full runtime bytes were verified. The Safe proposal
was submitted off-chain. It contained one `scheduleBatch` call and remained unscheduled on-chain at that block.
The proposed batch upgrades SLP0, SLP1 and RewardsVault through `upgradeAndCall` with `migrateV2`, in that order,
then calls `Oracle.setMaxAprPpm(300000)`. All four calls have zero value and execute atomically after the Timelock
delay. See the [deployment receipts and reviewed governance payload](../governance/mainnet/20261202-slp-v2-apr30/README.md).

| Instance | Proxy | Active V1 implementation at the pin | Deployed V2 implementation |
|---|---|---|---|
| SLP0 | `0xec1d6163e05b3f5d0fb8f354881f6c8b793ad612` | `0xc3d088842dcf02c13699f936bb83dfbbc6f721ab` | `0xc02003b4168fa33eae03b9867dd5756596c9f766` |
| SLP1 | `0xc53d2c9dd1e488e23ff77e219ca68d8138f90c2c` | `0xd15e3eb96409ff2c5be569d132a4520e324a1124` | `0xc02003b4168fa33eae03b9867dd5756596c9f766` |
| RewardsVault | `0xd0c44d3079e97ff285dd7a3e4e0246320a9487e5` | `0xe6985303e0c917bda24c4566bb2f9af99916c531` | `0x51aed543997dc8211b513a0e765f3a5eb2fe412f` |

The V2 source is pinned at `490b1d304ad195d1f079d4d1c1f99a71056ca8a8`. Full runtime Keccak-256 hashes are
`0xdf9c3dcffcb8e4f2c6c00bf0b782912c19b7bf9820c56278b0f66b151a5ea1ac` for the V2 SLP logic and
`0x2971efda885c24a76892a33b42eed321bebb0640801c60efd78cf9905c3482bb` for the V2 vault logic. SLP0 and SLP1
use separate storage, positions, balances and cumulative counters even when their implementation bytes match.
See the [public ABDK audit](../audit-reports/pharos-stpros-public-report-v1.2.pdf) for scope and open findings.

All three proxy admin slots point to the dedicated SLP ProxyAdmin
`0x480eb384681777bf21e72b8c8538987c2801b4b7`, owned by Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b`.
The deployed SLP roles are `DEFAULT_ADMIN_ROLE` for the Timelock and `WHITELIST_ROLE` for the Keeper
`0x8736e68f37c1156e09445ac2d395a139e58fcab4`. The V2 migration grants `GUARDIAN_ROLE` to
`0xa046988889871c6c7abc69e63cccf9adb3e57ef5` on each proxy. Read [Governance](GOVERNANCE.md) for the approval path.

The native Staking upgrade has a separate identity and activation boundary. The Pacific system contract
`0x4100000000000000000000000000000000000000` switched to `0xcfc9b0dcdedabf2cefe34d49661c93ae18041e7a`
at block **24,449,559**. Its full runtime Keccak-256 at the verification pin was
`0x49a0b09aabe7cbc207e1daa95558aac112cfecbb1d7737de5533df7dfaab050b`. Verify the code and
`getImplAddress()` at the block used for operations. A matching address on another chain does not establish
matching bytes or behavior. The mapping to the proposed Pharos source revision and the node's full settlement
guarantees remain unverified.

## Principal flow

StPROS (`0x6b0a44c64190279f7034b77c13a566e914fe5ec4`) forwards deposited native PROS to
SlpDistributor (`0xf772b375f93650f798bf724ce7a9a45c9e7a579f`). The Keeper allocates funds through
`distribute((address,uint256)[])` to the approved SLP proxies or to the core BridgeVault
(`0xf1df1cb080256f48e8702c24149136e4a6dec25e`). Keeper calls each SLP proxy for native staking operations.
All PROS amounts in calls, receipts and accounting are integer wei (1 PROS = 10^18 wei).

`transferBack(uint256)` sends native PROS to that SLP's configured principal return destination. The historical
getter `getBridgeVault()` returns this destination. Both SLPs are wired to **SlpDistributor**, which can then
fund BridgeVault for redemptions. Verify the actual destination before each transfer. The Timelock administers
`setBridgeVault(address)` on each SLP.

### A whitelisted address is not a principal destination

Treat the distributor whitelist as transfer permission. Read `getSlps()` and confirm the recipient's operation
and route before allocating funds. The reviewed production routes are SLP0 and SLP1 for staking and BridgeVault for
redemption liquidity. RewardsVault was removed from the distributor whitelist at block 22,235,165. Historical
four-entry deployment snapshots describe their own blocks.

### Cumulative staking accounting

| Counter or event | Meaning |
|---|---|
| `totalBonded()` and `Bonded.amount` | Successful requested delegation amounts, including amounts from batch calls. Native excess refunds can make the actual stake increase smaller. |
| `totalUnbonded()` and `Unbonded.amount` | Amount returned by native undelegation at queue creation, including its then-current reward component. `Unbonded.unlockEpoch` records the native return. Later reward growth and claims leave the queued counter unchanged. |
| `Claimed.amount` | Synchronous increase in the SLP balance around the pool's native `claimStake(bytes32)` call. Later node-side credit needs separate verification. |

Use on-chain positions, current unpaid requests and cash to compute physical assets and liquidity. Subtracting the
two cumulative counters cannot recover active stake or NAV.

## Native withdrawal accounting

Read Staking directly using the **SLP proxy address** as the delegator. Use one finalized Pacific block and record
chain ID, number and canonical block hash. Pin every call, including Staking identity, epoch, balances, queues,
positions and Oracle/SLP state, to that block. If using numeric block tags, verify the canonical hash before and
after collection. Repin and replay after a reorg. Call the native views directly using the exact return types below.

| Query signature | Return fields, in order |
|---|---|
| `getImplAddress()` | `address implementation` |
| `currentEpoch()` | `uint256 epoch` |
| `cfg()` | `address chainConfig` |
| `DEFAULT_WITHDRAW_WINDOW()` | `uint256 window` in epochs |
| `getConfig(string)` on ChainConfig | `string value` |
| `getDelegator(bytes32,address)` | `(uint256 principalStake, uint256 stake, uint256 accumulatedRewardPerShare, uint256 rewards, uint256 pendingStake, uint256 pendingWithdrawStake, uint256 pendingWithdrawWindow, uint256 totalRewardsClaimed, bool isPendingUndelegate)` |
| `getUserValidators(address)` | `bytes32[] poolIds, uint256[] stakes, uint256[] rewards` |
| `getUserPendingUndelegations(address)` | `(address delegator, bytes32 poolId, uint256 amount, uint256 unlockEpoch, uint256 pendingWithdrawWindow, bool processed, uint256 principalAmount, uint256 rewardAmount)[]` |
| `getUserActiveWithdrawalPoolsV5(address,uint256,uint256)` | `bytes32[] pools, uint256 nextCursor, uint256 total`. Inputs are delegator, cursor and page limit. |
| `getActiveWithdrawalRequestIdsV5(bytes32,address)` | `uint256[] requestIds`. Inputs are pool ID and delegator. |
| `getWithdrawalRequestV5(bytes32,address,uint256)` | `uint256 amount, uint256 principalAmount, uint256 rewardAmount, uint256 unlockEpoch, bool exists`. Inputs are pool ID, delegator and request ID. |

1. Read the complete Legacy array for **each** SLP. Verify the delegator and retain array indices and processed flags
   for reconciliation. Include only unprocessed rows in current withdrawal assets.
2. Enumerate V5 independently from cursor zero, with a bounded page size (the reference reader uses 64 pools per
   page). Require a stable total, `len(pools) <= limit`, `nextCursor == cursor + len(pools)`, `nextCursor <= total`,
   progress on nonterminal pages and no duplicate pools. Continue until `nextCursor == total`. An empty Legacy
   queue or an empty active-validator list does not imply an empty V5 queue. A fully exited pool may appear only in
   the V5 withdrawal index.
3. For each V5 pool, fetch the active ID list and each request at that same block. ID **0** is valid and IDs can be
   sparse. Validate unique IDs per pool, at least one ID for each listed pool, `exists == true` for every active ID
   and `amount == principalAmount + rewardAmount` for each outstanding row in either format. Store V5 rows by
   `(chain, SLP, poolId, requestId)` in a separate namespace from Legacy rows. Similar amounts, pool IDs or unlock
   epochs can occur in both formats and do not identify the same request.
4. Treat failed, malformed or incomplete reads as **INCOMPLETE**, including an unexpected runtime or inconsistent
   block hash. Preserve the last complete checkpoint with its original identity. Retry missing reads at the same
   verified block or rebuild at a new block. Withhold completed accounting, write plans and recovery decisions that
   depend on incomplete state. For historical replay, a Legacy-only branch requires an authenticated pre-V5
   Staking runtime and activation range. A missing V5 response alone cannot establish that case. See the
   [reference reader](../tools/reconcile/external.py).

For asset totals add each current outstanding request's `amount` once, separately from active stake, pending
activation stake and custody balances. Read `stake` and `pendingStake` from the native delegator position.
Keep principal and reward as components of each withdrawal amount. Exclude the native delegator's aggregate
`pendingWithdrawStake`, unclaimed rewards, historical queue totals and already paid requests from additive
withdrawal assets. Use the latest pinned detail for accrued V5 rewards. The amount can
grow at the transition out of the request epoch through a larger reward component while principal and identity
stay fixed. Index queued amount as historical evidence and reconcile later amount changes against the native
request; claim receipts and cash establish actual payment.

### Maturity and settlement

Use each request's actual `unlockEpoch` and `currentEpoch() >= unlockEpoch`. For new requests the authenticated
Pacific runtime returned `E + 1 + W` for both full and partial exits with an empty queue, where `E` is the
request epoch and `W` is the native withdrawal window. A later unlock on an outstanding request for the same
pool and delegator can raise that result. Read the runtime's window via `cfg()` and ChainConfig
`getConfig(string)` with key `staking.delegation_withdraw_effective_epoch`, falling back to
`DEFAULT_WITHDRAW_WINDOW()` on an empty value. At block 24,599,892 the setting was empty and the default was
84 epochs. Historical requests can carry the earlier `E + W` rule or other previously recorded unlocks. Use the stored or returned epoch for
scheduling and re-read it after submission; a fixed day estimate is display guidance only.

Group mature requests by pool. The SLP claim entry points accept pool IDs, not request IDs or amounts. A pool
can hold multiple mature requests and later tranches; simulate the exact pool selection, then match native
claim receipts, processed Legacy flags or removed V5 requests, and actual native credit. Retain later requests
and any unpaid reward component. A successful receipt, a `Claimed` event or a local fork advanced to maturity
alone cannot establish node-side payment of the full amount.

## Staking and withdrawal operations

Call the active SLP proxy with the full signature in the planner, encoder, simulator and receipt verifier.

| Operation | SLP signature | Availability and behavior |
|---|---|---|
| Bond approved pools | `bond(bytes32,uint256)`, `batchBond(bytes32[],uint256[])` | V1 and V2. The amount array is ordered to match the pool array. V2 reserves outstanding direct rewards before spending cash. |
| Full undelegation | `unbond(bytes32)`, `batchUnbond(bytes32[])` | V1 and V2. Each calls native `undelegate(bytes32)`. |
| Partial undelegation | `unbond(bytes32,uint256)`, `batchUnbond(bytes32[],uint256[])` | V2. Each amount requests effective stake in wei. The batch requires equal array lengths and executes entries in order. Each calls native `undelegatePartial(bytes32,uint256)`, which returns `(uint256 queuedAmount, uint256 unlockEpoch)`. |
| Claim matured withdrawals | `claim(bytes32)`, `batchClaim(bytes32[])` | V1 and V2. Distinct selected pools call native `claimStake(bytes32)`. |

Partial amounts and resulting requests are subject to native checks on effective stake, pending activation,
minimum remaining stake, pool state and per-pool active-request capacity. Older Pacific tests observed a
1 PROS minimum residual and a boundary at 64 outstanding requests for the tested pool; this includes matured
unclaimed requests. Use current native state and exact simulation for the live runtime. Select the full-exit
overload explicitly for a full exit. Simulate an entire batch with the intended Keeper and calldata. Repeated
pool IDs in the partial overload are sequential requests and change the available stake and queue occupancy for
the next entry. Use actual receipts and native request IDs to match `Unbonded` events to queue entries, including
multiple entries for one pool in one transaction. Treat batch failure as atomic. Split batches have separate
receipts and can make partial progress.

Start with at most **8 partial requests** per batch and use a **10,000,000 gas** operating budget with 25%
headroom. Split when `estimateGas × 1.25 > 10,000,000` even below eight entries. Estimate claims separately.
These limits are an initial Keeper policy for measured samples. Native rules and gas can change by runtime,
pool and queue depth. Monitor outstanding requests and continue servicing full/partial exits, matured claims and
direct reward claims for deregistered pools under V2. Approval is required for new bonds and explicit reward
settlement, as described under [Pool management](#pool-management).

## Reward flow

### Legacy deployed behavior

V1 keeps cumulative claim and transfer counters per SLP. Keeper claims, waits for and verifies native credit,
then forwards cash in a separate transaction. V1 forwarding lacks the V2 provenance cap and later-block guard.
Legacy RewardsVault `notifyOracle()` reports its **entire native balance** and returns that amount to the configured
SLP0. Apply the reconciled-only policy even on V1. If any legacy vault cash is unexplained or the full amount is
ineligible, hold the report and cutover.

### V2 direct reward claim and forwarding

1. Read native `getDelegatorReward(bytes32,address) returns (uint256)` using the SLP proxy as delegator.
   `settleReward(bytes32)` or `batchSettleReward(bytes32[])` can refresh native accounting for registered
   pools. These calls move no funds and create no forwarding allowance. To take payment, call
   `claimReward(bytes32)` or `batchClaimReward(bytes32[])`. The batch skips pools whose native claimable
   amount is zero. A single claim can revert when nothing is claimable. Positive native return amounts
   increase `totalRewardClaimed()` and record the latest positive claim block, regardless of when the node pays.
2. For each SLP, link successful finalized claims to native and SLP receipts and actual native credit. Key lots
   by chain, SLP, canonical receipt block hash, transaction hash, pool and log index. Match native
   `RewardClaimed`, reason-1 `CoinMinted` (beneficiary is the SLP proxy), returned amount and claimed-counter
   delta. Independently reconcile attributable cash using canonical before/after state plus transaction-level
   evidence where the block has competing movements. Exclude principal, withdrawals, ordinary receipts,
   previous report returns and other transfers. Neither a mint signal nor a balance increase alone proves
   which claim paid. Preserve delayed, missing, short or ambiguous amounts as unresolved and hold the affected
   automated path. Escalate through the documented recovery path and reconcile a later canonical credit once.
3. On the source SLP, read `C = totalRewardClaimed()`, `F = totalRewardTransferred()` and native balance
   `B`. Require `C >= F` and compute outstanding direct rewards `O = C - F`. The V2 principal-spend ceiling for
   `bond`, `batchBond` and `transferBack` is `max(B - O, 0)`. Use the verified ledger to restrict actual
   principal availability further. Forward only an unused, independently settled lot from that same SLP with
   `transferToRewardsVault(uint256)`. Require `0 < amount <= O`, **`B >= O` even for a partial forward** and
   a transaction block strictly later than the latest nonzero claim block for that SLP. Track that block from
   verified claims. There is no public getter for it. Simulate again before signing or replacing a transaction.
   The balance guard can pass with idle principal. Never substitute available principal for unpaid rewards.
4. On a successful forward, reconcile the exact native debit and `totalRewardTransferred()` increase on the
   source SLP with the matching Vault `depositRewards()` call, cash and pending increment. Reserve and consume
   each lot once across concurrent workers, retries and reorg replay. A reverted call changes neither counter
   nor pending amount. Re-evaluate after any new claim because it can reset the later-block restriction and change
   the required cash coverage.

### Withdrawal rewards

Keep withdrawal-derived principal and reward separate in the ledger at queue creation, later observations and
settlement. Queuing and claiming a withdrawal do not create direct-claim credit, qualified vault allowance or
Oracle NAV. Disable the legacy Keeper `depositExitReward` sweep/report route after V2 activation, including
manual jobs and queued retries. An ordinary Vault receipt cannot qualify exit proceeds. Hold and reconcile any
unpaid withdrawal component with the native provider. Record settled exit-derived surplus separately and preserve
the existing policy that it stays outside automatic NAV.

## Oracle reporting

The reporter is RewardsVault. It calls Oracle `0x051713fd66845a13bf23baca008c5c22c27ccb58` for
WPROS `0x52c48d4213107b20bc583832b0d951fb9ca8f0b0`. Verify this binding using
`getVTokenOracle()`, `getWPROS()` and `Oracle.slp()`. Use `getSlpPharosProxy()` to verify the configured
return destination, **SLP0**, independently of which SLP supplied the reward.

1. Under V2 read `pendingReportableRewards()` separately from the vault's native balance. Only payable
   `depositRewards()` calls from the two configured source SLPs qualify; plain or forced receipts add no
   allowance. Use the audited routing and your settled-lot ledger to validate the pending total. Require full
   cash coverage of pending, even for a partial report. Unknown raw cash must remain separately attributed.
2. Read live Oracle `poolInfo(address)`, `lastUpdateAt(address)`, `updateInterval()`, `maxUpdateAmount()`,
   `maxAprPpm()`, `MAX_CATCH_UP()` and the relevant pause states on the Vault, Oracle and commission vToken. At the report timestamp let `elapsed = now - lastUpdateAt`.
   Require `elapsed >= updateInterval`. APR allowance in wei is
   `floor(T × maxAprPpm × min(elapsed, MAX_CATCH_UP) / (365 days × 1,000,000))`, where `T` is current
   `poolInfo(WPROS).tokenAmount`. Choose a positive amount no larger than pending, the absolute cap or the
   allowance. A zero absolute cap disables reports. Use `canUpdate(address,uint256)` with WPROS and the exact
   amount as a preview and simulate the full Vault call from the Keeper. The Oracle preview does not verify
   caller, vault balance, provenance or every external call. See [live parameter checks](PARAMETERS.md#oracle-and-yield-reporting).
3. Use `notifyOracle(uint256)` for the chosen tranche, or `notifyOracle()` when **all** V2 pending is eligible.
   Use the full signature. Serialize reports against the same pending balance. Preserve excess qualified
   rewards after a partial report and re-plan from the new Oracle state and cooldown; acceptance resets the
   timestamp and allowance.
4. For amount `d`, verify pending and raw Vault cash each decrease by `d`, SLP0 receives exactly `d`, and
   Oracle `T` increases by `d`. Account for any separate transfers in the same block. The commission is
   `fee = floor(d × commissionRatePpm / 1,000,000)`, with
   `shares = floor(fee × V / (T + d - fee))` using pre-report Oracle values `T` and `V`. Verify the realized
   share increase and actual mint to the configured commission account, including zero after rounding. Monitor
   NAV, fee events, timestamp, post-report pending and raw surplus separately. A refused Oracle update,
   commission mint or return transfer reverts the report, including pending, cash, NAV and share changes.
   Returned, previously reported rewards may subsequently be bonded; this does not create another reportable lot.

## Pool management

| Action | Legacy V1 | V2 after activation |
|---|---|---|
| `registerPoolId(bytes32)`, `unregisterPoolId(bytes32)` | Keeper | `DEFAULT_ADMIN_ROLE` (Timelock) on each SLP |
| `bond`, `batchBond`, `settleReward`, `batchSettleReward` | Keeper, registered pools | Keeper, registered pools |
| Full unbond, mature claim and direct reward claim, including batches | Keeper, registered pools | Keeper, existing positions can be serviced without pool registration |
| Partial unbond, including batch | — | Keeper, subject to native rules even for deregistered pools |
| `compoundRewards(bytes32)` | Keeper, registered pools | Disabled for Keeper with `DirectCompoundingDisabled`; use claim, settle credit, forward, report and bond |
| `transferBack`, `transferToRewardsVault` and vault reports | Keeper | Keeper, subject to the V2 limits above |
| Route setters, role changes and upgrades | Timelock and its SLP ProxyAdmin | Timelock and its SLP ProxyAdmin |

Each V2 proxy has an independent `paused()` state. Guardian or Timelock can call `pause()`. Only Timelock as
`DEFAULT_ADMIN_ROLE` can call `unpause()` in the deployed role configuration. An SLP pause blocks bonding, full
and partial exits, withdrawal and direct reward claims, settlement, principal returns and forwarding on that SLP.
A vault pause blocks both reporting overloads and `depositRewards()`, including a forward from an unpaused SLP.
Plain native receipts and read-only monitoring remain available. Pause does not transfer authority or stop unrelated
contracts.

Check each target and downstream pause before signing, broadcasting, replacing or retrying. On pause or unexpected
role/runtime/route changes, hold the affected writer and discard stale intents. Continue monitoring queues, receipts
and payout liquidity. Recheck finalized state, accounting, capacity and permissions after governance recovery before
creating new intents. Escalate any pause that removes needed redemption funding.

## Events and reconciliation

Only accept logs from the authenticated emitting proxy or Staking at the expected activation boundary. Bind records
to chain, block hash, transaction hash and log index. Reconcile movements with call path, state and receipt context.

| Movement | Evidence to reconcile |
|---|---|
| Principal return | On V2, pair SLP `TransferredBack(address,uint256)` with `PrincipalReturnedTo(address,uint256)` for the same call and amount. The first address is the caller in the legacy event and the destination in the new event. Verify the native transfer to the configured destination. Book one movement. |
| Oracle report and return | Pair Vault `OracleNotified(address,uint256)` with V2 `ReportForwardedTo(address,uint256)` and the Oracle update and mint receipts. Verify the actual return to SLP0. Book one yield report and one custody movement. |
| Qualified vault deposit | Vault `EthDeposited(address,uint256)` is emitted by both plain receive and `depositRewards()`. Correlate the source SLP's `TransferredToRewardsVault(address,uint256)`, authorized deposit call path and exact pending delta. Forced transfers can increase raw cash without a Vault event. Quarantine ambiguous receipts. |
| Stake exit | Correlate `Unbonded(address,bytes32,uint256,uint256)` with the native queue transition, and `Claimed(address,bytes32,uint256)` with the actual request and payout evidence. Keep disjoint accounting for principal and reward. |

When multiple operations share a block or transaction, use per-call order, traces if available, and the exact state
changes. Preserve a checkpoint at the finalized hash. On ambiguous evidence or a reorg, withhold completed
publication, invalidate dependent plans, and replay from the last authenticated checkpoint.

## Production cutover

1. Finish the release gates and a read-only acceptance replay for the adapted Keeper and monitoring releases.
   Register both legacy and new runtime identities with their expected chain and routes. Inventory all legacy
   writers, manual jobs, retries, pending transactions and authorized executors. Freeze incompatible writers and
   drain in-flight transactions to a known outcome. Keep monitoring, reconciliation and payout-liquidity alerts live.
2. Before scheduling and again before execution, independently reconcile each SLP's claim and transfer counters and
   attributed native credits. Require `totalRewardClaimed() == totalRewardTransferred()` on both proxies. Report
   only fully attributed legacy vault rewards within the current Oracle limits, and require **zero raw vault balance**
   for cutover. If any funds are ambiguous, a credit is missing, or a legacy full-balance report cannot clear, hold
   and escalate. Capture stake, both queues, cash, NAV, supply, redemption liabilities and available custody.
   Maintain the freeze and monitor passive receipts throughout the Timelock delay. V2 migration checks the two
   SLP counter pairs, routes and initializer version. The vault migration has no atomic empty-cash guard; a new late
   inflow invalidates the checkpoint. Coordinate all executors and use the authorized cancellation path if needed.
3. At a finalized successful execution receipt, verify the combined operation is Done, three expected `Upgraded`
   logs in order and the Oracle `MaxAprPpmChanged(300000)` event. Verify all three EIP-1967 implementation and
   admin slots, full runtime hashes, initializer version 2, retained roles, Guardian and each pause state. Read the
   version as the low 64 bits of the OpenZeppelin Initializable namespace slot
   `0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00` on the proxy. Use
   `getRoleMembers(bytes32)` and `hasRole(bytes32,address)` to check the live role assignments. Verify reverse
   routes, `pendingReportableRewards() == 0`, the vault's native balance, WPROS, Oracle reporter and SLP0
   return. The two vault source addresses have no public getters. At the verified V2 runtime, read the low 20 bytes
   at offsets 3 and 4 from ERC-7201 root
   `0xc9caa5aa7f245639b6131404c98b95a2e02b9e6b8426ecc4b7343ca4bf5dd200` on the vault **proxy** with
   `eth_getStorageAt` and confirm SLP0 and SLP1 respectively. Check independent role lists and native runtime.
   Compare the last clean pre-state and finalized post-state. Resolve unrelated user flows before asserting stake,
   cash, liabilities, individual requests, share supply and NAV were preserved.
4. Bind the activation boundary to chain, block hash, transaction and log order. Continue to decode historical calls
   with the implementation active when they ran. A failed batch or a posted Safe proposal does not switch the
   operating mode. Keep writers held until the post-state, read-only accounting, alerts and reviewer signoff
   agree. Disable legacy full-balance planning, exit-reward sweep and direct-compounding tasks and retire stale
   intents. Resume only the adapted paths. In a controlled post-activation window validate a real positive direct
   credit, eligible forward, partial and full reports and the remainder, and a natural withdrawal payout with
   separate principal and reward attribution. Expand only after confirmed state, receipts and alert delivery agree.

### Operational acceptance cases

| Case | Required result |
|---|---|
| Mixed Legacy and V5; pending-only pool; ID zero, sparse IDs, duplicate/missing pages | Both queues and current components reconcile at one finalized hash. Partial data and an unknown runtime stop publication and dependent writes. Replay after a changed hash without double counting. |
| Single and batched partial exits; full exit; deregistered pool; multiple maturities | Correct overload and ordered arguments. Gas estimate and splitting apply. Use actual unlocks, preserve later requests and service older positions. A failed batch leaves on-chain queue state unchanged; reconcile its status before replanning. |
| Positive direct claim; next-block attempt; delayed/short credit; concurrent principal; duplicate retry | Same-block forwarding reverts; elapsed blocks alone do not qualify a credit. Forward only the attributed unused amount with cash covering the full outstanding balance. Protect idle principal. |
| Passive and qualified Vault receipts in one block; partial and full report; failed report | Qualified pending and raw cash stay distinct. Reconcile per-call lineage, exact tranche, remainder, Oracle/commission deltas and returned cash. A failure has no effects. |
| Reward growth at request epoch boundary and later payout | Attribute the increase to the same request; reconcile actual principal and reward independently and keep withdrawal rewards out of direct allowance and NAV. |
| Failed/successful migration; late Vault cash; per-proxy pause; recovery | Activate only after all postconditions. Verify local pause effects, alert delivery and Keeper holds, recheck canonical state before resuming, and confirm available redemption liquidity. |

For a read-only census fixture, Pacific block 24,591,207 has eight pending-only V5 pools for SLP0, each with
request ID 0. The eight amounts total 521,434.071118788511291904 PROS, all principal. Both SLPs have empty
Legacy queues at the pin, and SLP1 has an empty V5 queue. Add mixed queues, sparse IDs and reward growth as
separate fixtures. The [withdrawal reader tests](../tools/reconcile/test_withdrawals.py) exercise the repository
reference reader.

Retain the tested service revision, block hash, transaction and alert evidence for each case. A fork can verify
contract behavior and atomic rollback. Natural node credit, production service revisions, alert delivery and
operator response require independent evidence.

## Security and trust assumptions

### Keeper responsibilities

The same operational role can forward cash and request a report. Maintain a per-SLP settled-credit ledger and an
independent transaction and balance reconciliation. Read between transactions as well as before signing. Within a
multi-transaction job, a later failure cannot undo a prior success. Classify partial progress by actual receipts.

### Changeable by governance or by the SLP administrator

Timelock administers role grants, principal return and vault report destinations and the dedicated ProxyAdmin.
There is no ordinary SLP setter for its RewardsVault address. Verify authority and destination changes before
resuming automated transfers. See [Governance](GOVERNANCE.md) for the delay and approval procedure.

### Known risk: principal reported as yield

Legacy whole-balance reporting can incorrectly treat ordinary cash as yield. Erroneous reports raise NAV and can
mint commission. V2 limits pending reportability to the qualified route, but the forwarding cash guard cannot
establish which funds arrived. A delayed or permanent native shortfall can reserve otherwise usable cash and block
principal operations; V2 has no automatic write-off. V2 also has no general recovery route for unqualified cash
left in the vault. Quarantine uncertain funds, stop the affected writer and obtain separately reviewed governance
and accounting decisions for recovery. Do not use misclassification, unrelated deposits or elapsed time to reconcile
a missing payment. [Recovery](RECOVERY.md)
