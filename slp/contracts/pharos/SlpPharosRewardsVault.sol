/////////////////////////////////////////////////////////////////////////////////
//   ____   _____  ______  _____    ____    _____  _______     _____   ____    //
//  |  _ \ |_   _||  ____||  __ \  / __ \  / ____||__   __|   |_   _| / __ \   //
//  | |_) |  | |  | |__   | |__) || |  | || (___     | |        | |  | |  | |  //
//  |  _ <   | |  |  __|  |  _  / | |  | | \___ \    | |        | |  | |  | |  //
//  | |_) | _| |_ | |     | | \ \ | |__| | ____) |   | |    _  _| |_ | |__| |  //
//  |____/ |_____||_|     |_|  \_\ \____/ |_____/    |_|   (_)|_____| \____/   //
//                                                                             //
/////////////////////////////////////////////////////////////////////////////////
// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.28;

import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {StorageSlot} from "@openzeppelin/contracts/utils/StorageSlot.sol";
import {
    AccessControlEnumerableUpgradeable
} from "@openzeppelin/contracts-upgradeable/access/extensions/AccessControlEnumerableUpgradeable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import {IOracle} from "../interfaces/pharos/IOracle.sol";

interface ISlpRewardRoute {
    function getRewardsVault() external view returns (address);
}

