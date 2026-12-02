# C independent security verification — 4-hour interval and six executors

**PASS — SECURITY VERIFICATION of the frozen unsigned package and pinned deployed execution mechanism.** No confirmed payload defect. This is not A final acceptance, human signing approval, Safe identity certification, or approval to broadcast. Reviewer: C, assigned GPT-6 Astra / High.

## Identity and authorized scope

Production main HEAD `5c80f4e6031f454a1bec7cf1035e0a81474ca87f`. Unrelated modifications to deployments/testnet/README.md and docs/UPGRADES.md preserved. Reviewer changed no production source or package bytes.

Pharos mainnet1672, pin21680674, block hash `0xd5c593b36c21f98dcfc38ceff79c96fa40c3407c4435847da8635326f48f8844`, timestamp1793365764.

| Frozen file | SHA-256 |
|---|---|
| 01-schedule-4h-executors-nonce27.safe.json | a2c4273f5ffcf6c33840765813d2457bc62a2e5274c49b1094409272c5fb0835 |
| 02-execute-4h-executors-after-delay.safe.json | 614480c041573d9e5f8d692b72972127a90e4efbc10d7bbbfbf1b8ec8d40126a |
| decoded-plan.json | 5e9a309fe8816550a8607988458dff04d2e8dcdfe40a437354275fa5f6112b6c |

New operation `0xb06c8f0ad772df1df9279a805f837bfd1d46876624f92282c44a0ed6ce909258`; predecessor/original50% operation `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`; independent delay86400. The original execute convenience copy is byte-identical to the historical file, SHA-256 `d351ef7e8a50c885d54e1ee964443be15c223413165caf40971b3c11742b4236`.

