// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.28;

import {Arrays} from "@openzeppelin/contracts/utils/Arrays.sol";
import {Vm} from "forge-std/Vm.sol";
import {Test} from "forge-std/Test.sol";
import {StdStorage, stdStorage} from "forge-std/StdStorage.sol";
import {IStaking} from "../contracts/interfaces/pharos/IStaking.sol";
import {SlpPharosProxy} from "../contracts/pharos/SlpPharosProxy.sol";
import {SlpPharosRewardsVault} from "../contracts/pharos/SlpPharosRewardsVault.sol";

interface ISlpProxyAdmin {
    function owner() external view returns (address);
    function transferOwnership(address owner_) external;
    function upgradeAndCall(address proxy, address implementation, bytes calldata data) external payable;
}

interface ISlpTimelock {
    function getMinDelay() external view returns (uint256);
    function hasRole(bytes32 role, address account) external view returns (bool);
    function hashOperationBatch(address[] calldata, uint256[] calldata, bytes[] calldata, bytes32, bytes32)
        external pure returns (bytes32);
    function scheduleBatch(address[] calldata, uint256[] calldata, bytes[] calldata, bytes32, bytes32, uint256) external;
    function executeBatch(address[] calldata, uint256[] calldata, bytes[] calldata, bytes32, bytes32) external payable;
    function isOperationReady(bytes32 id) external view returns (bool);
    function isOperationDone(bytes32 id) external view returns (bool);
}

interface ISlpAccess {
    function getRoleMembers(bytes32 role) external view returns (address[] memory);
    function hasRole(bytes32 role, address account) external view returns (bool);
    function paused() external view returns (bool);
    function pause() external;
    function unpause() external;
}

interface ISlpOracleForkView {
    function poolInfo(address token) external view returns (uint256, uint256);
    function lastUpdateAt(address token) external view returns (uint256);
    function updateInterval() external view returns (uint256);
}

interface IWithdrawalConfig {
    function getConfig(string calldata key) external view returns (string memory);
    function setConfig(string[] calldata keys, string[] calldata values) external;
}

interface ISupplyView {
    function totalSupply() external view returns (uint256);
}

interface IStakingV5ForkView {
    function cfg() external view returns (IWithdrawalConfig);
    function DEFAULT_WITHDRAW_WINDOW() external view returns (uint256);
    function getUserActiveWithdrawalPoolsV5(address user, uint256 cursor, uint256 limit)
        external view returns (bytes32[] memory, uint256 nextCursor, uint256 total);
    function currentEpoch() external view returns (uint256);
    function getActiveWithdrawalRequestIdsV5(bytes32 pool, address delegator) external view returns (uint256[] memory);
    function getWithdrawalRequestV5(bytes32 pool, address delegator, uint256 requestId)
        external view returns (uint256 amount, uint256 principal, uint256 reward, uint256 unlockEpoch, bool active);
}

