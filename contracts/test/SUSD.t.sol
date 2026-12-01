// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SUSD.sol";

contract MockVaultForSUSD {
    address public immutable susd;

    constructor(address susd_) { susd = susd_; }
    function mint(SUSD token, address to, uint256 amount) external {
        token.mint(to, amount);
    }

    function burn(SUSD token, address from, uint256 amount) external {
        token.burnFrom(from, amount);
    }
}

contract MockVaultTransferHelper {
    function transferFromUser(SUSD token, address from, address to, uint256 amount) external {
        require(token.transferFrom(from, to, amount), "TRANSFER_FROM_FAILED");
    }
}

contract SUSDTest {
    SUSD private token;
    MockVaultForSUSD private vault;
    MockVaultTransferHelper private transferHelper;

    function setUp() public {
        token = new SUSD();
        vault = new MockVaultForSUSD(address(token));
        transferHelper = new MockVaultTransferHelper();
        token.configureVault(address(vault));
    }

    function testOnlyConfiguredVaultCanMint() public {
        (bool ok,) = address(token).call(
            abi.encodeWithSelector(token.mint.selector, address(this), 1 ether)
        );
        require(!ok, "NON_VAULT_MINTED");
        vault.mint(token, address(this), 3 ether);
        require(token.balanceOf(address(this)) == 3 ether, "MINT_BALANCE_WRONG");
        require(token.totalSupply() == 3 ether, "SUPPLY_WRONG");
    }

    function testVaultCanBurnSettledAmount() public {
        vault.mint(token, address(this), 3 ether);
        vault.burn(token, address(this), 2 ether);
        require(token.balanceOf(address(this)) == 1 ether, "BURN_BALANCE_WRONG");
        require(token.totalSupply() == 1 ether, "BURN_SUPPLY_WRONG");
    }

    function testVaultMustReferenceThisSUSDToken() public {
        SUSD otherToken = new SUSD();
        MockVaultForSUSD wrongVault = new MockVaultForSUSD(address(otherToken));
        SUSD freshToken = new SUSD();
        (bool ok,) = address(freshToken).call(
            abi.encodeWithSelector(freshToken.configureVault.selector, address(wrongVault))
        );
        require(!ok, "WRONG_TOKEN_VAULT_BOUND");
        require(freshToken.vault() == address(0), "FAILED_BINDING_CHANGED_STATE");
    }

    function testVaultCannotBeReplaced() public {
        MockVaultForSUSD second = new MockVaultForSUSD(address(token));
        (bool ok,) = address(token).call(
            abi.encodeWithSelector(token.configureVault.selector, address(second))
        );
        require(!ok, "VAULT_REPLACED");
    }

    function testTransfersAndAllowances() public {
        vault.mint(token, address(this), 5 ether);
        address recipient = address(0xBEEF);
        token.approve(address(transferHelper), 2 ether);
        transferHelper.transferFromUser(token, address(this), recipient, 2 ether);
        require(token.balanceOf(recipient) == 2 ether, "TRANSFER_FROM_FAILED");
    }
}
