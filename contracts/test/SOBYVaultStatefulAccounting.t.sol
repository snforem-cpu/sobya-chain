// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SOBYVault.sol";

contract StatefulMockToken {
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
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "ALLOWANCE");
        allowance[from][msg.sender] = allowed - amount;
        require(balanceOf[from] >= amount, "BALANCE");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract StatefulMockSUSD is StatefulMockToken {
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "BURN_BALANCE");
        balanceOf[account] -= amount;
    }
}

contract StatefulMockValuation {
    uint256 public usdPrice = 2 ether;
    bool public usdValid = true;
    uint256 public marketPrice = 2 ether;
    bool public marketValid = true;

    function set(uint256 nextUsdPrice, bool nextUsdValid, uint256 nextMarketPrice, bool nextMarketValid) external {
        usdPrice = nextUsdPrice;
        usdValid = nextUsdValid;
        marketPrice = nextMarketPrice;
        marketValid = nextMarketValid;
    }

    function collateralUsdPriceWad() external view returns (uint256, bool) {
        return (usdPrice, usdValid);
    }

    function liquidationPriceSUSDWad() external view returns (uint256, bool) {
        return (marketPrice, marketValid);
    }
}

contract StatefulVaultActor {
    function open(StatefulMockToken collateral, SOBYVault vault, uint256 amount, uint256 debt) external {
        collateral.approve(address(vault), amount);
        vault.deposit(amount);
        vault.borrow(debt);
    }

    function deposit(StatefulMockToken collateral, SOBYVault vault, uint256 amount) external {
        collateral.approve(address(vault), amount);
        vault.deposit(amount);
    }

    function withdraw(SOBYVault vault, uint256 amount) external {
        vault.withdraw(amount);
    }

    function borrow(SOBYVault vault, uint256 amount) external {
        vault.borrow(amount);
    }

    function repay(StatefulMockSUSD susd, SOBYVault vault, address account, uint256 amount) external {
        susd.approve(address(vault), amount);
        vault.repayFor(account, amount);
    }

    function liquidate(StatefulMockSUSD susd, SOBYVault vault, address account, uint256 amount) external {
        susd.approve(address(vault), amount);
        vault.liquidate(account, amount);
    }
}

