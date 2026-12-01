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

contract MockFeeOnTransferVaultToken {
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
        uint256 received = amount - amount / 100;
        balanceOf[to] += received;
        return true;
    }
}

contract MockVaultSUSD is MockVaultToken {
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "BURN_BALANCE");
        balanceOf[account] -= amount;
    }
}

contract MockSixDecimalSUSD {
    function decimals() external pure returns (uint8) { return 6; }
    function mint(address, uint256) external {}
    function burnFrom(address, uint256) external {}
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

    function collateralPriceSUSDWad() external view returns (uint256, bool) {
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

contract SOBYVaultVaultBootstrapCaller {
    function callBootstrap(SOBYVault vault, uint256 collateralAmount, uint256 susdAmount, address recipient)
        external returns (bool ok)
    {
        (ok,) = address(vault).call(
            abi.encodeWithSelector(vault.bootstrapIssue.selector, collateralAmount, susdAmount, recipient)
        );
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
            1_000_000 ether, // global debt ceiling
            100_000 ether   // independently bounded one-time bootstrap cap
        );
        collateral.mint(address(this), 100 ether);
        collateral.approve(address(vault), type(uint256).max);
    }

    function testDepositRejectsFeeOnTransferCollateralWithoutAccountingPhantomCollateral() public {
        MockFeeOnTransferVaultToken feeToken = new MockFeeOnTransferVaultToken();
        MockVaultSUSD testSUSD = new MockVaultSUSD();
        MockSOBYValuation testValuation = new MockSOBYValuation();
        SOBYVault testVault = new SOBYVault(
            address(feeToken), address(testSUSD), address(testValuation),
            1_000, 30_000, 500, 1_000_000 ether, 100_000 ether
        );
        feeToken.mint(address(this), 10 ether);
        feeToken.approve(address(testVault), 10 ether);
        (bool ok,) = address(testVault).call(
            abi.encodeWithSelector(testVault.deposit.selector, 10 ether)
        );
        require(!ok, "FEE_ON_TRANSFER_COLLATERAL_ACCEPTED");
        (uint256 recordedCollateral,) = testVault.positions(address(this));
        require(recordedCollateral == 0, "PHANTOM_COLLATERAL_RECORDED");
        require(feeToken.balanceOf(address(testVault)) == 0, "FAILED_DEPOSIT_LEFT_COLLATERAL");
    }

    function testConstructorRejectsSUSDWithNon18Decimals() public {
        MockSixDecimalSUSD wrongDecimals = new MockSixDecimalSUSD();
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.deployVaultWithSUSD.selector,
                address(collateral),
                address(wrongDecimals),
                address(valuation)
            )
        );
        require(!ok, "NON_18_DECIMAL_SUSD_ACCEPTED");
    }

    function deployVaultWithSUSD(address collateral_, address susd_, address valuation_) external {
        new SOBYVault(collateral_, susd_, valuation_, 1_000, 30_000, 500, 1_000_000 ether, 100_000 ether);
    }

    function testBootstrapCapIsIndependentOfGlobalDebtCeiling() public view {
        require(vault.globalDebtCap() == 1_000_000 ether, "GLOBAL_CAP_CHANGED");
        require(vault.bootstrapDebtCap() == 100_000 ether, "BOOTSTRAP_CAP_NOT_EXPLICIT");
    }

    function testConstructorRejectsBootstrapCapAboveGlobalDebtCeiling() public {
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.deployVaultWithBootstrapCap.selector,
                address(collateral),
                address(susd),
                address(valuation),
                1_000_000 ether,
                1_000_001 ether
            )
        );
        require(!ok, "BOOTSTRAP_CAP_ABOVE_GLOBAL_ACCEPTED");
    }

    function deployVaultWithBootstrapCap(
        address collateral_,
        address susd_,
        address valuation_,
        uint256 globalCap_,
        uint256 bootstrapCap_
    ) external {
        new SOBYVault(
            collateral_, susd_, valuation_,
            1_000, 30_000, 500, globalCap_, bootstrapCap_
        );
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



    function testBorrowUsesDirectSOBYToSUSDMarketValueForLtv() public {
        vault.deposit(100 ether);
        // At 1.9 SUSD per WSOBY, 100 WSOBY supports at most 19 SUSD at 10% LTV.
        valuation.set(1.9 ether, true);
        vault.borrow(19 ether);
        (bool overLimit,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 0.1 ether)
        );
        require(!overLimit, "RELATIVE_LTV_LIMIT_IGNORED");
        require(vault.totalDebt() == 19 ether, "RELATIVE_DEBT_ACCOUNTING");
    }

    function testWithdrawalRechecksMarketValueAfterSOBYPriceFalls() public {
        vault.deposit(100 ether);
        vault.borrow(20 ether);
        // A fall from 2 to 1.9 SUSD per WSOBY makes the original position exceed 10% LTV.
        valuation.set(1.9 ether, true);
        (bool ok,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 10 ether)
        );
        require(!ok, "WITHDRAW_IGNORED_MARKET_PRICE_MOVE");
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether && debtLeft == 20 ether, "WITHDRAW_CHANGED_STATE");
    }

    function testCollateralValuationRoundsDownAtTheLtvBoundary() public {
        vault.deposit(10 wei);
        valuation.set(1 ether - 1, true);
        (bool ok,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!ok, "COLLATERAL_ROUNDING_CREATED_BORROWING_CAPACITY");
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


    function testRelativeValuationNeedsNoSUSDUSDFeedAndLiquidatesOnMarketTWAP() public {
        vault.deposit(100 ether);
        // The vault has no SUSD/USD dependency: a valid SOBY/SUSD market TWAP
        // is sufficient for relative collateralization and liquidation.
        vault.borrow(10 ether);
        valuation.set(0.2 ether, true);
        SOBYVaultLiquidator liquidator = new SOBYVaultLiquidator();
        susd.mint(address(liquidator), 2 ether);
        liquidator.approveAndLiquidate(susd, vault, address(this), 1 ether);
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(debtLeft == 9 ether, "MARKET_LIQUIDATION_DID_NOT_REPAY");
        require(collateralLeft < 100 ether, "MARKET_LIQUIDATION_DID_NOT_SEIZE");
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
        valuation.setIndependent(0.2 ether, true, 0.2 ether, true);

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

    function testDebtBackedWithdrawalFailsWhenMarketValueFalls() public {
        vault.deposit(100 ether);
        vault.borrow(10 ether);
        // Market price falls from 2 to 0.9 SUSD per WSOBY.
        // The remaining collateral cannot support the existing SUSD debt at 10% LTV.
        valuation.set(0.9 ether, true);
        (bool withdrawOk,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!withdrawOk, "WITHDRAW_ALLOWED_AFTER_COLLATERAL_MARKDOWN");
        (uint256 collateralLeft, uint256 debtLeft) = _position();
        require(collateralLeft == 100 ether, "COLLATERAL_MOVED_ON_MARKET_FALL");
        require(debtLeft == 10 ether, "DEBT_CHANGED_ON_MARKET_FALL");
        require(collateral.balanceOf(address(vault)) == 100 ether, "VAULT_BALANCE_CHANGED");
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

    function testOneTimeBootstrapIssuesAgainstEscrowedCollateralBeforePoolExists() public {
        // No market price is available yet: the bootstrap path is the only permitted first issuance.
        valuation.set(0, false);
        collateral.mint(address(this), 100 ether);
        vault.bootstrapIssue(100 ether, 1 ether, address(this));
        require(susd.balanceOf(address(this)) == 1 ether, "BOOTSTRAP_SUSD_NOT_MINTED");
        require(vault.totalDebt() == 1 ether, "BOOTSTRAP_DEBT_NOT_RECORDED");
        require(vault.bootstrapUsed(), "BOOTSTRAP_NOT_LOCKED");
        (uint256 lockedCollateral, uint256 recordedDebt) = vault.positions(address(this));
        require(lockedCollateral == 100 ether && recordedDebt == 1 ether, "BOOTSTRAP_POSITION_MISMATCH");

        (bool secondIssue,) = address(vault).call(
            abi.encodeWithSelector(vault.bootstrapIssue.selector, 100 ether, 1 ether, address(this))
        );
        require(!secondIssue, "SECOND_BOOTSTRAP_ALLOWED");
        (bool withdrawWithoutTwap,) = address(vault).call(
            abi.encodeWithSelector(vault.withdraw.selector, 1 ether)
        );
        require(!withdrawWithoutTwap, "BOOTSTRAP_COLLATERAL_WITHDRAWN_WITHOUT_TWAP");

        // Once a real market valuation is available, ordinary health checks still govern withdrawal.
        valuation.set(2 ether, true);
        vault.withdraw(1 ether);
        (lockedCollateral, recordedDebt) = vault.positions(address(this));
        require(lockedCollateral == 99 ether && recordedDebt == 1 ether, "POST_TWAP_WITHDRAWAL_MISMATCH");
    }

    function testBootstrapRejectsInsufficientCollateralAndNonAdmin() public {
        (bool lowCollateral,) = address(vault).call(
            abi.encodeWithSelector(vault.bootstrapIssue.selector, 99 ether, 1 ether, address(this))
        );
        require(!lowCollateral, "UNDERCOLLATERALIZED_BOOTSTRAP_ALLOWED");
        SOBYVaultVaultBootstrapCaller caller = new SOBYVaultVaultBootstrapCaller();
        bool nonAdmin = caller.callBootstrap(vault, 100 ether, 1 ether, address(this));
        require(!nonAdmin, "NON_ADMIN_BOOTSTRAP_ALLOWED");
        require(!vault.bootstrapUsed(), "FAILED_BOOTSTRAP_CONSUMED_ONE_TIME_LOCK");
    }
}
