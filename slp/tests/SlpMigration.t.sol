// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {SlpPharosProxy} from "../contracts/pharos/SlpPharosProxy.sol";
import {SlpPharosRewardsVault} from "../contracts/pharos/SlpPharosRewardsVault.sol";

// Exposes the admin slot to the fixture. The deployed transparent dispatch is tested on the fork.
contract SlpMigrationTestProxy is ERC1967Proxy {
    constructor(address implementation, bytes memory data, address admin) ERC1967Proxy(implementation, data) {
        ERC1967Utils.changeAdmin(admin);
    }
}

contract SlpMigrationReporter {
    address public slp;

    function setReporter(address reporter) external {
        slp = reporter;
    }
}

contract SlpMigrationTest is Test {
    address private constant ADMIN = address(0xA11);
    address private constant DISTRIBUTOR = address(0xD15);
    address private constant GUARDIAN = address(0x600D);
    address private constant WPROS = address(0x20);
    bytes32 private constant PROXY_STORAGE = 0xa0268512d1ad72d0bd2136fed798eeda2422eb8b727c15d33589fbbf5c9a8d00;

    SlpPharosProxy private proxyImplementation;
    SlpPharosRewardsVault private vaultImplementation;
    SlpPharosProxy private slp0;
    SlpPharosProxy private slp1;
    SlpPharosRewardsVault private vault;
    SlpMigrationReporter private oracle;

    function setUp() public {
        proxyImplementation = new SlpPharosProxy();
        vaultImplementation = new SlpPharosRewardsVault();
        oracle = new SlpMigrationReporter();
        vault = SlpPharosRewardsVault(payable(address(new SlpMigrationTestProxy(
            address(vaultImplementation),
            abi.encodeCall(vault.initialize, (address(this), new address[](0), WPROS, address(oracle))), ADMIN
        ))));
        slp0 = _newSlp(address(vault));
        slp1 = _newSlp(address(vault));
        vault.setSlpPharosProxy(address(slp0));
        oracle.setReporter(address(vault));
    }

    function test_ImplementationsRejectInitializationAndMigration() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        proxyImplementation.initialize(address(this), new address[](0), DISTRIBUTOR, address(vault));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vaultImplementation.initialize(address(this), new address[](0), WPROS, address(oracle));
        vm.prank(ADMIN);
        vm.expectRevert(SlpPharosProxy.OnlyProxyAdmin.selector);
        proxyImplementation.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vm.prank(ADMIN);
        vm.expectRevert(SlpPharosRewardsVault.OnlyProxyAdmin.selector);
        vaultImplementation.migrateV2(address(slp0), address(slp1), GUARDIAN);
    }

    function test_ConstructorInitializationAndNoKeeperBeforeConfiguration() public {
        assertEq(slp0.getBridgeVault(), DISTRIBUTOR);
        assertEq(slp0.getRewardsVault(), address(vault));
        assertEq(vault.getVTokenOracle(), address(oracle));
        assertEq(vault.getWPROS(), WPROS);
        assertEq(slp0.getRoleMemberCount(slp0.WHITELIST_ROLE()), 0);
        assertEq(slp1.getRoleMemberCount(slp1.WHITELIST_ROLE()), 0);
        assertEq(vault.getRoleMemberCount(vault.WHITELIST_ROLE()), 0);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        slp0.initialize(address(this), new address[](0), DISTRIBUTOR, address(vault));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vault.initialize(address(this), new address[](0), WPROS, address(oracle));
        for (uint256 i; i < 2; ++i) {
            address source = i == 0 ? address(slp0) : address(slp1);
            vm.deal(source, 1);
            vm.prank(source);
            vm.expectRevert(SlpPharosRewardsVault.UnauthorizedRewardSource.selector);
            vault.depositRewards{value: 1}();
        }
        assertEq(vault.pendingReportableRewards(), 0);
    }

    function test_LateInitializationAndMigrationFromZeroVersionAreRejected() public {
        SlpPharosProxy blankSlp = SlpPharosProxy(payable(address(new SlpMigrationTestProxy(
            address(proxyImplementation), "", ADMIN
        ))));
        SlpPharosRewardsVault blankVault = SlpPharosRewardsVault(payable(address(new SlpMigrationTestProxy(
            address(vaultImplementation), "", ADMIN
        ))));
        vm.expectRevert(SlpPharosProxy.OnlyConstructing.selector);
        blankSlp.initialize(address(this), new address[](0), DISTRIBUTOR, address(vault));
        vm.expectRevert(SlpPharosRewardsVault.OnlyConstructing.selector);
        blankVault.initialize(address(this), new address[](0), WPROS, address(oracle));
        vm.expectRevert(SlpPharosProxy.OnlyProxyAdmin.selector);
        blankSlp.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vm.expectRevert(SlpPharosRewardsVault.OnlyProxyAdmin.selector);
        blankVault.migrateV2(address(slp0), address(slp1), GUARDIAN);
        vm.prank(ADMIN);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.WrongMigrationVersion.selector, 0, 1));
        blankSlp.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vm.prank(ADMIN);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosRewardsVault.WrongMigrationVersion.selector, 0, 1));
        blankVault.migrateV2(address(slp0), address(slp1), GUARDIAN);
    }

    function test_BusinessAdminCannotMigrateAndProxyAdminCannotReplay() public {
        vm.expectRevert(SlpPharosProxy.OnlyProxyAdmin.selector);
        slp0.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vm.expectRevert(SlpPharosRewardsVault.OnlyProxyAdmin.selector);
        vault.migrateV2(address(slp0), address(slp1), GUARDIAN);
        vm.startPrank(ADMIN);
        slp0.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vault.migrateV2(address(slp0), address(slp1), GUARDIAN);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.WrongMigrationVersion.selector, 2, 1));
        slp0.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosRewardsVault.WrongMigrationVersion.selector, 2, 1));
        vault.migrateV2(address(slp0), address(slp1), GUARDIAN);
        vm.stopPrank();
        assertTrue(slp0.hasRole(slp0.GUARDIAN_ROLE(), GUARDIAN));
        assertTrue(vault.hasRole(vault.GUARDIAN_ROLE(), GUARDIAN));
        assertFalse(slp0.hasRole(slp0.DEFAULT_ADMIN_ROLE(), ADMIN));
        assertFalse(vault.hasRole(vault.DEFAULT_ADMIN_ROLE(), ADMIN));
    }

    function test_SlpRejectsInvalidGuardianRoutesAndUnsettledCounters() public {
        vm.startPrank(ADMIN);
        vm.expectRevert(SlpPharosProxy.InvalidAddress.selector);
        slp0.migrateV2(DISTRIBUTOR, address(vault), address(0));
        vm.expectRevert(SlpPharosProxy.InvalidRewardRoute.selector);
        slp0.migrateV2(WPROS, address(vault), GUARDIAN);
        vm.expectRevert(SlpPharosProxy.InvalidRewardRoute.selector);
        slp0.migrateV2(DISTRIBUTOR, WPROS, GUARDIAN);
        // Historical V1 claim count at business slot 6, with no corresponding transfer.
        vm.store(address(slp0), bytes32(uint256(PROXY_STORAGE) + 6), bytes32(uint256(1)));
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        slp0.migrateV2(DISTRIBUTOR, address(vault), GUARDIAN);
    }

    function test_VaultRejectsInvalidGuardianSourcesAndReturnDestination() public {
        vm.startPrank(ADMIN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.migrateV2(address(slp0), address(slp1), address(0));
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.migrateV2(address(0), address(slp1), GUARDIAN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.migrateV2(address(slp0), address(0), GUARDIAN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.migrateV2(address(slp0), address(slp0), GUARDIAN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardRoute.selector);
        vault.migrateV2(address(slp1), address(slp0), GUARDIAN);
        vm.expectRevert();
        vault.migrateV2(address(slp0), WPROS, GUARDIAN);
    }

    function test_VaultRejectsBothMismatchedReverseLinksAndOracleReporter() public {
        SlpPharosProxy other = _newSlp(WPROS);
        vault.setSlpPharosProxy(address(other));
        vm.prank(ADMIN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardRoute.selector);
        vault.migrateV2(address(other), address(slp1), GUARDIAN);
        vault.setSlpPharosProxy(address(slp0));
        vm.prank(ADMIN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardRoute.selector);
        vault.migrateV2(address(slp0), address(other), GUARDIAN);
        oracle.setReporter(address(other));
        vm.prank(ADMIN);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardRoute.selector);
        vault.migrateV2(address(slp0), address(slp1), GUARDIAN);
    }

    function _newSlp(address destination) private returns (SlpPharosProxy) {
        return SlpPharosProxy(payable(address(new SlpMigrationTestProxy(
            address(proxyImplementation),
            abi.encodeCall(slp0.initialize, (address(this), new address[](0), DISTRIBUTOR, destination)), ADMIN
        ))));
    }
}
