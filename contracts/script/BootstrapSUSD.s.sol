// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface VmSUSDBootstrap {
    function startBroadcast(address signer) external;
    function stopBroadcast() external;
    function envAddress(string calldata name) external returns (address);
    function envUint(string calldata name) external returns (uint256);
}

interface IWSOBYBootstrap {
    function decimals() external view returns (uint8);
    function deposit() external payable;
    function approve(address spender, uint256 amount) external returns (bool);
}

interface ISOBYVaultBootstrap {
    function admin() external view returns (address);
    function collateralToken() external view returns (address);
    function bootstrapDebtCap() external view returns (uint256);
    function totalDebt() external view returns (uint256);
    function bootstrapUsed() external view returns (bool);
    function bootstrapIssue(uint256 collateralAmount, uint256 susdAmount, address recipient) external;
}

/// @notice Wraps native SOBY and performs the vault's single capped bootstrap issuance.
/// @dev Run only after DeploySUSD.s.sol has been reviewed and deployed. The recipient should
///      normally be the wallet that will seed the first pool. This script does not add liquidity.
contract BootstrapSUSD {
    bool private constant BOOTSTRAP_APPROVED = true;
    VmSUSDBootstrap private constant vm =
        VmSUSDBootstrap(address(uint160(uint256(keccak256("hevm cheat code")))));

    function run() external {
        require(BOOTSTRAP_APPROVED, "SUSD_BOOTSTRAP: RELEASE_GATE_LOCKED");
        require(block.chainid == 357812033857, "SUSD_BOOTSTRAP: WRONG_CHAIN_ID");
        address wsobyAddress = vm.envAddress("WSOBY_ADDRESS");
        address vaultAddress = vm.envAddress("SUSD_VAULT_ADDRESS");
        address adminAddress = vm.envAddress("SUSD_ADMIN_ADDRESS");
        address recipient = vm.envAddress("SUSD_BOOTSTRAP_RECIPIENT");
        uint256 collateralAmount = vm.envUint("SUSD_BOOTSTRAP_WSOBY_AMOUNT");
        uint256 susdAmount = vm.envUint("SUSD_BOOTSTRAP_MINT_AMOUNT");

        require(wsobyAddress.code.length > 0 && vaultAddress.code.length > 0, "SUSD_BOOTSTRAP: BAD_CONTRACT");
        require(adminAddress != address(0), "SUSD_BOOTSTRAP: ZERO_ADMIN");
        require(adminAddress.balance >= collateralAmount, "SUSD_BOOTSTRAP: INSUFFICIENT_NATIVE_SOBY");
        require(recipient != address(0), "SUSD_BOOTSTRAP: ZERO_RECIPIENT");
        require(IWSOBYBootstrap(wsobyAddress).decimals() == 18, "SUSD_BOOTSTRAP: WSOBY_DECIMALS");
        require(collateralAmount > 0 && susdAmount > 0, "SUSD_BOOTSTRAP: ZERO_AMOUNT");
        require(collateralAmount / 100 >= susdAmount, "SUSD_BOOTSTRAP: COLLATERAL_RATIO_100_TO_1");
        ISOBYVaultBootstrap vault = ISOBYVaultBootstrap(vaultAddress);
        require(vault.collateralToken() == wsobyAddress, "SUSD_BOOTSTRAP: COLLATERAL_MISMATCH");
        require(vault.admin() == adminAddress, "SUSD_BOOTSTRAP: ADMIN_MISMATCH");
        require(vault.totalDebt() == 0, "SUSD_BOOTSTRAP: DEBT_ALREADY_EXISTS");
        require(vault.bootstrapDebtCap() >= susdAmount, "SUSD_BOOTSTRAP: ABOVE_CAP");
        require(!vault.bootstrapUsed(), "SUSD_BOOTSTRAP: ALREADY_USED");

        vm.startBroadcast(adminAddress);
        IWSOBYBootstrap wsoby = IWSOBYBootstrap(wsobyAddress);
        wsoby.deposit{value: collateralAmount}();
        require(wsoby.approve(vaultAddress, collateralAmount), "SUSD_BOOTSTRAP: APPROVAL_FAILED");
        vault.bootstrapIssue(collateralAmount, susdAmount, recipient);
        vm.stopBroadcast();
    }
}
