// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SOBYVault.sol";

contract MockVaultToken {
    function decimals() external pure returns (uint8) { return 18; }
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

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
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "ALLOWANCE");
        allowance[from][msg.sender] = allowed - amount;
        require(balanceOf[from] >= amount, "BALANCE");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract MockVaultSUSD is MockVaultToken {
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "BURN_BALANCE");
        balanceOf[account] -= amount;
    }
}

contract MockSOBYValuation {
    uint256 public priceWad = 2 ether;
    bool public valid = true;
    uint256 public liquidationPriceWad = 2 ether;
    bool public liquidationValid = true;
    uint256 public susdUsdPriceValue = 1 ether;
    bool public susdUsdValid = true;

    function set(uint256 price, bool isValid) external {
        priceWad = price;
        valid = isValid;
        liquidationPriceWad = price;
        liquidationValid = isValid;
    }

    function setIndependent(uint256 usdPrice, bool usdValid, uint256 susdPrice, bool susdValid) external {
        priceWad = usdPrice;
        valid = usdValid;
        liquidationPriceWad = susdPrice;
        liquidationValid = susdValid;
    }

    function setSusdUsdPrice(uint256 price, bool isValid) external {
        susdUsdPriceValue = price;
        susdUsdValid = isValid;
    }

    function collateralUsdPriceWad() external view returns (uint256, bool) {
        return (priceWad, valid);
    }

    function susdUsdPriceWad() external view returns (uint256, bool) {
        return (susdUsdPriceValue, susdUsdValid);
    }

    function liquidationPriceSUSDWad() external view returns (uint256, bool) {
        return (liquidationPriceWad, liquidationValid);
    }
}

contract SOBYVaultLiquidator {
    function approveAndLiquidate(MockVaultSUSD susd, SOBYVault vault, address account, uint256 amount) external {
        susd.approve(address(vault), amount);
        vault.liquidate(account, amount);
    }
}

contract SOBYVaultRepayer {
    function repayFor(MockVaultSUSD susd, SOBYVault vault, address account, uint256 amount) external {
        susd.approve(address(vault), amount);
        vault.repayFor(account, amount);
    }
}


contract SOBYVaultBorrower {
    function open(MockVaultToken collateral, SOBYVault vault, uint256 collateralAmount, uint256 debtAmount) external {
        collateral.approve(address(vault), collateralAmount);
        vault.deposit(collateralAmount);
        vault.borrow(debtAmount);
    }
}

