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

/// @notice Deploys the SOBYA SUSD foundation and creates an EMPTY SOBY/SUSD pair.
/// @dev No liquidity is added and no bootstrap issuance occurs in this script.
///      DEPLOYMENT_APPROVED must remain false until explicit release approval.
contract DeploySUSD {
    bool private constant DEPLOYMENT_APPROVED = false;
    VmSUSDDeploy private constant vm =
        VmSUSDDeploy(address(uint160(uint256(keccak256("hevm cheat code")))));

    event SUSDDeployment(
        address indexed wsoby,
        address indexed susd,
        address factory,
        address pair,
        address twapOracle,
        address marketOracle,
        address valuation,
        address vault,
        address router
    );

    function run() external {
        require(DEPLOYMENT_APPROVED, "SUSD: RELEASE_GATE_LOCKED");
        require(block.chainid == 357812033857, "SUSD: WRONG_CHAIN_ID");

        uint256 globalDebtCap = vm.envUint("SUSD_GLOBAL_DEBT_CAP");
        uint256 minWSOBYReserve = vm.envUint("SUSD_MIN_WSOBY_RESERVE");
        uint256 minSUSDReserve = vm.envUint("SUSD_MIN_SUSD_RESERVE");
        require(globalDebtCap >= 100, "SUSD: DEBT_CAP_TOO_SMALL");
        require(minWSOBYReserve > 0 && minSUSDReserve > 0, "SUSD: ZERO_ORACLE_DEPTH");

        vm.startBroadcast();

        WSOBY wsoby = new WSOBY();
        SobyaV2Factory factory = new SobyaV2Factory();
        SobyaV2Oracle twap = new SobyaV2Oracle(address(factory));
        SobyaV2Router router = new SobyaV2Router(address(factory), address(wsoby));
        SUSD susd = new SUSD();

        address pair = factory.createPair(address(wsoby), address(susd));
        SOBYMarketOracle market = new SOBYMarketOracle(
            pair,
            address(twap),
            address(wsoby),
            address(susd),
            minWSOBYReserve,
            minSUSDReserve
        );
        SOBYCompositeValuation valuation = new SOBYCompositeValuation(address(market));
        SOBYVault vault = new SOBYVault(
            address(wsoby),
            address(susd),
            address(valuation),
            1_000,
            30_000,
            500,
            globalDebtCap
        );

        // One-time binding: only after the vault has been fully constructed.
        susd.configureVault(address(vault));

        emit SUSDDeployment(
            address(wsoby),
            address(susd),
            address(factory),
            pair,
            address(twap),
            address(market),
            address(valuation),
            address(vault),
            address(router)
        );
        vm.stopBroadcast();
    }
}
