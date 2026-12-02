# C independent security verification — separate 4-hour follow-up

**PASS — SECURITY VERIFICATION of the final frozen unsigned preparation package and pinned execution mechanism.** No confirmed payload defect. This is not A final acceptance, Safe identity certification, real signer approval, or authorization to publish, sign or broadcast.

Reviewer role: C, assigned GPT-6 Astra / High. Scope follows the user's final clarification: new off-chain Safe #27 schedules the 4-hour follow-up now; original on-chain 50%/20h operation is preserved and subsequently executed at expected Safe #28; new 4-hour operation executes at expected Safe #29. This replaces all earlier workflow interpretations. The separate cancellation/replacement draft was withdrawn; its independent fork was interrupted and supplies no PASS evidence here.

## Frozen identity

Production main HEAD `5c80f4e6031f454a1bec7cf1035e0a81474ca87f`. Unrelated existing modifications to deployments/testnet/README.md and docs/UPGRADES.md were preserved. No production source or package modifications by this reviewer.

Pharos mainnet 1672, block 21678497, hash `0x650a6bcaccb9c52f59ca8b018b055f08d61127e65e9b3a0a5bd62146fcce36e7`, timestamp 1793363438.

- `01-schedule-4h-nonce27.safe.json` SHA-256: `cbc5d465a9cc712fd180f05a4ea95601192431d52980d2d67d8798ef40bfeac4`.
- `02-execute-4h-after-delay.safe.json` SHA-256: `4c42af6874dbf7ac96ef08df65d9839f28b765d86976a4705258a0147aee6727`.
- `decoded-plan.json` SHA-256: `9d68373232521d8feb1e5bc25710a0acca01ad040bcaedb6932ae464c9493b99`.
- New operation: `0x3911cf3e44f6d88249b3f14697b71906121275bf7cf8c6f6b0c4db2325e61650`.
- Predecessor/original operation: `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`.
- Original execute file unchanged, SHA-256 `d351ef7e8a50c885d54e1ee964443be15c223413165caf40971b3c11742b4236`.

The convenience copy `original-50pct-execute-nonce28.safe.json` was independently verified byte-identical to the original execute file with the SHA-256 above. Its filename communicates intended nonce28; as with other Builder files it does not enforce the nonce.

Both new files contain exactly one zero-value CALL to Timelock `0xc30db0543412c6881a543390d2c21fbbff42805b`; inner payload is exactly Oracle `0x051713fd66845a13bf23baca008c5c22c27ccb58` `setUpdateLimits(80000000000000000000000,14400)`. Schedule delay is 86400 seconds. No cancellation, APR setter, transfer, upgrade, role change, fee change, or pool correction is present in the new operation. Intended Safe is `0x3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca`.

## READ and independent static review

Read AGENTS.md, CES skill and independent security review rules in this review session; relevant Oracle setters, annualized allowance, update/canUpdate paths; Timelock scheduling, predecessor, readiness and execution paths; deployed V4 Oracle/Timelock records; final two JSONs, decoded plan and README. No current contract source is substituted for historical deployed execution. Relevant source and evidence hashes are in `fingerprints.json`.

The 4-hour interval equals 14400 seconds and exceeds the code's one-hour minimum. The 80000 PROS cap uses 18 decimals and remains unchanged. The new setter preserves maxAprPpm and lastUpdateAt. The original operation supplies the 50% APR change; the new operation does not guarantee APR remains 50% in the presence of unrelated future governance.

Schedule does not require predecessor Done. Execute does require predecessor Done as well as its own Ready state. Consequently new #27 can be scheduled now while the original operation remains pending. Original completion cannot later replay to overwrite the final 4-hour setting. This says nothing about other governance operations changing the same fields.

The new delay starts at the successful new scheduling transaction, not at file creation/signing or the original scheduling transaction. At new execute success the interval changes immediately in EVM state; no epoch wait is required. There is no automatic reward report, exchange-rate update, transfer, or timestamp reset. Normal reporting still requires sufficient rate allowance, the cooldown, caps, pool/commission checks and successful external calls. Four hours is not a promise that the entire RewardsVault balance can be reported every four hours.

## RUN — independent raw decode and public reads

`check.py` manually decodes ABI words and dynamic bytes, checks exact byte lengths/selectors/targets/values, verifies 80000e18/14400, delay, matching salts and predecessor, and computes the operation hash independently of the preparer's encoder. It also verifies the original execute payload/file remained unchanged. Final metadata is explicitly checked as expected schedule27 / original execute28 / new execute29.

Separate direct public RPC batches were made to https://rpc.pharos.xyz using clean curl, without reading the preparer's cache. Evidence: `independent-reads.json`, `independent-check.json`, `check.log`.

Independently verified at the pin: chain and block hash; Safe nonce27, threshold3 and the five observed owners; Oracle owner=Timelock; APR300000, cap80000e18, interval72000; minDelay86400; original operation pending with timestamp1793430882; new operation timestamp0; GOV proposer/executor. Oracle EIP-1967 implementation points to `0x09c5ec5eb4e717c3c472d8c89812b7fad32929b5`.