/// @notice Stateful regression tests for deficit accounting across liquidation recovery.
contract SOBYVaultStatefulAccountingTest {
    StatefulMockToken private collateral;
    StatefulMockSUSD private susd;
    StatefulMockValuation private valuation;
    SOBYVault private vault;
    StatefulVaultActor private accountA;
    StatefulVaultActor private accountB;
    StatefulVaultActor private liquidator;
    StatefulVaultActor private repayer;

    function setUp() public {
        collateral = new StatefulMockToken();
        susd = new StatefulMockSUSD();
        valuation = new StatefulMockValuation();
        vault = new SOBYVault(
            address(collateral), address(susd), address(valuation),
            1_000, 30_000, 500, 1_000_000 ether
        );
        accountA = new StatefulVaultActor();
        accountB = new StatefulVaultActor();
        liquidator = new StatefulVaultActor();
        repayer = new StatefulVaultActor();

        collateral.mint(address(accountA), 100 ether);
        collateral.mint(address(accountB), 100 ether);
        accountA.open(collateral, vault, 100 ether, 10 ether);
        accountB.open(collateral, vault, 100 ether, 10 ether);
    }

    function testRecoveredDustLiquidationAndThirdPartyRepaymentKeepDeficitSumExact() public {
        // A near-total market collapse leaves a tiny escrowed collateral remainder.
        valuation.set(0, false, 1, true);
        susd.mint(address(liquidator), 2 ether);
        liquidator.liquidate(susd, vault, address(accountA), 1 ether);
        liquidator.liquidate(susd, vault, address(accountB), 1 ether);

        uint256 deficitA = vault.badDebtByAccount(address(accountA));
        uint256 deficitB = vault.badDebtByAccount(address(accountB));
        require(deficitA > 0 && deficitB > 0, "MISSING_INITIAL_DEFICITS");
        _assertGlobalDeficit(deficitA, deficitB);

        // A market recovery can make the retained dust liquidatable again.
        valuation.set(2 ether, true, 1 ether, true);
        susd.mint(address(liquidator), 1 ether);
        liquidator.liquidate(susd, vault, address(accountA), 0.1 ether);

        uint256 recoveredDeficitA = vault.badDebtByAccount(address(accountA));
        require(recoveredDeficitA < deficitA, "RECOVERY_DID_NOT_REDUCE_A_DEFICIT");
        require(vault.badDebtByAccount(address(accountB)) == deficitB, "ACCOUNT_B_DEFICIT_CHANGED");
        _assertGlobalDeficit(recoveredDeficitA, deficitB);

        // A third party can repay only part of B's remaining debt/deficit.
        uint256 partialAmount = deficitB / 3;
        susd.mint(address(repayer), partialAmount);
        repayer.repay(susd, vault, address(accountB), partialAmount);
        uint256 remainingB = vault.badDebtByAccount(address(accountB));
        require(remainingB == deficitB - partialAmount, "PARTIAL_REPAY_B_MISMATCH");
        _assertGlobalDeficit(recoveredDeficitA, remainingB);

        // A's full remaining deficit is cleared without touching B's accounting.
        susd.mint(address(repayer), recoveredDeficitA);
        repayer.repay(susd, vault, address(accountA), recoveredDeficitA);
        require(vault.badDebtByAccount(address(accountA)) == 0, "ACCOUNT_A_NOT_CLEARED");
        require(vault.badDebtByAccount(address(accountB)) == remainingB, "ACCOUNT_B_WAS_CLEARED");
        require(vault.totalBadDebt() == remainingB, "GLOBAL_DEFICIT_AFTER_A_CLEAR");

        // The global borrow lock remains until B is actually repaid too.
        (bool borrowOk,) = address(accountA).call(
            abi.encodeWithSelector(StatefulVaultActor.borrow.selector, vault, uint256(1 wei))
        );
        require(!borrowOk, "BORROW_ALLOWED_WITH_ACCOUNT_B_DEFICIT");

        susd.mint(address(repayer), remainingB);
        repayer.repay(susd, vault, address(accountB), remainingB);
        require(vault.totalBadDebt() == 0, "GLOBAL_DEFICIT_NOT_ZERO");
        require(vault.badDebtByAccount(address(accountA)) == 0, "ACCOUNT_A_DEFICIT_REAPPEARED");
        require(vault.badDebtByAccount(address(accountB)) == 0, "ACCOUNT_B_DEFICIT_REMAINS");
    }

    /// @notice Fuzzes mixed state transitions and checks aggregate accounting after every attempt.
    function testFuzzMixedVaultOperationsMaintainAccounting(uint256 seed) public {
        for (uint256 i = 0; i < 24; i++) {
            uint8 action = uint8(seed >> (i * 8));
            StatefulVaultActor actor = (action & 8) == 0 ? accountA : accountB;
            address account = address(actor);
            uint256 amount = (uint256((action >> 4) & 7) + 1) * 0.01 ether;
            uint8 operation = action % 5;

            if (operation == 0) {
                collateral.mint(account, amount);
                (bool ok,) = account.call(
                    abi.encodeWithSelector(actor.deposit.selector, collateral, vault, amount)
                );
                ok;
            } else if (operation == 1) {
                valuation.set(2 ether, true, 2 ether, true);
                (bool ok,) = account.call(
                    abi.encodeWithSelector(actor.borrow.selector, vault, amount)
                );
                ok;
            } else if (operation == 2) {
                susd.mint(address(repayer), amount);
                (bool ok,) = address(repayer).call(
                    abi.encodeWithSelector(
                        repayer.repay.selector, susd, vault, account, amount
                    )
                );
                ok;
            } else if (operation == 3) {
                valuation.set(2 ether, true, 2 ether, true);
                (bool ok,) = account.call(
                    abi.encodeWithSelector(actor.withdraw.selector, vault, amount)
                );
                ok;
            } else {
                valuation.set(2 ether, true, 0.001 ether, true);
                susd.mint(address(liquidator), amount);
                (bool ok,) = address(liquidator).call(
                    abi.encodeWithSelector(
                        liquidator.liquidate.selector, susd, vault, account, amount
                    )
                );
                ok;
            }

            (uint256 collateralA, uint256 debtA) = vault.positions(address(accountA));
            (uint256 collateralB, uint256 debtB) = vault.positions(address(accountB));
            uint256 badA = vault.badDebtByAccount(address(accountA));
            uint256 badB = vault.badDebtByAccount(address(accountB));

            require(vault.totalDebt() == debtA + debtB, "FUZZ_TOTAL_DEBT_SUM_MISMATCH");
            require(vault.totalBadDebt() == badA + badB, "FUZZ_BAD_DEBT_SUM_MISMATCH");
            require(badA <= debtA && badB <= debtB, "FUZZ_BAD_DEBT_EXCEEDS_ACCOUNT_DEBT");
            require(
                collateral.balanceOf(address(vault)) == collateralA + collateralB,
                "FUZZ_COLLATERAL_ACCOUNTING_MISMATCH"
            );
        }
    }

    function _assertGlobalDeficit(uint256 expectedA, uint256 expectedB) private view {
        require(
            vault.totalBadDebt() == expectedA + expectedB,
            "GLOBAL_DEFICIT_NOT_EQUAL_TO_ACCOUNT_SUM"
        );
    }
}
