# Architecture

## Purpose

This document explains what each Faroo contract does and how PROS, WPROS and stPROS move between them. It describes the
**V4 implementation deployed on Pharos Mainnet on 2026-10-21**. Addresses are in the
[README](../README.md#mainnet-deployment) and [`deployments/registry.json`](../deployments/registry.json). Parameter
values are in [PARAMETERS.md](PARAMETERS.md).

Two products live in this repository and must not be confused:

| Product | Contracts | Entry point for users |
|---|---|---|
| **stPROS liquid staking** (core protocol) | StPROS / VToken, Oracle, SlpDistributor, BridgeVault, the SLP layer | StPROS: `deposit`, `mint`, `depositWithPROS`, `withdraw`, `redeem`, `withdrawComplete*` |
| **YieldVault** (fixed-term product) | YieldVaultFactory, YieldVault (beacon proxies) | Each vault: ERC-4626 over **stPROS**, open only in its subscription window |

A YieldVault deposit takes stPROS that the user already holds. It never mints stPROS and is not a route into staking.

## System map

Solid arrows move assets. Dotted arrows are calls that change accounting or only read.

```mermaid
flowchart TB
    subgraph Core["stPROS core protocol"]
        ST["StPROS (VToken)<br/>ERC-20 / ERC-4626, redemption queue"]
        OR["Oracle<br/>pool T / V, yield reports, commission"]
        BV["BridgeVault<br/>redemption liquidity"]
        SD["SlpDistributor<br/>keeper allocation"]
    end
    subgraph SLP["SLP layer (slp/ module; separate Timelock-owned ProxyAdmin)"]
        SP["SlpPharosProxy"]
        RV["SlpPharosRewardsVault<br/>(Oracle reporter)"]
    end
    PS["Pharos Staking<br/>0x4100…0000"]
    subgraph Product["YieldVault product"]
        YF["YieldVaultFactory + beacon"]
        YV["YieldVault 001"]
    end
    TL["TimelockController"]

    ST -- "deposited PROS" --> SD
    SD -- "principal" --> SP
    SD -- "redemption liquidity" --> BV
    SP -- "delegate" --> PS
    PS -- "claimStake" --> SP
    SP -- "transferBack" --> SD
    SP -- "later transferToRewardsVault" --> RV
    RV -- "reported PROS" --> SP
    RV -. "update" .-> OR
    ST -. "onMint / onRedeem / rate" .-> OR
    OR -. "mintCommission" .-> ST
    BV -- "claims (via StPROS)" --> ST
    YV -- "holds stPROS" --> ST
    YF -. "beacon owner, registry" .-> YV
    TL -. "owner" .-> Core
    TL -. "owner" .-> YF
```

## Contracts

### StPROS / VToken

`StPROS` (`contracts/StPROS.sol`) extends `VToken` (`contracts/VToken.sol`), an OpenZeppelin `ERC4626Upgradeable` whose
asset is WPROS.

- **Deposits.** `deposit` / `mint` pull WPROS, mint shares, call `Oracle.onMint`, unwrap the WPROS and send native PROS
  to `slp()`, the SlpDistributor. `depositWithPROS()` does the same from `msg.value` and mints to `msg.sender`.
  StPROS keeps no deposit balance.
- **Native receipt.** The base `VToken.receive()` is intentionally empty and virtual so it can accept PROS from asset
  unwrapping. The surrounding deposit flow accounts for deposits and mints shares. The `StPROS.receive()` override
  accepts ordinary native transfers only from its configured asset contract and rejects other senders. It limits
  execution to the sender check and emits no event to fit WPROS's 2,300-gas withdrawal stipend. Forced credits can
  still increase the native balance. Users deposit through the [deposit entry points](INTEGRATION.md#deposits).
- **Conversions.** `convertToShares` / `convertToAssets`, all `preview*` functions and `totalAssets()` are computed by
  the Oracle from its pool `T` / `V`, not from a token balance.
- **Redemption requests.** ERC-4626 `withdraw` / `redeem` burn the owner's shares, call `Oracle.onRedeem` and append a
  `Withdrawal` record to the owner's queue. No asset leaves at this point.
- **Claims.** `withdrawComplete*` pay matured, funded records from BridgeVault. All `withdrawComplete` overloads pay
  WPROS. `withdrawCompleteToPROS` prefers native PROS with a WPROS fallback.
  See [claim functions](INTEGRATION.md#claim-functions).
- **Commission.** The Oracle calls `mintCommission` to mint shares to the configured `commissionAccount()`.
  See [Oracle parameters](PARAMETERS.md#oracle-and-yield-reporting) for the dated recipient.
- **Controls.** Owner (the Timelock) setters, guardian pause and owner-only unpause come from
  `GuardedOwnableUpgradeable`. Claims are not blocked by a StPROS pause; they depend on the BridgeVault (below).

### Oracle

`Oracle` (`contracts/Oracle.sol`) holds the share accounting of each asset pool. Mainnet has one pool: WPROS ↔ stPROS.

| Symbol | Storage | Meaning |
|---|---|---|
| `T` | `poolInfo(WPROS).tokenAmount` | PROS accounted for by the pool: deposits, minus redemption requests, plus accepted yield |
| `V` | `poolInfo(WPROS).vTokenAmount` | stPROS shares accounted for by the pool, including commission shares |

**Exchange rate.** Assets per share is `T / V`. The functions are `getVTokenAmountByToken(token, assets, rounding)` =
`assets × V / T` and `getTokenAmountByVToken(token, shares, rounding)` = `shares × T / V`. An empty pool converts 1:1.
Rounding follows ERC-4626: deposits and redemptions round down for the user; `mint` and `withdraw` round up the side
the user pays.

**Accounting events.**

| Event in the protocol | Effect on T | Effect on V |
|---|---|---|
| Deposit of `a` PROS for `s` shares (`onMint`) | `T += a` | `V += s` |
| Redemption request of `s` shares for `a` PROS (`onRedeem`) | `T -= a` | `V -= s` |
| Accepted yield report `Δ` (`update`) | `T += Δ` | `V += c` (commission shares) |
| Governance compare-and-set correction (`setTokenAmount`) | `T = newT` if `T == expectedOldT` | unchanged |

**vToken authorization.** `initializePool`, `onMint` and `onRedeem` require the caller to be registered and to
match `tokenToVToken[token]`. Ownership alone grants no access to these accounting paths. Oracle checks the caller's
`asset()` separately and raises `InvalidVTokenAsset` if it differs from `token`. For these paths,
`NotVToken(address)` identifies the rejected caller. In `migrateFromV3`, that error identifies the configured
vToken that failed the registration check.

**Yield reports.** Only the configured reporter (`Oracle.slp()`) can call `update(WPROS, Δ)`. A report is accepted only
when all of these hold:

1. the Oracle is not paused, `0 < Δ ≤ maxUpdateAmount` and the pool has shares;
2. at least `updateInterval` seconds have passed since `lastUpdateAt(WPROS)`;
3. `Δ` is within the APR allowance calculated from the current `T` and elapsed time.

The per-report formula and the assumptions behind the compounded growth bound are in
[Oracle and yield reporting](PARAMETERS.md#oracle-and-yield-reporting).

**Commission.** With rate `r` = `commissionRatePpm` / 1,000,000, the fee in PROS is `f = floor(Δ × r)`. The Oracle
mints `c = floor(f × V / (T + Δ − f))` shares to `commissionAccount` through `StPROS.mintCommission` when `c > 0`.
Both floors operate on integer base units. At the post-report rate, the new commission shares represent up to
`f` PROS. Deposits and redemption requests are not charged. A report can incur commission even if it includes
non-reward funds because the Oracle does not distinguish their source.
See [reward provenance](SLP-STAKING.md#known-risk-principal-reported-as-yield) and
[commission parameters](PARAMETERS.md#oracle-and-yield-reporting).

`canUpdate(token, amount)` previews these checks. It is advisory: a report it accepts can still revert, for example when
commission minting fails while StPROS is paused.

The Oracle has no knowledge of where PROS physically is. `T` is an accounting figure that the protocol keeps consistent
with deposits, redemptions and reported rewards. The physical PROS can be in the SlpDistributor, in staking, in transit
or in the BridgeVault.

### BridgeVault

`BridgeVault` (`contracts/BridgeVault.sol`) holds liquidity for redemption claims. Principal returns and redemption
payouts are routed within Pharos and require no cross-chain bridge. See the [principal flow](SLP-STAKING.md#principal-flow).

- With `weth()` set to WPROS, redemption liquidity is measured in **native PROS**.
  `getBalance(WPROS)` returns `address(this).balance`.
- WPROS held directly by BridgeVault is excluded from available redemption liquidity until it is unwrapped. The
  existing operational procedure monitors BridgeVault's WPROS balance and calls the permissionless `unwrapWrapped()`
  when needed.
- Its intentionally empty payable `receive()` accepts native PROS from any sender, including funding through
  SlpDistributor and WPROS unwrapping. It keeps no separate deposit ledger, emits no event, and performs no
  share minting or Oracle yield reporting. Redemption payouts require separate claim calls.
- Only a registered vToken can call `withdrawToken` or `withdrawTokenWrapped`. Both are blocked while BridgeVault
  is paused. `withdrawToken` requires `token` to match the caller's `asset()`. Registration rejects a zero asset
  address, excluding the `address(0)` native sentinel as a registered asset. `withdrawTokenWrapped` requires the
  caller's asset to match `weth`. StPROS passes WPROS for the native-preferred claim. When it matches the configured
  `weth`, BridgeVault tries native PROS first.
  See [claim functions](INTEGRATION.md#claim-functions).
- `emergencyWithdraw` is owner-only (the Timelock).

#### Wrapped-native registration

The stPROS product uses WPROS as its sole canonical wrapped-native redemption asset. BridgeVault intentionally uses
one global `weth` value across all registrations to support this single-asset design.
The Pharos Mainnet snapshot at block 20,815,667 records the StPROS proxy as the WPROS registration and `weth()`
as WPROS. See the [pinned parameter snapshot](PARAMETERS.md#bridgevault-and-slpdistributor).

Only the owner can change registrations through `setVToken`. Verified snapshots at blocks 20,815,667 and 23,285,512
recorded the Timelock as BridgeVault owner. See [governance roles](GOVERNANCE.md#roles).

- Enabling a registration with `isWeth = true` sets or replaces `weth` with that vToken's asset. Enabling one
  with `isWeth = false` leaves the slot as it is.
- Disabling a registration clears `weth` if the vToken's asset equals the currently stored value, regardless of
  the `isWeth` argument. `VTokenSet` echoes the input flag, which alone does not establish the resulting
  configuration. Use `WethChanged` to track slot writes and read `weth()` to confirm the result.

Governance reviews must preserve the StPROS/WPROS relationship. Check the following before execution against the
verified current state and the expected result of the proposed calls. Check them again at a verified
post-execution block:

1. `vTokenAddresses(StPROS)` is true and `StPROS.asset()` is the canonical WPROS.
2. `vTokenByAsset(WPROS)` returns the intended StPROS proxy and `weth()` equals the canonical WPROS.
3. `getBalance(WPROS)` reflects BridgeVault's native PROS balance, and both the wrapped and native-preferred
   claims follow the documented [payout paths](INTEGRATION.md#claim-functions).

Owner-only access is enforced on-chain. Preserving the canonical configuration depends on governance review and
state checks. If `weth` is cleared or replaced with another asset, `getBalance(WPROS)` reads the vault's WPROS token
balance. This can understate redemption liquidity. A wrapped payout that reaches the asset check reverts, and a
native-preferred claim can pay WPROS directly from the vault's token balance without trying native PROS.

### SlpDistributor

`SlpDistributor` (`contracts/SlpDistributor.sol`) is the `slp()` of StPROS: every deposit's PROS arrives here.

- `distribute((address slp, uint256 amount)[])` is callable only by the `keeper`, only while unpaused, and only to
  whitelisted addresses. It reverts if the total exceeds the balance or a transfer fails.
- The owner (the Timelock) manages the whitelist (`setSlps`) and the keeper (`setKeeper`). A whitelist entry must be a
  contract.
- The distributor does not distinguish principal from rewards. Funds returned from staking land here too.

At the 2026-11-10 SLP baseline, the three whitelist members are SLP0, SLP1 and BridgeVault. RewardsVault was removed
at block 22235165. The four-member list in the V4 release records is historical.
[SLP-STAKING.md](SLP-STAKING.md) explains which funds may go to which destination.

### SlpPharosProxy

`SlpPharosProxy` (`slp/contracts/pharos/SlpPharosProxy.sol`) delegates PROS to Pharos validator pools through the Pharos Staking
system contract at `0x4100000000000000000000000000000000000000`: bond, unbond, claim stake, claim and settle rewards.
Returned stake leaves through `transferBack` to its configured return address. On mainnet the return address
(`getBridgeVault()`) is the **SlpDistributor**. Rewards go to the RewardsVault. Details:
[SLP-STAKING.md](SLP-STAKING.md).

### SlpPharosRewardsVault

`SlpPharosRewardsVault` (`slp/contracts/pharos/SlpPharosRewardsVault.sol`) is the mainnet Oracle reporter.
The reporting amount depends on the active implementation.

| Version | Amount reported to Oracle and returned to the configured SLP0 |
|---|---|
| Deployed V1 at the documented pin | `notifyOracle()` uses the entire native vault balance. Operations must reconcile the balance before reporting. |
| V2 after proxy activation | `notifyOracle()` uses all qualified pending rewards. `notifyOracle(uint256)` uses the specified qualified tranche and leaves the remainder pending. Qualified deposits use the two configured SLP source routes. |

Ordinary cash and withdrawal rewards remain outside V2 reportability. The Oracle applies the same allowance,
cooldown and commission calculation to the selected amount. See the
[Keeper guide](SLP-STAKING.md#oracle-reporting) for credit attribution, reporting and reconciliation.

The [ABDK public audit v1.2](../audit-reports/pharos-stpros-public-report-v1.2.pdf) covers the in-scope R4 core
and both SLP contracts at baseline `3f925b8`, checks deployed V1 `54b3f70` for CVF-1 and CVF-2, and reviews
only finding-related changes in V2 candidate `490b1d3`. Interface files and `ReleaseAssertions` are out of
scope. See the [reviewed commits and finding dispositions](../README.md#audit-scope) for the seven fixed
findings and the remaining vault-balance, native-settlement, exit-reward and event-attribution risks.

The SLP proxies use a dedicated Timelock-owned ProxyAdmin and a separate exact-byte build in `slp/`. V2 logic
creation and Safe proposal submission are recorded in the [governance archive](../governance/mainnet/20261202-slp-v2-apr30/README.md).
At finalized block 24,599,892 the proxies still used V1. See [SLP deployment status](SLP-STAKING.md#deployment-status).

### YieldVaultFactory and YieldVault

`YieldVaultFactory` (`contracts/YieldVaultFactory.sol`) owns the `UpgradeableBeacon` of its vaults and records them
(`isFactoryVault`, `getAllProxies`). Only its owner, the Timelock, can create vaults, whitelist counterparties, set the
approved performance fee for new rounds, emergency-cancel, retire vaults, close creation or upgrade the beacon.

`YieldVault` (`contracts/YieldVault.sol`) is an ERC-4626 vault over **stPROS** that runs in rounds:

```mermaid
stateDiagram-v2
    [*] --> OPEN: round opened (operator)
    OPEN --> LOCKED: openDeadline passes
    LOCKED --> SETTLE_PROPOSED: proposeSettlement after maturity
    SETTLE_PROPOSED --> LOCKED: proposal cancelled
    SETTLE_PROPOSED --> SETTLED: finalize after settleTimelockWindow
    LOCKED --> SETTLED: forceParSettlement after the deadline
    SETTLE_PROPOSED --> SETTLED: forceParSettlement (unfunded proposal) after the deadline
    SETTLED --> OPEN: openNextRound (operator)
```

- Deposits are accepted only in OPEN, between `openedAt` and `openDeadline`, within the round and per-address caps.
  Redemptions are accepted in OPEN (before the deadline) and SETTLED, and are paid immediately in stPROS from the
  vault. YieldVault redemptions are not queued.
- PROFIT settlement adds externally funded stPROS to `totalManagedAssets`, minus the round's performance fee. LOSS
  settlement pays up to `maxLossBps` of managed assets to the vault's counterparty, and only the Timelock can propose
  it.
- After `settlementDeadline() = openDeadline + lockDuration + 30 days`, anyone can force a par settlement of a round
  that is still LOCKED or has an unfunded proposal. A forced par settlement applies neither profit nor loss: a LOSS
  that was not proposed in time is not paid to the counterparty, and an unfunded PROFIT proposal pays holders nothing.
  Funded PROFIT, zero PROFIT and proposed LOSS settlements stay binding; they settle through `finalize`, which needs
  the Factory unpaused.
- The Factory owner (the Timelock) can also `emergencyCancel` an unsettled round (back to SETTLED at principal) or
  `retireVault` a vault permanently. Both refund a funded PROFIT proposal; after retirement, redemptions stay available
  and no new round can open. `closeCreation()` permanently stops new vaults from the Factory.
- Vault shares use 24 decimals (an ERC-4626 decimals offset of 6 over stPROS's 18).

Authenticate a vault with `YieldVaultFactory.isFactoryVault(vault)` on the official Factory. A vault created by
another factory is not an official Faroo vault.

### Governance: Timelock, ProxyAdmin, guardian

- The core proxies (StPROS, Oracle, BridgeVault, SlpDistributor, YieldVaultFactory) are OpenZeppelin v4
  `TransparentUpgradeableProxy`s administered by one shared OpenZeppelin v4 `ProxyAdmin`.
- The `TimelockController` owns the ProxyAdmin, every core contract and the Factory. The Factory owns the vault
  beacon, so beacon upgrades also go through the Timelock.
- Each core contract has a `guardian()` that may `pause()`; only the owner may `unpause()`. `renounceOwnership` is
  disabled and ownership transfers are two-step.

Roles and their limits: [GOVERNANCE.md](GOVERNANCE.md).

## Flows

### Deposit

```mermaid
sequenceDiagram
    actor User
    participant ST as StPROS
    participant OR as Oracle
    participant W as WPROS
    participant SD as SlpDistributor
    alt WPROS
        User->>ST: deposit(assets, receiver)
        ST->>W: transferFrom(user, StPROS, assets)
    else native PROS
        User->>ST: depositWithPROS() with msg.value
    end
    ST->>OR: previewDeposit: shares = assets × V / T (rounded down)
    ST->>ST: mint shares to receiver
    ST->>OR: onMint(WPROS, assets, shares): T += assets, V += shares
    opt WPROS deposit
        ST->>W: withdraw(assets) (unwrap)
    end
    ST->>SD: send native PROS
```

The whole deposit is one transaction. It reverts if StPROS or the Oracle is paused, or if the transfer to the
SlpDistributor fails.

### Redemption request and claim

```mermaid
sequenceDiagram
    actor Owner
    participant ST as StPROS
    participant OR as Oracle
    participant BV as BridgeVault
    Owner->>ST: redeem(shares, receiver, owner)
    ST->>ST: burn shares, assets = shares × T / V (rounded down)
    ST->>OR: onRedeem(WPROS, assets, shares): T -= assets, V -= shares
    ST->>ST: append Withdrawal{queued = queuedWithdrawal, pending = assets, createdAt, unbondingPeriod, receiver}
    ST->>ST: queuedWithdrawal += assets
    Note over Owner,BV: wait: createdAt + unbondingPeriod, and liquidity reaches the record's queue position
    Owner->>ST: withdrawComplete() / withdrawCompleteToPROS()
    ST->>BV: withdrawTokenWrapped / withdrawToken
    BV-->>Owner: WPROS or PROS (to the record's receiver)
```

- **Fixed amount.** A redemption request burns shares and fixes the PROS amount in the same transaction. Later yield
  reports and Oracle exchange-rate corrections leave that amount unchanged. Under the accepted product design, a
  downward correction lowers the exchange rate for remaining shareholders and leaves existing queued liabilities intact.
- **Waiting period.** The `unbondingPeriod` stored at request time determines when the record can become eligible for
  a claim, subject to liquidity. A later change of the global setting does not affect existing records.
- **Global liquidity frontier.** Each record starts with `queued` equal to the cumulative amount requested across all
  owners before it. `getTotalBalance()` returns the frontier `F = BridgeVault.getBalance(WPROS) + completedWithdrawal`.
  A mature record reached by the queue walk has a calculated release of `min(F − queued, pending)` when `F > queued`.
  A later mature, funded request can pay before an earlier request from another owner if that owner has yet to claim.
- **Per-owner FIFO.** A claim and `canWithdrawalAmount` both start at the owner's queue head. See the
  [redemption lifecycle](INTEGRATION.md#lifecycle) for the queue walk and
  [BridgeVault custody recovery](RECOVERY.md#bridgevault-custody-recovery-and-fifo-resumption) for payout limits.
- **Receiver.** A request whose receiver equals the owner stores no receiver, and the claim pays the claimer or the
  receiver passed to `withdrawComplete(receiver)`. A request with a different receiver is bound to it.
- **Outstanding records** per owner are capped by `maxWithdrawCount`.

Funding the queue is an operational task. The keeper moves PROS to the BridgeVault through the SlpDistributor. Staked
PROS first needs to be unbonded on Pharos ([SLP-STAKING.md](SLP-STAKING.md#principal-flow)).

### Yield report and commission

```mermaid
sequenceDiagram
    participant Op as Whitelisted operator
    participant SP as SlpPharosProxy
    participant PS as Pharos Staking
    participant RV as RewardsVault
    participant OR as Oracle
    participant ST as StPROS
    Op->>SP: claimReward(poolId) / batchClaimReward
    SP->>PS: claimReward(poolId)
    PS-->>SP: native-node credit (reconcile actual receipt)
    Op->>SP: later transferToRewardsVault(reconciledAmount)
    SP->>RV: reconciled rewards (native PROS)
    alt V1 active
        Op->>RV: notifyOracle() selects whole vault balance as Δ
    else V2 active
        Op->>RV: notifyOracle() or notifyOracle(amount) selects qualified Δ
    end
    RV->>OR: update(WPROS, Δ)
    OR->>OR: checks: interval, APR allowance, absolute cap
    OR->>OR: T += Δ, V += c
    opt c > 0
        OR->>ST: mintCommission(commissionAccount, c)
    end
    RV->>SP: return reported Δ to the configured SLP0
```

Native staking rewards accrue outside the Oracle's pool accounting. Accrual alone leaves the stPROS exchange rate
unchanged. The Oracle adds rewards to `T` when it accepts a report, so reported rewards can raise the rate in discrete
steps. All shares outstanding immediately before a report participate in the same rate change, subject to dilution
from commission shares. Depositors who enter before a report can share in rewards accrued before their deposits.
Shares burned by an earlier redemption request are already out of `V` and do not participate in the subsequent report.

This is the intended design. It uses a shared exchange rate without individual holding-period reward balances or a
time-weighted distribution guarantee. It retains the existing model without deposit fees, holding-period restrictions
on reward participation or streaming reward accounting.

**Illustrative report.** With `T = 1,000 PROS`, `V = 1,000 stPROS`, `Δ = 5 PROS` and a 10% commission rate, the
commission formula mints `c = 0.497760079641612742 stPROS`. The rate moves from `RateBefore = T / V = 1` to
`RateAfter = (T + Δ) / (V + c) ≈ 1.0045` PROS per stPROS. Converting one stPROS to assets with integer rounding
down gives 1.0045 PROS after the report. The full `Δ` increases pool assets, while existing shares gain according
to the rate after commission dilution. At full commission, an accepted report can leave the rate unchanged.

Smaller, more frequent reports generally reduce the unreported rewards that a last-minute deposit can share in.
`updateInterval` is the earliest permitted spacing between reports. The actual timing depends on the reporter and
on whether a report meets the acceptance checks. At Pharos Mainnet block 23,285,512, the minimum was 12,600 seconds
(3.5 hours). A deposit just before a report can still share in that batch. Monitoring can flag unusual deposits.

Reported PROS is sent back to the SlpPharosProxy and stays in the protocol. Holders realize that value through
redemption requests and claims.

## Properties and limits

| Topic | Behaviour |
|---|---|
| Value of a share | `T / V`, changed only by accepted yield reports and governance corrections. Deposits and redemptions keep it constant up to rounding |
| Redemption timing | Depends on the stored waiting period, the owner's FIFO queue and BridgeVault liquidity |
| Liquidity | The Oracle accounts for PROS that may be staked. Redemption liquidity depends on the keeper and on Pharos unbonding |
| Pauses | A StPROS or Oracle pause stops deposits and new requests. A BridgeVault pause stops claim payouts. Unpause is Timelock-only |
| Upgrades | Every core implementation and the vault beacon can be upgraded only by the Timelock |
| Reporter trust | The reporter can add at most the bounded allowance per interval. It cannot reduce `T` or mint shares to itself |

Known risks and their owner decisions are recorded in the research repository. The parts that matter to integrators
are in [INTEGRATION.md](INTEGRATION.md#risks-for-integrators).
