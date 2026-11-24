# SLP sources and build verification

The two Pharos SLP implementations under `slp/contracts/` are the active remediation sources. The deployed source, tools and original mock tests are fixed at Git baseline `54b3f701fcad9a240f88919d6f1b9485a94fd65d`. The SLP module uses a separate build profile from the frozen stPROS core.

- Production logic: Solidity 0.8.28, OpenZeppelin 5.3.0, optimizer 200, **paris**.
- Core stPROS remains **cancun** with its existing 13 protected artifact identities.
- `DEPENDENCIES.json` pins the four original project sources and nineteen required OZ source files, their virtual source-unit names, hashes and upstream commits.
- `deployments/PROVENANCE.json` identifies three distinct proxies and implementations and thirteen append-only historical records. Constructor administrators are historical facts; they are not the current role baseline.
- `build-reference.json` pins compiler bytes, exact original Standard JSON inputs, complete target compiler outputs, selectors, and five namespaces per target. It has no automatic refresh command.
- `candidate-build.json` pins the two active implementation files and their historical build reference. The candidate reuses the same pinned dependency closure and compiler settings.

The exporter materializes the fixed Git baseline under `slp-deployed-baseline/` inside the isolated export. The deployed builder reconstructs its Standard JSON input from those source files and checks equality with the preserved original solcInputs. The candidate builder uses the active source files at the same compiler source-unit names and checks ABI and storage compatibility. Both builders compile each target with no import callback and an empty compiler environment.

## Build in a safe export

Run the existing repository exporter/runner. Never run a compiler or Foundry from the production checkout. Supply the already-installed compiler whose SHA256 is pinned in `build-reference.json`; an executable claiming the correct version is insufficient.

```sh
dest=$(tools/verify/export.sh | tail -1)
slp_solc='/absolute/path/to/approved/solc-0.8.28'
tools/verify/run.sh "$dest/slp-deployed-baseline" python3 -B slp/tools/build.py --solc "$slp_solc"
tools/verify/run.sh "$dest" python3 -B slp/tools/build_candidate.py --solc "$slp_solc"
tools/verify/run.sh "$dest" python3 -B tools/ci/canonical.py
```

The currently reviewed native binary is `0.8.28+commit.7893614a.Darwin.appleclang`, SHA256 `81515b0e53deaa266d549545ccaac0a5a96e6d4e8201c77f673b2c710976d9ea`. Other platforms need a separately reviewed compiler identity; there is no fallback or download.

Deployed build outputs are under the baseline export's `slp/out-native/`, with exact compiler inputs and outputs, canonical artifacts, build info and storage probes. Candidate inputs, outputs and compatibility results are under the active export's `slp/out-native/candidates/v2/`. Both builders publish their success manifests after validation and clear stale manifests at the start of a build.

Full runtime bytes, metadata, ABI, selectors, creation bytecode and compiler output fields must match the historical artifacts. Namespace evidence covers both the business struct and inherited Initializable, AccessControl, AccessControlEnumerable and ReentrancyGuard structs, including nested mappings/sets and packed offsets. Empty ordinary `storageLayout.storage` does not mean these contracts have no storage.

| Contract type | Full runtime Keccak256 |
|---|---|
| SlpPharosProxy | `0x48686658ca6bf1f01e3f47ddadc34c1531b4104c2c5ed12ca785fcf235fc0aa3` |
| SlpPharosRewardsVault | `0x08c89ff66bb36f6ca361f89c06a45cbd79b480e5c5201b3cc93a4833318c50eb` |

Both SLP instances share those implementation bytes, but their proxy and implementation addresses remain distinct. No metadata stripping, immutable masking or state merging is allowed.

## Historical ABI and proxy boundary

The implementation records contain the canonical business ABI. Original Hardhat-deploy aggregate records combine proxy and implementation entries, replace the constructor, and the SLP aggregate omits the no-argument `InsufficientBalance()` overload. Keep those original record bytes unchanged; do not use an aggregate ABI as the canonical implementation ABI. The native artifact preserves both overloads and checks all business functions/events against the aggregate.

The separate SLP ProxyAdmin is `0x480eb384681777bf21e72b8c8538987c2801b4b7`. Its original hardhat-deploy OZ 4.x proxy records were compiled with Solidity 0.8.10. They are preserved and hash-checked, not rebuilt using the 0.8.28/OZ5 logic profile. They must not be routed through core V4 release assertions or migration calldata.

