// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.28;

import {SlpPharosProxy} from "../contracts/pharos/SlpPharosProxy.sol";
import {SlpPharosRewardsVault} from "../contracts/pharos/SlpPharosRewardsVault.sol";
import {MockStaking} from "./SlpPharosProxy.t.sol";
import {MockOracle} from "./SlpPharosRewardsVault.t.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";

contract ForceNative {
    constructor(address payable recipient) payable {
        selfdestruct(recipient);
    }
}

contract DestinationUpdatingReceiver {
    address private immutable routeContract;
    bytes private updateRoute;

    constructor(address routeContract_, bytes memory updateRoute_) {
        routeContract = routeContract_;
        updateRoute = updateRoute_;
    }

    receive() external payable {
        (bool success,) = routeContract.call(updateRoute);
        require(success);
    }
}

contract ReportLimitOracleMock {
    error AmountAboveLimit();
    error CooldownActive();

    uint256 public constant LIMIT = 6 ether;
    uint256 public constant COOLDOWN = 1 hours;
    MockOracle private immutable recorder;
    uint256 private lastReport;

    constructor(MockOracle recorder_) {
        recorder = recorder_;
    }

    function update(address token, uint256 amount) external {
        if (amount > LIMIT) revert AmountAboveLimit();
        if (lastReport != 0 && block.timestamp < lastReport + COOLDOWN) revert CooldownActive();
        lastReport = block.timestamp;
        recorder.update(token, amount);
    }
}

interface IPauseControl {
    function GUARDIAN_ROLE() external view returns (bytes32);
    function getRoleAdmin(bytes32 role) external view returns (bytes32);
    function grantRole(bytes32 role, address account) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function paused() external view returns (bool);
    function pause() external;
    function unpause() external;
}

// Candidate-only extension. The historical tests keep their original native mock.
contract PartialStakingMock is MockStaking {
    mapping(address => mapping(bytes32 => uint256)) public requested;

    function undelegatePartial(bytes32 poolId, uint256 amount) external returns (uint256, uint256) {
        require(amount != 0, "mock zero partial request");
        lastPoolId = poolId;
        requested[msg.sender][poolId] += amount;
        return (amount + undelegateAmount, undelegateUnlockEpoch);
    }
}

