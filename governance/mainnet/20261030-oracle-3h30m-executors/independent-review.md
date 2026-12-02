# C delta review — 3h30m interval with unchanged six executors

**PASS — SECURITY VERIFICATION, frozen unsigned preparation scope.** No remaining payload finding. This is not A final acceptance, human approval, Safe identity certification or broadcast authorization. C reviewer: assigned GPT-6 Astra / High.

Production HEAD `5c80f4e6031f454a1bec7cf1035e0a81474ca87f`; no reviewer production mutations. Pharos1672 pin21682766, hash `0x3fae9177762918b25a848b6bf94cab99ac1ec01070831fe09a045cdd204cd8ed`, timestamp1793368178.

| Frozen file | SHA-256 |
|---|---|
| 01-schedule-3h30m-executors-nonce27.safe.json | e23ba56f9c1b40e1d04f4f5600703cd3d64c8c86473822c22b74732f35b55554 |
| 02-execute-3h30m-executors-after-delay.safe.json | 74a721e7a71fe9ef5e493f3209145649f8eea6672434c1ca9b12d2224b982e92 |
| decoded-plan.json | 9b8d4513f145e7ac6410779bb46aaaa6bb2c56f7f0a0b8070dff3cf990560ffc |

New operation `0x33d699354ffe47d8bc3303830cdd52443455550a0505eb8cc5692d3147ac71e9`; unchanged predecessor `0x9c45c71554143b7315cb799d817449fcd09f666a0f05f8dea23bee15435c84a9`. Independent governance delay remains86400 seconds. Expected Safe schedule27 → original execute28 → combined execute29, assuming no intervening transaction.

## READ / delta verified

Compared with the prior reviewed4h package: the only business-calldata change is Oracle.setUpdateLimits second argument **14400→12600**, i.e.3h30m. The cap remains80000e18. Six executor grant call objects, including each target,value,role and recipient, are byte-identical. Recipient order/set,predecessor,delay,contract identities,original execute calldata and expected nonce sequence are unchanged. Fresh salt and operation ID are distinct. No cancellation,APR setter or additional privileges introduced.

Independently checked source and prior package fingerprints against the archived prior review. Read final README and design amendment. Two documentation errors from text replacement were found and corrected by the parent: mistaken23h30m governance delay and relabeling historical4h operations as3h30m. **FIXED VERIFIED**; current docs retain24h governance delay and identify old4h packages accurately. Frozen Safe bytes were unaffected.

## RUN — independent current reads and decoding

`check.py` manually decoded fresh scheduleBatch/executeBatch arrays, verified seven calls,12600/80000e18,zero values,matching salt,unchanged predecessor/delay,and recomputed the operation hash. It compared all six grant calls against the prior frozen package and verified source fingerprints. Evidence: independent-check.json,check.log,independent-reads.json.

Separate direct public reads through clean curl to https://rpc.pharos.xyz verified at the pin: nonce27,threshold3,same actual five owners; original50% operation pending at1793430882; previous4h-only operation,previous4h-combined operation and new operation all Unset; current APR300000,interval72000,cap80000e18; Oracle owner=Timelock; minDelay86400; GOV proposer/executor/canceller; executor admin role=DEFAULT_ADMIN_ROLE; Timelock holds admin,GOV does not; zero-address executor false. All six unchanged recipients still have no executor/admin/proposer/canceller roles and empty code at the pin.

Oracle implementation storage slot and Oracle/Timelock/Safe runtime hashes match the prior reviewed identities. Oracle/Timelock code also match production V4 records. This does not claim an independent approved Safe identity or a full role-membership census.

## RUN — two selected delta fork tests

Own export `/private/tmp/faroo-native-20261030T135215334572Z`; own CIndependent3h30m.t.sol,cache/out/fork.log. Only the read-only bridge transport is shared.