Phase 1 observed at block 22633551 that the three administrators and ProxyAdmin owner were Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b`; the sole operator was Keeper `0x8736e68f37c1156e09445ac2d395a139e58fcab4`. These are dated carried observations, not fresh RPC results from this offline build.

## Test scope and remaining integration

`tests/test_build.py` exercises deterministic full builds and rejection of changed/missing sources, dependencies, compiler inputs, compiler bytes, configuration, deployment identities, namespace offsets and selectors. Run inside the export:

```sh
tools/verify/run.sh "$dest/slp-deployed-baseline" python3 -B -m unittest discover -s slp/tests -p test_build.py -v
```

The Python tests locate only installed SVM candidates whose bytes match the approved compiler hash.
`foundry.toml` remains frozen; test-only remappings are provided by `tools/check.sh`.
The 76 original Solidity tests run against the deployed baseline. C01–C04 tests in
`tests/SlpRewardProvenance.t.sol` run against the active sources and reuse the existing
MockStaking, MockOracle and ERC1967Proxy fixtures. Foundry artifacts are separate
from the canonical build evidence.

From the repository root, `make slp-build`, `make slp-test`, and `make slp-verify`
create fresh exports and run the corresponding deployed and candidate gates. `slp-verify` also runs the
reconciliation, native build, core artifact and toolchain regressions. It preserves
failure exit codes; it does not refresh references. See `docs/TOOLCHAIN.md`.

Reconciliation defaults to the local manifest-backed artifact provider, which reads the
two historical implementation sources from their pinned original compiler inputs. Original Git
origins remain historical facts, not commits claimed to exist in this repository.
The fixed historical snapshot and current incremental runtime/upgrade guards remain
separate. Current mainnet fork tests are opt-in in `fork-tests/`; see `docs/SLP-STAKING.md` and the
Batch 3 evidence archive for the authenticated pin and execution qualifications. The original 76 mocks remain separate.

Historical deployment verification covers the existing on-chain contracts. The
candidate migration checks run in `tests/SlpMigration.t.sol` and the opt-in
Timelock batch rehearsal in `fork-tests/SlpMigrationMainnet.t.sol`.

## Candidate initialization and migration

For fresh deployments, pass each existing `initialize` call as proxy
constructor data with an empty Keeper list. Construct the RewardsVault first,
then the two SLP proxies. Configure the vault's SLP0 return destination and the
Oracle's reporter, then complete V2 configuration through the designated
ProxyAdmin. Grant Keeper roles only after verifying configuration on all
three proxies.

For existing V1 deployments, quiesce Keeper operations and reconcile historical
claims, forwarding and vault balances. Schedule one Timelock batch of
`ProxyAdmin.upgradeAndCall` calls with the two SLP proxies first and the
RewardsVault last. Each call must include its `migrateV2` data. Verify deployed
identities, governance actors, configuration and runtime hashes before scheduling
and again before execution. Any exceptional correction of an SLP proxy's
RewardsVault address requires a separately approved governance upgrade.

## Candidate pool permissions

| Entry points | Role | Pool membership |
|---|---|---|
| `registerPoolId`, `unregisterPoolId` | `DEFAULT_ADMIN_ROLE` (Timelock) | Each SLP has its own approval list |
| `bond`, `batchBond`, `settleReward`, `batchSettleReward` | `WHITELIST_ROLE` (Keeper) | Approved pools only |
| `unbond`, `claim`, `claimReward` and their batch forms | `WHITELIST_ROLE` (Keeper) | Existing positions in removed pools remain eligible under native staking rules |
| `compoundRewards(bytes32)` | `WHITELIST_ROLE` (Keeper) | Always reverts for the Keeper with `DirectCompoundingDisabled(poolId)` |

The Keeper can claim rewards, reconcile the native credit, forward eligible cash to
the RewardsVault, report it, and bond the returned cash to an approved pool.

## Candidate Keeper reporting

Read `pendingReportableRewards()` for the qualified amount. Use `notifyOracle()`
to report it all or `notifyOracle(uint256)` to specify a smaller amount in wei.
Use the complete function signature when encoding either overload. Before submitting,
the Keeper can call Oracle `canUpdate(wpros, amount)` to check the selected amount
against the current per-report limits and cooldown. A successful report forwards
exactly the reported amount to the configured SLP return destination.
