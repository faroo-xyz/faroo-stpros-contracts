# Faroo stPROS

stPROS is a liquid staking token for the Pharos network.

- Users deposit native **PROS** or wrapped **WPROS** and receive **stPROS**, an ERC-20 / ERC-4626 share token.
- Each stPROS share is a claim on a pro-rata part of the PROS accounted for by the protocol.
- Deposited PROS is allocated to Pharos staking through the SLP (staking liquidity provider) layer.
- Staking rewards are reported to an on-chain Oracle. Each accepted report raises the PROS value of every share.
- Redemption is a queued request. Users claim PROS or WPROS once the waiting period has elapsed **and** redemption
  liquidity is available.
- stPROS is a standard token. Other DeFi protocols can hold it, transfer it and build on it.

stPROS does not guarantee principal, a fixed return, an APR or a redemption date. The share value moves only with the
yield reports the Oracle accepts, within on-chain limits.

## Key features

| Feature | What it means |
|---|---|
| ERC-20 / ERC-4626 | stPROS follows ERC-4626 with WPROS as the asset. ERC-4626 `withdraw` / `redeem` **create a redemption request**; they do not pay out immediately |
| Native PROS deposits | `depositWithPROS()` takes PROS as `msg.value` and mints stPROS to the caller |
| WPROS deposits | `deposit` / `mint` take WPROS after an ERC-20 approval |
| Queue-based redemptions | Each request burns its shares, fixes its PROS amount and joins a global first-in, first-out queue. A request becomes claimable after its waiting period, once redemption liquidity covers its queue position |
| Oracle share accounting | The Oracle tracks pooled PROS (`T`) and stPROS supply (`V`). The exchange rate is `T / V` |
| SLP capital allocation | Deposits go to the SlpDistributor. A keeper allocates them only to whitelisted destinations: the staking contracts and the redemption vault |
| Yield reporting and commission | One authorized reporter adds staking rewards to `T`, bounded by an APR ceiling, an absolute cap and a minimum interval. The protocol commission is charged on each accepted report and minted as new stPROS shares to the configured Oracle commission recipient |
| Timelock governance | Every core contract and the proxy admin are owned by an OpenZeppelin TimelockController. A separate guardian can pause but not unpause |
| YieldVault | A separate fixed-term vault product that accepts stPROS as its asset. It is not an stPROS deposit route |

## Architecture overview

Solid arrows move assets. Dotted arrows are calls that change accounting or read state without moving assets.

```mermaid
flowchart LR
    U["User / integrator"]
    ST["StPROS<br/>(ERC-4626 shares)"]
    OR["Oracle<br/>(T / V accounting)"]
    SD["SlpDistributor"]
    SP["SlpPharosProxy"]
    PS["Pharos Staking<br/>(system contract)"]
    RV["SlpPharosRewardsVault<br/>(Oracle reporter)"]
    BV["BridgeVault<br/>(redemption liquidity)"]
    YV["YieldVault<br/>(fixed-term product)"]

    U -- "PROS / WPROS deposit" --> ST
    ST -- "PROS" --> SD
    SD -- "keeper allocation" --> SP
    SP -- "delegate" --> PS
    PS -- "claimStake: stake returned" --> SP
    SP -- "transferBack" --> SD
    SD -- "keeper allocation" --> BV
    PS -- "node credit after claimReward transaction" --> SP
    SP -- "later transferToRewardsVault" --> RV
    RV -. "update(WPROS, amount)" .-> OR
    RV -- "reported PROS" --> SP
    ST -. "onMint / onRedeem, exchange rate" .-> OR
    OR -. "mintCommission" .-> ST
    U -- "withdrawComplete: claim" --> ST
    BV -- "PROS / WPROS payout" --> U
    U -- "stPROS" --> YV
```

The current SlpDistributor whitelist excludes RewardsVault. SLP operators forward reconciled rewards separately; see
[SLP staking](docs/SLP-STAKING.md). [Architecture](docs/ARCHITECTURE.md) explains each contract and flow.

## Mainnet deployment

**Pharos Mainnet, chainId 1672. Release V4, executed on 2026-10-21** (upgrade transaction `0xac1fd830…f31e1b`, block
20,813,316). Addresses were verified at block 20,814,599; getters were re-read at block 20,815,667.

Integrate with the **proxy** address. Never call an implementation address: implementations hold no protocol state.

| Contract | Proxy (use this) | Implementation | ABI |
|---|---|---|---|
| StPROS | `0x6b0a44c64190279f7034b77c13a566e914fe5ec4` | `0xfd59860894e01773e9780b0d1dfae4ca2b56708d` | [`v4/StPROS.json`](deployments/mainnet/v4/StPROS.json) |
| Oracle | `0x051713fd66845a13bf23baca008c5c22c27ccb58` | `0x09c5ec5eb4e717c3c472d8c89812b7fad32929b5` | [`v4/Oracle.json`](deployments/mainnet/v4/Oracle.json) |
| BridgeVault | `0xf1df1cb080256f48e8702c24149136e4a6dec25e` | `0xa7d36cb9da47ba5123f9070fba4bb5239c58387e` | [`v4/BridgeVault.json`](deployments/mainnet/v4/BridgeVault.json) |
| SlpDistributor | `0xf772b375f93650f798bf724ce7a9a45c9e7a579f` | `0x05a224a9cdd84cfca21866ae50fa0cd663e3752f` | [`v4/SlpDistributor.json`](deployments/mainnet/v4/SlpDistributor.json) |
| YieldVaultFactory | `0xc9fb7dc52b0fb92c417d481442d2641637483881` | `0xfe34322dcd367b6cc3067a034e8f64b488bfbae9` | [`v4/YieldVaultFactory.json`](deployments/mainnet/v4/YieldVaultFactory.json) |
| YieldVault 001 | `0x36f3d19dda7ed1428e3014ae6f2a75d70393b7e6` (beacon proxy) | `0xd42fef079a694fc3f6259a614ae271cba2d5ee65` (via beacon `0x8618bfb59de57c6bff52638bf0c56f04cc58ed88`) | [`v4/YieldVault.json`](deployments/mainnet/v4/YieldVault.json) |