contract SlpRewardProvenanceTest is Test {
    error MockFailure();

    bytes32 private constant POOL0 = keccak256("pool0");
    bytes32 private constant POOL1 = keccak256("pool1");
    address private constant STAKING = 0x4100000000000000000000000000000000000000;
    uint256 private constant PROXY_STORAGE = 0xa0268512d1ad72d0bd2136fed798eeda2422eb8b727c15d33589fbbf5c9a8d00;
    uint256 private constant VAULT_STORAGE = 0xc9caa5aa7f245639b6131404c98b95a2e02b9e6b8426ecc4b7343ca4bf5dd200;
    bytes32 private constant TRANSFERRED_BACK = keccak256("TransferredBack(address,uint256)");
    bytes32 private constant PRINCIPAL_RETURNED_TO = keccak256("PrincipalReturnedTo(address,uint256)");
    bytes32 private constant ORACLE_NOTIFIED = keccak256("OracleNotified(address,uint256)");
    bytes32 private constant REPORT_FORWARDED_TO = keccak256("ReportForwardedTo(address,uint256)");

    SlpPharosProxy private slp0;
    SlpPharosProxy private slp1;
    SlpPharosRewardsVault private vault;
    PartialStakingMock private staking;
    MockOracle private oracle;
    address private owner;
    address private distributor;
    address private wpros;

    function setUp() public {
        owner = makeAddr("owner");
        distributor = makeAddr("distributor");
        wpros = makeAddr("WPROS");
        oracle = new MockOracle();
        vm.etch(STAKING, address(new PartialStakingMock()).code);
        staking = PartialStakingMock(payable(STAKING));

        address[] memory operators = new address[](1);
        operators[0] = address(this);
        vault = SlpPharosRewardsVault(payable(address(new ERC1967Proxy(
            address(new SlpPharosRewardsVault()),
            abi.encodeCall(SlpPharosRewardsVault.initialize, (owner, operators, wpros, address(oracle)))
        ))));
        address implementation = address(new SlpPharosProxy());
        slp0 = _newSlp(implementation, operators);
        slp1 = _newSlp(implementation, operators);
        vm.prank(owner);
        vault.setSlpPharosProxy(address(slp0));

        // Test-only setup for the source addresses that protected C05 migration must establish.
        _setSource(3, address(slp0));
        _setSource(4, address(slp1));
    }

    function test_PrincipalWithoutClaimCannotBeForwarded() public {
        vm.deal(address(slp0), 100 ether);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(1 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
        assertEq(vault.pendingReportableRewards(), 0);
    }

    function test_ForwardingRejectsAmountAboveAllowanceAndZero() public {
        _claim(slp0, 10 ether);
        vm.deal(address(slp0), 100 ether);
        _nextBlock();
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(11 ether);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(0);
        assertEq(slp0.totalRewardTransferred(), 0);
    }

    function test_CVF1_ClaimAndForwardAreSeparateAndLatestClaimBlockBlocksOutstanding() public {
        _claim(slp0, 10 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        vm.deal(address(slp0), 100 ether);
        vm.expectRevert(SlpPharosProxy.RewardClaimBlockNotPassed.selector);
        slp0.transferToRewardsVault(10 ether);

        _nextBlock();
        _claim(slp0, 2 ether);
        vm.expectRevert(SlpPharosProxy.RewardClaimBlockNotPassed.selector);
        slp0.transferToRewardsVault(10 ether);
        _nextBlock();
        slp0.transferToRewardsVault(12 ether);
        assertEq(slp0.totalRewardTransferred(), 12 ether);
        assertEq(vault.pendingReportableRewards(), 12 ether);
    }

    function test_PartialForwardingConsumesOnlyTheAmountSentAndKeepsCashReceiptEvent() public {
        _claim(slp0, 10 ether);
        vm.deal(address(slp0), 10 ether);
        _nextBlock();

        vm.expectEmit(true, false, false, true, address(vault));
        emit SlpPharosRewardsVault.EthDeposited(address(slp0), 4 ether);
        vm.expectEmit(true, false, false, true, address(slp0));
        emit SlpPharosProxy.TransferredToRewardsVault(address(this), 4 ether);
        slp0.transferToRewardsVault(4 ether);
        assertEq(slp0.totalRewardTransferred(), 4 ether);
        assertEq(vault.pendingReportableRewards(), 4 ether);
        assertEq(address(slp0).balance, 6 ether);

        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(7 ether);
        slp0.transferToRewardsVault(6 ether);
        assertEq(slp0.totalRewardTransferred(), 10 ether);
        assertEq(vault.pendingReportableRewards(), 10 ether);
    }

    function test_ForwardingRequiresFullOutstandingCashCoverageEvenForPartialAmount() public {
        _claim(slp0, 10 ether);
        vm.deal(address(slp0), 9 ether);
        _nextBlock();
        vm.expectRevert(SlpPharosProxy.InsufficientBalance.selector);
        slp0.transferToRewardsVault(1 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
        assertEq(address(vault).balance, 0);
    }

    function test_InvalidHistoricalCountersFailClosedOnCashSpending() public {
        vm.store(address(slp0), bytes32(PROXY_STORAGE + 7), bytes32(uint256(1)));
        assertEq(slp0.totalRewardClaimed(), 0);
        assertEq(slp0.totalRewardTransferred(), 1);
        vm.deal(address(slp0), 100 ether);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        slp0.transferToRewardsVault(1);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        slp0.bond(POOL0, 1);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        slp0.batchBond(_pools(), _amounts(1, 1));
        vm.expectRevert(SlpPharosProxy.InvalidRewardAccounting.selector);
        slp0.transferBack(1);
    }

    function test_SingleAndBatchClaimsRecordLatestNonzeroBlock() public {
        staking.setClaimRewardAmount(3 ether);
        vm.expectEmit(true, true, false, true, address(slp0));
        emit SlpPharosProxy.RewardClaimed(address(this), POOL0, 3 ether);
        slp0.claimReward(POOL0);
        assertEq(_lastClaimBlock(slp0), vm.getBlockNumber());

        _nextBlock();
        vm.expectEmit(true, true, false, true, address(slp0));
        emit SlpPharosProxy.RewardClaimed(address(this), POOL0, 3 ether);
        vm.expectEmit(true, true, false, true, address(slp0));
        emit SlpPharosProxy.RewardClaimed(address(this), POOL1, 3 ether);
        slp0.batchClaimReward(_pools());
        assertEq(_lastClaimBlock(slp0), vm.getBlockNumber());
        assertEq(slp0.totalRewardClaimed(), 9 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
    }

    function test_EmptySkippedAndZeroReturnClaimsLeaveMarkerUnchanged() public {
        _claim(slp0, 3 ether);
        uint256 lastClaim = _lastClaimBlock(slp0);
        _nextBlock();
        slp0.batchClaimReward(new bytes32[](0));
        assertEq(_lastClaimBlock(slp0), lastClaim);

        staking.setClaimRewardAmount(0);
        slp0.batchClaimReward(_pools());
        assertEq(_lastClaimBlock(slp0), lastClaim);

        // Model a successful native call returning zero even when the view is positive.
        staking.setClaimRewardAmount(1);
        vm.mockCall(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL0)), abi.encode(uint256(0)));
        vm.mockCall(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL1)), abi.encode(uint256(0)));
        slp0.claimReward(POOL0);
        slp0.batchClaimReward(_pools());
        assertEq(_lastClaimBlock(slp0), lastClaim);
        assertEq(slp0.totalRewardClaimed(), 3 ether);
    }

    function test_BatchClaimFailureRollsBackCountersMarkerAndNativeState() public {
        _claim(slp0, 3 ether);
        uint256 lastClaim = _lastClaimBlock(slp0);
        staking.settleReward(POOL1);
        _nextBlock();
        vm.mockCallRevert(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL1)), abi.encodeWithSelector(MockFailure.selector));
        vm.expectCall(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL0)), 1);
        vm.expectRevert(MockFailure.selector);
        slp0.batchClaimReward(_pools());
        assertEq(slp0.totalRewardClaimed(), 3 ether);
        assertEq(_lastClaimBlock(slp0), lastClaim);
        assertEq(staking.lastPoolId(), POOL1);
    }

    function test_BondBatchBondAndReturnSpendOnlyUnreservedFunds() public {
        _claim(slp0, 10 ether);
        vm.deal(address(slp0), 25 ether);
        vm.expectRevert(SlpPharosProxy.AmountExceeds.selector);
        slp0.bond(POOL0, 16 ether);
        vm.expectRevert(SlpPharosProxy.AmountExceeds.selector);
        slp0.batchBond(_pools(), _amounts(8 ether, 8 ether));
        vm.expectRevert(SlpPharosProxy.InsufficientBalance.selector);
        slp0.transferBack(16 ether);

        slp0.bond(POOL0, 2 ether);
        slp0.batchBond(_pools(), _amounts(3 ether, 4 ether));
        vm.recordLogs();
        slp0.transferBack(6 ether);
        _assertReturnEvents(address(slp0), TRANSFERRED_BACK, PRINCIPAL_RETURNED_TO, distributor, 6 ether);
        assertEq(slp0.totalBonded(), 9 ether);
        assertEq(distributor.balance, 6 ether);
        assertEq(address(slp0).balance, 10 ether);

        // The cash shortfall saturates spendable balance at zero.
        vm.deal(address(slp0), 9 ether);
        vm.expectRevert(SlpPharosProxy.InsufficientBalance.selector);
        slp0.transferBack(1);
    }

    function test_PrincipalReturnRecordsRecipientEvenWhenItUpdatesTheDestination() public {
        DestinationUpdatingReceiver receiver = new DestinationUpdatingReceiver(
            address(slp0), abi.encodeCall(SlpPharosProxy.setBridgeVault, (distributor))
        );
        vm.startPrank(owner);
        slp0.grantRole(slp0.DEFAULT_ADMIN_ROLE(), address(receiver));
        slp0.setBridgeVault(address(receiver));
        vm.stopPrank();
        vm.deal(address(slp0), 5 ether);

        vm.recordLogs();
        slp0.transferBack(3 ether);
        _assertReturnEvents(address(slp0), TRANSFERRED_BACK, PRINCIPAL_RETURNED_TO, address(receiver), 3 ether);
        assertEq(address(receiver).balance, 3 ether);
        assertEq(slp0.getBridgeVault(), distributor);
        assertEq(distributor.balance, 0);

        vm.recordLogs();
        slp0.transferBack(2 ether);
        _assertReturnEvents(address(slp0), TRANSFERRED_BACK, PRINCIPAL_RETURNED_TO, distributor, 2 ether);
        assertEq(distributor.balance, 2 ether);
        assertEq(address(slp0).balance, 0);
    }

    function test_PrincipalReturnFailuresLeaveBalanceAndLogsUnchanged() public {
        vm.deal(address(slp0), 2 ether);
        vm.recordLogs();
        vm.expectRevert(_denied(owner, slp0.WHITELIST_ROLE()));
        vm.prank(owner);
        slp0.transferBack(1 ether);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(distributor.balance, 0);

        vm.prank(owner);
        slp0.setBridgeVault(address(oracle)); // MockOracle has no payable receive.
        vm.recordLogs();
        vm.expectRevert(bytes4(keccak256("FailedCall()")));
        slp0.transferBack(1 ether);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(address(oracle).balance, 0);
        assertEq(address(slp0).balance, 2 ether);
    }

    function test_WithdrawalsRemainAvailableUnderShortfallAndGrantNoRewardAllowance() public {
        _claim(slp0, 10 ether);
        uint256 lastClaim = _lastClaimBlock(slp0);
        _nextBlock();
        staking.setUndelegateResult(14 ether, 99);
        staking.setClaimStakeAmount(2 ether);
        vm.deal(STAKING, 10 ether);

        slp0.unbond(POOL0);
        slp0.batchUnbond(_pools());
        slp0.claim(POOL0);
        slp0.batchClaim(_pools());
        assertEq(slp0.totalUnbonded(), 42 ether);
        assertEq(address(slp0).balance, 6 ether);
        assertEq(slp0.totalRewardClaimed(), 10 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
        assertEq(_lastClaimBlock(slp0), lastClaim);
        assertEq(vault.pendingReportableRewards(), 0);
    }

    function test_C09_PartialExitsUseNativeReturnsAndPreserveRewardAccounting() public {
        _removePool(POOL0);
        vm.prank(owner);
        slp1.unregisterPoolId(POOL1);
        staking.setUndelegateResult(3, 99);
        vm.expectEmit(true, true, true, true, address(slp0));
        emit SlpPharosProxy.Unbonded(address(this), POOL0, 13, 99);
        slp0.unbond(POOL0, 10);
        assertEq(slp1.totalUnbonded(), 0);

        vm.expectEmit(true, true, true, true, address(slp1));
        emit SlpPharosProxy.Unbonded(address(this), POOL0, 23, 99);
        vm.expectEmit(true, true, true, true, address(slp1));
        emit SlpPharosProxy.Unbonded(address(this), POOL1, 33, 99);
        slp1.batchUnbond(_pools(), _amounts(20, 30));
        assertEq(slp0.totalUnbonded(), 13);
        assertEq(slp1.totalUnbonded(), 56);
        assertEq(staking.requested(address(slp0), POOL0), 10);
        assertEq(staking.requested(address(slp1), POOL0), 20);
        assertEq(staking.requested(address(slp1), POOL1), 30);
        assertFalse(slp0.isPoolIdRegistered(POOL0));
        assertFalse(slp1.isPoolIdRegistered(POOL1));

        vm.deal(STAKING, 69);
        staking.setClaimStakeAmount(13);
        slp0.claim(POOL0);
        staking.setClaimStakeAmount(28);
        slp1.batchClaim(_pools());
        assertEq(address(slp0).balance, 13);
        assertEq(address(slp1).balance, 56);
        assertEq(slp0.totalRewardClaimed() + slp1.totalRewardClaimed(), 0);
        assertEq(slp0.totalRewardTransferred() + slp1.totalRewardTransferred(), 0);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(1);
        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp1.transferToRewardsVault(1);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(oracle.updateCallCount(), 0);
    }

    function test_C09_PartialExitsRequireKeeperAndUnpausedProxy() public {
        SlpPharosProxy[2] memory proxies = [slp0, slp1];
        bytes memory denied = _denied(owner, slp0.WHITELIST_ROLE());
        for (uint256 i; i < proxies.length; ++i) {
            SlpPharosProxy slp = proxies[i];
            vm.prank(owner);
            vm.expectRevert(denied);
            slp.unbond(POOL0, 1);
            vm.prank(owner);
            vm.expectRevert(denied);
            slp.batchUnbond(_pools(), _amounts(1, 2));

            vm.prank(owner);
            slp.pause();
            vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
            slp.unbond(POOL0, 1);
            vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
            slp.batchUnbond(_pools(), _amounts(1, 2));
            vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
            slp.batchUnbond(new bytes32[](0), new uint256[](0));
            assertEq(slp.totalUnbonded(), 0);
            assertEq(staking.requested(address(slp), POOL0), 0);
        }
    }

    function test_C09_PartialBatchLengthOrderAndRollback() public {
        vm.expectRevert(SlpPharosProxy.MismatchLength.selector);
        slp0.batchUnbond(_pools(), new uint256[](0));
        vm.expectRevert(SlpPharosProxy.MismatchLength.selector);
        slp0.batchUnbond(new bytes32[](0), _amounts(1, 2));

        vm.recordLogs();
        slp0.batchUnbond(new bytes32[](0), new uint256[](0));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(slp0.totalUnbonded(), 0);

        bytes32[] memory pools = _pools();
        pools[1] = POOL0;
        staking.setUndelegateResult(2, 7);
        vm.expectEmit(true, true, true, true, address(slp0));
        emit SlpPharosProxy.Unbonded(address(this), POOL0, 7, 7);
        vm.expectEmit(true, true, true, true, address(slp0));
        emit SlpPharosProxy.Unbonded(address(this), POOL0, 10, 7);
        slp0.batchUnbond(pools, _amounts(5, 8));
        assertEq(staking.requested(address(slp0), POOL0), 13);
        assertEq(slp0.totalUnbonded(), 17);

        vm.expectRevert(bytes("mock zero partial request"));
        slp0.batchUnbond(pools, _amounts(2, 0));
        assertEq(staking.requested(address(slp0), POOL0), 13);
        assertEq(slp0.totalUnbonded(), 17);
    }

    function test_ProxyAccountingIsIndependentAndBothSourcesCanFundVault() public {
        _claim(slp0, 3 ether);
        _nextBlock();
        _claim(slp1, 5 ether);
        vm.deal(address(slp0), 3 ether);
        vm.deal(address(slp1), 5 ether);

        slp0.transferToRewardsVault(3 ether);
        vm.expectRevert(SlpPharosProxy.RewardClaimBlockNotPassed.selector);
        slp1.transferToRewardsVault(5 ether);
        _nextBlock();
        slp1.transferToRewardsVault(5 ether);
        assertEq(slp0.totalRewardClaimed(), 3 ether);
        assertEq(slp0.totalRewardTransferred(), 3 ether);
        assertEq(slp1.totalRewardClaimed(), 5 ether);
        assertEq(slp1.totalRewardTransferred(), 5 ether);
        assertEq(vault.pendingReportableRewards(), 8 ether);
        vault.notifyOracle();
        assertEq(address(slp0).balance, 8 ether);
        assertEq(address(slp1).balance, 0);
    }

    function test_DepositSourcesAreIndependentOfReturnDestinationAndRoles() public {
        vm.prank(owner);
        vault.setSlpPharosProxy(address(this));
        vm.expectRevert(SlpPharosRewardsVault.UnauthorizedRewardSource.selector);
        vault.depositRewards{value: 1}();
        vm.prank(address(slp0));
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.depositRewards();
        assertEq(vault.pendingReportableRewards(), 0);

        _forwardQualified(slp0, 1 ether);
        assertEq(vault.pendingReportableRewards(), 1 ether);
    }

    function test_FullReportConsumesQualifiedRewardsAndPreservesOrdinaryAndForcedCash() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit SlpPharosRewardsVault.EthDeposited(address(this), 7 ether);
        (bool ok,) = address(vault).call{value: 7 ether}("");
        assertTrue(ok);
        new ForceNative{value: 11 ether}(payable(address(vault)));
        assertEq(vault.pendingReportableRewards(), 0);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle();

        _forwardQualified(slp0, 10 ether);
        vm.recordLogs();
        vault.notifyOracle();
        _assertReturnEvents(address(vault), ORACLE_NOTIFIED, REPORT_FORWARDED_TO, address(slp0), 10 ether);
        assertEq(oracle.lastToken(), wpros);
        assertEq(oracle.totalAmount(), 10 ether);
        assertEq(oracle.updateCallCount(), 1);
        assertEq(address(slp0).balance, 10 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(address(vault).balance, 18 ether);
    }

    function test_ReturnedRewardsCannotBeForwardedOrReportedAgainWithoutNewClaim() public {
        _forwardQualified(slp0, 10 ether);
        vault.notifyOracle();
        assertEq(address(slp0).balance, 10 ether);
        assertEq(slp0.totalRewardClaimed(), slp0.totalRewardTransferred());

        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(10 ether);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle();
        slp0.bond(POOL0, 10 ether);
        assertEq(slp0.totalBonded(), 10 ether);
        assertEq(oracle.updateCallCount(), 1);
    }

    function test_PartialReportsUseExactAmountsAndLegacyReportDrainsOnlyRemainingRewards() public {
        (bool ok,) = address(vault).call{value: 7 ether}("");
        assertTrue(ok);
        new ForceNative{value: 11 ether}(payable(address(vault)));
        assertEq(vault.pendingReportableRewards(), 0);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle(1);

        _forwardQualified(slp0, 10 ether);
        vm.recordLogs();
        vault.notifyOracle(4 ether);
        _assertReturnEvents(address(vault), ORACLE_NOTIFIED, REPORT_FORWARDED_TO, address(slp0), 4 ether);
        assertEq(oracle.lastToken(), wpros);
        assertEq(oracle.lastAmount(), 4 ether);
        assertEq(oracle.totalAmount(), 4 ether);
        assertEq(vault.pendingReportableRewards(), 6 ether);
        assertEq(address(vault).balance, 24 ether);
        assertEq(address(slp0).balance, 4 ether);

        vm.recordLogs();
        vault.notifyOracle();
        _assertReturnEvents(address(vault), ORACLE_NOTIFIED, REPORT_FORWARDED_TO, address(slp0), 6 ether);
        assertEq(oracle.lastAmount(), 6 ether);
        assertEq(oracle.totalAmount(), 10 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(address(vault).balance, 18 ether);
        assertEq(address(slp0).balance, 10 ether);

        vm.expectRevert(SlpPharosProxy.InvalidRewardAmount.selector);
        slp0.transferToRewardsVault(4 ether);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle(4 ether);
        assertEq(oracle.updateCallCount(), 2);
    }

    function test_RewardReportRecordsRecipientEvenWhenItUpdatesTheDestination() public {
        DestinationUpdatingReceiver receiver = new DestinationUpdatingReceiver(
            address(vault), abi.encodeCall(SlpPharosRewardsVault.setSlpPharosProxy, (address(slp0)))
        );
        vm.startPrank(owner);
        vault.grantRole(vault.DEFAULT_ADMIN_ROLE(), address(receiver));
        vault.setSlpPharosProxy(address(receiver));
        vm.stopPrank();
        _forwardQualified(slp0, 10 ether);

        vm.recordLogs();
        vault.notifyOracle(4 ether);
        _assertReturnEvents(address(vault), ORACLE_NOTIFIED, REPORT_FORWARDED_TO, address(receiver), 4 ether);
        assertEq(address(receiver).balance, 4 ether);
        assertEq(vault.getSlpPharosProxy(), address(slp0));
        assertEq(address(slp0).balance, 0);
        assertEq(vault.pendingReportableRewards(), 6 ether);
        assertEq(address(vault).balance, 6 ether);

        vm.recordLogs();
        vault.notifyOracle();
        _assertReturnEvents(address(vault), ORACLE_NOTIFIED, REPORT_FORWARDED_TO, address(slp0), 6 ether);
        assertEq(address(slp0).balance, 6 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(address(vault).balance, 0);
        assertEq(oracle.totalAmount(), 10 ether);
        assertEq(oracle.updateCallCount(), 2);
    }

    function test_PartialReportRejectsZeroAndMoreThanPending() public {
        _forwardQualified(slp0, 10 ether);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle(0);
        vm.expectRevert(SlpPharosRewardsVault.InvalidRewardAmount.selector);
        vault.notifyOracle(10 ether + 1);
        _assertUnreported(10 ether, 10 ether);
    }

    function test_BothReportOverloadsRequireWhitelistRole() public {
        _forwardQualified(slp0, 10 ether);
        bytes memory denied = abi.encodeWithSignature(
            "AccessControlUnauthorizedAccount(address,bytes32)", owner, vault.WHITELIST_ROLE()
        );
        vm.recordLogs();
        vm.expectRevert(denied);
        vm.prank(owner);
        vault.notifyOracle();
        vm.expectRevert(denied);
        vm.prank(owner);
        vault.notifyOracle(1 ether);
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnreported(10 ether, 10 ether);
    }

    function test_MockOracleLimitsAndCooldownApplyToSuccessivePartialReports() public {
        ReportLimitOracleMock limitedOracle = new ReportLimitOracleMock(oracle);
        vm.store(address(vault), bytes32(VAULT_STORAGE + 1), bytes32(uint256(uint160(address(limitedOracle)))));
        _forwardQualified(slp0, 10 ether);

        vm.expectRevert(ReportLimitOracleMock.AmountAboveLimit.selector);
        vault.notifyOracle();
        vm.expectRevert(ReportLimitOracleMock.AmountAboveLimit.selector);
        vault.notifyOracle(7 ether);
        _assertUnreported(10 ether, 10 ether);

        vault.notifyOracle(6 ether);
        vm.expectRevert(ReportLimitOracleMock.CooldownActive.selector);
        vault.notifyOracle(1 ether);
        assertEq(vault.pendingReportableRewards(), 4 ether);
        assertEq(address(vault).balance, 4 ether);
        assertEq(address(slp0).balance, 6 ether);
        assertEq(oracle.totalAmount(), 6 ether);
        assertEq(oracle.updateCallCount(), 1);

        vm.warp(vm.getBlockTimestamp() + limitedOracle.COOLDOWN());
        vault.notifyOracle(4 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(address(vault).balance, 0);
        assertEq(address(slp0).balance, 10 ether);
        assertEq(oracle.totalAmount(), 10 ether);
        assertEq(oracle.updateCallCount(), 2);
    }

    function test_DepositFailureRollsBackForwarding() public {
        _claim(slp0, 10 ether);
        vm.deal(address(slp0), 10 ether);
        _nextBlock();
        _setSource(3, address(0));
        vm.deal(address(0), 1);
        vm.prank(address(0));
        vm.expectRevert(SlpPharosRewardsVault.UnauthorizedRewardSource.selector);
        vault.depositRewards{value: 1}();

        vm.expectRevert(SlpPharosRewardsVault.UnauthorizedRewardSource.selector);
        slp0.transferToRewardsVault(10 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
        assertEq(slp0.totalRewardClaimed(), 10 ether);
        assertEq(address(slp0).balance, 10 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(address(vault).balance, 0);
    }

    function test_MissingVaultCashPreventsAnyOracleUpdate() public {
        _forwardQualified(slp0, 10 ether);
        vm.deal(address(vault), 9 ether);
        vm.expectRevert(SlpPharosRewardsVault.InsufficientRewardBalance.selector);
        vault.notifyOracle();
        vm.expectRevert(SlpPharosRewardsVault.InsufficientRewardBalance.selector);
        vault.notifyOracle(1 ether);
        _assertUnreported(10 ether, 9 ether);
    }

    function test_OracleFailureRollsBackPendingConsumption() public {
        _forwardQualified(slp0, 10 ether);
        vm.recordLogs();
        vm.mockCallRevert(
            address(oracle), abi.encodeCall(MockOracle.update, (wpros, 10 ether)), abi.encodeWithSelector(MockFailure.selector)
        );
        vm.expectRevert(MockFailure.selector);
        vault.notifyOracle();
        _assertUnreported(10 ether, 10 ether);

        vm.mockCallRevert(
            address(oracle), abi.encodeCall(MockOracle.update, (wpros, 4 ether)), abi.encodeWithSelector(MockFailure.selector)
        );
        vm.expectRevert(MockFailure.selector);
        vault.notifyOracle(4 ether);
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnreported(10 ether, 10 ether);
    }

    function test_ReturnFailureRollsBackOracleWritesAndPendingConsumption() public {
        _forwardQualified(slp0, 10 ether);
        vm.prank(owner);
        vault.setSlpPharosProxy(address(oracle)); // MockOracle has no payable receive.
        vm.recordLogs();
        vm.expectCall(address(oracle), abi.encodeCall(MockOracle.update, (wpros, 10 ether)), 1);
        vm.expectRevert(bytes4(keccak256("FailedCall()")));
        vault.notifyOracle();
        _assertUnreported(10 ether, 10 ether);

        vm.expectCall(address(oracle), abi.encodeCall(MockOracle.update, (wpros, 4 ether)), 1);
        vm.expectRevert(bytes4(keccak256("FailedCall()")));
        vault.notifyOracle(4 ether);
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnreported(10 ether, 10 ether);
        assertEq(address(oracle).balance, 0);
    }

    function test_CVF2_UnsetReturnDestinationAndZeroSetterAreRejected() public {
        _forwardQualified(slp0, 10 ether);
        // Model initialized proxy state before its return destination is wired.
        vm.store(address(vault), bytes32(VAULT_STORAGE + 2), bytes32(0));
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.notifyOracle();
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.notifyOracle(1 ether);
        vm.prank(owner);
        vm.expectRevert(SlpPharosRewardsVault.InvalidAddress.selector);
        vault.setSlpPharosProxy(address(0));
        _assertUnreported(10 ether, 10 ether);
    }

    function test_DelayedNativeCreditWithPrincipalIsAnOperationalReconciliationDependency() public {
        vm.deal(address(slp0), 100 ether);
        _claim(slp0, 10 ether);
        assertEq(address(slp0).balance, 100 ether);
        _nextBlock();

        // This mock records a real claim result and deliberately leaves native credit outstanding.
        slp0.transferToRewardsVault(10 ether);
        assertEq(address(slp0).balance, 90 ether);
        assertEq(vault.pendingReportableRewards(), 10 ether);
        assertEq(oracle.updateCallCount(), 0);
    }

    function test_C03_AdministratorManagesPoolsAndDuplicateErrorsArePreserved() public {
        assertFalse(slp0.hasRole(slp0.WHITELIST_ROLE(), owner));
        vm.expectRevert(SlpPharosProxy.PoolIdAlreadyRegistered.selector);
        vm.prank(owner);
        slp0.registerPoolId(POOL0);

        vm.expectEmit(true, true, false, false, address(slp0));
        emit SlpPharosProxy.PoolIdUnRegistered(owner, POOL0);
        _removePool(POOL0);
        assertFalse(slp0.isPoolIdRegistered(POOL0));
        assertTrue(slp1.isPoolIdRegistered(POOL0));
        vm.expectRevert(SlpPharosProxy.PoolIdNotRegistered.selector);
        _removePool(POOL0);

        vm.expectEmit(true, true, false, false, address(slp0));
        emit SlpPharosProxy.PoolIdRegistered(owner, POOL0);
        vm.prank(owner);
        slp0.registerPoolId(POOL0);
        assertTrue(slp0.isPoolIdRegistered(POOL0));
    }

    function test_C03_KeeperAndOutsiderCannotManagePools() public {
        address[2] memory callers = [address(this), makeAddr("outsider")];
        bytes32 adminRole = slp0.DEFAULT_ADMIN_ROLE();
        for (uint256 i; i < callers.length; ++i) {
            bytes memory denied = _denied(callers[i], adminRole);
            vm.startPrank(callers[i]);
            vm.expectRevert(denied);
            slp0.registerPoolId(keccak256("unapproved"));
            vm.expectRevert(denied);
            slp0.unregisterPoolId(POOL0);
            vm.stopPrank();
        }
        assertTrue(slp0.isPoolIdRegistered(POOL0));
    }

    function test_C03_RemovedAndNeverApprovedPoolsCannotReceiveNewDelegation() public {
        _removePool(POOL1);
        vm.deal(address(slp0), 10 ether);
        bytes32[2] memory rejected = [POOL1, keccak256("unapproved")];
        bytes32[] memory pools = _pools();
        for (uint256 i; i < rejected.length; ++i) {
            pools[1] = rejected[i];
            vm.expectRevert(SlpPharosProxy.PoolIdNotRegistered.selector);
            slp0.bond(rejected[i], 1 ether);
            vm.expectRevert(SlpPharosProxy.PoolIdNotRegistered.selector);
            slp0.batchBond(pools, _amounts(1 ether, 1 ether));
        }
        assertEq(slp0.totalBonded(), 0);
        assertEq(address(slp0).balance, 10 ether);
    }

    function test_C03_RemovedPoolsSupportSingleAndBatchPrincipalExits() public {
        _removePool(POOL0);
        _removePool(POOL1);
        staking.setUndelegateResult(3 ether, 99);
        staking.setClaimStakeAmount(3 ether);
        vm.deal(STAKING, 9 ether);

        vm.expectEmit(true, true, true, true, address(slp0));
        emit SlpPharosProxy.Unbonded(address(this), POOL0, 3 ether, 99);
        slp0.unbond(POOL0);
        slp0.batchUnbond(_pools());
        assertEq(slp0.totalUnbonded(), 9 ether);

        vm.expectEmit(true, true, false, true, address(slp0));
        emit SlpPharosProxy.Claimed(address(this), POOL0, 3 ether);
        slp0.claim(POOL0);
        slp0.batchClaim(_pools());
        assertEq(address(slp0).balance, 9 ether);
        assertEq(slp0.totalRewardClaimed(), 0);
        assertEq(_lastClaimBlock(slp0), 0);
        assertEq(vault.pendingReportableRewards(), 0);
    }

    function test_C03_RemovedPoolRewardsKeepSkipMarkerAndCashReservation() public {
        _removePool(POOL0);
        _removePool(POOL1);
        _claim(slp0, 3 ether);
        assertEq(slp0.totalRewardClaimed(), 3 ether);
        assertEq(_lastClaimBlock(slp0), vm.getBlockNumber());

        _nextBlock();
        staking.setZeroReward(POOL1, true);
        vm.expectCall(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL1)), 0);
        slp0.batchClaimReward(_pools());
        assertEq(slp0.totalRewardClaimed(), 6 ether);
        uint256 lastClaim = vm.getBlockNumber();
        assertEq(_lastClaimBlock(slp0), lastClaim);
        _nextBlock();
        staking.setZeroReward(POOL0, true);
        slp0.batchClaimReward(_pools());
        assertEq(_lastClaimBlock(slp0), lastClaim);
        assertEq(slp0.totalRewardClaimed(), 6 ether);

        vm.deal(address(slp0), 7 ether);
        vm.expectRevert(SlpPharosProxy.InsufficientBalance.selector);
        slp0.transferBack(2 ether);
        slp0.transferBack(1 ether);
        assertEq(address(slp0).balance, 6 ether);
        assertEq(slp0.totalRewardTransferred(), 0);
    }

    function test_C03_ExitAndRewardOperationsStillRequireKeeper() public {
        _removePool(POOL0);
        address outsider = makeAddr("outsider");
        bytes memory denied = _denied(outsider, slp0.WHITELIST_ROLE());
        bytes32[] memory pools = _pools();
        vm.startPrank(outsider);
        vm.expectRevert(denied);
        slp0.unbond(POOL0);
        vm.expectRevert(denied);
        slp0.batchUnbond(pools);
        vm.expectRevert(denied);
        slp0.claim(POOL0);
        vm.expectRevert(denied);
        slp0.batchClaim(pools);
        vm.expectRevert(denied);
        slp0.claimReward(POOL0);
        vm.expectRevert(denied);
        slp0.batchClaimReward(pools);
        vm.expectRevert(denied);
        slp0.compoundRewards(POOL0);
        vm.stopPrank();
    }

    function test_C03_NativeExitFailuresRollBackEarlierRemovedPoolOperations() public {
        _removePool(POOL0);
        _removePool(POOL1);
        staking.setUndelegateResult(3 ether, 99);
        staking.setClaimStakeAmount(3 ether);
        vm.deal(STAKING, 3 ether);
        bytes memory failure = abi.encodeWithSelector(MockFailure.selector);
        bytes32[] memory pools = _pools();

        vm.mockCallRevert(STAKING, abi.encodeCall(MockStaking.undelegate, (POOL1)), failure);
        vm.expectCall(STAKING, abi.encodeCall(MockStaking.undelegate, (POOL0)), 1);
        vm.expectRevert(failure);
        slp0.batchUnbond(pools);
        assertEq(slp0.totalUnbonded(), 0);
        assertEq(staking.lastPoolId(), bytes32(0));

        vm.mockCallRevert(STAKING, abi.encodeCall(MockStaking.claimStake, (POOL1)), failure);
        vm.expectCall(STAKING, abi.encodeCall(MockStaking.claimStake, (POOL0)), 1);
        vm.expectRevert(failure);
        slp0.batchClaim(pools);
        assertEq(address(slp0).balance, 0);
        assertEq(STAKING.balance, 3 ether);
        assertEq(staking.lastPoolId(), bytes32(0));

        staking.setClaimRewardAmount(3 ether);
        vm.mockCallRevert(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL1)), failure);
        vm.expectCall(STAKING, abi.encodeCall(MockStaking.claimReward, (POOL0)), 1);
        vm.expectRevert(failure);
        slp0.batchClaimReward(pools);
        assertEq(slp0.totalRewardClaimed(), 0);
        assertEq(_lastClaimBlock(slp0), 0);
        assertEq(staking.lastPoolId(), bytes32(0));
    }

    function test_C03_SettlementStillRequiresAnApprovedPool() public {
        _removePool(POOL1);
        slp0.settleReward(POOL0);
        assertEq(staking.lastPoolId(), POOL0);
        vm.expectRevert(SlpPharosProxy.PoolIdNotRegistered.selector);
        slp0.settleReward(POOL1);
        vm.expectRevert(SlpPharosProxy.PoolIdNotRegistered.selector);
        slp0.batchSettleReward(_pools());
        assertEq(staking.lastPoolId(), POOL0);
    }

    function test_C03_DirectCompoundingRevertsButReportedCashCanBeBonded() public {
        _removePool(POOL1);
        vm.expectCall(STAKING, abi.encodeWithSelector(MockStaking.compoundRewards.selector), 0);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.DirectCompoundingDisabled.selector, POOL0));
        slp0.compoundRewards(POOL0);
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.DirectCompoundingDisabled.selector, POOL1));
        slp0.compoundRewards(POOL1);

        _forwardQualified(slp0, 3 ether);
        vault.notifyOracle(3 ether);
        slp0.bond(POOL0, 3 ether);
        assertEq(oracle.totalAmount(), 3 ether);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(slp0.totalRewardClaimed(), 3 ether);
        assertEq(slp0.totalRewardTransferred(), 3 ether);
        assertEq(slp0.totalBonded(), 3 ether);
        assertEq(staking.lastDelegatedValue(), 3 ether);
    }

    function test_C04_PauseAndRecoveryAuthorizationOnBothImplementations() public {
        IPauseControl[2] memory targets = [IPauseControl(address(slp0)), IPauseControl(address(vault))];
        address guardian = makeAddr("guardian");
        address outsider = makeAddr("outsider");
        for (uint256 i; i < targets.length; ++i) {
            IPauseControl target = targets[i];
            bytes32 role = target.GUARDIAN_ROLE();
            assertEq(role, keccak256("GUARDIAN_ROLE"));
            assertEq(target.getRoleAdmin(role), bytes32(0));
            assertFalse(target.paused());
            assertFalse(target.hasRole(role, guardian));

            vm.expectRevert(_denied(address(this), role));
            target.pause();
            vm.prank(outsider);
            vm.expectRevert(_denied(outsider, role));
            target.pause();
            vm.prank(owner);
            vm.expectRevert(SlpPharosProxy.ExpectedPause.selector);
            target.unpause();

            vm.prank(owner);
            target.grantRole(role, guardian);
            vm.expectEmit(false, false, false, true, address(target));
            emit SlpPharosProxy.Paused(guardian);
            vm.prank(guardian);
            target.pause();
            assertTrue(target.paused());
            vm.prank(guardian);
            vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
            target.pause();

            address[3] memory denied = [guardian, address(this), outsider];
            for (uint256 j; j < denied.length; ++j) {
                vm.prank(denied[j]);
                vm.expectRevert(_denied(denied[j], bytes32(0)));
                target.unpause();
            }
            assertTrue(target.paused());

            vm.expectEmit(false, false, false, true, address(target));
            emit SlpPharosProxy.Unpaused(owner);
            vm.prank(owner);
            target.unpause();
            assertFalse(target.paused());
            vm.prank(owner);
            vm.expectRevert(SlpPharosProxy.ExpectedPause.selector);
            target.unpause();

            vm.expectEmit(false, false, false, true, address(target));
            emit SlpPharosProxy.Paused(owner);
            vm.prank(owner);
            target.pause();
            assertTrue(target.paused());
        }
    }

    function test_C04_AllActiveEntrypointsRejectAndResume() public {
        _forwardQualified(slp0, 3 ether);
        _claim(slp0, 2 ether);
        _nextBlock();
        vm.deal(address(slp0), 20 ether);
        vm.deal(STAKING, 10 ether);
        staking.setUndelegateResult(2 ether, 1);
        staking.setClaimStakeAmount(1 ether);
        vm.startPrank(owner);
        slp0.grantRole(slp0.WHITELIST_ROLE(), owner);
        vault.grantRole(vault.WHITELIST_ROLE(), owner);
        slp0.pause();
        vault.pause();
        vm.stopPrank();

        bytes32 beforeState = _activeState();
        bytes[] memory calls = _activeSlpCalls();
        vm.recordLogs();
        for (uint256 i; i < calls.length; ++i) {
            vm.prank(owner); // Also a Keeper, with no exemption while paused.
            _assertPausedCall(address(slp0), calls[i]);
        }
        bytes32[] memory noPools = new bytes32[](0);
        _assertPausedCall(address(slp0), abi.encodeCall(slp0.batchBond, (noPools, new uint256[](0))));
        _assertPausedCall(address(slp0), abi.encodeWithSignature("batchUnbond(bytes32[])", noPools));
        _assertPausedCall(address(slp0), abi.encodeCall(slp0.batchClaim, (noPools)));
        _assertPausedCall(address(slp0), abi.encodeCall(slp0.batchClaimReward, (noPools)));
        _assertPausedCall(address(slp0), abi.encodeCall(slp0.batchSettleReward, (noPools)));

        vm.prank(address(slp0));
        vm.expectRevert(SlpPharosRewardsVault.EnforcedPause.selector);
        vault.depositRewards{value: 1 ether}();
        vm.prank(owner);
        _assertPausedCall(address(vault), abi.encodeWithSignature("notifyOracle()"));
        vm.prank(owner);
        _assertPausedCall(address(vault), abi.encodeWithSignature("notifyOracle(uint256)", 1 ether));
        _assertCompoundingDisabled();
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(_activeState(), beforeState);

        vm.startPrank(owner);
        slp0.unpause();
        vault.unpause();
        vm.stopPrank();
        for (uint256 i; i < calls.length; ++i) {
            (bool ok, bytes memory reason) = address(slp0).call(calls[i]);
            assertTrue(ok, string(reason));
        }
        assertEq(slp0.totalBonded(), 3 ether);
        assertEq(slp0.totalUnbonded(), 6 ether);
        assertEq(slp0.totalRewardClaimed(), 11 ether);
        assertEq(slp0.totalRewardTransferred(), 4 ether);
        assertEq(address(slp0).balance, 18 ether);
        assertEq(distributor.balance, 1 ether);
        assertEq(vault.pendingReportableRewards(), 4 ether);

        vault.notifyOracle(1 ether);
        assertEq(vault.pendingReportableRewards(), 3 ether);
        vault.notifyOracle();
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(oracle.totalAmount(), 4 ether);
        assertEq(oracle.updateCallCount(), 2);
        assertEq(address(slp0).balance, 22 ether);
        _assertCompoundingDisabled();
    }

    function test_C04_ThreeProxyPauseMatrix() public {
        _forwardQualified(slp0, 2 ether);
        _claim(slp0, 2 ether);
        _claim(slp1, 2 ether);
        _nextBlock();
        vm.deal(address(slp0), 10 ether);
        vm.deal(address(slp1), 10 ether);

        IPauseControl[3] memory targets =
            [IPauseControl(address(slp0)), IPauseControl(address(slp1)), IPauseControl(address(vault))];
        for (uint256 mask; mask < 8; ++mask) {
            uint256 snapshot = vm.snapshotState();
            uint256 expectedMask;
            for (uint256 i; i < targets.length; ++i) {
                uint256 bit = 1 << i;
                if (mask & bit == 0) continue;
                vm.prank(owner);
                targets[i].pause();
                expectedMask |= bit;
                _assertPauseMask(targets, expectedMask);
            }
            _assertPauseMask(targets, mask);
            bool vaultPaused = mask & 4 != 0;
            uint256 pending = 2 ether;
            pending += _tryForward(slp0, mask & 1 != 0 || vaultPaused);
            pending += _tryForward(slp1, mask & 2 != 0 || vaultPaused);
            assertEq(vault.pendingReportableRewards(), pending);
            uint256 cash = address(slp0).balance;
            uint256 claimed = slp0.totalRewardClaimed();
            uint256 transferred = slp0.totalRewardTransferred();
            uint256 claimBlock = _lastClaimBlock(slp0);
            if (vaultPaused) {
                vm.expectRevert(SlpPharosRewardsVault.EnforcedPause.selector);
                vault.notifyOracle(1 ether);
            } else {
                vault.notifyOracle(1 ether);
            }
            uint256 reported = vaultPaused ? 0 : 1 ether;
            assertEq(address(slp0).balance, cash + reported);
            assertEq(slp0.totalRewardClaimed(), claimed);
            assertEq(slp0.totalRewardTransferred(), transferred);
            assertEq(_lastClaimBlock(slp0), claimBlock);
            assertEq(oracle.totalAmount(), reported);
            assertEq(vault.pendingReportableRewards(), pending - reported);
            assertEq(address(vault).balance, pending - reported);
            for (uint256 i; i < targets.length; ++i) {
                uint256 bit = 1 << i;
                if (expectedMask & bit == 0) continue;
                vm.prank(owner);
                targets[i].unpause();
                expectedMask &= ~bit;
                _assertPauseMask(targets, expectedMask);
            }
            assertTrue(vm.revertToStateAndDelete(snapshot));
        }
    }

    function test_C04_PassiveReceiptsAndAuthorizedConfigurationWhilePaused() public {
        vm.startPrank(owner);
        slp0.pause();
        vault.pause();
        slp0.unregisterPoolId(POOL1);
        assertFalse(slp0.isPoolIdRegistered(POOL1));
        slp0.registerPoolId(POOL1);
        slp0.setBridgeVault(owner);
        vault.setSlpPharosProxy(address(slp1));
        slp0.grantRole(slp0.WHITELIST_ROLE(), owner);
        vault.grantRole(vault.WHITELIST_ROLE(), owner);
        slp0.revokeRole(slp0.WHITELIST_ROLE(), owner);
        vault.revokeRole(vault.WHITELIST_ROLE(), owner);
        vm.stopPrank();

        bytes memory denied = _denied(address(this), bytes32(0));
        bytes32 guardianRole = slp0.GUARDIAN_ROLE();
        vm.expectRevert(denied);
        slp0.unregisterPoolId(POOL1);
        vm.expectRevert(denied);
        slp0.setBridgeVault(distributor);
        vm.expectRevert(denied);
        vault.setSlpPharosProxy(address(slp0));
        vm.expectRevert(denied);
        slp0.grantRole(guardianRole, address(this));
        vm.expectRevert(denied);
        vault.grantRole(guardianRole, address(this));

        vm.deal(address(this), 4 ether);
        _sendPassive(address(slp0), 1 ether);
        _sendPassive(address(vault), 1 ether);
        new ForceNative{value: 1 ether}(payable(address(slp0)));
        new ForceNative{value: 1 ether}(payable(address(vault)));
        vm.deal(STAKING, 1 ether);
        vm.prank(STAKING);
        _sendPassive(address(slp0), 1 ether); // Simulated native staking refund.
        vm.deal(address(slp0), 4 ether); // Simulated asynchronous node credit.
        assertEq(address(slp0).balance, 4 ether);
        assertEq(address(vault).balance, 2 ether);
        assertEq(slp0.totalRewardClaimed(), 0);
        assertEq(_lastClaimBlock(slp0), 0);
        assertEq(slp0.totalRewardTransferred(), 0);
        assertEq(vault.pendingReportableRewards(), 0);
        assertEq(oracle.updateCallCount(), 0);
        assertTrue(slp0.paused());
        assertTrue(vault.paused());
        assertEq(slp0.registeredPools().length, 2);
        assertEq(slp0.getBridgeVault(), owner);
        assertEq(slp0.getRewardsVault(), address(vault));
        assertEq(vault.getSlpPharosProxy(), address(slp1));
        assertEq(vault.getWPROS(), wpros);
        assertEq(vault.getVTokenOracle(), address(oracle));
    }

    function _activeSlpCalls() private pure returns (bytes[] memory calls) {
        bytes32[] memory pools = _pools();
        calls = new bytes[](12);
        calls[0] = abi.encodeCall(SlpPharosProxy.bond, (POOL0, 1 ether));
        calls[1] = abi.encodeCall(SlpPharosProxy.batchBond, (pools, _amounts(1 ether, 1 ether)));
        calls[2] = abi.encodeWithSignature("unbond(bytes32)", POOL0);
        calls[3] = abi.encodeWithSignature("batchUnbond(bytes32[])", pools);
        calls[4] = abi.encodeCall(SlpPharosProxy.claim, (POOL0));
        calls[5] = abi.encodeCall(SlpPharosProxy.batchClaim, (pools));
        calls[6] = abi.encodeCall(SlpPharosProxy.settleReward, (POOL0));
        calls[7] = abi.encodeCall(SlpPharosProxy.batchSettleReward, (pools));
        calls[8] = abi.encodeCall(SlpPharosProxy.transferBack, (1 ether));
        calls[9] = abi.encodeCall(SlpPharosProxy.transferToRewardsVault, (1 ether));
        calls[10] = abi.encodeCall(SlpPharosProxy.claimReward, (POOL0));
        calls[11] = abi.encodeCall(SlpPharosProxy.batchClaimReward, (pools));
    }

    function _activeState() private view returns (bytes32) {
        return keccak256(abi.encode(
            slp0.totalBonded(), slp0.totalUnbonded(), slp0.totalRewardClaimed(), slp0.totalRewardTransferred(),
            _lastClaimBlock(slp0), vault.pendingReportableRewards(), oracle.totalAmount(), oracle.updateCallCount(),
            address(slp0).balance, address(vault).balance, STAKING.balance, distributor.balance,
            staking.lastPoolId(), staking.lastDelegatedValue()
        ));
    }

    function _assertPausedCall(address target, bytes memory callData) private {
        (bool ok, bytes memory reason) = target.call(callData);
        assertFalse(ok);
        assertEq(reason, abi.encodeWithSelector(SlpPharosProxy.EnforcedPause.selector));
    }

    function _assertCompoundingDisabled() private {
        vm.expectRevert(abi.encodeWithSelector(SlpPharosProxy.DirectCompoundingDisabled.selector, POOL0));
        slp0.compoundRewards(POOL0);
    }

    function _assertPauseMask(IPauseControl[3] memory targets, uint256 mask) private view {
        for (uint256 i; i < targets.length; ++i) {
            assertEq(targets[i].paused(), mask & (1 << i) != 0);
        }
    }

    function _tryForward(SlpPharosProxy slp, bool blocked) private returns (uint256 moved) {
        uint256 cash = address(slp).balance;
        uint256 transferred = slp.totalRewardTransferred();
        uint256 pending = vault.pendingReportableRewards();
        uint256 vaultCash = address(vault).balance;
        if (blocked) vm.expectRevert(SlpPharosProxy.EnforcedPause.selector);
        slp.transferToRewardsVault(1 ether);
        moved = blocked ? 0 : 1 ether;
        assertEq(slp.totalRewardTransferred(), transferred + moved);
        assertEq(address(slp).balance, cash - moved);
        assertEq(vault.pendingReportableRewards(), pending + moved);
        assertEq(address(vault).balance, vaultCash + moved);
    }

    function _sendPassive(address target, uint256 amount) private {
        (bool ok,) = target.call{value: amount}("");
        assertTrue(ok);
    }

    function _removePool(bytes32 poolId) private {
        vm.prank(owner);
        slp0.unregisterPoolId(poolId);
    }

    function _denied(address account, bytes32 role) private pure returns (bytes memory) {
        return abi.encodeWithSignature("AccessControlUnauthorizedAccount(address,bytes32)", account, role);
    }

    function _newSlp(address implementation, address[] memory operators) private returns (SlpPharosProxy slp) {
        slp = SlpPharosProxy(payable(address(new ERC1967Proxy(
            implementation, abi.encodeCall(SlpPharosProxy.initialize, (owner, operators, distributor, address(vault)))
        ))));
        vm.startPrank(owner);
        slp.registerPoolId(POOL0);
        slp.registerPoolId(POOL1);
        vm.stopPrank();
    }

    function _setSource(uint256 offset, address source) private {
        vm.store(address(vault), bytes32(VAULT_STORAGE + offset), bytes32(uint256(uint160(source))));
    }

    function _claim(SlpPharosProxy slp, uint256 amount) private {
        staking.setClaimRewardAmount(amount);
        slp.claimReward(POOL0);
    }

    function _forwardQualified(SlpPharosProxy slp, uint256 amount) private {
        _claim(slp, amount);
        _nextBlock();
        vm.deal(address(slp), address(slp).balance + amount);
        slp.transferToRewardsVault(amount);
    }

    function _lastClaimBlock(SlpPharosProxy slp) private view returns (uint256) {
        return uint256(vm.load(address(slp), bytes32(PROXY_STORAGE + 8)));
    }

    function _nextBlock() private {
        vm.roll(vm.getBlockNumber() + 1);
    }

    function _assertUnreported(uint256 pending, uint256 cash) private view {
        assertEq(vault.pendingReportableRewards(), pending);
        assertEq(address(vault).balance, cash);
        assertEq(oracle.totalAmount(), 0);
        assertEq(oracle.updateCallCount(), 0);
        assertEq(address(slp0).balance, 0);
    }

    function _assertReturnEvents(
        address emitter, bytes32 historical, bytes32 supplemental, address destination, uint256 amount
    ) private {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGe(logs.length, 2);
        // Other contracts and route setters may log before the adjacent return pair.
        for (uint256 i; i + 2 < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length != 0) {
                assertNotEq(logs[i].topics[0], historical);
                assertNotEq(logs[i].topics[0], supplemental);
            }
        }
        _assertReturnLog(logs[logs.length - 2], emitter, historical, address(this), amount);
        _assertReturnLog(logs[logs.length - 1], emitter, supplemental, destination, amount);
    }

    function _assertReturnLog(Vm.Log memory entry, address emitter, bytes32 signature, address indexedAccount, uint256 amount)
        private pure
    {
        assertEq(entry.emitter, emitter);
        assertEq(entry.topics.length, 2);
        assertEq(entry.topics[0], signature);
        assertEq(entry.topics[1], bytes32(uint256(uint160(indexedAccount))));
        assertEq(entry.data, abi.encode(amount));
    }

    function _pools() private pure returns (bytes32[] memory result) {
        result = new bytes32[](2);
        result[0] = POOL0;
        result[1] = POOL1;
    }

    function _amounts(uint256 first, uint256 second) private pure returns (uint256[] memory result) {
        result = new uint256[](2);
        result[0] = first;
        result[1] = second;
    }
}