Read and hashed actual runtime code:

- Oracle implementation `0x82239ae962084b69207b5bd1dda06e7f12dc2f8d69124f69e7f0ca88ee25a524`.
- Timelock `0xb884c9eeacf02e5a2d3b461ac21224e263170761d4fd4987cd2378b7136d8764`.
- GOV Safe proxy `0xd7d408ebcd99b2b70be43e20253d6d92a8ea8fab29bd3be7f55b10032331fb4c`.

Oracle and Timelock hashes independently match production V4 deployment records. Safe byte observation does not establish an independently approved Safe identity.

`finish.py` also RUN: frozen package hashes unchanged; actual five-owner list matches decoded plan; recursive Safe Builder field/type structure matches the repository's historical one-call delay-change JSONs. This is structural compatibility, not a claim that the live GUI was used.

## RUN — own deployed-code fork, 5/5 passed

Own isolated export: `/private/tmp/faroo-native-20261030T123325068383Z`. Own `CIndependentFollowup.t.sol`, compilation paths, cache/out and `fork.log`. Shared read-only transport only: `http://127.0.0.1:54473`. No shared mutable test state or parent test source was used.

```sh
tools/verify/run.sh /private/tmp/faroo-native-20261030T123325068383Z FOUNDRY_SRC=review-src FOUNDRY_TEST=review-test forge test --match-contract CIndependentFollowup --fork-url http://127.0.0.1:54473 --fork-block-number 21678497 -vv
```

Completed result: **5 passed, 0 failed, 0 skipped**, 101.13 seconds suite duration. The harness compiles interfaces/forge-std only and invokes real deployed Safe, Timelock and Oracle code at the pin.

1. **Schedule #27 now → original #28 → new #29.** Actual Safe local approveHash/v=1 execution schedules before original Ready. Original timestamp and current Oracle parameters remain unchanged; new timestamp equals scheduling time+86400. Original execution at its Ready time changes APR30→50 while interval remains20h. New execution at original Ready and at its own Ready−1 fails; at its exact Ready succeeds and interval becomes4h. Final Safe nonce30, both operations Done. Replay of either Timelock operation fails. Pool amounts, shares, lastUpdateAt, commission rate/account, Oracle owner, cap and native balances of Oracle/Timelock/GOV remain unchanged across the whole sequence.
2. **Ready alone is insufficient.** New operation scheduled while old pending, then advanced to new Ready; execution fails until original is Done, after which original then new execution succeeds. This is an independent negative control of predecessor enforcement.
3. **Authorization and duplicate scheduling.** Unauthorized schedule and execute fail; execute before scheduling fails; duplicate schedule fails; authorized path succeeds.
4. **Original off-chain #27 signature domain.** Locally approved original execute hash at nonce27 is unusable after new schedule#27 advances nonce. The same original Timelock payload newly approved at nonce28 succeeds. This verifies mechanism only, not the existence or validity of real signatures.
5. **Independent Solidity ABI reconstruction.** Decodes raw schedule, asserts the exact single setter and predecessor/delay, recomputes operation hash and re-encodes execute/schedule to byte equality. No cancellation or APR setter is hidden in the new payload.

The Safe harness uses zero safeTxGas/baseGas/gasPrice, zero gasToken/refund receiver and ordinary CALL. Its failed execution cases revert without consuming nonce under that tested envelope. Do not generalize that nonce behavior to a different Safe gas/refund envelope.

## Findings, limitations and acceptance boundary

No confirmed defect in the frozen new payload. README matches the final user intent and tested execution ordering.

- **Nonce/race residual:** Builder JSON does not lock nonce or bind a final Safe transaction hash. New #27 requires new approvals. Creating a competing proposal does not invalidate old #27 signatures; only execution advances the nonce. Before actual use, verify live queue/state. If the original #27 wins first, stop and re-evaluate nonce/order rather than claiming this fixed sequence still applies.
- **Predecessor residual:** original operation must actually complete, not merely reach Ready. Cancellation or inability to execute the original blocks new execution until the dependency is resolved. The prepared new operation does not cancel or repair it.
- **Mutable governance:** repeat identity, owner/roles, nonce/owners/threshold, readiness/dependency and conflicting-operation checks before real scheduling/execution. Full Safe/Timelock pending inventory **NOT RUN**. Pinned reads do not prove future state.
- Actual GUI import, off-chain proposal/signature inventory and independent Safe identity certification **NOT VERIFIED / NOT RUN**. Local owner impersonation and approvedHash signatures are strictly simulation mechanism evidence, not human approval.
- Full CI, formal proofs, upgrade/migration pipeline **NOT RUN**. No source, storage layout or implementation is changed; targeted deployed-path validation is appropriate for this parameter preparation. Cross-chain and upgrade verification are N/A to these calls.
- No production modifications, signing, service submission, public state writes, deployment, commit or push performed by this reviewer.

A final acceptance and human execution decision remain separate. This C PASS applies only to the frozen unsigned package and stated tested mechanism, and must not be presented as A final approval or a deployed change.

CLEAR：不建议。父任务仍需汇总最终交付文件和验收边界；无需再审已撤回的取消方案。