contract SOBYVaultTest {
    MockVaultToken private collateral;
    MockVaultSUSD private susd;
    MockSOBYValuation private valuation;
    SOBYVault private vault;

    function setUp() public {
        collateral = new MockVaultToken();
        susd = new MockVaultSUSD();
        valuation = new MockSOBYValuation();
        vault = new SOBYVault(
            address(collateral),
            address(susd),
            address(valuation),
            1_000,  // 10% maximum LTV
            30_000, // 300% liquidation ratio
            500,    // 5% liquidation incentive
            1_000_000 ether
        );
        collateral.mint(address(this), 100 ether);
        collateral.approve(address(vault), type(uint256).max);
    }

    function testDepositBorrowRepayAndWithdraw() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        require(susd.balanceOf(address(this)) == 10 ether, "BORROW_BALANCE");
        susd.approve(address(vault), 4 ether);
        vault.repay(4 ether);
        require(vault.totalDebt() == 6 ether, "REPAY_DEBT");
        vault.withdraw(10 ether);
        require(collateral.balanceOf(address(this)) == 10 ether, "WITHDRAW_BALANCE");
    }

    function testBorrowFailsClosedWhenOracleInvalid() public {
        vault.deposit(100 ether);
        valuation.set(2 ether, false);
        (bool ok,) = address(vault).call(abi.encodeWithSelector(vault.borrow.selector, 1 ether));
        require(!ok, "BORROWED_WITH_INVALID_ORACLE");
    }

    function testLiquidationPaysSUSDAndSeizesCollateralWithoutSellingIt() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        // $0.20 per collateral token makes $20 collateral against $10 debt (200%).
        valuation.set(0.2 ether, true);
        // A borrowing/emergency pause must not block a valid-price liquidation.
        vault.setPaused(true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 2 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(debtLeft == 9 ether, "LIQUIDATION_DEBT");
        require(collateralLeft < 100 ether, "COLLATERAL_NOT_SEIZED");
        require(susd.balanceOf(address(vault)) == 0, "SUSD_NOT_BURNED");
    }

    function testRepaymentWorksWhenOracleInvalidAndPaused() public {
        vault.deposit(100 ether);
        vault.borrow(5 ether);
        susd.approve(address(vault), 5 ether);
        valuation.set(0, false);
        vault.setPaused(true);
        vault.repay(5 ether);
        require(vault.totalDebt() == 0, "REPAY_BLOCKED");
    }



    function testBorrowConvertsSUSDUnitsToUSDBeforeApplyingLtv() public {
        vault.deposit(100 ether);
        valuation.setSusdUsdPrice(1.05 ether, true);

        // $200 collateral supports at most $20 debt. At $1.05 per SUSD,
        // 1.9 SUSD is within the cap, but another 0.01 SUSD is not.
        vault.borrow(1.9 ether);
        (bool overLimit,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 0.01 ether)
        );
        require(!overLimit, "LTV_IGNORED_SUSD_UNIT_PRICE");
        require(vault.totalDebt() == 1.9 ether, "USD_DEBT_CAP_ACCOUNTING");
    }

    function testWithdrawalRechecksDebtUsdAfterSUSDPriceMovesAboveDollar() public {
        vault.deposit(100 ether);
        vault.borrow(2 ether);
        // The position is exactly at 10% LTV when SUSD is $1.
        valuation.setSusdUsdPrice(1.05 ether, true);
        // Leaving only 10 WSOBY is $20 collateral; 2 SUSD now represents $2.10 debt,
        // so the withdrawal must fail rather than treating 2 SUSD as $2.
        (bool ok,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 90 ether)
        );
        require(!ok, "WITHDRAW_IGNORED_SUSD_UNIT_PRICE");
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether && debtLeft == 2 ether, "WITHDRAW_CHANGED_STATE");
    }


    function testDebtValuationRoundsUpAtTheLtvBoundary() public {
        vault.deposit(10 wei);
        valuation.set(1 ether, true);
        valuation.setSusdUsdPrice(1 ether + 1, true);

        // 10 wei of collateral at $1 supports exactly 1 wei of debt at
        // 10% LTV. The 1-wei SUSD price premium makes that debt worth 2 wei
        // after upward rounding, so the borrow must fail.
        (bool ok,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!ok, "DEBT_ROUNDING_CREATED_BORROWING_CAPACITY");
        require(vault.totalDebt() == 0, "FAILED_BORROW_CHANGED_DEBT");
    }

    function testBorrowCannotExceedCollateralLtv() public {
        vault.deposit(100 ether);
        // 100 WSOBY at $2 with 10% LTV supports at most 20 SUSD.
        vault.borrow(20 ether);
        (bool ok,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!ok, "BORROW_EXCEEDED_LTV");
        require(vault.totalDebt() == 20 ether, "DEBT_CHANGED");
    }

    function testPauseBlocksBorrowAndDebtBackedWithdrawal() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        vault.setPaused(true);

        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        (bool withdrawOk,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!borrowOk, "BORROW_DURING_PAUSE");
        require(!withdrawOk, "WITHDRAW_DURING_PAUSE");
        require(vault.totalDebt() == 10 ether, "DEBT_CHANGED");
    }

    function testDeepCrashPartiallyLiquidatesAndRecordsBadDebt() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        // At 1 wei of SUSD per WSOBY, the 100 WSOBY position is worth
        // only 100 wei. The liquidator can repay 95 wei, but the remaining
        // 0.25 WSOBY rounds below 1 wei of repay capacity and must stay escrowed.
        valuation.set(1, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 10 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 0.25 ether, "DUST_SHOULD_REMAIN_ESCROWED");
        require(debtLeft > 9 ether && debtLeft < 10 ether, "BAD_DEBT_AMOUNT");
        require(vault.totalDebt() == debtLeft, "TOTAL_DEBT_MISMATCH");
        require(vault.totalBadDebt() == debtLeft, "BAD_DEBT_NOT_RECORDED");
        require(vault.badDebtByAccount(address(this)) == debtLeft, "ACCOUNT_BAD_DEBT_MISMATCH");
        // Any residual dust stays escrowed; the liquidator receives only the
        // collateral paid for by the SUSD amount actually transferred and burned.
        require(collateral.balanceOf(address(vault)) == collateralLeft, "DUST_NOT_RETAINED");
        require(collateral.balanceOf(address(liquidator)) + collateralLeft == 100 ether,
            "UNPAID_COLLATERAL_TRANSFERRED");
    }

    function testBadDebtFreezesBorrowingUntilActuallyRepaid() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.set(0.01 ether, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 10 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);

        collateral.mint(address(this), 100 ether);
        vault.deposit(100 ether);
        (bool borrowWhileBadDebt,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!borrowWhileBadDebt, "BORROW_ALLOWED_WITH_BAD_DEBT");

        susd.approve(address(vault), type(uint256).max);
        vault.repay(type(uint256).max);
        require(vault.totalBadDebt() == 0, "BAD_DEBT_NOT_CLEARED");
        require(vault.totalDebt() == 0, "DEBT_NOT_CLEARED");

        // Borrowing can resume only after the deficit is fully repaid with real SUSD.
        vault.borrow(0.1 ether);
        require(vault.totalDebt() == 0.1 ether, "BORROW_DID_NOT_RESUME");
    }


    function testSUSDDepegBlocksBorrowButDoesNotBlockMarketPricedLiquidation() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        // The independent USD reference is depegged/invalid, but the direct SOBY/SUSD
        // TWAP remains valid. Liquidation is settled in SUSD units on both sides.
        valuation.setIndependent(0, false, 0.2 ether, true);
        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!borrowOk, "BORROW_ALLOWED_WITH_DEPEGGED_REFERENCE");

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 2 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(debtLeft == 9 ether, "DEPEG_LIQUIDATION_DID_NOT_REPAY");
        require(collateralLeft < 100 ether, "DEPEG_LIQUIDATION_DID_NOT_SEIZE");
    }

    function testDustPositionCannotTransferCollateralWithoutSUSDRepayment() public {
        vault.deposit(100 ether);
        // Borrow and withdraw down to 1 WSOBY while the oracle price is high and valid.
        valuation.set(200 ether, true);
        vault.borrow(10 ether);
        vault.withdraw(99 ether);
        // A positive one-wei market price makes the remaining 1 WSOBY worth
        // less than one wei of SUSD after 18-decimal normalization.
        valuation.set(1, true);
        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 10 ether);
        (bool ok,) = address(liquidator).call(
            abi.encodeWithSelector(
                liquidator.approveAndLiquidate.selector,
                susd, vault, address(this), 1 ether
            )
        );
        require(!ok, "ZERO_VALUE_COLLATERAL_LIQUIDATED");
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 1 ether, "DUST_COLLATERAL_MOVED_WITHOUT_REPAYMENT");
        require(debtLeft == 10 ether, "DUST_DEBT_CHANGED");
        require(collateral.balanceOf(address(liquidator)) == 0, "LIQUIDATOR_RECEIVED_FREE_COLLATERAL");
    }

    function testRepeatedPartialLiquidationsPreserveDebtAndCollateralAccounting() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.set(0.2 ether, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 5 ether);

        uint256 previousCollateral = 100 ether;
        for (uint256 i = 0; i < 5; i++) {
            liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);
            (uint256 collateralLeft, uint256 debtLeft) = _position();
            require(collateralLeft < previousCollateral, "COLLATERAL_NOT_REDUCED");
            require(collateralLeft > 0, "COLLATERAL_EXHAUSTED_EARLY");
            require(debtLeft == 9 ether - i * 1 ether, "REPEATED_DEBT_MISMATCH");
            require(vault.totalDebt() == debtLeft, "REPEATED_TOTAL_DEBT_MISMATCH");
            require(vault.totalBadDebt() == 0, "FALSE_BAD_DEBT");
            previousCollateral = collateralLeft;
        }

        (uint256 finalCollateral,) = _position();
        require(collateral.balanceOf(address(vault)) == finalCollateral, "VAULT_COLLATERAL_MISMATCH");
        require(collateral.balanceOf(address(liquidator)) == 100 ether - finalCollateral,
            "LIQUIDATOR_COLLATERAL_MISMATCH");
    }

    function testRepayForCanClearRecordedBadDebt() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.set(0.01 ether, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 10 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);

        uint256 deficit = vault.badDebtByAccount(address(this));
        require(deficit > 0, "NO_BAD_DEBT_TO_REPAY");

        SOBYVaultRepayer repayer = new SOBYVaultRepayer();
        susd.mint(address(repayer), deficit);
        repayer.repayFor(susd, vault, address(this), deficit);

        require(vault.badDebtByAccount(address(this)) == 0, "ACCOUNT_BAD_DEBT_REMAINS");
        require(vault.totalBadDebt() == 0, "GLOBAL_BAD_DEBT_REMAINS");
        require(vault.totalDebt() == 0, "DEBT_REMAINS");
    }


    function testMultipleAccountsBadDebtFreezesBorrowingUntilEveryDeficitIsRepaid() public {
        SOBYVaultBorrower borrowerA = new SOBYVaultBorrower();
        SOBYVaultBorrower borrowerB = new SOBYVaultBorrower();
        collateral.mint(address(borrowerA), 100 ether);
        collateral.mint(address(borrowerB), 100 ether);
        borrowerA.open(collateral, vault, 100 ether, 10 ether);
        borrowerB.open(collateral, vault, 100 ether, 10 ether);

        // The test contract is a third, healthy account. Its borrowing must be
        // frozen by deficits created in either of the other accounts.
        vault.deposit(100 ether);
        valuation.set(0.01 ether, true);
        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 2 ether);
        liquidator.approveAndLiquidate(susd, vault, address(borrowerA), 1 ether);
        liquidator.approveAndLiquidate(susd, vault, address(borrowerB), 1 ether);

        uint256 deficitA = vault.badDebtByAccount(address(borrowerA));
        uint256 deficitB = vault.badDebtByAccount(address(borrowerB));
        require(deficitA > 0 && deficitB > 0, "BOTH_ACCOUNT_DEFICITS_REQUIRED");
        require(vault.totalBadDebt() == deficitA + deficitB, "GLOBAL_DEFICIT_SUM_MISMATCH");

        (bool borrowBlocked,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!borrowBlocked, "BORROW_ALLOWED_WITH_MULTIPLE_DEFICITS");

        SOBYVaultRepayer repayer = new SOBYVaultRepayer();
        susd.mint(address(repayer), deficitA + deficitB);
        uint256 halfDeficit = deficitA / 2;
        repayer.repayFor(susd, vault, address(borrowerA), halfDeficit);
        require(vault.totalBadDebt() == deficitA + deficitB - halfDeficit, "PARTIAL_REPAY_GLOBAL_BAD_DEBT");
        (bool stillBlocked,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!stillBlocked, "BORROW_RESUMED_BEFORE_ALL_DEFICITS_CLEARED");

        repayer.repayFor(susd, vault, address(borrowerA), type(uint256).max);
        require(vault.badDebtByAccount(address(borrowerA)) == 0, "ACCOUNT_A_DEFICIT_REMAINS");
        require(vault.totalBadDebt() == deficitB, "ACCOUNT_B_DEFICIT_NOT_PRESERVED");
        (bool oneAccountStillBlocked,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!oneAccountStillBlocked, "BORROW_RESUMED_WITH_ACCOUNT_B_DEFICIT");

        repayer.repayFor(susd, vault, address(borrowerB), type(uint256).max);
        require(vault.badDebtByAccount(address(borrowerB)) == 0, "ACCOUNT_B_DEFICIT_REMAINS");
        require(vault.totalBadDebt() == 0, "GLOBAL_DEFICIT_NOT_CLEARED");
        require(vault.totalDebt() == 0, "TOTAL_DEBT_NOT_CLEARED");

        // At the current conservative price, the third account may borrow only
        // the amount supported by its remaining collateral after global recovery.
        vault.borrow(0.01 ether);
        require(vault.totalDebt() == 0.01 ether, "BORROW_DID_NOT_RESUME_AFTER_FULL_RECOVERY");
    }

    function testFuzzLiquidationNeverOverTransfersCollateral(uint96 priceSeed, uint96 debtSeed) public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);

        uint256 priceWad = 0.01 ether + (uint256(priceSeed) % 0.24 ether);
        uint256 requestedDebt = 1 wei + (uint256(debtSeed) % 10 ether);
        valuation.set(priceWad, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 10 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), requestedDebt);

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft <= 100 ether, "COLLATERAL_OVERDRAWN");
        require(collateral.balanceOf(address(vault)) == collateralLeft, "VAULT_BALANCE_MISMATCH");
        require(collateral.balanceOf(address(liquidator)) == 100 ether - collateralLeft,
            "LIQUIDATOR_BALANCE_MISMATCH");
        require(vault.totalDebt() == debtLeft, "FUZZ_TOTAL_DEBT_MISMATCH");
        require(debtLeft < 10 ether, "DEBT_NOT_REDUCED");
    }

    function testLiquidationFailsClosedWhenMarketOracleIsInvalid() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.setIndependent(2 ether, true, 0, false);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 2 ether);
        (bool ok,) = address(liquidator).call(
            abi.encodeWithSelector(
                liquidator.approveAndLiquidate.selector,
                susd, vault, address(this), 1 ether
            )
        );
        require(!ok, "LIQUIDATED_WITH_INVALID_MARKET_ORACLE");

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether, "COLLATERAL_MOVED_ON_ORACLE_FAILURE");
        require(debtLeft == 10 ether, "DEBT_CHANGED_ON_ORACLE_FAILURE");
        require(collateral.balanceOf(address(vault)) == 100 ether, "VAULT_COLLATERAL_CHANGED");
        require(collateral.balanceOf(address(liquidator)) == 0, "LIQUIDATOR_RECEIVED_COLLATERAL");
        require(susd.balanceOf(address(liquidator)) == 2 ether, "SUSD_TAKEN_ON_ORACLE_FAILURE");
    }

    function testLiquidationFailsWithoutActualSUSDFromLiquidator() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.setIndependent(2 ether, true, 0.2 ether, true);

        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        (bool ok,) = address(liquidator).call(
            abi.encodeWithSelector(
                liquidator.approveAndLiquidate.selector,
                susd, vault, address(this), 1 ether
            )
        );
        require(!ok, "LIQUIDATED_WITHOUT_SUSD_PAYMENT");

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether, "COLLATERAL_MOVED_WITHOUT_SUSD");
        require(debtLeft == 10 ether, "DEBT_CHANGED_WITHOUT_SUSD");
        require(collateral.balanceOf(address(liquidator)) == 0, "FREE_COLLATERAL_TRANSFER");
        require(vault.totalDebt() == 10 ether, "TOTAL_DEBT_CHANGED_WITHOUT_SUSD");
    }

    function testOracleOutageRecoveryKeepsRepaymentAvailableAndRechecksBorrowing() public {
        vault.deposit(100 ether);
        vault.borrow(5 ether);

        valuation.setIndependent(0, false, 0.2 ether, true);
        (bool borrowDuringOutage,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 ether)
        );
        (bool withdrawDuringOutage,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!borrowDuringOutage, "BORROW_DURING_ORACLE_OUTAGE");
        require(!withdrawDuringOutage, "WITHDRAW_DURING_ORACLE_OUTAGE");

        susd.approve(address(vault), 1 ether);
        vault.repay(1 ether);
        require(vault.totalDebt() == 4 ether, "REPAY_BLOCKED_DURING_OUTAGE");

        valuation.setIndependent(2 ether, true, 0.2 ether, true);
        vault.borrow(1 ether);
        require(vault.totalDebt() == 5 ether, "BORROW_NOT_RESTORED_AFTER_VALID_RECOVERY");
    }

    function _position() private view returns (uint256 collateralAmount, uint256 debtAmount) {
        (collateralAmount, debtAmount) = vault.positions(address(this));
    }

    function testDebtBackedWithdrawalFailsClosedOnInvalidOrDepeggedUsdReference() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        valuation.setIndependent(0, false, 2 ether, true);

        (bool invalidReferenceOk,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!invalidReferenceOk, "WITHDRAW_ALLOWED_WITH_INVALID_USD_REFERENCE");

        valuation.setIndependent(0.90 ether, true, 2 ether, true);
        (bool depegOk,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!depegOk, "WITHDRAW_ALLOWED_WITH_DEPEGGED_USD_REFERENCE");

        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether, "COLLATERAL_MOVED_ON_BAD_REFERENCE");
        require(debtLeft == 10 ether, "DEBT_CHANGED_ON_BAD_REFERENCE");
        require(collateral.balanceOf(address(vault)) == 100 ether, "VAULT_BALANCE_CHANGED_ON_BAD_REFERENCE");
    }

    function testDebtFreeWithdrawalRemainsAvailableDuringOracleOutage() public {
        vault.deposit(10 ether);
        valuation.setIndependent(0, false, 0, false);
        vault.withdraw(4 ether);
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 6 ether, "DEBT_FREE_WITHDRAWAL_BLOCKED");
        require(debtLeft == 0, "UNEXPECTED_DEBT");
        require(collateral.balanceOf(address(vault)) == 6 ether, "DEBT_FREE_VAULT_BALANCE");
    }

}