| Governance and asset | Address |
|---|---|
| TimelockController | `0xc30db0543412c6881a543390d2c21fbbff42805b` |
| ProxyAdmin (OpenZeppelin v4, owned by the Timelock) | `0x4238ea4adfa2bd6a5fc9b5e245dc1900cf0258aa` |
| WPROS | `0x52c48d4213107b20bc583832b0d951fb9ca8f0b0` |

The authoritative source is [`deployments/mainnet/v4/addresses.json`](deployments/mainnet/v4/addresses.json). The
machine-readable index is [`deployments/registry.json`](deployments/registry.json). Governance accounts, the SLP layer
and the out-of-scope historical contracts are listed in [deployments](deployments/README.md) and
[governance](docs/GOVERNANCE.md).

## Getting started

| Document | Read it to |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | Understand the contracts, their asset flows and their limits |
| [Integration](docs/INTEGRATION.md) | Integrate stPROS: deposits, redemption requests, claims, events and examples |
| [SLP staking](docs/SLP-STAKING.md) | Understand Pharos staking, rewards and the SLP layer, and its risks |
| [Parameters](docs/PARAMETERS.md) | Look up current values and who can change them |
| [Governance](docs/GOVERNANCE.md) | Review roles, the Timelock, permissions and LOSS planning |
| [Recovery](docs/RECOVERY.md) | Handle pauses, custody and queue recovery, Oracle anomalies and vault incidents |
| [Developer toolchain](docs/TOOLCHAIN.md) | Build, test and work on the repository; repository layout |
| [Deployment addresses and ABIs](deployments/README.md) | Find mainnet V4, testnet and historical records |

Maintainers preparing a future upgrade also read [Upgrades](docs/UPGRADES.md).

## Security

- Smart contracts carry risk, including the risk of total loss. The Oracle, the keeper, the reporter, the SLP
  destinations and governance are trusted roles with bounded powers; [governance](docs/GOVERNANCE.md) and
  [SLP staking](docs/SLP-STAKING.md) describe them.
- The Oracle charges commission on each amount it accepts as yield. V1 reports the vault's full balance, so
  misclassified cash can inflate the share value and incur commission. V2 limits reportable balances to qualified
  deposits. Operators still need to confirm that each forwarded claim was actually paid by Pharos.
  See [SLP reward provenance](docs/SLP-STAKING.md#known-risk-principal-reported-as-yield).

### Audit scope

The [ABDK Consulting public stPROS audit v1.2](audit-reports/pharos-stpros-public-report-v1.2.pdf), dated
December 1, 2026, is the authoritative external audit record. The scope covers the R4 stPROS core upgrade and the
two SLP contracts, with the review boundaries below. Interface files, including Pharos `IStaking`, and the
release-time `ReleaseAssertions` verifier are excluded. See report pp. 4–6 and 76–77.

| Reviewed commit | Review scope |
|---|---|
| `3f925b8421096cb64bd84e6bbe9e19c3d98145f5` | Baseline review of the in-scope core and both SLP contracts. At this commit the in-scope core files match `a110037` and the two baseline SLP files match `f32d730`. |
| `54b3f701fcad9a240f88919d6f1b9485a94fd65d` | Review of the deployed V1 SLP implementations limited to CVF-1 and CVF-2. |
| `490b1d304ad195d1f079d4d1c1f99a71056ca8a8` | Review limited to the finding-related V2 changes. It covered the Guardian pause, one-time migration, reward forwarding and reporting limits, partial reporting, Timelock pool management, disabled direct compounding, and new events. Other candidate changes, including the new partial-undelegation overloads, fall outside this fix review. |

ABDK reports **43 findings** (9 Moderate, 34 Minor), with **7 fixed, 28 acknowledged and 8 open**. CVF-1
(premature forwarding) and CVF-2 (zero report destination) are absent from deployed V1 and the candidate.
ABDK marks CVF-3 (whole-balance reporting blockage), CVF-4 (principal or repeated yield reporting), CVF-5
(SLP emergency controls), CVF-17 (pool administration and compounding) and CVF-23 (missing fund destinations
in events) fixed in the V2 candidate. Those V2 changes take effect at proxy activation.

The open SLP findings cover unqualified or pre-migration cash stranded in the vault (CVF-40), unpaid native
rewards without a write-off mechanism (CVF-41), exclusion of withdrawal rewards from automatic NAV (CVF-42),
and ambiguous deposit events and unlogged reward-source configuration (CVF-43). Native settlement and
attribution still need independent confirmation. YieldVault CVF-11, CVF-12, CVF-13 and CVF-29 also remain open.
Acknowledged core risks include governance delay and ownership checks (CVF-31 and CVF-14), fixed-price
redemption requests before a downward NAV correction (CVF-6), and BridgeVault liquidity and payout asset behavior
(CVF-32 and CVF-33).

The two V2 logic contracts were deployed and the combined Safe proposal was submitted. At finalized block
24,599,892 the three production proxies still pointed to V1 and the Timelock operation was unscheduled. See
[SLP deployment status](docs/SLP-STAKING.md#deployment-status) and the
[governance archive](governance/mainnet/20261202-slp-v2-apr30/README.md).

## License

GPL-3.0, as declared in each source file.
