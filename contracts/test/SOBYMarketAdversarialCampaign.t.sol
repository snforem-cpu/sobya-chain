// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SobyaV2Factory.sol";
import "../src/SobyaV2Pair.sol";
import "../src/SobyaV2Oracle.sol";
import "../src/SOBYMarketOracle.sol";
import "../src/SOBYCompositeValuation.sol";
import "../src/SOBYVault.sol";

interface VmAdversarial {
    function warp(uint256) external;
}

contract AdversarialToken {
    uint8 public constant decimals = 18;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }
    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount; return true;
    }
    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "BALANCE");
        balanceOf[msg.sender] -= amount; balanceOf[to] += amount; return true;
    }
    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 a = allowance[from][msg.sender]; require(a >= amount, "ALLOWANCE");
        if (a != type(uint256).max) allowance[from][msg.sender] = a - amount;
        require(balanceOf[from] >= amount, "BALANCE");
        balanceOf[from] -= amount; balanceOf[to] += amount; return true;
    }
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "BURN_BALANCE"); balanceOf[account] -= amount;
    }
}

/// @notice Multi-interval adversarial market regressions on the actual pair/TWAP/vault path.
/// @dev Synthetic local pool only; not a live-market attack-cost or solvency proof.
contract SOBYMarketAdversarialCampaignTest {
    VmAdversarial private constant vm =
        VmAdversarial(address(uint160(uint256(keccak256("hevm cheat code")))));
    AdversarialToken private wsoby;
    AdversarialToken private susd;
    SobyaV2Factory private factory;
    SobyaV2Pair private pair;
    SobyaV2Oracle private oracle;
    SOBYMarketOracle private market;
    SOBYCompositeValuation private valuation;
    SOBYVault private vault;

    function setUp() public {
        vm.warp(3_000_000);
        wsoby = new AdversarialToken();
        susd = new AdversarialToken();
        factory = new SobyaV2Factory();
        oracle = new SobyaV2Oracle(address(factory));
        pair = SobyaV2Pair(factory.createPair(address(wsoby), address(susd)));
        market = new SOBYMarketOracle(address(pair), address(oracle),
            address(wsoby), address(susd), 10 ether, 10 ether);
        valuation = new SOBYCompositeValuation(address(market));
        vault = new SOBYVault(address(wsoby), address(susd), address(valuation),
            1_000, 30_000, 500, 1_000_000 ether, 100_000 ether);
        wsoby.mint(address(this), 30_000 ether);
        susd.mint(address(this), 3_000 ether);
        wsoby.approve(address(vault), type(uint256).max);
        susd.approve(address(vault), type(uint256).max);
        wsoby.transfer(address(pair), 1_000 ether);
        susd.transfer(address(pair), 2_000 ether);
        pair.mint(address(this));
        oracle.update(address(pair));
    }

    function testThirtyAndSixtyMinuteAttackThenArbitrageRecovery() public {
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 initialPrice, bool valid) = valuation.collateralPriceSUSDWad();
        require(valid && initialPrice > 1.99 ether && initialPrice < 2.01 ether, "BASE_PRICE");

        // Attacker's peak inventory committed to the shock is measured separately
        // from the eventual net loss after a reverse-flow arbitrage trade.
        uint256 wsobyBefore = wsoby.balanceOf(address(this));
        uint256 susdBefore = susd.balanceOf(address(this));
        _swapExactIn(address(wsoby), 5_000 ether);
        uint256 wsobySold = wsobyBefore - wsoby.balanceOf(address(this));
        uint256 susdFromShock = susd.balanceOf(address(this)) - susdBefore;
        uint256 spotAfterShock = _spotSUSDPerWSOBY();
        require(spotAfterShock < initialPrice / 10, "SHOCK_TOO_SMALL");

        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 twapAt30, bool valid30) = valuation.collateralPriceSUSDWad();
        require(valid30 && twapAt30 < initialPrice, "THIRTY_MIN_TWAP_UNMOVED");

        // Reverse-flow arbitrage: spend part of the SUSD received to buy WSOBY back.
        uint256 arbInput = susdFromShock / 3;
        uint256 wsobyBeforeArb = wsoby.balanceOf(address(this));
        _swapExactIn(address(susd), arbInput);
        uint256 wsobyBoughtBack = wsoby.balanceOf(address(this)) - wsobyBeforeArb;
        require(wsobyBoughtBack > 0, "ARBITRAGE_NO_OUTPUT");

        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 twapAt60, bool valid60) = valuation.collateralPriceSUSDWad();
        require(valid60 && twapAt60 > 0, "SIXTY_MIN_TWAP_INVALID");
        require(twapAt60 < initialPrice, "SIXTY_MIN_TWAP_RECOVERED_TO_PARITY");

        uint256 netWsobySpent = wsobySold > wsobyBoughtBack ? wsobySold - wsobyBoughtBack : 0;
        uint256 susdRemainingFromShock = susd.balanceOf(address(this)) - susdBefore;
        // Record/guard that the test distinguishes temporary attacker inventory from
        // net exposure. These values are synthetic-pool cash flows, not USD costs.
        require(wsobySold == 5_000 ether, "ATTACK_CAPITAL_NOT_MEASURED");
        require(netWsobySpent > 0, "ATTACK_NET_WSOBY_COST_NOT_RECORDED");
        require(susdRemainingFromShock < susdFromShock, "ARBITRAGE_INPUT_NOT_SPENT");
        require(twapAt30 > 0, "TWAP_30_ZERO");
    }

    event AttackCostMetrics(
        uint256 initialWsobyReserve,
        uint256 initialSusdReserve,
        uint256 wsobyCommitted,
        uint256 susdReceived,
        uint256 spotPriceAfterShock,
        uint256 twapPriceAfterThirtyMinutes
    );

    function testLpWithdrawalBelowReserveFloorDisablesCollateralValuation() public {
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 beforePrice, bool beforeValid) = valuation.collateralPriceSUSDWad();
        require(beforeValid && beforePrice > 0, "BASE_TWAP_INVALID");

        // Remove 99.9% of LP tokens. The historical TWAP exists, but current
        // reserves fall below the immutable market-oracle depth floors.
        uint256 lpBalance = pair.balanceOf(address(this));
        pair.transfer(address(pair), lpBalance * 999 / 1_000);
        pair.burn(address(this));

        (bool priceCallOk,) = address(market).staticcall(
            abi.encodeWithSelector(market.sobyInSUSD.selector)
        );
        require(!priceCallOk, "VALUATION_ALLOWED_AFTER_LP_WITHDRAWAL");
        (uint256 afterPrice, bool afterValid) = valuation.collateralPriceSUSDWad();
        require(!afterValid && afterPrice == 0, "VAULT_ORACLE_DID_NOT_FAIL_CLOSED");
    }

    function testMeasuredShockCostAndThirtyMinuteTwapCapture() public {
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 baseline, bool baselineValid) = valuation.collateralPriceSUSDWad();
        require(baselineValid, "BASELINE_INVALID");

        (uint112 r0, uint112 r1,) = pair.getReserves();
        uint256 initialWsoby = pair.token0() == address(wsoby) ? uint256(r0) : uint256(r1);
        uint256 initialSusd = pair.token0() == address(susd) ? uint256(r0) : uint256(r1);

        uint256 wsobyBefore = wsoby.balanceOf(address(this));
        uint256 susdBefore = susd.balanceOf(address(this));
        _swapExactIn(address(wsoby), 5_000 ether);
        uint256 wsobyCommitted = wsobyBefore - wsoby.balanceOf(address(this));
        uint256 susdReceived = susd.balanceOf(address(this)) - susdBefore;
        uint256 spotAfterShock = _spotSUSDPerWSOBY();

        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 shockedTwap, bool shockedValid) = valuation.collateralPriceSUSDWad();
        require(shockedValid && shockedTwap < baseline / 10, "THIRTY_MINUTE_SHOCK_NOT_CAPTURED");
        emit AttackCostMetrics(
            initialWsoby, initialSusd, wsobyCommitted, susdReceived, spotAfterShock, shockedTwap
        );
        require(wsobyCommitted == 5_000 ether, "ATTACK_INPUT_NOT_MEASURED");
        require(susdReceived > 0 && spotAfterShock < baseline / 10, "ATTACK_OUTPUT_NOT_MEASURED");
    }

    function testSustainedReserveCollapseCanCreateBadDebtAndFreezeBorrowing() public {
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        vault.deposit(100 ether);
        vault.borrow(20 ether);

        // A large one-sided sale collapses the synthetic pool's WSOBY quote.
        _swapExactIn(address(wsoby), 20_000 ether);
        require(_spotSUSDPerWSOBY() < 0.01 ether, "SPOT_NOT_COLLAPSED");
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        (uint256 lowTwap, bool valid) = valuation.liquidationPriceSUSDWad();
        require(valid && lowTwap < 0.01 ether, "LOW_TWAP_NOT_CAPTURED");

        // A liquidator pays only the SUSD amount supportable by the remaining
        // collateral. The residual debt must be recorded, not silently erased.
        susd.mint(address(this), 20 ether);
        vault.liquidate(address(this), 20 ether);
        require(vault.totalBadDebt() > 0, "BAD_DEBT_NOT_RECORDED");
        require(vault.totalBadDebt() <= vault.globalDebtCap(), "BAD_DEBT_EXCEEDS_HARD_DEBT_CAP");
        require(vault.totalDebt() <= vault.globalDebtCap(), "TOTAL_DEBT_EXCEEDS_HARD_DEBT_CAP");
        require(vault.badDebtByAccount(address(this)) == vault.totalBadDebt(),
            "ACCOUNT_BAD_DEBT_MISMATCH");

        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!borrowOk, "BORROW_NOT_FROZEN_BY_BAD_DEBT");
        require(vault.totalDebt() >= vault.totalBadDebt(), "DEBT_DEFICIT_ACCOUNTING");
    }

    function _spotSUSDPerWSOBY() private view returns (uint256) {
        (uint112 r0, uint112 r1,) = pair.getReserves();
        if (pair.token0() == address(wsoby)) return uint256(r1) * 1e18 / uint256(r0);
        return uint256(r0) * 1e18 / uint256(r1);
    }

    function _swapExactIn(address tokenIn, uint256 amountIn) private returns (uint256 amountOut) {
        wsoby; susd;
        (uint112 r0, uint112 r1,) = pair.getReserves();
        bool zeroForOne = tokenIn == pair.token0();
        uint256 reserveIn = zeroForOne ? uint256(r0) : uint256(r1);
        uint256 reserveOut = zeroForOne ? uint256(r1) : uint256(r0);
        amountOut = amountIn * 997 * reserveOut / (reserveIn * 1000 + amountIn * 997);
        require(amountOut > 0, "ZERO_SWAP_OUTPUT");
        AdversarialToken(tokenIn).transfer(address(pair), amountIn);
        if (zeroForOne) pair.swap(0, amountOut, address(this));
        else pair.swap(amountOut, 0, address(this));
    }
}