contract SlpMigrationMainnetTest is Test {
    using stdStorage for StdStorage;

    SlpPharosProxy private constant SLP0 = SlpPharosProxy(payable(0xEC1d6163e05B3F5D0FB8F354881F6c8B793ad612));
    SlpPharosProxy private constant SLP1 = SlpPharosProxy(payable(0xc53D2c9DD1e488E23Ff77E219Ca68d8138F90C2C));
    SlpPharosRewardsVault private constant VAULT =
        SlpPharosRewardsVault(payable(0xd0C44d3079e97fF285dd7A3e4E0246320a9487e5));
    ISlpProxyAdmin private constant PROXY_ADMIN = ISlpProxyAdmin(0x480eB384681777Bf21e72B8C8538987c2801B4B7);
    ISlpTimelock private constant TIMELOCK = ISlpTimelock(address(bytes20(hex"c30db0543412c6881a543390d2c21fbbff42805b")));
    address private constant GOVERNANCE_SAFE = address(bytes20(hex"3658e00f5ddb9fa0c7e9820e8d16c3c17eab73ca"));
    address private constant EXECUTOR = address(bytes20(hex"8ce84e9fa0101d317d8956d73610ad3e0e219d41"));
    address private constant GUARDIAN = address(bytes20(hex"a046988889871c6c7abc69e63cccf9adb3e57ef5"));
    address private constant KEEPER = address(bytes20(hex"8736e68f37c1156e09445ac2d395a139e58fcab4"));
    address private constant DISTRIBUTOR = address(bytes20(hex"f772b375f93650f798bf724ce7a9a45c9e7a579f"));
    bytes32 private constant IMPLEMENTATION = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
    bytes32 private constant ADMIN = bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1);
    bytes32 private constant INITIALIZABLE = 0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00;
    uint256 private constant PROXY_STORAGE = 0xa0268512d1ad72d0bd2136fed798eeda2422eb8b727c15d33589fbbf5c9a8d00;
    uint256 private constant VAULT_STORAGE = 0xc9caa5aa7f245639b6131404c98b95a2e02b9e6b8426ecc4b7343ca4bf5dd200;
    bytes32 private constant WHITELIST = keccak256("WHITELIST_ROLE");
    bytes32 private constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");
    bytes32 private constant MATURE_POOL = 0x457c892f0977105cd2dc90bebecda39a9fc3a0f3093f73d05cce2723e4aaef14;
    uint256 private constant MATURE_PRINCIPAL = 56_632_430_307_417_863_359_282;
    bytes32 private constant PARTIAL_POOL = 0xaecb1e6d44e8921b5b9b8e04f95d5a78776ee76d2eb7404fb002ab7fed86bedc;
    bytes32 private constant SLP1_POOL = 0x64a770630ef68f843ea2f13a08e6c3121ff07f11b443da779eee824d6f3248fc;
    uint256 private constant PARTIAL_STAKE = 57_834_371_502_267_923_735_754;
    IStaking private constant STAKING = IStaking(0x4100000000000000000000000000000000000000);
    IStakingV5ForkView private constant V5 = IStakingV5ForkView(address(STAKING));

    bytes32 private constant QUEUED = keccak256("WithdrawalQueuedV5(address,bytes32,uint256,uint256,uint256,uint256,uint256,uint256)");
    ISupplyView private constant STPROS = ISupplyView(address(bytes20(hex"6b0a44c64190279f7034b77c13a566e914fe5ec4")));

    uint256 private constant LEGACY_PIN = 21_482_739;

    struct Batch {
        address[] targets;
        uint256[] values;
        bytes[] calls;
        bytes32 salt;
    }

    address private slpCandidate;
    address private vaultCandidate;

    function setUp() public {
        assertEq(block.chainid, 1672);
        assertEq(block.number, vm.envUint("SLP_C05_FORK_BLOCK"));
        assertEq(address(STAKING).codehash, 0xa556a9adc47326095f40ba388c70d3533ac9f422f83fcebebc067c72df73aecf);
        slpCandidate = _deploy("SLP_C05_PROXY_CREATION", "SLP_C05_PROXY_RUNTIME");
        vaultCandidate = _deploy("SLP_C05_VAULT_CREATION", "SLP_C05_VAULT_RUNTIME");
        if (block.number == LEGACY_PIN) {
            assertEq(STAKING.getImplAddress(), address(bytes20(hex"874e39d44a2b3da5697decd9d44a2416ad8004d5")));
            assertEq(STAKING.getImplAddress().codehash, 0x92dbbfa47c0b9d34fc536bdc7413bf51bb685dafb443545d5ef2c87a199a6621);
            assertEq(PROXY_ADMIN.owner(), GOVERNANCE_SAFE);
            assertTrue(TIMELOCK.hasRole(keccak256("EXECUTOR_ROLE"), GOVERNANCE_SAFE));
            for (uint256 i; i < 3; ++i) {
                address proxy = _proxies()[i];
                assertEq(vm.load(proxy, ADMIN), _word(address(PROXY_ADMIN)));
                address impl = address(uint160(uint256(vm.load(proxy, IMPLEMENTATION))));
                assertEq(impl.codehash, i == 2 ? bytes32(0x08c89ff66bb36f6ca361f89c06a45cbd79b480e5c5201b3cc93a4833318c50eb)
                                               : bytes32(0x48686658ca6bf1f01e3f47ddadc34c1531b4104c2c5ed12ca785fcf235fc0aa3));
                assertEq(vm.load(proxy, INITIALIZABLE), bytes32(uint256(1)));
            }
            _assertRewardCountersReconciled();
            return;
        }
        assertEq(STAKING.getImplAddress(), address(bytes20(hex"9c6791f6dc5ba11a3919d72b496ed059e4f81cf4")));
        assertEq(STAKING.getImplAddress().codehash, 0x8f807b31ca48defccd344366937d21f3bd111dff67ac2d072367e4c5dc8e4d00);
        assertEq(PROXY_ADMIN.owner(), address(TIMELOCK));
        assertTrue(TIMELOCK.hasRole(keccak256("PROPOSER_ROLE"), GOVERNANCE_SAFE));
        assertTrue(TIMELOCK.hasRole(keccak256("EXECUTOR_ROLE"), EXECUTOR));
        assertEq(TIMELOCK.getMinDelay(), 1 days);
        for (uint256 i; i < 3; ++i) {
            address proxy = _proxies()[i];
            assertEq(vm.load(proxy, ADMIN), _word(address(PROXY_ADMIN)));
            assertEq(vm.load(proxy, INITIALIZABLE), bytes32(uint256(1)));
            assertEq(ISlpAccess(proxy).getRoleMembers(0).length, 1);
            assertTrue(ISlpAccess(proxy).hasRole(0, address(TIMELOCK)));
            assertEq(ISlpAccess(proxy).getRoleMembers(WHITELIST).length, 1);
            assertTrue(ISlpAccess(proxy).hasRole(WHITELIST, KEEPER));
            assertEq(ISlpAccess(proxy).getRoleMembers(GUARDIAN_ROLE).length, 0);
        }
        if (block.number != 23_913_556) _assertRewardCountersReconciled();
    }

    function test_FullBatchPreservesStateAndConfiguresPauseAndSources() public {
        assertEq(block.number, 23_906_422);
        assertEq(address(VAULT).balance, 0);
        assertEq(address(SLP0).balance, 900_477_898_680_448_494_054);
        Batch memory batch = _upgradeBatch(GUARDIAN);
        bytes32 id = _schedule(batch);
        _queueExitedPool(PARTIAL_POOL);
        _queueExitedPool(MATURE_POOL);
        bytes32 historical = _historicalState();
        _execute(batch);
        assertTrue(TIMELOCK.isOperationDone(id));
        assertEq(_historicalState(), historical);
        _assertMigrated();

        address[3] memory proxies = _proxies();
        for (uint256 i; i < proxies.length; ++i) {
            ISlpAccess access = ISlpAccess(proxies[i]);
            vm.prank(GUARDIAN);
            access.pause();
            assertTrue(access.paused());
            vm.prank(GUARDIAN);
            vm.expectRevert(abi.encodeWithSignature("AccessControlUnauthorizedAccount(address,bytes32)", GUARDIAN, 0));
            access.unpause();
            vm.prank(KEEPER);
            vm.expectRevert(abi.encodeWithSignature("AccessControlUnauthorizedAccount(address,bytes32)", KEEPER, 0));
            access.unpause();
            batch.targets[i] = proxies[i];
            batch.calls[i] = abi.encodeCall(access.unpause, ());
        }
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
        SLP0.transferBack(0);
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosRewardsVault.EnforcedPause.selector);
        VAULT.notifyOracle();
        batch.salt = keccak256("C05 recovery");
        id = _schedule(batch);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationDone(id));
        _assertMigrated();

        // Reconciled historical SLP cash confers no forwarding allowance.
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        SLP0.transferToRewardsVault(1);
        bytes32 pool = SLP0.registeredPools()[0];
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.DirectCompoundingDisabled.selector, pool));
        SLP0.compoundRewards(pool);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSignature("AccessControlUnauthorizedAccount(address,bytes32)", KEEPER, 0));
        SLP0.unregisterPoolId(pool);

        // Exercise the configured source allowlist with two explicit, local test deposits.
        _depositFrom(SLP0, 2);
        _depositFrom(SLP1, 3);
        vm.deal(KEEPER, 1);
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosRewardsVault.UnauthorizedRewardSource.selector);
        VAULT.depositRewards{value: 1}();
        assertEq(VAULT.pendingReportableRewards(), 5);
        ISlpOracleForkView oracle = ISlpOracleForkView(VAULT.getVTokenOracle());
        (uint256 tokens,) = oracle.poolInfo(VAULT.getWPROS());
        uint256 cash = address(SLP0).balance;
        vm.prank(KEEPER);
        VAULT.notifyOracle(2);
        assertEq(VAULT.pendingReportableRewards(), 3);
        (uint256 afterReport,) = oracle.poolInfo(VAULT.getWPROS());
        assertEq(afterReport, tokens + 2);
        assertEq(address(SLP0).balance, cash + 2);
        vm.warp(oracle.lastUpdateAt(VAULT.getWPROS()) + oracle.updateInterval());
        vm.prank(KEEPER);
        VAULT.notifyOracle();
        assertEq(VAULT.pendingReportableRewards(), 0);
        (afterReport,) = oracle.poolInfo(VAULT.getWPROS());
        assertEq(afterReport, tokens + 5);
        assertEq(address(SLP0).balance, cash + 5);
    }

    function test_ThirdMigrationFailureRollsBackAllThreeProxies() public {
        assertEq(block.number, 23_906_422);
        Batch memory batch = _upgradeBatch(address(0));
        bytes32 id = _schedule(batch);
        _queueExitedPool(PARTIAL_POOL);
        _queueExitedPool(MATURE_POOL);
        bytes32 historical = _historicalState();
        bytes32 migrationState = _migrationState();
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationReady(id));
        assertFalse(TIMELOCK.isOperationDone(id));
        assertEq(_migrationState(), migrationState);
        assertEq(_historicalState(), historical);
    }

    function _queueExitedPool(bytes32 pool) private returns (uint256 unlock) {
        assertGt(STAKING.getDelegator(pool, address(SLP0)).stake, 0);
        assertEq(_ids(SLP0, pool).length, 0);
        vm.prank(KEEPER);
        SLP0.unbond(pool);
        assertEq(STAKING.getDelegator(pool, address(SLP0)).stake, 0);
        uint256[] memory ids = _ids(SLP0, pool);
        assertEq(ids.length, 1);
        (,,, unlock,) = V5.getWithdrawalRequestV5(pool, address(SLP0), ids[0]);
    }

    function test_ExitedPoolClaimChangesNativeSnapshot() public {
        assertEq(block.number, 23_906_422);
        _queueExitedPool(MATURE_POOL);
        uint256 unlock = _queueExitedPool(PARTIAL_POOL);
        (bytes32[] memory secondPage, uint256 next, uint256 total) =
            V5.getUserActiveWithdrawalPoolsV5(address(SLP0), 1, 1);
        assertEq(next, total);
        assertEq(secondPage.length, 1);
        assertEq(secondPage[0], PARTIAL_POOL);
        _setNativeEpoch(unlock);
        bytes32 beforeClaim = _nativePosition(STAKING, address(SLP0));
        vm.prank(KEEPER);
        SLP0.claim(PARTIAL_POOL);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        assertNotEq(_nativePosition(STAKING, address(SLP0)), beforeClaim);
    }

    function test_LegacyRequestPreservedAcrossMigrationAndRollback() public {
        assertEq(block.number, LEGACY_PIN);
        vm.prank(KEEPER);
        SLP0.unbond(PARTIAL_POOL);
        IStaking.PendingUndelegation[] memory pending = STAKING.getUserPendingUndelegations(address(SLP0));
        assertEq(pending.length, 1);
        assertEq(pending[0].poolId, PARTIAL_POOL);
        assertEq(pending[0].delegator, address(SLP0));
        assertGt(pending[0].principalAmount, 0);
        assertFalse(pending[0].processed);

        // At the pre-V5 pin the Safe still owned ProxyAdmin. Rehearse its handover on this fork.
        vm.prank(GOVERNANCE_SAFE);
        PROXY_ADMIN.transferOwnership(address(TIMELOCK));
        assertEq(PROXY_ADMIN.owner(), address(TIMELOCK));
        bytes32 historical = _legacyWithdrawalsHash();
        bytes32 migrations = _migrationState();
        Batch memory invalid = _upgradeBatch(address(0));
        bytes32 id = _schedule(invalid);
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        _execute(invalid);
        assertTrue(TIMELOCK.isOperationReady(id));
        assertEq(_migrationState(), migrations);
        assertEq(_legacyWithdrawalsHash(), historical);

        Batch memory valid = _upgradeBatch(GUARDIAN);
        id = _schedule(valid);
        _execute(valid);
        assertTrue(TIMELOCK.isOperationDone(id));
        _assertMigrated();
        assertEq(_legacyWithdrawalsHash(), historical);
    }

    function _legacyWithdrawalsHash() private view returns (bytes32) {
        return keccak256(abi.encode(
            STAKING.getUserPendingUndelegations(address(SLP0)),
            STAKING.getUserPendingUndelegations(address(SLP1))
        ));
    }

    function test_MatureHistoricalWithdrawalAfterFullBatch() public {
        assertEq(block.number, 23_528_095);
        IStaking staking = SLP0.STAKING();
        assertEq(staking.getDelegator(MATURE_POOL, address(SLP0)).pendingWithdrawStake, MATURE_PRINCIPAL);
        Batch memory batch = _upgradeBatch(GUARDIAN);
        _schedule(batch);
        bytes32 historical = _historicalState();
        uint256 vaultCash = address(VAULT).balance;
        assertGt(vaultCash, 0);
        _execute(batch);
        assertEq(_historicalState(), historical);
        _assertMigrated();
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        VAULT.notifyOracle();
        assertEq(address(VAULT).balance, vaultCash);

        uint256 cash = address(SLP0).balance;
        uint256 claimed = SLP0.totalRewardClaimed();
        vm.expectEmit(true, true, false, true, address(SLP0));
        emit SlpPharosProxy.Claimed(KEEPER, MATURE_POOL, MATURE_PRINCIPAL);
        vm.prank(KEEPER);
        SLP0.claim(MATURE_POOL);
        assertEq(address(SLP0).balance - cash, MATURE_PRINCIPAL);
        assertEq(staking.getDelegator(MATURE_POOL, address(SLP0)).pendingWithdrawStake, 0);
        assertEq(SLP0.totalRewardClaimed(), claimed);
        assertEq(VAULT.pendingReportableRewards(), 0);
    }

    function test_C09_AmountBoundariesAfterUpgrade() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        assertEq(STAKING.getDelegator(PARTIAL_POOL, address(SLP0)).stake, PARTIAL_STAKE);
        uint256 beforeUnbonded = SLP0.totalUnbonded();

        _expectPartialRevert(0, "Withdrawal amount must be greater than zero");
        _expectPartialRevert(PARTIAL_STAKE + 1, "Insufficient stake");
        _expectPartialRevert(PARTIAL_STAKE - 1 ether + 1, "Must withdraw all or maintain minDelegatorStake");
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded);

        uint256 snapshot = vm.snapshotState();
        _queueChecked(1, false);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + 1);
        assertEq(STAKING.getDelegator(PARTIAL_POOL, address(SLP0)).stake, PARTIAL_STAKE - 1);
        assertTrue(vm.revertToStateAndDelete(snapshot));

        snapshot = vm.snapshotState();
        vm.prank(KEEPER);
        SLP0.unbond(PARTIAL_POOL, PARTIAL_STAKE - 1 ether);
        assertEq(STAKING.getDelegator(PARTIAL_POOL, address(SLP0)).stake, 1 ether);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + PARTIAL_STAKE - 1 ether);
        assertTrue(vm.revertToStateAndDelete(snapshot));

        vm.prank(KEEPER);
        SLP0.unbond(PARTIAL_POOL, PARTIAL_STAKE);
        assertEq(STAKING.getDelegator(PARTIAL_POOL, address(SLP0)).stake, 0);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + PARTIAL_STAKE);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 1);
    }

    function test_C09_RewardIncludedInNativeQueueWithoutRecognizingRevenue() public {
        assertEq(block.number, 22_640_026);
        _upgradeCandidate();
        uint256 amount = PARTIAL_STAKE / 2;
        uint256 expectedReward = 7_559_973_449_133_875_252;
        uint256 queued = amount + expectedReward;
        assertEq(STAKING.getDelegatorReward(PARTIAL_POOL, address(SLP0)), expectedReward * 2 + 1);
        uint256 beforeUnbonded = SLP0.totalUnbonded();
        bytes32 rewardState = _rewardState();

        uint256 expectedUnlock = _queueChecked(amount, false);

        uint256[] memory ids = _ids(SLP0, PARTIAL_POOL);
        assertEq(ids.length, 1);
        (uint256 actual, uint256 principal, uint256 reward, uint256 epoch, bool active) =
            V5.getWithdrawalRequestV5(PARTIAL_POOL, address(SLP0), ids[0]);
        assertEq(actual, queued);
        assertEq(principal, amount);
        assertEq(reward, expectedReward);
        assertEq(epoch, expectedUnlock);
        assertTrue(active);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + queued);
        _setNativeEpoch(epoch - 1);
        _expectNoClaim(PARTIAL_POOL);
        _setNativeEpoch(epoch);
        uint256 cash = address(SLP0).balance;
        vm.prank(KEEPER);
        SLP0.claim(PARTIAL_POOL);
        // A regular EVM fork observes the principal transfer, independently of node minting.
        assertEq(address(SLP0).balance - cash, principal);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + queued);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        assertEq(_rewardState(), rewardState);
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        SLP0.transferToRewardsVault(1);
    }

    function test_C09_PendingActivationAndCrossPoolRollback() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        bytes32[] memory pools = new bytes32[](2);
        pools[0] = PARTIAL_POOL;
        pools[1] = MATURE_POOL;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 2 ether;
        amounts[1] = 1 ether;

        vm.prank(KEEPER);
        SLP0.bond(MATURE_POOL, 1 ether);
        assertEq(STAKING.getDelegator(MATURE_POOL, address(SLP0)).pendingStake, 1 ether);
        uint256 beforeUnbonded = SLP0.totalUnbonded();
        vm.prank(KEEPER);
        vm.expectRevert(bytes("delegator has pending stake, not allowed to undelegate"));
        SLP0.batchUnbond(pools, amounts);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        assertEq(_ids(SLP0, MATURE_POOL).length, 0);
        assertEq(STAKING.getDelegator(PARTIAL_POOL, address(SLP0)).stake, PARTIAL_STAKE);
        assertEq(STAKING.getDelegator(MATURE_POOL, address(SLP0)).pendingStake, 1 ether);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded);
    }

    function test_C09_MixedMaturityWithPartialAndFullExits() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        bytes32 rewardState = _rewardState();
        uint256 beforeUnbonded = SLP0.totalUnbonded();
        uint256 cash = address(SLP0).balance;

        uint256 first = _queueChecked(100 ether, false);
        _expectNoClaim(PARTIAL_POOL);
        _setNativeEpoch(V5.currentEpoch() + 1);

        uint256 second = _queueChecked(200 ether, false);
        assertEq(second, first + 1);
        assertEq(_queueChecked(PARTIAL_STAKE - 300 ether, true), second);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 3);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + PARTIAL_STAKE);

        _setNativeEpoch(first);
        bytes32[] memory pools = new bytes32[](2);
        pools[0] = PARTIAL_POOL;
        pools[1] = MATURE_POOL;
        vm.prank(KEEPER);
        vm.expectRevert(bytes("No withdrawable stake"));
        SLP0.batchClaim(pools);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 3);
        assertEq(address(SLP0).balance, cash);

        vm.prank(KEEPER);
        SLP0.claim(PARTIAL_POOL);
        assertEq(address(SLP0).balance - cash, 100 ether);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 2);
        _expectNoClaim(PARTIAL_POOL);

        _setNativeEpoch(second);
        bytes32[] memory onePool = new bytes32[](1);
        onePool[0] = PARTIAL_POOL;
        vm.prank(KEEPER);
        SLP0.batchClaim(onePool);
        assertEq(address(SLP0).balance - cash, PARTIAL_STAKE);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        _expectNoClaim(PARTIAL_POOL);
        assertEq(_rewardState(), rewardState);
    }

    function test_C09_PriorUnlockSurvivesShorterConfiguredWindow() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        uint256 first = _queueChecked(100 ether, false);
        uint256 id = _ids(SLP0, PARTIAL_POOL)[0];
        bytes32 initial = _requestHash(V5, PARTIAL_POOL, address(SLP0), id);

        // Simulate a native configuration checkpoint on the local fork.
        IWithdrawalConfig config = V5.cfg();
        string[] memory keys = new string[](1);
        string[] memory values = new string[](1);
        keys[0] = "staking.delegation_withdraw_effective_epoch";
        values[0] = "1";
        vm.prank(address(STAKING));
        config.setConfig(keys, values);
        vm.roll(block.number + 1);
        assertEq(config.getConfig(keys[0]), "1");
        assertLt(V5.currentEpoch() + 1, first);
        assertEq(_queueChecked(200 ether, false), first);
        assertEq(_requestHash(V5, PARTIAL_POOL, address(SLP0), id), initial);
    }

    function test_C09_PauseGovernanceRecoveryAndRemovedPool() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        assertTrue(SLP0.isPoolIdRegistered(PARTIAL_POOL));
        _governSlp(abi.encodeCall(SLP0.unregisterPoolId, (PARTIAL_POOL)), "C09 remove pool");
        uint256 before0 = SLP0.totalUnbonded();
        uint256 before1 = SLP1.totalUnbonded();
        vm.prank(GUARDIAN);
        SLP0.pause();
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
        SLP0.unbond(PARTIAL_POOL, 1);
        vm.prank(KEEPER);
        vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
        SLP0.batchUnbond(new bytes32[](0), new uint256[](0));
        vm.prank(KEEPER);
        SLP1.unbond(SLP1_POOL, 1);
        assertEq(SLP0.totalUnbonded(), before0);
        assertEq(SLP1.totalUnbonded(), before1 + 1);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        assertEq(_ids(SLP1, SLP1_POOL).length, 1);

        _governSlp(abi.encodeCall(SLP0.unpause, ()), "C09 recover");
        vm.prank(KEEPER);
        SLP0.unbond(PARTIAL_POOL, 1);
        assertFalse(SLP0.isPoolIdRegistered(PARTIAL_POOL));
        assertEq(SLP0.totalUnbonded(), before0 + 1);
        assertEq(SLP1.totalUnbonded(), before1 + 1);
    }

    function test_C09_UnreconciledPinRejectsMigration() public {
        assertEq(block.number, 23_913_556);
        assertGt(SLP0.totalRewardClaimed(), SLP0.totalRewardTransferred());
        Batch memory batch = _upgradeBatch(GUARDIAN);
        bytes32 id = _schedule(batch);
        bytes32 state = _migrationState();
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationReady(id));
        assertEq(_migrationState(), state);
    }

    function test_C09_GasSingle() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        vm.prank(KEEPER);
        SLP0.unbond(PARTIAL_POOL, 100 ether);
        emit log_named_uint("C09 single partial gas", vm.lastCallGas().gasTotalUsed);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 1);
    }

    function test_C09_GasEightDistinctPools() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        (bytes32[] memory positions,,) = STAKING.getUserValidators(address(SLP0));
        bytes32[] memory pools = new bytes32[](8);
        uint256[] memory amounts = new uint256[](8);
        for (uint256 i; i < pools.length; ++i) {
            pools[i] = positions[i];
            amounts[i] = 1 ether;
        }
        uint256 beforeUnbonded = SLP0.totalUnbonded();
        vm.prank(KEEPER);
        SLP0.batchUnbond(pools, amounts);
        emit log_named_uint("C09 eight distinct pools gas", vm.lastCallGas().gasTotalUsed);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + 8 ether);
        for (uint256 i; i < pools.length; ++i) assertEq(_ids(SLP0, pools[i]).length, 1);
    }

    function test_C09_GasRepeatedPoolAndCapacity() public {
        assertEq(block.number, 23_913_556);
        _upgradeCandidate();
        bytes32[] memory pools = new bytes32[](8);
        uint256[] memory amounts = new uint256[](8);
        for (uint256 i; i < pools.length; ++i) {
            pools[i] = PARTIAL_POOL;
            amounts[i] = 1 ether;
        }
        uint256 beforeUnbonded = SLP0.totalUnbonded();
        uint256 unlock = _historicalUnlock();
        for (uint256 i; i < 8; ++i) {
            vm.prank(KEEPER);
            SLP0.batchUnbond(pools, amounts);
            if (i == 0) emit log_named_uint("C09 eight same-pool requests gas", vm.lastCallGas().gasTotalUsed);
        }
        _expectPartialRevert(1 ether, "Withdrawal queue is full");
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 64);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + 64 ether);

        _setNativeEpoch(unlock);
        _expectPartialRevert(1 ether, "Withdrawal queue is full");
        uint256 cash = address(SLP0).balance;
        bytes32 rewardState = _rewardState();
        vm.prank(KEEPER);
        SLP0.claim(PARTIAL_POOL);
        emit log_named_uint("C09 claim 64 mature requests gas", vm.lastCallGas().gasTotalUsed);
        assertEq(address(SLP0).balance - cash, 64 ether);
        assertEq(_ids(SLP0, PARTIAL_POOL).length, 0);
        _expectNoClaim(PARTIAL_POOL);
        assertEq(_rewardState(), rewardState);
    }

    function _upgradeCandidate() private {
        if (block.number == 23_913_556) _reconcileLegacyRewards();
        _assertRewardCountersReconciled();
        Batch memory batch = _upgradeBatch(GUARDIAN);
        bytes32 id = _schedule(batch);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationDone(id));
        _assertMigrated();
    }

    function _reconcileLegacyRewards() private {
        // Use the deployed legacy calls and actual fork cash to satisfy C05's migration gate.
        uint256 outstanding0 = SLP0.totalRewardClaimed() - SLP0.totalRewardTransferred();
        uint256 outstanding1 = SLP1.totalRewardClaimed() - SLP1.totalRewardTransferred();
        assertEq(outstanding0, 78_273_880_984_036_066_137);
        assertEq(outstanding1, 225_987_188_096_894_792_365);
        vm.prank(KEEPER);
        SLP0.transferToRewardsVault(outstanding0);
        vm.prank(KEEPER);
        SLP1.transferToRewardsVault(outstanding1);

        ISlpOracleForkView oracle = ISlpOracleForkView(VAULT.getVTokenOracle());
        uint256 readyAt = oracle.lastUpdateAt(VAULT.getWPROS()) + oracle.updateInterval();
        if (block.timestamp < readyAt) vm.warp(readyAt);
        vm.prank(KEEPER);
        VAULT.notifyOracle();
        assertEq(address(VAULT).balance, 0);
    }

    function _assertRewardCountersReconciled() private view {
        assertEq(SLP0.totalRewardClaimed(), SLP0.totalRewardTransferred());
        assertEq(SLP1.totalRewardClaimed(), SLP1.totalRewardTransferred());
    }

    function _governSlp(bytes memory data, string memory purpose) private {
        Batch memory batch = Batch(new address[](1), new uint256[](1), new bytes[](1), keccak256(bytes(purpose)));
        batch.targets[0] = address(SLP0);
        batch.calls[0] = data;
        bytes32 id = _schedule(batch);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationDone(id));
    }

    function _setNativeEpoch(uint256 epoch) private {
        // Controlled fork simulation. No validator transition or node-side settlement runs.
        stdstore.target(address(STAKING)).sig(V5.currentEpoch.selector).checked_write(epoch);
        assertEq(V5.currentEpoch(), epoch);
    }

    function _ids(SlpPharosProxy slp, bytes32 pool) private view returns (uint256[] memory) {
        return V5.getActiveWithdrawalRequestIdsV5(pool, address(slp));
    }

    // Historical runtime authenticated in setUp: E + configured window, floored by outstanding requests.
    function _historicalUnlock() private view returns (uint256 unlock) {
        string memory configured = V5.cfg().getConfig("staking.delegation_withdraw_effective_epoch");
        uint256 window = bytes(configured).length == 0 ? V5.DEFAULT_WITHDRAW_WINDOW() : vm.parseUint(configured);
        unlock = V5.currentEpoch() + window;
        uint256[] memory ids = _ids(SLP0, PARTIAL_POOL);
        for (uint256 i; i < ids.length; ++i) {
            (,,, uint256 prior, bool exists) = V5.getWithdrawalRequestV5(PARTIAL_POOL, address(SLP0), ids[i]);
            assertTrue(exists);
            if (prior > unlock) unlock = prior;
        }
    }

    function _queueChecked(uint256 stake, bool full) private returns (uint256 unlock) {
        uint256 expected = _historicalUnlock();
        uint256 trial = vm.snapshotState();
        vm.prank(address(SLP0));
        uint256 amount;
        if (full) (amount, unlock) = STAKING.undelegate(PARTIAL_POOL);
        else (amount, unlock) = STAKING.undelegatePartial(PARTIAL_POOL, stake);
        assertEq(unlock, expected);
        assertTrue(vm.revertToStateAndDelete(trial));

        uint256 beforeUnbonded = SLP0.totalUnbonded();
        vm.recordLogs();
        vm.expectEmit(true, true, true, true, address(SLP0));
        emit SlpPharosProxy.Unbonded(KEEPER, PARTIAL_POOL, amount, unlock);
        vm.prank(KEEPER);
        if (full) SLP0.unbond(PARTIAL_POOL);
        else SLP0.unbond(PARTIAL_POOL, stake);
        _checkNativeQueue(vm.getRecordedLogs(), stake, amount, unlock);
        assertEq(SLP0.totalUnbonded(), beforeUnbonded + amount);
    }

    function _checkNativeQueue(Vm.Log[] memory logs, uint256 stake, uint256 amount, uint256 unlock) private view {
        uint256 matches;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter != address(STAKING) || entry.topics[0] != QUEUED) continue;
            ++matches;
            assertEq(entry.topics.length, 4);
            assertEq(entry.topics[1], _word(address(SLP0)));
            assertEq(entry.topics[2], PARTIAL_POOL);
            (uint256 total, uint256 principal, uint256 reward, uint256 epoch, bool exists) =
                V5.getWithdrawalRequestV5(PARTIAL_POOL, address(SLP0), uint256(entry.topics[3]));
            assertTrue(exists);
            assertEq(total, amount);
            assertEq(total, principal + reward);
            assertEq(epoch, unlock);
            assertEq(entry.data, abi.encode(stake, amount, principal, reward, unlock));
        }
        assertEq(matches, 1);
    }

    function _expectPartialRevert(uint256 amount, string memory reason) private {
        vm.prank(KEEPER);
        vm.expectRevert(bytes(reason));
        SLP0.unbond(PARTIAL_POOL, amount);
    }

    function _expectNoClaim(bytes32 pool) private {
        vm.prank(KEEPER);
        vm.expectRevert(bytes("No withdrawable stake"));
        SLP0.claim(pool);
    }

    function _rewardState() private view returns (bytes32) {
        ISlpOracleForkView oracle = ISlpOracleForkView(VAULT.getVTokenOracle());
        (uint256 tokens, uint256 shares) = oracle.poolInfo(VAULT.getWPROS());
        return keccak256(abi.encode(
            tokens, shares, STPROS.totalSupply(), SLP0.totalRewardClaimed(), SLP0.totalRewardTransferred(),
            SLP1.totalRewardClaimed(), SLP1.totalRewardTransferred(), VAULT.pendingReportableRewards(),
            ISlpOracleForkView(VAULT.getVTokenOracle()).lastUpdateAt(VAULT.getWPROS())
        ));
    }

    function _assertMigrated() private view {
        address[3] memory proxies = _proxies();
        for (uint256 i; i < proxies.length; ++i) {
            address proxy = proxies[i];
            assertEq(vm.load(proxy, ADMIN), _word(address(PROXY_ADMIN)));
            assertEq(vm.load(proxy, IMPLEMENTATION), _word(i == 2 ? vaultCandidate : slpCandidate));
            assertEq(vm.load(proxy, INITIALIZABLE), bytes32(uint256(2)));
            assertEq(ISlpAccess(proxy).getRoleMembers(GUARDIAN_ROLE).length, 1);
            assertTrue(ISlpAccess(proxy).hasRole(GUARDIAN_ROLE, GUARDIAN));
            assertFalse(ISlpAccess(proxy).hasRole(0, address(PROXY_ADMIN)));
            assertFalse(ISlpAccess(proxy).paused());
        }
        assertEq(vm.load(address(SLP0), bytes32(PROXY_STORAGE + 8)), bytes32(0));
        assertEq(vm.load(address(SLP1), bytes32(PROXY_STORAGE + 8)), bytes32(0));
        assertEq(vm.load(address(VAULT), bytes32(VAULT_STORAGE + 3)), _word(address(SLP0)));
        assertEq(vm.load(address(VAULT), bytes32(VAULT_STORAGE + 4)), _word(address(SLP1)));
        assertEq(VAULT.pendingReportableRewards(), 0);
    }

    function _historicalState() private view returns (bytes32) {
        return keccak256(abi.encode(
            _position(SLP0), _position(SLP1), _roles(address(VAULT)), address(VAULT).balance,
            VAULT.getSlpPharosProxy(), VAULT.getVTokenOracle(), VAULT.getWPROS()
        ));
    }

    function _position(SlpPharosProxy slp) private view returns (bytes32) {
        address proxy = address(slp);
        return keccak256(abi.encode(
            _nativePosition(slp.STAKING(), proxy), proxy.balance, _roles(proxy), slp.registeredPools(),
            slp.getBridgeVault(), slp.getRewardsVault(), slp.totalBonded(), slp.totalUnbonded(),
            slp.totalRewardClaimed(), slp.totalRewardTransferred()
        ));
    }

    function _nativePosition(IStaking staking, address proxy) private view returns (bytes32 nativeState) {
        (bytes32[] memory pools, uint256[] memory stakes, uint256[] memory rewards) = staking.getUserValidators(proxy);
        nativeState = keccak256(abi.encode(pools, stakes, rewards, staking.getUserPendingUndelegations(proxy)));
        for (uint256 i; i < pools.length; ++i) {
            nativeState = keccak256(abi.encode(nativeState, staking.getDelegator(pools[i], proxy)));
        }
        IStakingV5ForkView query = IStakingV5ForkView(address(staking));
        bytes32[] memory exiting = _withdrawalPools(query, proxy);
        for (uint256 i; i < exiting.length; ++i) {
            bytes32 pool = exiting[i];
            uint256[] memory ids = Arrays.sort(query.getActiveWithdrawalRequestIdsV5(pool, proxy));
            assertGt(ids.length, 0);
            for (uint256 j; j < ids.length; ++j) {
                if (j > 0) assertGt(ids[j], ids[j - 1]);
                nativeState = keccak256(abi.encode(nativeState, _requestHash(query, pool, proxy, ids[j])));
            }
        }
    }

    function _requestHash(IStakingV5ForkView query, bytes32 pool, address proxy, uint256 id) private view returns (bytes32) {
        (uint256 amount, uint256 principal, uint256 reward, uint256 unlock, bool exists) =
            query.getWithdrawalRequestV5(pool, proxy, id);
        assertTrue(exists);
        assertEq(amount, principal + reward);
        return keccak256(abi.encode(proxy, pool, id, amount, principal, reward, unlock, exists));
    }

    function _withdrawalPools(IStakingV5ForkView query, address proxy) private view returns (bytes32[] memory pools) {
        uint256 cursor;
        do {
            (bytes32[] memory page, uint256 next, uint256 total) = query.getUserActiveWithdrawalPoolsV5(proxy, cursor, 1);
            if (cursor == 0) pools = new bytes32[](total);
            assertEq(total, pools.length);
            assertEq(next, cursor + page.length);
            assertLe(page.length, 1);
            assertLe(next, total);
            if (cursor < total) assertGt(next, cursor);
            for (uint256 i; i < page.length; ++i) pools[cursor + i] = page[i];
            cursor = next;
        } while (cursor < pools.length);
        Arrays.sort(pools);
        for (uint256 i = 1; i < pools.length; ++i) assertNotEq(pools[i], pools[i - 1]);
    }

    function _roles(address proxy) private view returns (bytes32) {
        return keccak256(abi.encode(ISlpAccess(proxy).getRoleMembers(0), ISlpAccess(proxy).getRoleMembers(WHITELIST)));
    }

    function _migrationState() private view returns (bytes32 state) {
        address[3] memory proxies = _proxies();
        for (uint256 i; i < proxies.length; ++i) {
            address proxy = proxies[i];
            uint256 base = i == 2 ? VAULT_STORAGE : PROXY_STORAGE;
            uint256 end = i == 2 ? 7 : 10;
            state = keccak256(abi.encode(
                state, vm.load(proxy, IMPLEMENTATION), vm.load(proxy, ADMIN), vm.load(proxy, INITIALIZABLE),
                ISlpAccess(proxy).getRoleMembers(GUARDIAN_ROLE), ISlpAccess(proxy).hasRole(GUARDIAN_ROLE, GUARDIAN)
            ));
            for (uint256 slot = i == 2 ? 3 : 8; slot < end; ++slot) {
                state = keccak256(abi.encode(state, vm.load(proxy, bytes32(base + slot))));
            }
        }
    }

    function _upgradeBatch(address vaultGuardian) private view returns (Batch memory batch) {
        batch = Batch(new address[](3), new uint256[](3), new bytes[](3), keccak256("C05 migration"));
        for (uint256 i; i < 3; ++i) batch.targets[i] = address(PROXY_ADMIN);
        batch.calls[0] = _slpUpgrade(SLP0);
        batch.calls[1] = _slpUpgrade(SLP1);
        batch.calls[2] = abi.encodeCall(PROXY_ADMIN.upgradeAndCall, (address(VAULT), vaultCandidate,
            abi.encodeCall(VAULT.migrateV2, (address(SLP0), address(SLP1), vaultGuardian))));
    }

    function _slpUpgrade(SlpPharosProxy slp) private view returns (bytes memory) {
        return abi.encodeCall(PROXY_ADMIN.upgradeAndCall, (address(slp), slpCandidate,
            abi.encodeCall(slp.migrateV2, (DISTRIBUTOR, address(VAULT), GUARDIAN))));
    }

    function _schedule(Batch memory batch) private returns (bytes32 id) {
        id = TIMELOCK.hashOperationBatch(batch.targets, batch.values, batch.calls, 0, batch.salt);
        uint256 delay = TIMELOCK.getMinDelay();
        vm.prank(GOVERNANCE_SAFE);
        TIMELOCK.scheduleBatch(batch.targets, batch.values, batch.calls, 0, batch.salt, delay);
        assertFalse(TIMELOCK.isOperationReady(id));
        vm.warp(block.timestamp + delay);
        assertTrue(TIMELOCK.isOperationReady(id));
    }

    function _execute(Batch memory batch) private {
        vm.prank(block.number == LEGACY_PIN ? GOVERNANCE_SAFE : EXECUTOR);
        TIMELOCK.executeBatch(batch.targets, batch.values, batch.calls, 0, batch.salt);
    }

    function _deploy(string memory creationKey, string memory hashKey) private returns (address deployed) {
        bytes memory creation = vm.envBytes(creationKey);
        assembly ("memory-safe") {
            deployed := create(0, add(creation, 0x20), mload(creation))
        }
        assertGt(deployed.code.length, 0);
        assertEq(deployed.codehash, vm.envBytes32(hashKey));
    }

    function _depositFrom(SlpPharosProxy source, uint256 amount) private {
        vm.deal(address(source), address(source).balance + amount);
        vm.prank(address(source));
        VAULT.depositRewards{value: amount}();
    }

    function _word(address account) private pure returns (bytes32) {
        return bytes32(uint256(uint160(account)));
    }

    function _proxies() private pure returns (address[3] memory) {
        return [address(SLP0), address(SLP1), address(VAULT)];
    }
}
