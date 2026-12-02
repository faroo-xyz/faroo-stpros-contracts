# Pharos Atlantic testnet: stPROS core-only V4

Executed on 2026-10-28, chainId **688689**, at block **31,979,350**. Only Oracle, StPROS, BridgeVault and SlpDistributor were upgraded. Existing proxy addresses are unchanged. This is a testnet core-only release; YieldVaultFactory, the beacon and all 15 YieldVaults retain their legacy implementations.

| File | Content |
|---|---|
| `addresses.json` | Core proxies, V4 implementations, runtime hashes, E1 governance, Timelock and excluded legacy Factory/beacon identities |
| `V4_CoreUpgradeReceipt.json` | Five deployments, handoff, schedule, atomic execute, before/after state and protected artifact binding |
| `verification.json` | Unmodified independent SECURITY VERIFICATION summary: 122/122 bounded assertions, current pin and canonical transaction identities |

Upgrade transaction: `0x8ac7dea59b4675b23f5d2368dfd934d4f6d38f0769ea86f559925b0469b0a8ee`; gas 363,374. Operation `0x0b3b825058ec5c497d01e87ce73cb0f505a813ede911308010011a23b3a3148b` is Done. E1 scheduled and executed through Timelock `0x2e1378a9a3e4fa1cd8d9f28195282fc137b79a3b`, delay 300 seconds; observed elapsed time 401 seconds.

The owner expressly approved this testnet-only simplified procedure. E1 is proposer, executor, canceller and guardian; Timelock is self-admin. Shared ProxyAdmin owner moved to the Timelock, which consequently also controls the legacy Factory proxy's upgrade authority. Factory own owner, implementation, beacon and Vault roles were not migrated. This is not the mainnet Safe policy and did not add a deployment/signing route to production tooling. The owner ran Foundry externally; no secrets were recorded.

Oracle APR cap is **300,000 ppm (30%)** and report interval **3,600 seconds**; migration reset lastUpdateAt. Historical non-1:1 pool, commission (100,000 ppm), reporter, absolute cap, keeper and SLP destinations are unchanged. StPROS waiting period remains **0**. Supply and Q/C are preserved across execution. V4 ABIs are the protected current snapshots under `snapshots/abi/`; legacy top-level deployment JSON remains fixture input.

Independent verification used execution-before block 31,979,349, execution block 31,979,350 and fresh fixed block 31,979,721 (hash in the JSON records). It bound all eight real transactions and five runtime bytecodes to the prepared artifacts, which also bind to `tools/ci/r4-reference.json`. Source baseline was main `5a94197ec0e670588fba01e530f63ff5f73c1012`; no Solidity/dependency/snapshot identity changed.

Full original evidence, the bounded read-only verifier and the owner scope amendment are archived in the sibling Research repository under `architecture-hardening/stpros-testnet-v4-readiness-20261028/`. Production builds and tooling do not depend on that repository. This record does not claim an external audit, full historical holder/ticket/queue proof, exhaustive role history, whole-protocol V4 or live post-upgrade business-operation testing.

All historical `deployments/testnet/*.json` and snapshots remain unchanged.
