// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SobyaV2Factory.sol";
import "../src/SobyaV2Pair.sol";
import "../src/SobyaV2Oracle.sol";
import "../src/SOBYMarketOracle.sol";
import "../src/SOBYCompositeValuation.sol";
import "../src/SOBYVault.sol";

interface VmMarketVault {
    function warp(uint256) external;
}

contract MarketVaultToken {
    uint8 public constant decimals = 18;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }
    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }
    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "TOKEN: BALANCE");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "TOKEN: ALLOWANCE");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        require(balanceOf[from] >= amount, "TOKEN: BALANCE");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
    function burnFrom(address account, uint256 amount) external {
        require(balanceOf[account] >= amount, "TOKEN: BURN_BALANCE");
        balanceOf[account] -= amount;
    }
}

contract SOBYMarketVaultIntegrationTest {
    VmMarketVault private constant vm =
        VmMarketVault(address(uint160(uint256(keccak256("hevm cheat code")))));

    MarketVaultToken private wsoby;
    MarketVaultToken private susd;
    SobyaV2Factory private factory;
    SobyaV2Pair private pair;
    SobyaV2Oracle private twap;
    SOBYMarketOracle private market;
    SOBYCompositeValuation private valuation;
    SOBYVault private vault;

    function setUp() public {
        vm.warp(2_000_000);
        wsoby = new MarketVaultToken();
        susd = new MarketVaultToken();
        factory = new SobyaV2Factory();
        twap = new SobyaV2Oracle(address(factory));
        pair = SobyaV2Pair(factory.createPair(address(wsoby), address(susd)));
        market = new SOBYMarketOracle(
            address(pair), address(twap), address(wsoby), address(susd), 100 ether, 100 ether
        );
        valuation = new SOBYCompositeValuation(address(market));
        vault = new SOBYVault(
            address(wsoby), address(susd), address(valuation),
            1_000, 30_000, 500, 10_000 ether, 2_000 ether
        );

        wsoby.mint(address(this), 30_000 ether);
        susd.mint(address(this), 2_000 ether);
        wsoby.approve(address(vault), type(uint256).max);
        susd.approve(address(vault), type(uint256).max);

        // Seed a 1,000 WSOBY / 2,000 SUSD pool (2 SUSD per WSOBY).
        _seedPool(1_000 ether, 2_000 ether);
        twap.update(address(pair));
    }

    function testActualTwapControlsBorrowAndFailsClosedAfterSustainedManipulation() public {
        // The real market oracle becomes usable only after a complete 30-minute window.
        vm.warp(block.timestamp + 30 minutes);
        twap.update(address(pair));
        (uint256 initialPrice, bool initiallyValid) = valuation.collateralPriceSUSDWad();
        require(initiallyValid && initialPrice > 1.99 ether && initialPrice < 2.01 ether,
            "INITIAL_MARKET_PRICE_INVALID");

        vault.deposit(100 ether);
        vault.borrow(20 ether);
        require(susd.balanceOf(address(this)) == 20 ether, "INITIAL_BORROW_FAILED");

        // A large one-sided WSOBY sale pushes the actual pair reserves sharply lower.
        _sellWsobyForSusd(1_000 ether);
        vm.warp(block.timestamp + 30 minutes);
        twap.update(address(pair));
        (uint256 manipulatedTwap, bool valid) = valuation.collateralPriceSUSDWad();
        require(valid && manipulatedTwap < initialPrice, "TWAP_DID_NOT_CAPTURE_MANIPULATION");

        // The same real TWAP is consumed by the vault: borrowing beyond the marked
        // collateral capacity must revert, without changing debt or minting SUSD.
        uint256 debtBefore = vault.totalDebt();
        uint256 supplyBefore = susd.balanceOf(address(this));
        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 ether)
        );
        require(!borrowOk, "BORROW_IGNORED_MARKET_TWAP");
        require(vault.totalDebt() == debtBefore, "FAILED_BORROW_CHANGED_DEBT");
        require(susd.balanceOf(address(this)) == supplyBefore, "FAILED_BORROW_MINTED_SUSD");
    }

    function testActualTwapTriggersLiquidationAfterSustainedMarketDecline() public {
        vm.warp(block.timestamp + 30 minutes);
        twap.update(address(pair));
        vault.deposit(100 ether);
        vault.borrow(20 ether);

        _sellWsobyForSusd(1_000 ether);
        vm.warp(block.timestamp + 30 minutes);
        twap.update(address(pair));
        vm.warp(block.timestamp + 30 minutes);

        (uint256 liquidationPrice, bool valid) = valuation.liquidationPriceSUSDWad();
        require(valid && liquidationPrice > 0, "LIQUIDATION_TWAP_INVALID");
        (uint256 value, uint256 debt, uint256 ratio, bool healthValid) =
            vault.positionHealth(address(this));
        require(healthValid && debt == 20 ether, "POSITION_HEALTH_INVALID");
        require(value * 10_000 < debt * 30_000, "DECLINE_DID_NOT_CROSS_LIQUIDATION_RATIO");

        // Pay the vault with actual SUSD before collateral is transferred.
        uint256 repayAmount = 1 ether;
        susd.mint(address(this), repayAmount);
        vault.liquidate(address(this), repayAmount);
        (uint256 collateralLeft, uint256 debtLeft) = vault.positions(address(this));
        require(collateralLeft < 100 ether, "LIQUIDATION_DID_NOT_SEIZE_COLLATERAL");
        require(debtLeft == 19 ether, "LIQUIDATION_DEBT_ACCOUNTING");
        require(vault.totalDebt() == debtLeft, "GLOBAL_DEBT_ACCOUNTING");
        ratio; // Keep the measured health ratio explicit in this integration regression.
    }

    function _seedPool(uint256 wsobyAmount, uint256 susdAmount) private {
        wsoby.transfer(address(pair), wsobyAmount);
        susd.transfer(address(pair), susdAmount);
        pair.mint(address(this));
    }

    function _sellWsobyForSusd(uint256 amountIn) private {
        wsoby.transfer(address(pair), amountIn);
        uint112 reserve0;
        uint112 reserve1;
        (reserve0, reserve1,) = pair.getReserves();
        uint256 amountOut;
        if (pair.token0() == address(wsoby)) {
            amountOut = (amountIn * 997 * uint256(reserve1)) /
                (uint256(reserve0) * 1000 + amountIn * 997);
            pair.swap(0, amountOut, address(this));
        } else {
            amountOut = (amountIn * 997 * uint256(reserve0)) /
                (uint256(reserve1) * 1000 + amountIn * 997);
            pair.swap(amountOut, 0, address(this));
        }
    }
}