```sh
tools/verify/run.sh /private/tmp/faroo-native-20261030T135215334572Z FOUNDRY_SRC=review-src FOUNDRY_TEST=review-test forge test --match-contract CIndependent3h30m --match-test 'test_actualSafeBootstrapOnlyAtReadyPreservesAccounting|test_exactSevenCallsRoleRecipientSetAndOperationHash' --fork-url http://127.0.0.1:61481 --fork-block-number 21682766 --threads 1 -vv
```

**2 passed,0 failed,0 skipped**,157.02s. Only these two tests were selected; no full5-test rerun claimed.

- Actual deployed Safe27 schedules; original Safe28 executes at original Ready; combined executes via existing GOV Safe29 only after its own delay. Proposed recipients cannot self-bootstrap. Final interval12600,APR500000,six executor grants present,prior GOV/CAN/admin authorities and closed open-role preserved. Pool assets/shares,lastUpdateAt,commission rate/account,owner,cap and relevant native balances unchanged. Replay rejected.
- Independent Solidity reconstruction proves exactly seven calls,12600 first setter,same six role grants,correct predecessor/delay,and exact execute bytes/new operation hash.

These are local owner-impersonation/approveHash/v=1 mechanism tests, not real signatures. The test Safe gas/refund envelope is all zero; nonce rollback claims are limited to that envelope.

## CARRIED WITH JUSTIFICATION — prior independent role/rollback evidence

Carry the three unchanged scenarios from `/Volumes/project/workspace/faroo-contracts-reserch/architecture-hardening/oracle-4h-executors-20261030/independent-review/`: each named executor's general Ready-operation execution and direct schedule/cancel/admin rejection; exact-batch rollback when self-admin is removed by another approved local action; predecessor enforcement. That prior independent run completed5/5; its two main/hash scenarios were rerun for this delta above.

Verified prior harness SHA-256 `5389b42c9fea8412a098bc49455d358a025ba87e4f76731f8cb547906f8e361e`; prior fork.log SHA-256 `76451ecc9e9b5505d220809ad16df9d86611ed9e24dd0d039ec4d01bca80b965`.

Inheritance is valid because all six grant bytes/targets/values/recipient identities,role-admin and baseline role conditions,predecessor and86400 delay are unchanged; Oracle,Timelock and AccessControl sources and deployed runtime identities are unchanged.12600 remains above Oracle's3600-second floor and changes no control flow or external-call order. The fresh exact-byte and real bootstrap tests cover the modified setter,salt and operation identity. Fingerprints.json binds the current evidence; the prior full review retains the detailed scope.

## Remaining limits

- Grant scope remains all eligible Timelock operations,not Oracle-only. Recipients are fixed snapshots,not dynamically synchronized with Safe owners. New recipients cannot execute this grant before bootstrap; existing GOV executes it. Authorization and interval take effect only at final successful execute,not schedule/signing.
- 12600 is a minimum elapsed interval,not a guarantee that the entire RewardsVault balance can be reported every3h30m. Existing APR,amount cap,commission,paused-state and external-call requirements remain. Setter does not reset lastUpdateAt or report rewards.
- Independent actual Reward.notifyOracle12599/12600 boundary execution **NOT RUN in this C delta**; no claim of borrowing a pending parent test. This C run validates the final12600 setter/decode and actual governance path. Full CI/formal/upgrade pipelines **NOT RUN**; no code or storage upgrade proposed.
- GUI import,complete Safe/Timelock queue,full historical role census and independently approved Safe identity **NOT VERIFIED**. Refresh current nonce,owners/roles/identities,state and conflicts before real use. Builder JSON does not lock nonce/SafeTxHash; old competing signatures are not invalidated merely by creating this package. Use this fresh package instead of old4h versions.
- No real signing,service submission,broadcast,deployment,commit,push or production mutation by this reviewer. A final acceptance and human execution approval remain separate.

CLEAR：不建议。父任务需汇总交付；本次C差异验证已完成，不需追加重复测试。
