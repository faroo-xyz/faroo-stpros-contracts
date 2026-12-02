# stPROS SLP V2 Upgrade and APR Reduction

Date: 2026-12-02

Network: Pharos Pacific Mainnet (chain ID 1672)

Audited implementation commit:
490b1d304ad195d1f079d4d1c1f99a71056ca8a8

## Implementations

- SlpPharosProxy: 0xc02003b4168fa33eae03b9867dd5756596c9f766
- SlpPharosRewardsVault: 0x51aed543997dc8211b513a0e765f3a5eb2fe412f

Both deployments were finalized and independently verified.

## Governance

One atomic Timelock batch contains:

1. Upgrade SLP0 and execute migrateV2.
2. Upgrade SLP1 and execute migrateV2.
3. Upgrade RewardsVault and execute migrateV2.
4. Set Oracle maxAprPpm to 300000 (30%).

The exact-address fork rehearsal passed, including atomic rollback.

Safe transaction nonce: 34

Safe transaction hash:
0x31d063153659712c4ea686dcd1766efc464773560abc32f9b4a1e912776af8dd

Timelock operation ID:
0x4f9d294c33421c804547bdc6d0161149ac15df9a1b16a030460618690fa70207

## Status at archival checkpoint

Implementations deployed. Safe proposal submitted.

At the verified post-submission block 24597115, the Safe
transaction remained unexecuted and the Timelock operation
was not scheduled. All three proxies remained on V1.

Production execution remains subject to the release gates,
reward reconciliation and operational readiness checks.