contract SlpPharosRewardsVault is AccessControlEnumerableUpgradeable, ReentrancyGuardUpgradeable {
    /// @notice Storage structure for the SlpPharosRewardsVault contract.
    /// @custom:storage-location erc7201:bifrost.storage.SlpPharosRewardsVault
    struct SlpPharosRewardsVaultStorage {
        /// @notice Address of the WPROS token contract.
        address _WPROS;
        /// @notice Address of the _vTokenOracle contract.
        address _vTokenOracle;
        /// @notice Destination for the native proceeds of a reward report.
        address _slpPharosProxy;
        address _slp0RewardSource;
        address _slp1RewardSource;
        uint256 _pendingReportableRewards;
        bool _paused;
    }

    // keccak256(abi.encode(uint256(keccak256("bifrost.storage.SlpPharosRewardsVault")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant _STORAGE_LOCATION = 0xc9caa5aa7f245639b6131404c98b95a2e02b9e6b8426ecc4b7343ca4bf5dd200;
    bytes32 private constant _PROXY_ADMIN_SLOT = bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1);

    /// @notice Returns the storage location for SlpPharosRewardsVault.
    /// @return $ The storage location for SlpPharosRewardsVault.
    function getSlpPharosRewardsVaultStorage() private pure returns (SlpPharosRewardsVaultStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _STORAGE_LOCATION
        }
    }

    /// @notice The role required to perform actions in this contract.
    bytes32 public constant WHITELIST_ROLE = keccak256("WHITELIST_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    event Paused(address account);
    event Unpaused(address account);

    error EnforcedPause();
    error ExpectedPause();

    /// @notice Emitted when ETH is deposited to the contract.
    /// @param sender The address that deposited ETH.
    /// @param amount The amount of ETH deposited.
    event EthDeposited(address indexed sender, uint256 amount);
    /// @notice Emitted when the oracle is notified with qualified rewards.
    /// @param sender The address that triggered the oracle notification.
    /// @param amount The amount reported.
    event OracleNotified(address indexed sender, uint256 amount);
    event ReportForwardedTo(address indexed destination, uint256 amount);
    /// @notice Emitted when the slpPharosProxy address is set.
    /// @param sender The address that set the slpPharosProxy address.
    /// @param slpPharosProxy The new slpPharosProxy address.
    event SlpPharosProxySet(address indexed sender, address indexed slpPharosProxy);

    /// @notice Custom error for invalid address.
    error InvalidAddress();
    error UnauthorizedRewardSource();
    error InvalidRewardAmount();
    error InsufficientRewardBalance();
    error OnlyConstructing();
    error OnlyProxyAdmin();
    error WrongMigrationVersion(uint64 actual, uint64 expected);
    error InvalidRewardRoute();

    constructor() {
        _disableInitializers();
    }

    modifier onlyFromV1ProxyAdmin() {
        require(msg.sender == StorageSlot.getAddressSlot(_PROXY_ADMIN_SLOT).value, OnlyProxyAdmin());
        uint64 version = _getInitializedVersion();
        require(version == 1, WrongMigrationVersion(version, 1));
        _;
    }

    modifier whenNotPaused() {
        require(!paused(), EnforcedPause());
        _;
    }

    function paused() public view returns (bool) {
        return getSlpPharosRewardsVaultStorage()._paused;
    }

    function pause() external whenNotPaused {
        if (!hasRole(DEFAULT_ADMIN_ROLE, msg.sender)) _checkRole(GUARDIAN_ROLE);
        getSlpPharosRewardsVaultStorage()._paused = true;
        emit Paused(msg.sender);
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(paused(), ExpectedPause());
        getSlpPharosRewardsVaultStorage()._paused = false;
        emit Unpaused(msg.sender);
    }

    /// @notice Fallback function to receive ETH deposits.
    receive() external payable {
        emit EthDeposited(msg.sender, msg.value);
    }

    function depositRewards() external payable whenNotPaused nonReentrant {
        SlpPharosRewardsVaultStorage storage $ = getSlpPharosRewardsVaultStorage();
        require(
            msg.sender != address(0) && (msg.sender == $._slp0RewardSource || msg.sender == $._slp1RewardSource),
            UnauthorizedRewardSource()
        );
        require(msg.value != 0, InvalidRewardAmount());
        $._pendingReportableRewards += msg.value;
        emit EthDeposited(msg.sender, msg.value);
    }

    function pendingReportableRewards() external view returns (uint256) {
        return getSlpPharosRewardsVaultStorage()._pendingReportableRewards;
    }

    /// @notice Initializes the SlpPharosRewardsVault contract.
    /// @param _initialOwner The initial owner of the contract with DEFAULT_ADMIN_ROLE.
    /// @param _WPROS The address of the _WPROS contract.
    /// @param _vTokenOracle The address of the _vTokenOracle contract.
    /// @dev Call via initialization data during proxy construction.
    function initialize(
        address _initialOwner,
        address[] memory _whitelists,
        address _WPROS,
        address _vTokenOracle
    ) public initializer {
        require(address(this).code.length == 0, OnlyConstructing());
        require(_initialOwner != address(0), InvalidAddress());
        require(_WPROS != address(0), InvalidAddress());
        require(_vTokenOracle != address(0), InvalidAddress());

        __AccessControlEnumerable_init();
        __ReentrancyGuard_init();

        // Granting the DEFAULT_ADMIN_ROLE
        _grantRole(DEFAULT_ADMIN_ROLE, _initialOwner);
        // Granting the WHITELIST_ROLE
        for (uint256 i = 0; i < _whitelists.length; ++i) {
            require(_whitelists[i] != address(0), InvalidAddress());
            _grantRole(WHITELIST_ROLE, _whitelists[i]);
        }

        SlpPharosRewardsVaultStorage storage $ = getSlpPharosRewardsVaultStorage();
        $._WPROS = _WPROS;
        $._vTokenOracle = _vTokenOracle;
    }

    function migrateV2(address slp0, address slp1, address guardian) external onlyFromV1ProxyAdmin reinitializer(2) {
        require(guardian != address(0) && slp0 != address(0) && slp1 != address(0) && slp0 != slp1, InvalidAddress());
        SlpPharosRewardsVaultStorage storage $ = getSlpPharosRewardsVaultStorage();
        require(
            $._slpPharosProxy == slp0 && ISlpRewardRoute(slp0).getRewardsVault() == address(this)
                && ISlpRewardRoute(slp1).getRewardsVault() == address(this)
                && IOracle($._vTokenOracle).slp() == address(this),
            InvalidRewardRoute()
        );
        $._slp0RewardSource = slp0;
        $._slp1RewardSource = slp1;
        _grantRole(GUARDIAN_ROLE, guardian);
    }

    /// @notice Notifies the oracle with all pending qualified rewards.
    function notifyOracle() external nonReentrant onlyRole(WHITELIST_ROLE) {
        _report(getSlpPharosRewardsVaultStorage()._pendingReportableRewards);
    }

    /// @notice Notifies the oracle with a specified amount of pending qualified rewards.
    function notifyOracle(uint256 amount) external nonReentrant onlyRole(WHITELIST_ROLE) {
        _report(amount);
    }

    function _report(uint256 amount) private whenNotPaused {
        SlpPharosRewardsVaultStorage storage $ = getSlpPharosRewardsVaultStorage();
        require($._slpPharosProxy != address(0), InvalidAddress());
        uint256 pending = $._pendingReportableRewards;
        require(amount != 0 && amount <= pending, InvalidRewardAmount());
        require(address(this).balance >= pending, InsufficientRewardBalance());
        $._pendingReportableRewards = pending - amount;
        IOracle($._vTokenOracle).update($._WPROS, amount);
        address payable destination = payable($._slpPharosProxy);
        Address.sendValue(destination, amount);

        emit OracleNotified(msg.sender, amount);
        emit ReportForwardedTo(destination, amount);
    }

    /// @notice Sets the slpPharosProxy address
    /// @param _slpPharosProxy The new slpPharosProxy address, must not be the zero address.
    /// @dev Only accounts with the DEFAULT_ADMIN_ROLE can call this function.
    function setSlpPharosProxy(address _slpPharosProxy) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _setSlpPharosProxy(_slpPharosProxy);
    }

    /// @notice Returns the address of the WPROS token contract.
    /// @return The address of the WPROS token contract.
    function getWPROS() external view returns (address) {
        return getSlpPharosRewardsVaultStorage()._WPROS;
    }

    /// @notice Returns the address of the vTokenOracle contract.
    /// @return The address of the vTokenOracle contract.
    function getVTokenOracle() external view returns (address) {
        return getSlpPharosRewardsVaultStorage()._vTokenOracle;
    }

    /// @notice Returns the address of the slpPharosProxy contract.
    /// @return The address of the slpPharosProxy contract.
    function getSlpPharosProxy() external view returns (address) {
        return getSlpPharosRewardsVaultStorage()._slpPharosProxy;
    }

    /// @notice Internal function to set the slpPharosProxy address.
    /// @param _slpPharosProxy The new slpPharosProxy address.
    /// @dev Reverts with InvalidAddress for the zero address.
    /// @dev Emits a SlpPharosProxySet event upon successful update.
    function _setSlpPharosProxy(address _slpPharosProxy) private {
        require(_slpPharosProxy != address(0), InvalidAddress());
        SlpPharosRewardsVaultStorage storage $ = getSlpPharosRewardsVaultStorage();
        $._slpPharosProxy = _slpPharosProxy;

        emit SlpPharosProxySet(msg.sender, _slpPharosProxy);
    }
}
