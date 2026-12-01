// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/WSOBY.sol";
import "../src/SobyaV2Factory.sol";
import "../src/SobyaV2Router.sol";
import "../src/SobyaV2Oracle.sol";

interface VmMainnetFork {
    function deal(address account, uint256 newBalance) external;
}

/// @notice Deploys the DEX contracts inside a disposable Foundry fork of SOBYA Mainnet.
/// @dev This is simulation only: no broadcast, signing key, or mainnet transaction is used.
contract SobyaMainnetForkTest {
    VmMainnetFork private constant vm =
        VmMainnetFork(address(uint160(uint256(keccak256("hevm cheat code")))));

    function testDeployAndWireDexContractsOnSobyaMainnetFork() external {
        // The ordinary local suite runs on chain 31337; execute only in the explicit SOBYA fork job.\n        if (block.chainid != 357812033857) return;

        WSOBY wrapped = new WSOBY();
        SobyaV2Factory factory = new SobyaV2Factory();
        SobyaV2Oracle oracle = new SobyaV2Oracle(address(factory));
        SobyaV2Router router = new SobyaV2Router(address(factory), address(wrapped));

        require(address(wrapped).code.length > 0, "WSOBY_NOT_DEPLOYED");
        require(address(factory).code.length > 0, "FACTORY_NOT_DEPLOYED");
        require(address(oracle).code.length > 0, "ORACLE_NOT_DEPLOYED");
        require(address(router).code.length > 0, "ROUTER_NOT_DEPLOYED");
        require(oracle.factory() == address(factory), "ORACLE_FACTORY_MISMATCH");
        require(router.factory() == address(factory), "ROUTER_FACTORY_MISMATCH");
        require(router.wrappedSoby() == address(wrapped), "ROUTER_WRAPPED_MISMATCH");

        address pair = factory.createPair(address(0x1001), address(0x1002));
        require(pair.code.length > 0, "PAIR_NOT_DEPLOYED");
        require(factory.getPair(address(0x1001), address(0x1002)) == pair, "PAIR_NOT_REGISTERED");

        vm.deal(address(this), 1 ether);
        wrapped.deposit{value: 1 ether}();
        require(wrapped.balanceOf(address(this)) == 1 ether, "WSOBY_DEPOSIT_FAILED");
        wrapped.withdraw(1 ether);
        require(address(this).balance == 1 ether, "WSOBY_WITHDRAW_FAILED");
    }

    receive() external payable {}
}



// Fork-only economic integration: real deployed SOBYA WSOBY, Factory and TWAP Oracle;
// ephemeral SUSD/vault/pair are created only inside the disposable fork.
import "../src/SUSD.sol";
import "../src/SOBYVault.sol";
import "../src/SOBYMarketOracle.sol";
import "../src/SOBYCompositeValuation.sol";

interface VmSUSDMainnetFork {
    function warp(uint256) external;
    function deal(address account, uint256 newBalance) external;
    function prank(address sender) external;
}

