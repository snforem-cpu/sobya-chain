// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SUSD.sol";
import "../src/SOBYVault.sol";
import "../src/SOBYMarketOracle.sol";
import "../src/SOBYCompositeValuation.sol";

interface VmSUSDDeploy {
    function startBroadcast(address signer) external;
    function stopBroadcast() external;
    function envUint(string calldata name) external returns (uint256);
    function envAddress(string calldata name) external returns (address);
}

interface ISUSDExistingFactory {
    function getPair(address tokenA, address tokenB) external view returns (address);
    function createPair(address tokenA, address tokenB) external returns (address pair);
}

interface ISUSDExistingOracle {
    function factory() external view returns (address);
}

interface ISUSDExistingRouter {
    function factory() external view returns (address);
    function wrappedSoby() external view returns (address);
}

interface ISUSDExistingToken {
    function decimals() external view returns (uint8);
}

/// @notice Deploys SUSD infrastructure against the EXISTING SOBYA DEX deployment.
/// @dev Reuses the published WSOBY, Factory, TWAP Oracle and Router. It never deploys
///      replacement DEX infrastructure. No liquidity or bootstrap issuance is performed.
contract DeploySUSD {
    bool private constant DEPLOYMENT_APPROVED = true;
    VmSUSDDeploy private constant vm =
        VmSUSDDeploy(address(uint160(uint256(keccak256("hevm cheat code")))));

    struct DeploymentAddresses {
        address wsoby;
        address susd;
        address factory;
        address pair;
        address twapOracle;
        address marketOracle;
        address valuation;
        address vault;
        address router;
    }

    event SUSDCoreDeployed(address indexed wsoby, address indexed susd, address indexed vault);
    event SUSDDexDeployed(address factory, address pair, address twapOracle, address router);
    event SUSDOracleDeployed(address marketOracle, address valuation);

    /// @notice Exposes the exact preflight validation for deterministic negative tests.
    /// @dev This view function performs no writes and never broadcasts transactions.
    function validateExistingDex(
        address wsoby,
        address factory,
        address twapOracle,
        address router,
        uint256 globalDebtCap,
        uint256 minWSOBYReserve,
        uint256 minSUSDReserve
    ) external view {
        _validateExistingDex(
            wsoby, factory, twapOracle, router,
            globalDebtCap, minWSOBYReserve, minSUSDReserve
        );
    }

    function _validateExistingDex(
        address wsoby,
        address factory,
        address twapOracle,
        address router,
        uint256 globalDebtCap,
        uint256 minWSOBYReserve,
        uint256 minSUSDReserve
    ) internal view {
        require(
            wsoby.code.length > 0 && factory.code.length > 0 &&
            twapOracle.code.length > 0 && router.code.length > 0,
            "SUSD: EXISTING_DEX_CONTRACT_MISSING"
        );
        require(ISUSDExistingToken(wsoby).decimals() == 18, "SUSD: WSOBY_DECIMALS");
        require(ISUSDExistingOracle(twapOracle).factory() == factory, "SUSD: ORACLE_FACTORY_MISMATCH");
        require(ISUSDExistingRouter(router).factory() == factory, "SUSD: ROUTER_FACTORY_MISMATCH");
        require(ISUSDExistingRouter(router).wrappedSoby() == wsoby, "SUSD: ROUTER_WSOBY_MISMATCH");
        require(globalDebtCap >= 100, "SUSD: DEBT_CAP_TOO_SMALL");
        require(minWSOBYReserve > 0 && minSUSDReserve > 0, "SUSD: ZERO_ORACLE_DEPTH");
    }

    function run() external {
        require(DEPLOYMENT_APPROVED, "SUSD: RELEASE_GATE_LOCKED");
        require(block.chainid == 357812033857, "SUSD: WRONG_CHAIN_ID");

        address adminAddress = vm.envAddress("SUSD_ADMIN_ADDRESS");
        require(adminAddress != address(0), "SUSD: ZERO_ADMIN");
        address wsoby = vm.envAddress("SUSD_WSOBY_ADDRESS");
        address factory = vm.envAddress("SUSD_FACTORY_ADDRESS");
        address twapOracle = vm.envAddress("SUSD_TWAP_ORACLE_ADDRESS");
        address router = vm.envAddress("SUSD_ROUTER_ADDRESS");
        uint256 globalDebtCap = vm.envUint("SUSD_GLOBAL_DEBT_CAP");
        uint256 bootstrapDebtCap = vm.envUint("SUSD_BOOTSTRAP_DEBT_CAP");
        // Validate immutable debt-cap relationships before the first broadcast.
        // Foundry scripts broadcast each deployment transaction separately; catching
        // a bad cap here avoids leaving partially deployed/orphaned SUSD infrastructure.
        require(bootstrapDebtCap > 0, "SUSD: BOOTSTRAP_CAP_ZERO");
        require(bootstrapDebtCap <= globalDebtCap, "SUSD: BOOTSTRAP_CAP_EXCEEDS_GLOBAL");
        uint256 minWSOBYReserve = vm.envUint("SUSD_MIN_WSOBY_RESERVE");
        uint256 minSUSDReserve = vm.envUint("SUSD_MIN_SUSD_RESERVE");

        _validateExistingDex(
            wsoby, factory, twapOracle, router,
            globalDebtCap, minWSOBYReserve, minSUSDReserve
        );

        vm.startBroadcast(adminAddress);
        DeploymentAddresses memory d;
        d.wsoby = wsoby;
        d.factory = factory;
        d.twapOracle = twapOracle;
        d.router = router;
        d.susd = address(new SUSD());

        d.pair = ISUSDExistingFactory(factory).getPair(d.wsoby, d.susd);
        if (d.pair == address(0)) {
            d.pair = ISUSDExistingFactory(factory).createPair(d.wsoby, d.susd);
        }
        require(d.pair.code.length > 0, "SUSD: PAIR_CREATION_FAILED");

        d.marketOracle = address(new SOBYMarketOracle(
            d.pair,
            d.twapOracle,
            d.wsoby,
            d.susd,
            minWSOBYReserve,
            minSUSDReserve
        ));
        d.valuation = address(new SOBYCompositeValuation(d.marketOracle));
        d.vault = address(new SOBYVault(
            d.wsoby,
            d.susd,
            d.valuation,
            1_000,
            30_000,
            500,
            globalDebtCap,
            bootstrapDebtCap
        ));

        // One-time binding: only after the vault has been fully constructed.
        SUSD(d.susd).configureVault(d.vault);

        emit SUSDCoreDeployed(d.wsoby, d.susd, d.vault);
        emit SUSDDexDeployed(d.factory, d.pair, d.twapOracle, d.router);
        emit SUSDOracleDeployed(d.marketOracle, d.valuation);
        vm.stopBroadcast();
    }
}
