# C independent security verification — Oracle parameter preparation

Verdict: **PASS — SECURITY VERIFICATION, frozen unsigned payload and pinned Timelock→Oracle execution scope only.** No confirmed payload defect found. This is not A final acceptance, Safe code identity certification, real signer approval, or permission to submit/broadcast. Future signing/execution gates remain separate.

Role: C, assigned GPT-6 Astra / High per parent dispatch and CES. Review performed independently before reading the preparer's results. No production sources or Safe bytes were changed. All reviewer files are in this directory; independent test/build outputs used a separate approved export.

## Baseline and exact scope

- Production `main`, HEAD `5a94197ec0e670588fba01e530f63ff5f73c1012`.
- Observed tracked worktree changes: `deployments/testnet/README.md`, `docs/UPGRADES.md`; preserved and unrelated to this payload. No whole-working-tree cleanliness claim.
- Pharos mainnet 1672, block 21657930, hash `0x228cd219d18fc54a8f0e7b8b54b59b50510ed84399b49c7a1f87f85accafb361`.
- Schedule SHA-256: `052d8ae6f5c90926f3259d6a45e8f3ac3678d3769432c4edd4852bacb58f8635`.
- Execute SHA-256: `d351ef7e8a50c885d54e1ee964443be15c223413165caf40971b3c11742b4236`.
- Reviewed decoded-plan SHA-256: `77f3ae9d41eff7980dd60957b674e9c2ce59b1045c68e3c67d84ee0e1ebb44b3`.
- Operation `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`, zero predecessor, delay 86400 seconds. Salt matches both payloads and decoded plan.
- Both outer targets are Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b`, zero value. Intended GOV Safe is `0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`.
- Exactly two inner CALLs to Oracle `0x051713fd66845a13bf23baca008c5c22c27ccb58`, zero value, ordered `setMaxAprPpm(500000)`, `setUpdateLimits(80000000000000000000000,72000)`. No proxy upgrade, token transfer, reward report, fee, role, or bookkeeping setter included.

## READ / static review

Read production AGENTS.md and CES skill/security-challenge rules; frozen Safe JSONs and decoded plan; Oracle source setter, rate allowance, update, and canUpdate paths; OZ Timelock schedule/hash/cancel/execute paths; V4 addresses and Oracle/Timelock deployment ABI/runtime records. Later read package README and historical delay-change Safe files for structural comparison. Full hashes are in `fingerprints.json`.

`500000 / 1000000 = 50% APR`; token decimals independently read as 18, so the cap is 80000 PROS. `72000` is 20 hours. The latter two settings already equal the pinned state; the actual pinned-state economic change is APR 30%→50%. Setters preserve lastUpdateAt, so the new limit applies to elapsed time since the last update, bounded by 7 days. This is a gross report allowance, not a native staking yield promise or net APY guarantee.

The effective amount limit is min(80000 PROS, pool tokenAmount × 500000 × min(elapsed,604800) / (365 days × 1000000)), with floor rounding and independent interval/state/commission requirements. The 80000 cap does not imply an 80000 report is permitted at this pool size. The README accurately explains this distinction. No economic rule beyond the owner's requested APR adjustment was introduced.

## RUN — independent public reads

`check.py` used separate direct public RPC requests to https://rpc.pharos.xyz, through clean curl without parent cache. It manually decoded the raw ABI offsets/arrays, checked selectors, targets, values, order, units, common salt/predecessor, and computed the operation from execute arguments. Results and requests are in `independent-reads.json`; assertions and file hashes are in `independent-check.json`.

Verified chain/pin identity, Oracle owner=Timelock, APR=300000, hard maximum=500000, cap=80000e18, interval=72000, decimals=18, Timelock delay=86400, GOV proposer/executor, CAN canceller, operation timestamp=0, GOV threshold=3 and nonce=25. Read owners, pool, last update, fee, paused, MAX_CATCH_UP, SLP and implementation storage slot. Read five runtime bytecodes and independently hashed them:

- Oracle proxy: `0xe5e3693157141608a301682c8c228c0277eac7efc0b98b57f874ca49752b5fd8`.
- Oracle implementation: `0x82239ae962084b69207b5bd1dda06e7f12dc2f8d69124f69e7f0ca88ee25a524` at `0x09c5ec5eb4e717c3c472d8c89812b7fad32929b5`.
- Timelock: `0xb884c9eeacf02e5a2d3b461ac21224e263170761d4fd4987cd2378b7136d8764`.
- GOV Safe proxy: `0xd7d408ebcd99b2b70be43e20253d6d92a8ea8fab29bd3be7f55b10032331fb4c`.
- Listed Safe singleton: `0xb1f926978a0f44a2c0ec8fe822418ae969bd8c3f18d61e5103100339894f81ff`.

Oracle implementation and Timelock hashes also match repository V4 deployment records. Safe byte observation is not an independently approved identity manifest, and this independent read set does not bind the Safe singleton storage slot to its listed address. No Safe identity certification is inferred.

## RUN — independent deployed-code fork challenge

Own export: `/private/tmp/faroo-native-20261030T064304812398Z`. Custom harness `CIndependentOraclePackage.t.sol` was independently authored, compiles only interfaces and forge-std, and executes real pinned deployed contracts. It does not substitute current Oracle source for deployed bytecode. The parent's read-only loopback transport was reused, but test sources, cache, out, and logs were isolated.

Command:

```sh
tools/verify/run.sh /private/tmp/faroo-native-20261030T064304812398Z FOUNDRY_SRC=review-src FOUNDRY_TEST=review-test forge test --match-contract CIndependentOraclePackage --fork-url http://127.0.0.1:56311 --fork-block-number 21657930 -vv
```

Result in `fork-isolated.log`: **4 passed, 0 failed, 0 skipped**.

1. Exact exported schedule/execute bytes: unauthorized schedule fails; execute before schedule fails; GOV schedules; operation timestamp is exactly schedule time +86400; schedule leaves APR unchanged; duplicate scheduling fails; execution at +86399 fails; unauthorized ready execution fails; execution at +86400 succeeds; APR becomes 500000; operation Done; replay fails. Hash of pool token/share amounts, lastUpdateAt, fee, owner, cap, interval and Oracle/Timelock/GOV native balances is unchanged.
2. GOV cannot directly call owner-only setter; Timelock trying 500001 fails; 500000 succeeds.
3. Solidity ABI decoding independently verifies every inner field and recomputes operation hash; re-encoded execute bytes equal frozen execute calldata exactly.
4. At 20 hours minus one second, report advisory rejects; at 20 hours exact rate allowance passes and allowance+1 fails; 80000 PROS fails at pinned pool size; 7-day exact allowance passes and +1 fails; 30 days still cannot exceed 7-day allowance.

Initial unisolated forge attempt failed before tests because the native vendored subset omits a dependency used by an unrelated legacy SlpPharosProxy source. This is recorded in `fork.log`; restricting independent compilation to its interface-only harness resolved the test setup without altering production or weakening tested properties. The successful run is not a full-repository build claim.

## Safe Builder packaging and limits

`finish.py` RUN: both files have the same recursive field/type structure as the repository's historical `20261027-delay-1day` Safe Builder files, including custom raw `data`, nullable contract metadata, string chain ID/value, integer createdAt, and intended Safe metadata. This supports structural compatibility. Actual GUI import is **NOT RUN**; UI/network availability and transaction-service support are **NOT VERIFIED**. Official [Safe Transaction Builder help](https://help.safe.global/articles/4180673514-transaction-builder) documents JSON sharing/import generally, not a validation of these exact files. Attempts to retrieve upstream source schema failed; no upstream schema validation is claimed.

No Safe nonce is locked by these export files. Human owners must review the final Safe transaction envelope and decoded call at import/proposal time. The Timelock operation hash is not a Safe transaction hash. The 20-hour report interval is distinct from the 24-hour governance wait.

## Findings and remaining gates

No confirmed security defect in frozen payloads. Informational residuals are explicitly bounded, not implicitly accepted for real execution:

- State is pinned, not a guarantee at future signing/execution. Concurrent governance can change APR/cap/interval, roles, implementation or delay; plain setters have no compare-and-set precondition. Before schedule and execution, refresh relevant getters/identities and inspect conflicting queues.
- Complete pending Safe/Timelock operation inventory **NOT RUN**. The exact operation's Unset state at pin was independently verified; this does not prove no competing operation exists.
- Independent Safe identity manifest **INCOMPLETE**. Real owner consent/signatures **NOT RUN**. This review impersonates GOV locally only, bypassing the Safe signature layer; any parent's separate Safe approveHash/v=1 rehearsal is mechanism evidence, not human approval or identity attestation.
- Full CI, formal proof, upgrade/storage migration pipeline **NOT RUN**. No code/storage/implementation change is proposed; targeted deployed-path and arithmetic-boundary tests are appropriate for this parameter preparation scope. Cross-chain/migration verification is N/A to these two calls.
- No claim of 80000 PROS immediately reportable, future pool size/funds adequacy, net yield, guaranteed reward reporting, or whole-protocol safety. The canUpdate checks are advisory, not a reward-report transaction test.
- Signing, service submission, broadcasting, deployment, push, commit **NOT PERFORMED**.

A final acceptance and human operational approval remain outstanding. This C verdict allows the verified unsigned payload to be handed back for those separate decisions; it does not close them.

CLEAR: 不建议。父任务仍需汇总本报告、最终证据文件与 A 验收边界后再结束交付。