interface IForkWSOBY {
    function deposit() external payable;
    function approve(address spender, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

interface IForkFactory {
    function getPair(address tokenA, address tokenB) external view returns (address);
    function createPair(address tokenA, address tokenB) external returns (address);
}

interface IForkPair {
    function token0() external view returns (address);
    function getReserves() external view returns (uint112, uint112, uint32);
    function mint(address to) external returns (uint256);
    function swap(uint256 amount0Out, uint256 amount1Out, address to) external;
}

/// @notice Uses deployed SOBYA DEX contracts on a disposable mainnet fork.
/// @dev SUSD and its market pair are ephemeral test deployments; no mainnet writes occur.
contract SOBYMainnetForkEconomicTest {
    VmSUSDMainnetFork private constant vm =
        VmSUSDMainnetFork(address(uint160(uint256(keccak256("hevm cheat code")))));
    address private constant WSOBY_ADDRESS =
        address(uint160(0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c));
    address private constant FACTORY_ADDRESS =
        address(uint160(0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e));
    address private constant TWAP_ADDRESS =
        address(uint160(0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4));
    address private constant BORROWER = address(0xB0770);

    IForkWSOBY private wrapped;
    IForkPair private pair;
    SobyaV2Oracle private oracle;
    SUSD private susd;
    SOBYVault private vault;
    SOBYCompositeValuation private valuation;
    uint256 private initialPrice;
    uint256 private grossWsobySold;
    uint256 private susdAttackOutput;
    uint256 private wsobyBoughtBack;
    uint256 private stressedPrice;

    event ForkAttackMetrics(
        uint256 grossWsobySold,
        uint256 susdAttackOutput,
        uint256 wsobyBoughtBack,
        uint256 netWsobyExposure,
        uint256 susdRetainedAfterLiquidation,
        uint256 initialTwapPrice,
        uint256 stressedTwapPrice,
        uint256 recordedBadDebt
    );

    function testForkRealDexInfrastructureSUSDShockArbitrageAndBadDebt() external {
        if (block.chainid != 357812033857) return;
        _prepareForkMarket();
        _openBorrowerAtMaxLtv();
        _executeAttackAndCounterTrade();
        _assertLiquidationAndBadDebt();
    }

    function _prepareForkMarket() private {
        wrapped = IForkWSOBY(WSOBY_ADDRESS);
        oracle = SobyaV2Oracle(TWAP_ADDRESS);
        require(WSOBY_ADDRESS.code.length > 0, "FORK_WSOBY_MISSING");
        require(FACTORY_ADDRESS.code.length > 0, "FORK_FACTORY_MISSING");
        require(TWAP_ADDRESS.code.length > 0, "FORK_TWAP_MISSING");
        require(oracle.factory() == FACTORY_ADDRESS, "FORK_TWAP_FACTORY_MISMATCH");

        susd = new SUSD();
        IForkFactory factory = IForkFactory(FACTORY_ADDRESS);
        require(factory.getPair(WSOBY_ADDRESS, address(susd)) == address(0),
            "UNEXPECTED_EPHEMERAL_SUSD_PAIR");
        address pairAddress = factory.createPair(WSOBY_ADDRESS, address(susd));
        pair = IForkPair(pairAddress);

        SOBYMarketOracle market = new SOBYMarketOracle(
            pairAddress, TWAP_ADDRESS, WSOBY_ADDRESS, address(susd), 10_000 ether, 10_000 ether
        );
        valuation = new SOBYCompositeValuation(address(market));
        vault = new SOBYVault(
            WSOBY_ADDRESS, address(susd), address(valuation),
            1_000, 30_000, 500, 1_000_000 ether, 100_000 ether
        );
        susd.configureVault(address(vault));
        require(susd.approve(address(vault), type(uint256).max), "LIQUIDATOR_SUSD_APPROVE_FAILED");

        // Test-only balance injection: not evidence of production SOBY availability.
        vm.deal(address(this), 1_801_000 ether);
        wrapped.deposit{value: 1_801_000 ether}();
        require(wrapped.approve(address(vault), type(uint256).max), "VAULT_APPROVE_FAILED");
        vault.bootstrapIssue(1_000_000 ether, 100_000 ether, address(this));

        // Bootstrap collateral and LP inventory are separate, non-overlapping buckets.
        require(wrapped.transfer(pairAddress, 100_000 ether), "POOL_WSOBY_TRANSFER_FAILED");
        require(susd.transfer(pairAddress, 100_000 ether), "POOL_SUSD_TRANSFER_FAILED");
        pair.mint(address(this));
        oracle.update(pairAddress);
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(pairAddress);
        bool initialValid;
        (initialPrice, initialValid) = valuation.collateralPriceSUSDWad();
        require(initialValid && initialPrice > 0.99 ether && initialPrice < 1.01 ether,
            "FORK_INITIAL_TWAP_INVALID");
    }

    function _openBorrowerAtMaxLtv() private {
        require(wrapped.transfer(BORROWER, 1_000 ether), "BORROWER_COLLATERAL_TRANSFER_FAILED");
        vm.prank(BORROWER);
        require(wrapped.approve(address(vault), type(uint256).max), "BORROWER_APPROVE_FAILED");
        vm.prank(BORROWER);
        vault.deposit(1_000 ether);
        vm.prank(BORROWER);
        vault.borrow(100 ether);
        require(susd.balanceOf(BORROWER) == 100 ether, "FORK_MAX_LTV_BORROW_FAILED");
    }

    function _executeAttackAndCounterTrade() private {
        uint256 wsobyBefore = wrapped.balanceOf(address(this));
        uint256 susdBefore = susd.balanceOf(address(this));
        _forkSwapExactIn(address(wrapped), 700_000 ether);
        grossWsobySold = wsobyBefore - wrapped.balanceOf(address(this));
        susdAttackOutput = susd.balanceOf(address(this)) - susdBefore;
        require(grossWsobySold == 700_000 ether && susdAttackOutput > 0,
            "FORK_ATTACK_FLOW_INVALID");

        uint256 arbInput = susdAttackOutput / 10;
        uint256 wsobyBeforeArb = wrapped.balanceOf(address(this));
        _forkSwapExactIn(address(susd), arbInput);
        wsobyBoughtBack = wrapped.balanceOf(address(this)) - wsobyBeforeArb;
        require(wsobyBoughtBack > 0 && wsobyBoughtBack < grossWsobySold,
            "FORK_ARB_FLOW_INVALID");

        // The oracle's last checkpoint is the baseline at t=30m. Do not reset it
        // immediately after the attack; let the full minimum period elapse first.
        vm.warp(block.timestamp + 30 minutes);
        oracle.update(address(pair));
        bool stressedValid;
        (stressedPrice, stressedValid) = valuation.liquidationPriceSUSDWad();
        require(stressedValid && stressedPrice < initialPrice / 10,
            "FORK_TWAP_DID_NOT_CAPTURE_SHOCK");
    }

    function _assertLiquidationAndBadDebt() private {
        vault.liquidate(BORROWER, 100 ether);
        require(vault.totalBadDebt() > 0, "FORK_BAD_DEBT_NOT_RECORDED");
        require(vault.badDebtByAccount(BORROWER) == vault.totalBadDebt(),
            "FORK_ACCOUNT_BAD_DEBT_MISMATCH");
        (bool borrowOk,) = address(vault).call(
            abi.encodeWithSelector(vault.borrow.selector, 1 wei)
        );
        require(!borrowOk, "FORK_BORROW_NOT_FROZEN");
        uint256 netWsobyExposure = grossWsobySold - wsobyBoughtBack;
        uint256 susdRetained = susd.balanceOf(address(this));
        uint256 badDebt = vault.totalBadDebt();
        require(netWsobyExposure > 0, "FORK_NET_WSOBY_NOT_MEASURED");
        require(susdRetained > 0, "FORK_NET_SUSD_NOT_MEASURED");
        emit ForkAttackMetrics(
            grossWsobySold, susdAttackOutput, wsobyBoughtBack, netWsobyExposure,
            susdRetained, initialPrice, stressedPrice, badDebt
        );
    }

    function _forkSwapExactIn(address tokenIn, uint256 amountIn) private {
        (uint112 r0, uint112 r1,) = pair.getReserves();
        bool zeroForOne = tokenIn < (tokenIn == WSOBY_ADDRESS ? address(susd) : WSOBY_ADDRESS);
        uint256 reserveIn = zeroForOne ? uint256(r0) : uint256(r1);
        uint256 reserveOut = zeroForOne ? uint256(r1) : uint256(r0);
        uint256 amountOut = amountIn * 997 * reserveOut / (reserveIn * 1000 + amountIn * 997);
        require(amountOut > 0, "FORK_ZERO_OUTPUT");
        if (tokenIn == WSOBY_ADDRESS) {
            require(wrapped.transfer(address(pair), amountIn), "FORK_WSOBY_SWAP_TRANSFER_FAILED");
        } else {
            require(susd.transfer(address(pair), amountIn), "FORK_SUSD_SWAP_TRANSFER_FAILED");
        }
        if (zeroForOne) pair.swap(0, amountOut, address(this));
        else pair.swap(amountOut, 0, address(this));
    }
}
