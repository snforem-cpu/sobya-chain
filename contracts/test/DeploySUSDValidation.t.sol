// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../script/DeploySUSD.s.sol";

contract MockSUSDDeployToken {
    uint8 public immutable decimals;
    constructor(uint8 decimals_) { decimals = decimals_; }
}

contract MockSUSDDeployOracle {
    address public immutable factory;
    constructor(address factory_) { factory = factory_; }
}

contract MockSUSDDeployRouter {
    address public immutable factory;
    address public immutable wrappedSoby;
    constructor(address factory_, address wrappedSoby_) {
        factory = factory_;
        wrappedSoby = wrappedSoby_;
    }
}

contract DeploySUSDValidationTest {
    DeploySUSD private deployScript;
    MockSUSDDeployToken private wsoby;
    address private factory;
    MockSUSDDeployOracle private twap;
    MockSUSDDeployRouter private router;

    function setUp() public {
        deployScript = new DeploySUSD();
        wsoby = new MockSUSDDeployToken(18);
        factory = address(new MockSUSDDeployToken(18));
        twap = new MockSUSDDeployOracle(factory);
        router = new MockSUSDDeployRouter(factory, address(wsoby));
    }

    function _validate(
        address wsoby_,
        address factory_,
        address twap_,
        address router_,
        uint256 debtCap,
        uint256 minWsoby,
        uint256 minSusd
    ) internal {
        deployScript.validateExistingDex(
            wsoby_, factory_, twap_, router_, debtCap, minWsoby, minSusd
        );
    }

    function testAcceptsConsistentExistingDexConfiguration() public view {
        deployScript.validateExistingDex(
            address(wsoby), factory, address(twap), address(router),
            1_000 ether, 10 ether, 10 ether
        );
    }

    function testRejectsMissingDexContractCode() public {
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(0x1234), factory, address(twap), address(router),
                1_000 ether, 1 ether, 1 ether
            )
        );
        require(!ok, "MISSING_CONTRACT_ACCEPTED");
    }

    function testRejectsWrongWSOBYDecimals() public {
        MockSUSDDeployToken wrongDecimals = new MockSUSDDeployToken(6);
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wrongDecimals), factory, address(twap), address(router),
                1_000 ether, 1 ether, 1 ether
            )
        );
        require(!ok, "WRONG_WSOBY_DECIMALS_ACCEPTED");
    }

    function testRejectsOracleFactoryMismatch() public {
        MockSUSDDeployOracle wrongOracle = new MockSUSDDeployOracle(address(0xBEEF));
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(wrongOracle), address(router),
                1_000 ether, 1 ether, 1 ether
            )
        );
        require(!ok, "ORACLE_FACTORY_MISMATCH_ACCEPTED");
    }

    function testRejectsRouterFactoryMismatch() public {
        MockSUSDDeployRouter wrongRouter =
            new MockSUSDDeployRouter(address(0xBEEF), address(wsoby));
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(twap), address(wrongRouter),
                1_000 ether, 1 ether, 1 ether
            )
        );
        require(!ok, "ROUTER_FACTORY_MISMATCH_ACCEPTED");
    }

    function testRejectsRouterWrappedSobyMismatch() public {
        MockSUSDDeployToken otherWrapped = new MockSUSDDeployToken(18);
        MockSUSDDeployRouter wrongRouter =
            new MockSUSDDeployRouter(factory, address(otherWrapped));
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(twap), address(wrongRouter),
                1_000 ether, 1 ether, 1 ether
            )
        );
        require(!ok, "ROUTER_WRAPPED_TOKEN_MISMATCH_ACCEPTED");
    }

    function testRejectsDebtCapBelowMinimum() public {
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(twap), address(router),
                99, 1, 1
            )
        );
        require(!ok, "SMALL_DEBT_CAP_ACCEPTED");
    }

    function testRejectsZeroReserveThresholds() public {
        (bool zeroWsoby,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(twap), address(router),
                1_000 ether, 0, 1
            )
        );
        (bool zeroSusd,) = address(this).call(
            abi.encodeWithSelector(
                this.callValidate.selector,
                address(wsoby), factory, address(twap), address(router),
                1_000 ether, 1, 0
            )
        );
        require(!zeroWsoby && !zeroSusd, "ZERO_RESERVE_THRESHOLD_ACCEPTED");
    }

    function callValidate(
        address wsoby_,
        address factory_,
        address twap_,
        address router_,
        uint256 debtCap,
        uint256 minWsoby,
        uint256 minSusd
    ) external {
        _validate(wsoby_, factory_, twap_, router_, debtCap, minWsoby, minSusd);
    }
}
