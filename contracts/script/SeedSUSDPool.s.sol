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
    function balanceOf(address account) external view returns (uint256);
}

interface ISeedSUSD {
    function decimals() external view returns (uint8);
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
}

interface ISeedVault {
    function admin() external view returns (address);
    function totalDebt() external view returns (uint256);
    function bootstrapUsed() external view returns (bool);
    function susd() external view returns (address);
    function collateralToken() external view returns (address);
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
/// @dev Owner-only local Foundry script. Uses exact minimums; no slippage is accepted.
///      Run only after deployment verification and the one-time 70,000 SUSD bootstrap.
contract SeedSUSDPool {
    VmSeedSUSD private constant vm =
        VmSeedSUSD(address(uint160(uint256(keccak256("hevm cheat code")))));

    function run() external {
        require(block.chainid == 357812033857, "SUSD_SEED: WRONG_CHAIN_ID");
        address admin = vm.envAddress("SUSD_ADMIN_ADDRESS");
        address wsobyAddress = vm.envAddress("SUSD_WSOBY_ADDRESS");
        address susdAddress = vm.envAddress("SUSD_ADDRESS");
        address vaultAddress = vm.envAddress("SUSD_VAULT_ADDRESS");
        address factoryAddress = vm.envAddress("SUSD_FACTORY_ADDRESS");
        address routerAddress = vm.envAddress("SUSD_ROUTER_ADDRESS");
        uint256 wsobyAmount = vm.envUint("SUSD_POOL_WSOBY_AMOUNT");
        uint256 susdAmount = vm.envUint("SUSD_POOL_SUSD_AMOUNT");

        require(admin != address(0), "SUSD_SEED: ZERO_ADMIN");
        require(admin.balance >= wsobyAmount, "SUSD_SEED: INSUFFICIENT_NATIVE_SOBY");
        require(wsobyAmount == 700_000 ether && susdAmount == 70_000 ether,
            "SUSD_SEED: UNEXPECTED_SEED_AMOUNTS");
        require(wsobyAddress.code.length > 0 && susdAddress.code.length > 0 &&
            vaultAddress.code.length > 0 && factoryAddress.code.length > 0 &&
            routerAddress.code.length > 0, "SUSD_SEED: MISSING_CONTRACT");
        require(ISeedWSOBY(wsobyAddress).decimals() == 18 &&
            ISeedSUSD(susdAddress).decimals() == 18, "SUSD_SEED: TOKEN_DECIMALS");
        require(ISeedVault(vaultAddress).admin() == admin, "SUSD_SEED: VAULT_ADMIN_MISMATCH");
        require(ISeedVault(vaultAddress).bootstrapUsed(), "SUSD_SEED: BOOTSTRAP_NOT_DONE");
        require(ISeedVault(vaultAddress).totalDebt() == susdAmount, "SUSD_SEED: UNEXPECTED_BOOTSTRAP_DEBT");
        require(ISeedVault(vaultAddress).susd() == susdAddress, "SUSD_SEED: VAULT_SUSD_MISMATCH");
        require(ISeedVault(vaultAddress).collateralToken() == wsobyAddress,
            "SUSD_SEED: VAULT_COLLATERAL_MISMATCH");
        ISeedRouter router = ISeedRouter(routerAddress);
        require(router.factory() == factoryAddress, "SUSD_SEED: ROUTER_FACTORY_MISMATCH");
        require(router.wrappedSoby() == wsobyAddress, "SUSD_SEED: ROUTER_WSOBY_MISMATCH");

        address pair = ISeedFactory(factoryAddress).getPair(wsobyAddress, susdAddress);
        require(pair != address(0) && pair.code.length > 0, "SUSD_SEED: PAIR_MISSING");
        address token0 = ISeedPair(pair).token0();
        address token1 = ISeedPair(pair).token1();
        require((token0 == wsobyAddress && token1 == susdAddress) ||
            (token0 == susdAddress && token1 == wsobyAddress), "SUSD_SEED: PAIR_TOKEN_MISMATCH");
        (uint112 reserve0, uint112 reserve1,) = ISeedPair(pair).getReserves();
        require(reserve0 == 0 && reserve1 == 0, "SUSD_SEED: POOL_NOT_EMPTY");
        require(ISeedSUSD(susdAddress).balanceOf(admin) >= susdAmount,
            "SUSD_SEED: INSUFFICIENT_SUSD");

        vm.startBroadcast(admin);
        ISeedWSOBY wsoby = ISeedWSOBY(wsobyAddress);
        wsoby.deposit{value: wsobyAmount}();
        require(wsoby.approve(routerAddress, wsobyAmount), "SUSD_SEED: WSOBY_APPROVAL_FAILED");
        require(ISeedSUSD(susdAddress).approve(routerAddress, susdAmount),
            "SUSD_SEED: SUSD_APPROVAL_FAILED");
        router.addLiquidity(
            wsobyAddress, susdAddress,
            wsobyAmount, susdAmount,
            wsobyAmount, susdAmount,
            admin, block.timestamp + 15 minutes
        );
        (reserve0, reserve1,) = ISeedPair(pair).getReserves();
        require(reserve0 > 0 && reserve1 > 0, "SUSD_SEED: RESERVES_NOT_UPDATED");
        vm.stopBroadcast();
    }
}
