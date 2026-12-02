# Integration guide

## Purpose

This guide is for wallets, DeFi protocols, aggregators and front-end or back-end engineers who integrate stPROS on
Pharos Mainnet. It covers deposits, redemption requests, claims, the queries a UI needs and the events an indexer
should follow.

In stPROS, ERC-4626 `withdraw` and `redeem` **create an asynchronous redemption request**. They burn shares and fix
the asset amount at request time, without transferring assets. `withdrawComplete` and `withdrawCompleteToPROS`
pay in a later transaction, subject to maturity, the owner's queue order and available liquidity.

## Network and contracts

| Item | Value |
|---|---|
| Network | Pharos Mainnet, chainId `1672` |
| Public RPC (used here for reads only; rate-limited) | `https://rpc.pharos.xyz`. It rejects `eth_getLogs` ranges above 1,000 blocks |
| Block explorer | Not recorded in this repository. Check addresses against [`addresses.json`](../deployments/mainnet/v4/addresses.json) |
| stPROS | `0x6b0a44c64190279f7034b77c13a566e914fe5ec4` (proxy), 18 decimals, symbol `stPROS` |
| WPROS (asset) | `0x52c48d4213107b20bc583832b0d951fb9ca8f0b0`, 18 decimals |
| Oracle, BridgeVault, others | [README](../README.md#mainnet-deployment), [`deployments/registry.json`](../deployments/registry.json) |

**ABIs.** Use the `abi` array of the V4 records:

| Contract | ABI file |
|---|---|
| StPROS | [`deployments/mainnet/v4/StPROS.json`](../deployments/mainnet/v4/StPROS.json) |
| Oracle | [`deployments/mainnet/v4/Oracle.json`](../deployments/mainnet/v4/Oracle.json) |
| BridgeVault | [`deployments/mainnet/v4/BridgeVault.json`](../deployments/mainnet/v4/BridgeVault.json) |
| YieldVaultFactory, YieldVault | [`v4/YieldVaultFactory.json`](../deployments/mainnet/v4/YieldVaultFactory.json), [`v4/YieldVault.json`](../deployments/mainnet/v4/YieldVault.json) |

Do not use the files directly under `deployments/mainnet/` (for example `deployments/mainnet/StPROS.json`): they hold
the **pre-upgrade V1 ABI**. Call proxy addresses, never implementation addresses. A program can read the
`networks.mainnet.contracts[].abi.file` entries of `deployments/registry.json`.

## Deposits

All deposits mint stPROS at the current Oracle rate. The PROS is forwarded to the SlpDistributor in the same
transaction.

| Function | Input | Shares go to | Returns |
|---|---|---|---|
| `deposit(uint256 assets, address receiver)` | WPROS (requires `approve(stPROS, assets)` on WPROS) | `receiver` | shares minted |
| `mint(uint256 shares, address receiver)` | WPROS; pulls `previewMint(shares)` | `receiver` | assets pulled |
| `depositWithPROS()` payable | native PROS as `msg.value` | `msg.sender` only | shares minted |

**Quotes and conversions.**

| View | Meaning |
|---|---|
| `previewDeposit(assets)` | Shares for `assets`, rounded down. Also used by `depositWithPROS` |
| `previewMint(shares)` | WPROS needed for `shares`, rounded up |
| `convertToAssets(shares)`, `convertToShares(assets)` | Rate conversions, rounded down |
| `totalAssets()` | PROS value of the whole supply, from the Oracle |
| `balanceOf(account)` | stPROS shares held |
| `Oracle.poolInfo(WPROS)` | `(tokenAmount T, vTokenAmount V)`; rate = `T / V` |

**Notes.**
- **No minimum-output parameter.** The rate changes only when the Oracle accepts a yield report or governance applies a
  correction; it rises with yield. If you need a hard bound, call from a contract that checks the returned shares (see
  [the Solidity example](#solidity)).
- **Reverts.** A deposit reverts when StPROS or the Oracle is paused (`EnforcedPause()`), when `msg.value` is zero
  (`PROSNotSent()`), or when an allowance or balance is missing.
- **No direct transfers.** Do not send PROS or WPROS directly to the stPROS contract; it mints nothing for them.
  Native PROS is accepted only from the WPROS contract, and forced native transfers cannot be recovered.

## ERC-4626 limits

ERC-165 `supportsInterface` advertises `IERC4626`. The advertised interface does not establish synchronous
withdrawal behavior. Integrate the request and claim flow described below.

| Inherited view | Return value |
|---|---|
| `maxDeposit(receiver)` | `type(uint256).max` in asset units |
| `maxMint(receiver)` | `type(uint256).max` in share units |
| `maxWithdraw(owner)` | `previewRedeem(balanceOf(owner))`, a floor-rounded asset quote using the Oracle |
| `maxRedeem(owner)` | `balanceOf(owner)` in share units |

These views omit the StPROS and Oracle pause checks and the Oracle pool registration check performed when the vault
updates pool accounting. `maxWithdraw` still requires a working Oracle for its conversion. `maxDeposit` and `maxMint`
omit checks on the SLP deposit destination. `maxWithdraw` and `maxRedeem` omit the owner's queue capacity check.
Redemption requests have no SLP funding check. They leave BridgeVault configuration and payout checks to the claim.
To check execution, simulate the intended call with the actual caller and arguments at the relevant block.

## Redemptions

### Lifecycle

```mermaid
stateDiagram-v2
    [*] --> Requested: withdraw / redeem (shares burned, amount fixed)
    Requested --> Mature: createdAt + unbondingPeriod reached
    Requested --> Requested: waiting period running
    Mature --> Claimable: the owner queue preview includes a release for this record
    Claimable --> PartlyClaimed: claim pays part (liquidity covers part)
    PartlyClaimed --> Claimable: the preview includes a release for the remainder
    Claimable --> [*]: claim pays the rest (record removed)
```

1. **Request.** `redeem(shares, receiver, owner)` or `withdraw(assets, receiver, owner)`:
   - burns the owner's shares;
   - fixes the PROS amount at the current rate: `previewRedeem(shares)` rounds down, `previewWithdraw(assets)` burns
     shares rounded up;
   - appends a record to the **owner's** queue and emits `Withdraw`.
2. **Wait.** The record becomes mature at `createdAt + unbondingPeriod`. `unbondingPeriod` is copied into the record at
   request time. A later governance change does not affect existing records. See the
   [parameter snapshot](PARAMETERS.md#redemption-queue).
3. **Liquidity.** The global frontier `getTotalBalance()` must exceed a record's `queued` baseline for a release.
   See [global funding and per-owner ordering](ARCHITECTURE.md#redemption-request-and-claim).
4. **Claim.** The owner calls one of the claim functions. Claims and `canWithdrawalAmount` follow intentional FIFO
   order within that owner's queue. Both stop at the first immature or unfunded record. A partial release also stops
   the walk and leaves a remainder at the head of the queue after a successful claim.

For example, suppose an owner requests a redemption on day 0 with a three-day wait. Governance shortens the waiting
period to one day before the same owner submits a second request on day 1. The second request matures on day 2 but
stays behind the first until at least day 3, even if liquidity covers both. These waits are illustrative.

### Request functions

| Function | Burns | Queues | Returns |
|---|---|---|---|
| `redeem(uint256 shares, address receiver, address owner)` | `shares` | `previewRedeem(shares)` PROS | assets queued |
| `withdraw(uint256 assets, address receiver, address owner)` | `previewWithdraw(assets)` | `assets` PROS | shares burned |

- `owner` holds the record and is the only account that can claim it (claims use `msg.sender`'s queue). If the caller
  is not `owner`, the caller needs a stPROS allowance from `owner`.
- Legacy records with a zero stored receiver are unbound. New requests with `receiver == owner` also store a zero
  receiver. Requests with a nonzero stored receiver are bound to it. Unbound records use the `claimReceiver` selected by the
  [claim overload](#claim-functions).
- Each owner can have at most `maxWithdrawCount` outstanding records. Another request reverts with
  `ExceedMaxWithdrawCount(uint256)`.
- Requests revert while StPROS or the Oracle is paused.

### Claim functions

| Function | Pays | Unbound records pay | Bound records pay |
|---|---|---|---|
| `withdrawComplete()` | WPROS | `msg.sender` | their receiver |
| `withdrawComplete(uint256 maxRecords)` | WPROS | `msg.sender` | their receiver |
| `withdrawComplete(address receiver)` | WPROS | `receiver` | their receiver |
| `withdrawComplete(address receiver, uint256 maxRecords)` | WPROS | `receiver` | their receiver |
| `withdrawCompleteToPROS()` | Native PROS first, WPROS if the native transfer fails | `msg.sender` | their receiver |
| `withdrawCompleteToPROS(uint256 maxRecords)` | Native PROS first, WPROS if the native transfer fails | `msg.sender` | their receiver |

- Every claim function returns the total amount paid, which can be 0.
- `maxRecords` bounds the number of records fully consumed in one call (0 means no limit). Use it to bound gas.
- A successful payout through `withdrawCompleteToPROS` can arrive in either asset. Use any `withdrawComplete`
  overload when the payout asset must be WPROS.
- Claims work while StPROS or the Oracle is paused. A claim that would pay something reverts while the BridgeVault is
  paused.
- These functions are overloaded. In ethers v6 call them by full signature, for example
  `stpros["withdrawCompleteToPROS()"]()`.

### Queue queries

| View | Returns |
|---|---|
| `getWithdrawals(owner)` | Outstanding records in order: `(queued, pending, createdAt, unbondingPeriod, receiver)[]`. `receiver` is zero for unbound records |
| `canWithdrawalAmount(owner)` / `canWithdrawalAmount(owner, maxRecords)` | Three unnamed `uint256` values in the order below |
| `withdrawalHead(owner)`, `withdrawalTail(owner)` | Index range of outstanding records: head inclusive, tail exclusive |
| `getTotalBalance()` | `BridgeVault.getBalance(WPROS) + completedWithdrawal`, the liquidity frontier |
| `queuedWithdrawal()`, `completedWithdrawal()` | Cumulative requested and cumulative paid amounts; the outstanding total is the difference |
| `unbondingPeriod()`, `maxWithdrawCount()` | Settings applied to **new** requests |

Both overloads use the same return order. The names below are documentation labels.

1. `totalAvailableAmount` is the total previewed as claimable in asset base units, including any partial amount.
2. `fullyConsumedCount` counts the fully covered records from the queue head. A partially covered record is excluded.
3. `partialConsumedAmount` is the amount covered from the next partially funded record, in asset base units. It is
   zero if the preview reaches no partially funded record.

The single-argument overload calls the two-argument overload with `maxRecords = 0`. A positive `maxRecords` caps the
number of records examined from the queue head. Zero adds no record limit.

**Outstanding and previewed amounts.** Sum `pending` over `getWithdrawals(owner)` for the outstanding amount at that
block. The first `canWithdrawalAmount` result is an advisory payout estimate. It reserves no liquidity and does not
guarantee successful execution. BridgeVault pause, registration and actual custody can prevent a payout even with a
positive preview. See [custody recovery limitations](RECOVERY.md#bridgevault-custody-recovery-and-fifo-resumption).

**Liquidity still needed for a record:** `max(0, queued + pending − getTotalBalance())`.

## Developer examples

The examples use [ethers v6](https://docs.ethers.org/v6/) and human-readable ABI fragments taken from the V4 ABI. They
are illustrations, not a published SDK. They keep reads and transactions apart:

- **Reads** go through a read-only provider. The public RPC is used here only for `eth_call` and block reads.
- **Transactions** are signed and sent by a signer that the user or the calling service controls. In a front end this is
  the user's connected wallet, which broadcasts through its own connection. In a back end the caller passes in a signer
  from its own key management (for example a KMS, HSM or custody service). The examples never load or handle a private
  key.

```ts
import { BrowserProvider, Contract, JsonRpcProvider, Signer, parseEther, formatEther } from "ethers";

const STPROS = "0x6b0a44c64190279f7034b77c13a566e914fe5ec4"; // deployments/mainnet/v4/addresses.json
const WPROS = "0x52c48d4213107b20bc583832b0d951fb9ca8f0b0";

const stprosAbi = [
  "function deposit(uint256 assets, address receiver) returns (uint256)",
  "function depositWithPROS() payable returns (uint256)",
  "function redeem(uint256 shares, address receiver, address owner) returns (uint256)",
  "function previewDeposit(uint256 assets) view returns (uint256)",
  "function previewRedeem(uint256 shares) view returns (uint256)",
  "function convertToAssets(uint256 shares) view returns (uint256)",
  "function balanceOf(address account) view returns (uint256)",
  "function unbondingPeriod() view returns (uint256)",
  "function getTotalBalance() view returns (uint256)",
  "function getWithdrawals(address target) view returns ((uint256 queued, uint256 pending, uint256 createdAt, uint256 unbondingPeriod, address receiver)[])",
  "function canWithdrawalAmount(address target) view returns (uint256, uint256, uint256)",
  "function withdrawComplete() returns (uint256)",
  "function withdrawCompleteToPROS() returns (uint256)",
];
const wprosAbi = ["function approve(address spender, uint256 value) returns (bool)"];

// Reads only. Never used to send a transaction.
const reader = new JsonRpcProvider("https://rpc.pharos.xyz", 1672);
const stprosRead = new Contract(STPROS, stprosAbi, reader);

// Front end: the user's connected wallet signs and broadcasts.
async function walletSigner(): Promise<Signer> {
  const wallet = new BrowserProvider((window as any).ethereum);
  if ((await wallet.getNetwork()).chainId !== 1672n) throw new Error("Switch the wallet to Pharos Mainnet, chainId 1672");
  return wallet.getSigner(); // asks the user to connect
}

// Back end: the caller injects a signer from its own key management, already connected to the
// transaction endpoint it trusts. This module never sees key material.
function stprosWith(signer: Signer): Contract {
  return new Contract(STPROS, stprosAbi, signer);
}

const signer: Signer = await walletSigner(); // or: the signer passed in by your service
const stpros = stprosWith(signer);           // write calls
const me = await signer.getAddress();
```

**1. WPROS deposit**

```ts
const assets = parseEther("10");
await (await new Contract(WPROS, wprosAbi, signer).approve(STPROS, assets)).wait();
const expected = await stprosRead.previewDeposit(assets);
await (await stpros.deposit(assets, me)).wait(); // fewer shares than expected if a yield report lands first
```

**2. Native PROS deposit**

```ts
await (await stpros.depositWithPROS({ value: parseEther("10") })).wait(); // shares minted to msg.sender
```

**3. Rate and balance**

```ts
const shares = await stprosRead.balanceOf(me);
const valueInPros = await stprosRead.convertToAssets(shares);
const prosPerShare = await stprosRead.convertToAssets(parseEther("1"));
console.log(formatEther(shares), "stPROS ≈", formatEther(valueInPros), "PROS; rate", formatEther(prosPerShare));
```

**4. Create a redemption request**

```ts
const toRedeem = parseEther("5");
const queuedAmount = await stprosRead.previewRedeem(toRedeem); // PROS fixed by this request
await (await stpros.redeem(toRedeem, me, me)).wait();      // burns shares; pays nothing now
```

**5. Query the queue**

```ts
const block = (await reader.getBlock("latest"))!;
const now = BigInt(block.timestamp);
const atBlock = { blockTag: block.number };
const [records, [claimableNow, fullyClaimableRecords, partialAmount]] = await Promise.all([
  stprosRead.getWithdrawals(me, atBlock),
  stprosRead.canWithdrawalAmount(me, atBlock),
]);
for (const [index, w] of records.entries()) {
  const position = BigInt(index);
  const maturesAt = w.createdAt + w.unbondingPeriod;
  let state = "blocked by an earlier record";
  if (position < fullyClaimableRecords) {
    state = "claimable in preview";
  } else if (position === fullyClaimableRecords) {
    state = partialAmount > 0n ? "partly claimable in preview"
      : now < maturesAt ? "waiting period" : "waiting for liquidity";
  }
  console.log("pending", formatEther(w.pending), state, "matures at", maturesAt.toString());
}
```

Both reads use the same block. Only the prefix covered by the owner-level preview is marked claimable or partly
claimable.

**6. Claim**

```ts
if (claimableNow > 0n) {
  await (await stpros["withdrawCompleteToPROS()"]()).wait(); // or stpros["withdrawComplete()"]() for WPROS
}
```

### Solidity

A minimal interface and a deposit with a minimum-shares check:

```solidity
// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.28;

interface IStPROS {
    struct Withdrawal { uint256 queued; uint256 pending; uint256 createdAt; uint256 unbondingPeriod; address receiver; }
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);
    function depositWithPROS() external payable returns (uint256 shares);
    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assetsQueued);
    function previewRedeem(uint256 shares) external view returns (uint256);
    function convertToAssets(uint256 shares) external view returns (uint256);
    function getWithdrawals(address owner) external view returns (Withdrawal[] memory);
    function canWithdrawalAmount(address owner) external view returns (uint256 claimable, uint256 fullRecords, uint256 partialAmount);
    function withdrawComplete(address receiver) external returns (uint256 paid);
    function withdrawCompleteToPROS() external returns (uint256 paid);
}

/// Example only. Holds no funds between calls.
contract StPROSDepositor {
    IStPROS public constant STPROS = IStPROS(0x6b0A44c64190279f7034b77c13a566E914FE5Ec4);

    error TooFewShares(uint256 got, uint256 minimum);

    /// Native deposit with a slippage bound. depositWithPROS mints to msg.sender (this contract),
    /// so the shares are forwarded to the user.
    function depositNative(uint256 minShares) external payable returns (uint256 shares) {
        shares = STPROS.depositWithPROS{value: msg.value}();
        if (shares < minShares) revert TooFewShares(shares, minShares);
        require(IERC20Like(address(STPROS)).transfer(msg.sender, shares));
    }
}

interface IERC20Like { function transfer(address to, uint256 value) external returns (bool); }
```

A contract that **holds** stPROS and redeems it is the owner of the record and must call the claim itself. A contract
receiving a payout through `withdrawCompleteToPROS` should handle both assets described under
[Claim functions](#claim-functions).

## Keeper integration

See [SLP staking](SLP-STAKING.md) for the versioned Keeper ABI, both native withdrawal queues, direct reward
attribution, V2 partial exits and reporting, and cutover and acceptance checks. User redemption previews in this
document apply to the stPROS record queue. Keeper liquidity planning also needs the separate native SLP queues.
Bind each Keeper transaction and indexer record to the active proxy and native implementation at its block.

## Events and indexing

| Contract | Event | When | Notes |
|---|---|---|---|
| StPROS | `Deposit(sender, owner, assets, shares)` | `deposit`, `mint`, `depositWithPROS` | `owner` is the share receiver |
| StPROS | `Withdraw(sender, receiver, owner, assets, shares)` | Redemption **request** | Index as a request without payment. After a transaction with one request, its record index is `withdrawalTail(owner) − 1` |
| StPROS | `WithdrawalCompleted(caller, receiver, tokenAmount)` | Each record paid, fully or in part | Index as payment. `caller` is the queue owner. One event per record paid |
| StPROS | `Transfer(from, to, value)` | Mint, burn, transfer | Commission mints come from `0x0` to the configured Oracle commission recipient |
| StPROS | `CommissionMinted(caller, account, shares)` | Yield report with commission | `caller` is the Oracle |
| StPROS | `UnbondingPeriodChanged`, `MaxWithdrawCountChanged`, `SlpChanged`, `BridgeVaultChanged` | Governance | Apply to new requests only |
| Oracle | `TokenAmountUpdated(token, addedAmount, newTokenAmount)` | Accepted yield report | Rate change: refresh conversions |
| Oracle | `CommissionMinted(token, vToken, account, tokenAmount, vTokenAmount)` | Same report | Fee calculated in PROS and actual number of commission shares minted |
| Oracle | `PoolUpdated(token, tokenAmount, vTokenAmount, isMint)` | Every deposit and request | New `T`, `V` |
| Oracle | `SetTokenAmount(token, tokenAmount, vTokenAmount)` | Governance correction of `T` | Rate change, up or down |
| Oracle | `UpdateLimitsChanged`, `MaxAprPpmChanged`, `CommissionConfigChanged`, `SlpChanged` | Governance | Report limits, commission, reporter |
| BridgeVault | `TokenWithdrawn(token, to, amount)` | Each claim payout | `token` is WPROS for both native and wrapped payouts |
| SlpDistributor | `PROSReceived(from, amount)`, `Distributed(slp, amount)` | Deposit inflow, keeper allocation | Operational monitoring |
| All core contracts | `Paused(account)`, `Unpaused(account)` | Guardian or Timelock | See the pause effects above |

- BridgeVault declares `EthReceived` but the current implementation does not emit it. Track liquidity with
  `getBalance(WPROS)` or native balance reads.
- Derive current record status from `getWithdrawals` and `canWithdrawalAmount` at the same block. Liquidity can change
  without a StPROS event.
- Public RPCs limit `eth_getLogs` to 1,000-block ranges; page your log queries.

## Risks for integrators

- **Pricing.** The rate depends on yield reports from one reporter, within on-chain limits. Governance can correct
  `T` downwards (`Oracle.setTokenAmount`).
  See [how corrections affect outstanding requests and remaining shares](ARCHITECTURE.md#redemption-request-and-claim).
- **Commission.** Commission is calculated on any amount the Oracle accepts as a report, including misclassified
  non-reward funds. Shares are minted only when the calculation rounds to a positive number of shares.
  See [legacy and V2 reward provenance](SLP-STAKING.md#reward-flow).
- **Yield timing.** Qualified direct staking rewards enter pool accounting at an accepted report. Withdrawal rewards
  stay outside automatic NAV under the [SLP accounting policy](SLP-STAKING.md#withdrawal-rewards).
  See [which shares participate in a report](ARCHITECTURE.md#yield-report-and-commission).
- **Liquidity.** Redemptions depend on operational funding of the BridgeVault, including
  [Pharos unbonding](SLP-STAKING.md#principal-flow).
- **Governance.** The Timelock can upgrade every core contract, change parameters and move BridgeVault custody
  (`emergencyWithdraw`). Delays and roles: [GOVERNANCE.md](GOVERNANCE.md).
