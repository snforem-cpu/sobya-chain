// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/WSOBY.sol";
import "../src/SUSD.sol";
import "../src/SOBYVault.sol";
import "../src/SOBYMarketOracle.sol";
import "../src/SOBYCompositeValuation.sol";
import "../src/SobyaV2Factory.sol";
import "../src/SobyaV2Router.sol";
import "../src/SobyaV2Oracle.sol";

interface VmSUSDDeploy {
    function startBroadcast() external;
    function stopBroadcast() external;
    function envUint(string calldata name) external returns (uint256);
}

/// @notice Deploys the SOBYA SUSD foundation and creates an EMPTY WSOBY/SUSD pair.
/// @dev No liquidity is added and no bootstrap issuance occurs in this script.
///      DEPLOYMENT_APPROVED must remain false until explicit release approval.
contract DeploySUSD {
    bool private constant DEPLOYMENT_APPROVED = false;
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

    function run() external {
        require(DEPLOYMENT_APPROVED, "SUSD: RELEASE_GATE_LOCKED");
        require(block.chainid == 357812033857, "SUSD: WRONG_CHAIN_ID");

        uint256 globalDebtCap = vm.envUint("SUSD_GLOBAL_DEBT_CAP");
        uint256 minWSOBYReserve = vm.envUint("SUSD_MIN_WSOBY_RESERVE");
        uint256 minSUSDReserve = vm.envUint("SUSD_MIN_SUSD_RESERVE");
        require(globalDebtCap >= 100, "SUSD: DEBT_CAP_TOO_SMALL");
        require(minWSOBYReserve > 0 && minSUSDReserve > 0, "SUSD: ZERO_ORACLE_DEPTH");

        vm.startBroadcast();
        DeploymentAddresses memory d;

        d.wsoby = address(new WSOBY());
        d.factory = address(new SobyaV2Factory());
        d.twapOracle = address(new SobyaV2Oracle(d.factory));
        d.router = address(new SobyaV2Router(d.factory, d.wsoby));
        d.susd = address(new SUSD());

        d.pair = SobyaV2Factory(d.factory).createPair(d.wsoby, d.susd);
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
            globalDebtCap
        ));

        // One-time binding: only after the vault has been fully constructed.
        SUSD(d.susd).configureVault(d.vault);

        emit SUSDCoreDeployed(d.wsoby, d.susd, d.vault);
        emit SUSDDexDeployed(d.factory, d.pair, d.twapOracle, d.router);
        emit SUSDOracleDeployed(d.marketOracle, d.valuation);
        vm.stopBroadcast();
    }
}