Both new JSONs contain one zero-value ordinary CALL to Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b`, for GOV Safe `0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`. Exact inner sequence:

1. Oracle `0x051713fd66845a13bf23baca008c5c22c27ccb58`: `setUpdateLimits(80000000000000000000000,14400)`.
2. Six Timelock self-calls, each `grantRole(EXECUTOR_ROLE,recipient)`, one per address below.

The recipients independently match the pin's five actual GOV owners plus the user-designated script, with no duplicates or zero address:

- 0x4597c97a43dfbb4a398e2b16aa9ce61f90d801dd
- 0xee27bbebce601c882d6778a3352ffff95289493f
- 0xb65e3faba1277bf5b9de6bebfe584457935384ac
- 0x83171829db02890e9696951baa2e43500292b921
- 0x06d2ab1ed0c25b0629d277afd6fd928d232d41b2
- 0x8ce84e9fa0101d317d8956d73610ad3e0e219d41

Role hash independently computed: `0xd8aa0f3194971a2a116679f7c2090f6939c8d4e01a2a8d7e41d55e5351469e63`. No admin/proposer/canceller grant, APR setter, cancellation, transfer, upgrade or revoke is in the new seven-call payload. Existing GOV executor is retained.

## READ and design review

Read AGENTS.md and CES independent-review rules in this session; Oracle setters/accounting/rate gates; vendored Timelock schedule/execute, predecessor and onlyRoleOrOpenRole; AccessControl role-admin/grant/revoke semantics; V4 deployment identities; both frozen JSONs, decoded plan, final README and DESIGN-AMENDMENT. Hashes of reviewed sources and evidence are in `fingerprints.json`.

The design amendment records the explicit preparation authorization for changing the former sole-GOV executor policy. It compares retaining sole GOV, open executor, and six named executors, and selects only the requested named set. No approved architectural behavior is silently generalized to public execution or dynamic Safe membership.

The material tradeoff is execution timing: after bootstrap, any of these six can independently trigger every eligible Timelock operation, including already-approved parameter changes, upgrades or administrative calls. They cannot directly create new operations or directly administer roles. They can execute an administrative action already approved and queued by governance, which is distinct from holding admin themselves. Governance cannot thereafter rely on withholding a second Safe signature round to delay a Ready operation. Cancellation remains a race against eligible execution.

These are static role memberships. Removing a Safe owner does not remove that address's executor permission; adding an owner does not grant it. Future adjustments require separate authorized role changes. The new operation preserves the original operation and relies on it being Done before execution, preventing that original20h payload from executing after the new4h change. Other governance remains outside this ordering guarantee.

## RUN — independent decoding and direct public reads

`check.py` manually decodes raw ABI offsets, arrays and byte strings, verifies all seven targets/value/payloads and recipients, matching salt/predecessor,86400 delay, expected nonce27/28/29 metadata, and recomputes the operation hash without the preparer's encoder.

Separate direct public RPC batches through clean curl to https://rpc.pharos.xyz verified the pinned block, Safe nonce27/threshold3/actual five owners; original operation pending at1793430882; prior4h-only operation Unset; combined operation Unset; Oracle APR300000/cap80000e18/interval72000 and owner=Timelock; minDelay86400; GOV proposer/executor/canceller; EXECUTOR_ROLE's admin=DEFAULT_ADMIN_ROLE; Timelock holds that admin; GOV does not; zero-address executor false. Each of the six has no executor/admin/proposer/canceller role before the change and has empty code at the pin.

Observed runtime hashes match the plan; Oracle implementation and Timelock also independently match V4 deployment records:

- Oracle implementation at0x09c5ec5eb4e717c3c472d8c89812b7fad32929b5: `0x82239ae962084b69207b5bd1dda06e7f12dc2f8d69124f69e7f0ca88ee25a524`.
- Timelock: `0xb884c9eeacf02e5a2d3b461ac21224e263170761d4fd4987cd2378b7136d8764`.
- GOV Safe proxy: `0xd7d408ebcd99b2b70be43e20253d6d92a8ea8fab29bd3be7f55b10032331fb4c`.

Oracle implementation storage slot was independently read. Safe observed code is not independent identity certification. Reads prove the queried role holders, not a complete historical role-membership census. DESIGN-AMENDMENT was clarified accordingly; that evidence-boundary wording issue is resolved.

Evidence: `independent-reads.json`, `independent-check.json`, `check.log`. `finish.py` additionally verified unchanged frozen hashes, byte-identical original execute copy, and recursive Builder field/type shape matching the historical one-call Builder exports. Live GUI import remains NOT RUN.

## RUN — own isolated deployed fork, 5/5 PASS

Own export `/private/tmp/faroo-native-20261030T131431486000Z`; independently authored `CIndependentExecutors.t.sol`, own cache/out/log. Only read-only transport was shared. Compiled interfaces and forge-std; actual deployed Safe/Timelock/Oracle executed, not substituted current implementation sources.

```sh
tools/verify/run.sh /private/tmp/faroo-native-20261030T131431486000Z FOUNDRY_SRC=review-src FOUNDRY_TEST=review-test forge test --match-contract CIndependentExecutors --fork-url http://127.0.0.1:65459 --fork-block-number 21680674 --threads 1 -vv
```

`fork.log`: **5 passed,0 failed,0 skipped**,65.17s suite duration.

1. **Actual Safe bootstrap.** Safe#27 schedules now while original remains pending; no interval/grant effect. Safe#28 executes the original at its Ready time. New execution before its own Ready fails. At its own Ready, each proposed new executor is still unable to bootstrap the grant; existing GOV Safe#29 succeeds with local3/5 approvedHash mechanism. Final APR50%,interval14400,all six executor=true,nonce30. GOV executor/proposer/canceller,CAN canceller,Timelock admin,minDelay and closed zero-address executor remain. Pool assets/shares,lastUpdateAt,commission rate/account,Oracle owner,cap and Oracle/Timelock/GOV native balances unchanged. Both operation replays rejected.
2. **All six individually tested.** After bootstrap, governance schedules six distinct Timelock self `updateDelay(86400)` probes with new operation as predecessor. Each named address successfully executes one at Ready, proving scope extends beyond Oracle while leaving delay unchanged. Each cannot execute early/replay, directly schedule a distinct new operation,cancel a pending operation,grant/revoke roles,or call updateDelay directly. Unlisted0xCAFE cannot execute a valid Ready probe. No admin/proposer/canceller role appears on recipients; no open role.
3. **Exact-batch atomicity under realistic privileged interference.** In this isolated negative control, another genuinely scheduled Timelock self-call revokes Timelock's own admin before the frozen combined execution. Its first Oracle interval write would succeed, but subsequent self-grant fails. Execution reverts: interval remains20h,all six grants remain absent,accounting invariant hash unchanged,combined operation not Done. This is a local reachable counter-scenario testing rollback, not a recommendation or a public-chain action.
4. **Dependency negative control.** Own delay elapsed while original still pending: combined execution fails and grants remain absent. Executing original first then combined succeeds.
5. **Independent Solidity ABI/hash reconstruction.** Exactly seven calls,Oracle setter first,six self-grants to fixed recipients,all zero value,correct role/predecessor/delay; independently re-encoded execute equals frozen bytes and hash equals new operation.

Local Safe owner impersonation/approveHash/v=1 tests execution mechanics, not real signatures or human consent. Tested Safe gas/refund envelope is all zero with ordinary CALL; do not generalize nonce rollback to other envelopes.

## Findings and remaining gates

No confirmed payload defect. The broad execution scope and fixed membership are intentional product/security tradeoffs explicitly documented in the authorized design amendment, not claims of dynamic synchronization or Oracle-only authority.

- Only scheduling is possible now under this plan. Parameters and roles become effective atomically when the final combined execute succeeds after its independent24h and predecessor Done. No grant can authorize its own pre-grant execution by a new recipient; this prepared bootstrap route uses existing GOV3/5.
- Full Safe/Timelock pending inventory and full historical role census **NOT RUN**. Repeat current identities,owners/threshold/nonce,roles,dependency/readiness and conflicting-operation checks before real use. Original/pre-existing governance can still affect liveness or later parameter values.
- Builder files do not lock nonce/SafeTxHash. Competing old#27 signatures remain valid until one transaction consumes nonce27. New payload requires new approvals; original execute moved to nonce28 requires new approvals. Expected27/28/29 assumes no intervening transaction. Do not submit the superseded4h-only package alongside this one.
- Live GUI import,off-chain queue/signature inspection,independent approved Safe identity **NOT VERIFIED / NOT RUN**. No global absence of other executors/admins is claimed from the queried addresses alone.
- Full CI,formal proof and upgrade/migration pipeline **NOT RUN**. No code/storage/implementation upgrade occurs. Targeted deployed-path tests cover this preparation's relevant accounting,Oracle-state,governance and rollback risks; cross-chain upgrade verification is N/A.
- No signing,Safe-service submission,public state write,deployment,production mutation,commit or push by this reviewer.

C PASS is scoped unsigned-preparation verification only. A final acceptance and human execution approval remain separate; neither is invented or closed by this report.

CLEAR：不建议。父任务需汇总最终交付及验收边界；本轮独立验证已完成，无需追加重复测试。
