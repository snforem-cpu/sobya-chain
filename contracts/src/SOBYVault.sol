// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISOBYVaultERC20 {
    function decimals() external view returns (uint8);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

interface ISOBYVaultSUSD {
    function mint(address to, uint256 amount) external;
    function burnFrom(address account, uint256 amount) external;
}

interface ISOBYUSDValuation {
    /// @notice USD value of one whole collateral token, scaled to 1e18.
    /// @dev Must be an independently justified SUSD/USD reference combined with the
    ///      SOBY/SUSD market ratio. Returning valid=false must fail closed.
    function collateralUsdPriceWad() external view returns (uint256 priceWad, bool valid);
}

/// @title SOBYA SOBY Vault
/// @notice Non-custodial accounting vault: WSOBY collateral, SUSD debt, repay and liquidation.
/// @dev Borrowing is deliberately fail-closed until an independent SUSD/USD valuation adapter
///      is deployed and reports healthy. The SOBY/SUSD TWAP alone is NOT a USD price.
///      This contract never sells collateral; liquidators pay SUSD and receive WSOBY.
contract SOBYVault {
    uint256 public constant WAD = 1e18;
    uint256 public constant BPS = 10_000;

    ISOBYVaultERC20 public immutable collateralToken;
    ISOBYVaultSUSD public immutable susd;
    ISOBYUSDValuation public immutable valuation;
    address public immutable admin;

    // Immutable launch-risk parameters: 10% maximum LTV, 300% liquidation ratio,
    // 5% maximum liquidation incentive, and a hard global debt ceiling.
    uint256 public immutable maxLtvBps;
    uint256 public immutable liquidationRatioBps;
    uint256 public immutable liquidationBonusBps;
    uint256 public immutable globalDebtCap;

    struct Position {
        uint256 collateral;
        uint256 debt;
    }

    mapping(address => Position) public positions;
    uint256 public totalDebt;
    bool public paused;
    uint256 private entered = 1;

    event Deposited(address indexed account, uint256 amount);
    event Withdrawn(address indexed account, uint256 amount);
    event Borrowed(address indexed account, uint256 amount);
    event Repaid(address indexed payer, address indexed account, uint256 amount);
    event Liquidated(address indexed liquidator, address indexed account, uint256 debtRepaid, uint256 collateralSeized);
    event PauseChanged(bool paused);

    modifier onlyAdmin() {
        require(msg.sender == admin, "SOBY_VAULT: NOT_ADMIN");
        _;
    }

    modifier nonReentrant() {
        require(entered == 1, "SOBY_VAULT: REENTRANT");
        entered = 0;
        _;
        entered = 1;
    }

    constructor(
        address collateralToken_,
        address susd_,
        address valuation_,
        uint256 maxLtvBps_,
        uint256 liquidationRatioBps_,
        uint256 liquidationBonusBps_,
        uint256 globalDebtCap_
    ) {
        require(collateralToken_ != address(0) && collateralToken_.code.length > 0, "SOBY_VAULT: BAD_COLLATERAL");
        require(susd_ != address(0) && susd_.code.length > 0, "SOBY_VAULT: BAD_SUSD");
        require(valuation_ != address(0) && valuation_.code.length > 0, "SOBY_VAULT: BAD_VALUATION");
        require(ISOBYVaultERC20(collateralToken_).decimals() == 18, "SOBY_VAULT: COLLATERAL_DECIMALS");
        require(maxLtvBps_ > 0 && maxLtvBps_ <= 1_000, "SOBY_VAULT: LTV_TOO_HIGH");
        require(liquidationRatioBps_ >= 30_000, "SOBY_VAULT: LIQ_RATIO_TOO_LOW");
        require(liquidationBonusBps_ <= 500, "SOBY_VAULT: BONUS_TOO_HIGH");
        require(globalDebtCap_ > 0, "SOBY_VAULT: ZERO_CAP");

        collateralToken = ISOBYVaultERC20(collateralToken_);
        susd = ISOBYVaultSUSD(susd_);
        valuation = ISOBYUSDValuation(valuation_);
        admin = msg.sender;
        maxLtvBps = maxLtvBps_;
        liquidationRatioBps = liquidationRatioBps_;
        liquidationBonusBps = liquidationBonusBps_;
        globalDebtCap = globalDebtCap_;
    }

    function setPaused(bool value) external onlyAdmin {
        paused = value;
        emit PauseChanged(value);
    }

    function deposit(uint256 amount) external nonReentrant {
        require(amount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        _safeTransferFrom(address(collateralToken), msg.sender, address(this), amount);
        positions[msg.sender].collateral += amount;
        emit Deposited(msg.sender, amount);
    }

    /// @notice Borrow SUSD only when the independent USD valuation is healthy.
    function borrow(uint256 amount) external nonReentrant {
        require(!paused, "SOBY_VAULT: PAUSED");
        require(amount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        Position storage p = positions[msg.sender];
        require(p.collateral > 0, "SOBY_VAULT: NO_COLLATERAL");
        require(totalDebt + amount <= globalDebtCap, "SOBY_VAULT: GLOBAL_CAP");

        (uint256 priceWad, bool valid) = valuation.collateralUsdPriceWad();
        require(valid && priceWad > 0, "SOBY_VAULT: ORACLE_INVALID");

        uint256 collateralValueUsd = p.collateral * priceWad / WAD;
        uint256 maxDebt = collateralValueUsd * maxLtvBps / BPS;
        require(p.debt + amount <= maxDebt, "SOBY_VAULT: LTV_EXCEEDED");

        p.debt += amount;
        totalDebt += amount;
        susd.mint(msg.sender, amount);
        emit Borrowed(msg.sender, amount);
    }

    /// @notice Repayment remains available even when paused or when the oracle is unhealthy.
    function repay(uint256 amount) external nonReentrant {
        _repay(msg.sender, msg.sender, amount);
    }

    function repayFor(address account, uint256 amount) external nonReentrant {
        _repay(msg.sender, account, amount);
    }

    function withdraw(uint256 amount) external nonReentrant {
        require(amount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        Position storage p = positions[msg.sender];
        require(p.collateral >= amount, "SOBY_VAULT: INSUFFICIENT_COLLATERAL");
        uint256 remaining = p.collateral - amount;

        if (p.debt > 0) {
            require(!paused, "SOBY_VAULT: PAUSED");
            (uint256 priceWad, bool valid) = valuation.collateralUsdPriceWad();
            require(valid && priceWad > 0, "SOBY_VAULT: ORACLE_INVALID");
            uint256 remainingValueUsd = remaining * priceWad / WAD;
            require(remainingValueUsd * maxLtvBps / BPS >= p.debt, "SOBY_VAULT: WOULD_BREACH_LTV");
        }

        p.collateral = remaining;
        _safeTransfer(address(collateralToken), msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Liquidation requires a valid price; stale/invalid prices never authorize seizure.
    function liquidate(address account, uint256 debtToRepay) external nonReentrant {
        require(!paused, "SOBY_VAULT: PAUSED");
        require(account != address(0) && debtToRepay > 0, "SOBY_VAULT: INVALID_LIQUIDATION");
        Position storage p = positions[account];
        require(p.debt > 0 && debtToRepay <= p.debt, "SOBY_VAULT: INVALID_DEBT_AMOUNT");

        (uint256 priceWad, bool valid) = valuation.collateralUsdPriceWad();
        require(valid && priceWad > 0, "SOBY_VAULT: ORACLE_INVALID");
        uint256 collateralValueUsd = p.collateral * priceWad / WAD;
        require(collateralValueUsd * BPS < p.debt * liquidationRatioBps, "SOBY_VAULT: POSITION_HEALTHY");

        uint256 debtValueNumerator = debtToRepay * WAD;
        uint256 baseCollateral = (debtValueNumerator - 1) / priceWad + 1; // round up
        uint256 bonusNumerator = baseCollateral * (BPS + liquidationBonusBps);
        uint256 collateralSeized = (bonusNumerator - 1) / BPS + 1; // round up
        require(collateralSeized > 0 && collateralSeized <= p.collateral, "SOBY_VAULT: REPAY_TOO_LARGE");

        _safeTransferFrom(address(susd), msg.sender, address(this), debtToRepay);
        susd.burnFrom(address(this), debtToRepay);
        p.debt -= debtToRepay;
        p.collateral -= collateralSeized;
        totalDebt -= debtToRepay;
        _safeTransfer(address(collateralToken), msg.sender, collateralSeized);

        emit Liquidated(msg.sender, account, debtToRepay, collateralSeized);
    }

    function positionHealth(address account) external view returns (
        uint256 collateralValueUsd,
        uint256 debt,
        uint256 collateralRatioBps,
        bool oracleValid
    ) {
        Position memory p = positions[account];
        debt = p.debt;
        (uint256 priceWad, bool valid) = valuation.collateralUsdPriceWad();
        oracleValid = valid && priceWad > 0;
        if (!oracleValid) return (0, debt, 0, false);
        collateralValueUsd = p.collateral * priceWad / WAD;
        if (debt == 0) return (collateralValueUsd, 0, type(uint256).max, true);
        collateralRatioBps = collateralValueUsd * BPS / debt;
    }

    function _repay(address payer, address account, uint256 amount) private {
        require(account != address(0) && amount > 0, "SOBY_VAULT: INVALID_REPAYMENT");
        Position storage p = positions[account];
        require(p.debt > 0, "SOBY_VAULT: NO_DEBT");
        uint256 actual = amount > p.debt ? p.debt : amount;
        _safeTransferFrom(address(susd), payer, address(this), actual);
        susd.burnFrom(address(this), actual);
        p.debt -= actual;
        totalDebt -= actual;
        emit Repaid(payer, account, actual);
    }

    function _safeTransfer(address token, address to, uint256 amount) private {
        (bool ok, bytes memory data) = token.call(abi.encodeWithSelector(ISOBYVaultERC20.transfer.selector, to, amount));
        require(ok && (data.length == 0 || (data.length >= 32 && abi.decode(data, (bool)))), "SOBY_VAULT: TRANSFER_FAILED");
    }

    function _safeTransferFrom(address token, address from, address to, uint256 amount) private {
        (bool ok, bytes memory data) = token.call(abi.encodeWithSelector(ISOBYVaultERC20.transferFrom.selector, from, to, amount));
        require(ok && (data.length == 0 || (data.length >= 32 && abi.decode(data, (bool)))), "SOBY_VAULT: TRANSFER_FROM_FAILED");
    }
}
