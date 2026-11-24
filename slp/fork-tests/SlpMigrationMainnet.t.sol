// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IStaking} from "../contracts/interfaces/pharos/IStaking.sol";
import {SlpPharosProxy} from "../contracts/pharos/SlpPharosProxy.sol";
import {SlpPharosRewardsVault} from "../contracts/pharos/SlpPharosRewardsVault.sol";

interface ISlpProxyAdmin {
    function owner() external view returns (address);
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

contract SlpMigrationMainnetTest is Test {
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
        assertEq(PROXY_ADMIN.owner(), address(TIMELOCK));
        assertTrue(TIMELOCK.hasRole(keccak256("PROPOSER_ROLE"), GOVERNANCE_SAFE));
        assertTrue(TIMELOCK.hasRole(keccak256("EXECUTOR_ROLE"), EXECUTOR));
        assertEq(TIMELOCK.getMinDelay(), 1 days);
        slpCandidate = _deploy("SLP_C05_PROXY_CREATION", "SLP_C05_PROXY_RUNTIME");
        vaultCandidate = _deploy("SLP_C05_VAULT_CREATION", "SLP_C05_VAULT_RUNTIME");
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
        assertEq(SLP0.totalRewardClaimed(), SLP0.totalRewardTransferred());
        assertEq(SLP1.totalRewardClaimed(), SLP1.totalRewardTransferred());
    }

    function test_FullBatchPreservesStateAndConfiguresPauseAndSources() public {
        assertEq(block.number, 23_906_422);
        assertEq(address(VAULT).balance, 0);
        assertEq(address(SLP0).balance, 900_477_898_680_448_494_054);
        Batch memory batch = _upgradeBatch(GUARDIAN);
        bytes32 id = _schedule(batch);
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
        bytes32 historical = _historicalState();
        bytes32 migrationState = _migrationState();
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        _execute(batch);
        assertTrue(TIMELOCK.isOperationReady(id));
        assertFalse(TIMELOCK.isOperationDone(id));
        assertEq(_migrationState(), migrationState);
        assertEq(_historicalState(), historical);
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
        vm.prank(EXECUTOR);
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
