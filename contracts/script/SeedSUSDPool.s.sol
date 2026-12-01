// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface VmSeedSUSD {
    function startBroadcast(address signer) external;
    function stopBroadcast() external;
    function envAddress(string calldata name) external returns (address);
    function envUint(string calldata name) external returns (uint256);
}

interface ISeedWSOBY {
    function decimals() external view returns (uint8);
    function deposit() external payable;
    function approve(address spender, uint256 amount) external returns (bool);
}

interface ISeedSUSD {
    function decimals() external view returns (uint8);
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
}

interface ISeedVault {
    function admin() external view returns (address);
    function susd() external view returns (address);
    function collateralToken() external view returns (address);
    function totalDebt() external view returns (uint256);
    function bootstrapUsed() external view returns (bool);
}

interface ISeedFactory {
    function getPair(address tokenA, address tokenB) external view returns (address);
}

interface ISeedPair {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function getReserves() external view returns (uint112, uint112, uint32);
}

interface ISeedRouter {
    function factory() external view returns (address);
    function wrappedSoby() external view returns (address);
    function addLiquidity(
        address a, address b, uint256 desiredA, uint256 desiredB,
        uint256 minA, uint256 minB, address to, uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity);
}

/// @notice Wraps 700,000 native SOBY and seeds the initially empty WSOBY/SUSD pool.
/// @dev Owner-only local Foundry script. Exact minimums mean no slippage is accepted.
contract SeedSUSDPool {
    VmSeedSUSD private constant vm =
        VmSeedSUSD(address(uint160(uint256(keccak256("hevm cheat code")))));

    struct SeedConfig {
        address admin;
        address wsoby;
        address susd;
        address vault;
        address factory;
        address router;
        address pair;
        uint256 wsobyAmount;
        uint256 susdAmount;
    }

    function run() external {
        require(block.chainid == 357812033857, "SUSD_SEED: WRONG_CHAIN_ID");
        SeedConfig memory p = _loadConfig();
        _validate(p);
        vm.startBroadcast(p.admin);
        ISeedWSOBY(p.wsoby).deposit{value: p.wsobyAmount}();
        require(ISeedWSOBY(p.wsoby).approve(p.router, p.wsobyAmount),
            "SUSD_SEED: WSOBY_APPROVAL_FAILED");
        require(ISeedSUSD(p.susd).approve(p.router, p.susdAmount),
            "SUSD_SEED: SUSD_APPROVAL_FAILED");
        ISeedRouter(p.router).addLiquidity(
            p.wsoby, p.susd, p.wsobyAmount, p.susdAmount,
            p.wsobyAmount, p.susdAmount, p.admin, block.timestamp + 15 minutes
        );
        (uint112 r0, uint112 r1,) = ISeedPair(p.pair).getReserves();
        address t0 = ISeedPair(p.pair).token0();
        uint256 wsobyReserve = t0 == p.wsoby ? uint256(r0) : uint256(r1);
        uint256 susdReserve = t0 == p.susd ? uint256(r0) : uint256(r1);
        require(wsobyReserve >= 350_000 ether, "SUSD_SEED: WSOBY_RESERVE_BELOW_FLOOR");
        require(susdReserve >= 35_000 ether, "SUSD_SEED: SUSD_RESERVE_BELOW_FLOOR");
        vm.stopBroadcast();
    }

    function _loadConfig() private returns (SeedConfig memory p) {
        p.admin = vm.envAddress("SUSD_ADMIN_ADDRESS");
        p.wsoby = vm.envAddress("SUSD_WSOBY_ADDRESS");
        p.susd = vm.envAddress("SUSD_ADDRESS");
        p.vault = vm.envAddress("SUSD_VAULT_ADDRESS");
        p.factory = vm.envAddress("SUSD_FACTORY_ADDRESS");
        p.router = vm.envAddress("SUSD_ROUTER_ADDRESS");
        p.wsobyAmount = vm.envUint("SUSD_POOL_WSOBY_AMOUNT");
        p.susdAmount = vm.envUint("SUSD_POOL_SUSD_AMOUNT");
        p.pair = ISeedFactory(p.factory).getPair(p.wsoby, p.susd);
    }

    function _validate(SeedConfig memory p) private view {
        require(p.admin != address(0), "SUSD_SEED: ZERO_ADMIN");
        require(p.admin.balance >= p.wsobyAmount, "SUSD_SEED: INSUFFICIENT_NATIVE_SOBY");
        require(p.wsobyAmount == 700_000 ether && p.susdAmount == 70_000 ether,
            "SUSD_SEED: UNEXPECTED_SEED_AMOUNTS");
        require(p.wsoby.code.length > 0 && p.susd.code.length > 0 &&
            p.vault.code.length > 0 && p.factory.code.length > 0 &&
            p.router.code.length > 0, "SUSD_SEED: MISSING_CONTRACT");
        require(ISeedWSOBY(p.wsoby).decimals() == 18 &&
            ISeedSUSD(p.susd).decimals() == 18, "SUSD_SEED: TOKEN_DECIMALS");
        ISeedVault vault = ISeedVault(p.vault);
        require(vault.admin() == p.admin, "SUSD_SEED: VAULT_ADMIN_MISMATCH");
        require(vault.bootstrapUsed(), "SUSD_SEED: BOOTSTRAP_NOT_DONE");
        require(vault.totalDebt() == p.susdAmount, "SUSD_SEED: UNEXPECTED_BOOTSTRAP_DEBT");
        require(vault.susd() == p.susd, "SUSD_SEED: VAULT_SUSD_MISMATCH");
        require(vault.collateralToken() == p.wsoby, "SUSD_SEED: VAULT_COLLATERAL_MISMATCH");
        ISeedRouter router = ISeedRouter(p.router);
        require(router.factory() == p.factory, "SUSD_SEED: ROUTER_FACTORY_MISMATCH");
        require(router.wrappedSoby() == p.wsoby, "SUSD_SEED: ROUTER_WSOBY_MISMATCH");
        require(p.pair != address(0) && p.pair.code.length > 0, "SUSD_SEED: PAIR_MISSING");
        address t0 = ISeedPair(p.pair).token0();
        address t1 = ISeedPair(p.pair).token1();
        require((t0 == p.wsoby && t1 == p.susd) ||
            (t0 == p.susd && t1 == p.wsoby), "SUSD_SEED: PAIR_TOKEN_MISMATCH");
        (uint112 r0, uint112 r1,) = ISeedPair(p.pair).getReserves();
        require(r0 == 0 && r1 == 0, "SUSD_SEED: POOL_NOT_EMPTY");
        require(ISeedSUSD(p.susd).balanceOf(p.admin) >= p.susdAmount,
            "SUSD_SEED: INSUFFICIENT_SUSD");
    }
}
