// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SOBYVault.sol";

contract MarketStressToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function decimals() external pure returns (uint8) { return 18; }
    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }
    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }
    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "BALANCE");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(allowance[from][msg.sender] >= amount, "ALLOWANCE");
        allowance[from][msg.sender] -= amount;
        require(balanceOf[from] >= amount, "BALANCE");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract MarketStressSUSD is MarketStressToken {
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "BURN_BALANCE");
        balanceOf[account] -= amount;
    }
}

contract MarketStressValuation {
    uint256 public price = 2 ether;
    bool public valid = true;
    function set(uint256 nextPrice, bool nextValid) external {
        price = nextPrice;
        valid = nextValid;
    }
    function collateralPriceSUSDWad() external view returns (uint256, bool) {
        return (price, valid);
    }
    function liquidationPriceSUSDWad() external view returns (uint256, bool) {
        return (price, valid);
    }
}

contract MarketStressLiquidator {
    function liquidate(MarketStressSUSD susd, SOBYVault vault, address account, uint256 amount) external {
        susd.approve(address(vault), amount);
        vault.liquidate(account, amount);
    }
}

contract MarketStressBorrower {
    MarketStressToken private collateral;
    SOBYVault private vault;

    constructor(MarketStressToken collateral_, SOBYVault vault_) {
        collateral = collateral_;
        vault = vault_;
    }

    function open(uint256 collateralAmount, uint256 debtAmount) external {
        collateral.approve(address(vault), collateralAmount);
        vault.deposit(collateralAmount);
        vault.borrow(debtAmount);
    }

    function withdraw(uint256 amount) external {
        vault.withdraw(amount);
    }
}

/// @notice Bounded vault-level stress regression: market valuation changes feed LTV and liquidation.
contract SOBYVaultMarketStressTest {
    MarketStressToken private collateral;
    MarketStressSUSD private susd;
    MarketStressValuation private market;
    SOBYVault private vault;

    function setUp() public {
        collateral = new MarketStressToken();
        susd = new MarketStressSUSD();
        market = new MarketStressValuation();
        vault = new SOBYVault(
            address(collateral), address(susd), address(market),
            1_000, 30_000, 500, 1_000_000 ether, 100_000 ether
        );
        collateral.mint(address(this), 100 ether);
        collateral.approve(address(vault), type(uint256).max);
    }

    function testMarketMarkdownBlocksBorrowAndCrossesLiquidationBoundary() public {
        vault.deposit(100 ether);
        vault.borrow(20 ether); // 10% LTV at 2 SUSD/WSOBY.

        market.set(0.60 ether, true); // 60 SUSD collateral value / 20 debt = exactly 300%.
        (bool atBoundary,) = address(this).call(
            abi.encodeWithSelector(this.liquidateSelf.selector, 1 ether)
        );
        require(!atBoundary, "LIQUIDATION_AT_EXACT_THRESHOLD");

        market.set(0.59 ether, true); // 295% collateral ratio: below 300% threshold.
        (bool extraBorrow,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!extraBorrow, "BORROW_ALLOWED_AFTER_MARKDOWN");

        (uint256 value, uint256 debt, uint256 ratio, bool oracleValid) =
            vault.positionHealth(address(this));
        require(oracleValid && value == 59 ether && debt == 20 ether, "MARKET_HEALTH_VALUE_MISMATCH");
        require(ratio == 29_500, "MARKET_HEALTH_RATIO_MISMATCH");

        MarketStressLiquidator liquidator = new MarketStressLiquidator();
        susd.mint(address(liquidator), 2 ether);
        liquidator.liquidate(susd, vault, address(this), 1 ether);
        (uint256 collateralLeft, uint256 debtLeft) = vault.positions(address(this));
        require(debtLeft == 19 ether, "LIQUIDATION_DID_NOT_REDUCE_DEBT");
        require(collateralLeft < 100 ether, "LIQUIDATION_DID_NOT_SEIZE_COLLATERAL");
        require(vault.totalDebt() == debtLeft, "TOTAL_DEBT_NOT_RECONCILED");
        require(vault.totalBadDebt() == 0, "UNEXPECTED_BAD_DEBT");
    }

    function testOracleFailureBlocksRiskActionsButNotRepaymentAfterStress() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        market.set(0, false);

        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        (bool liquidationOk,) = address(vault).call(
            abi.encodeWithSelector(this.liquidateSelf.selector, 1 ether)
        );
        require(!borrowOk && !liquidationOk, "RISK_ACTION_DURING_ORACLE_FAILURE");

        susd.approve(address(vault), 2 ether);
        vault.repay(2 ether);
        require(vault.totalDebt() == 8 ether, "REPAYMENT_BLOCKED_DURING_ORACLE_FAILURE");
        (uint256 lockedCollateral, uint256 remainingDebt) = vault.positions(address(this));
        require(lockedCollateral == 100 ether && remainingDebt == 8 ether, "OUTAGE_ACCOUNTING_MISMATCH");
    }

    function testBadDebtFreezesWithdrawalsFromOtherDebtBearingPositions() public {
        vault.deposit(100 ether);
        vault.borrow(20 ether);

        MarketStressBorrower other = new MarketStressBorrower(collateral, vault);
        collateral.mint(address(other), 100 ether);
        other.open(100 ether, 10 ether);

        // Collapse the market valuation so the first position exhausts its
        // collateral during liquidation and leaves a recorded residual deficit.
        market.set(0.00001 ether, true);
        MarketStressLiquidator liquidator = new MarketStressLiquidator();
        susd.mint(address(liquidator), 1 ether);
        liquidator.liquidate(susd, vault, address(this), 1 ether);
        require(vault.totalBadDebt() > 0, "BAD_DEBT_NOT_RECORDED");

        (bool withdrawOk,) = address(other).call(
            abi.encodeWithSelector(other.withdraw.selector, 1 ether)
        );
        require(!withdrawOk, "WITHDRAW_ALLOWED_DURING_BAD_DEBT");
        require(vault.totalDebt() > 0, "DEBT_ACCOUNTING_LOST");
    }

    function liquidateSelf(uint256 amount) external {
        // Helper deliberately called through an external self-call so expected reverts
        // can be asserted without a testing-framework dependency.
        susd.approve(address(vault), amount);
        vault.liquidate(address(this), amount);
    }
}
