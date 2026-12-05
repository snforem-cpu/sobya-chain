// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISOBYVaultERC20 {
    function decimals() external view returns (uint8);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

interface ISOBYVaultSUSD {
    function decimals() external view returns (uint8);
    function mint(address to, uint256 amount) external;
    function burnFrom(address account, uint256 amount) external;
}

interface ISOBYMarketValuation {
    /// @notice Market value of one WSOBY in SUSD, scaled to 1e18.
    /// @dev Used for both collateralization and liquidation. It is a relative market price,
    ///      the SUSD monetary framework is supported by the published SafeHaven cash reserve;
    ///      this function returns the pair-specific WSOBY/SUSD market rate, not a USD oracle.
    function collateralPriceSUSDWad() external view returns (uint256 priceWad, bool valid);
    function liquidationPriceSUSDWad() external view returns (uint256 priceWad, bool valid);
}

/// @title SOBYA SOBY Vault
/// @notice WSOBY-collateralized SUSD debt vault using the SOBY/SUSD market valuation.
/// @dev SUSD is the protocol's dollar-denominated unit of account; collateral and debt
///      are compared in SUSD. The market TWAP discovers SOBY's relative value in that unit;
///      external SUSD/USD market pricing is a separate reference. This contract never sells
///      collateral; liquidators pay SUSD and receive WSOBY.
contract SOBYVault {
    uint256 public constant WAD = 1e18;
    uint256 public constant BPS = 10_000;
    // Bootstrap positions must start above the 300% liquidation threshold
    // under the planned 1,000,000 WSOBY / 70,000 SUSD seed ratio.
    uint256 public constant MIN_BOOTSTRAP_WSOBY_PER_SUSD = 100;

    ISOBYVaultERC20 public immutable collateralToken;
    ISOBYVaultSUSD public immutable susd;
    ISOBYMarketValuation public immutable valuation;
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
    // One-time bootstrap issuance has its own immutable cap, independently bounded by
    // the global debt ceiling. The raw 100:1 collateral quantity guard is not a valuation
    // or USD peg; later debt-backed withdrawals and liquidations still require valid TWAP.
    uint256 public immutable bootstrapDebtCap;
    bool public bootstrapUsed;
    // Residual debt after all collateral in an account has been exhausted.
    uint256 public totalBadDebt;
    mapping(address => uint256) public badDebtByAccount;
    bool public paused;
    uint256 private entered = 1;

    event Deposited(address indexed account, uint256 amount);
    event Withdrawn(address indexed account, uint256 amount);
    event Borrowed(address indexed account, uint256 amount);
    event BootstrapIssued(address indexed recipient, uint256 collateralAmount, uint256 susdAmount);
    event Repaid(address indexed payer, address indexed account, uint256 amount);
    event Liquidated(address indexed liquidator, address indexed account, uint256 debtRepaid, uint256 collateralSeized);
    event PauseChanged(bool paused);
    event BadDebtRecorded(address indexed account, uint256 amount, uint256 totalBadDebt);
    event BadDebtReduced(address indexed account, uint256 amount, uint256 totalBadDebt);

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
        uint256 globalDebtCap_,
        uint256 bootstrapDebtCap_
    ) {
        require(collateralToken_ != address(0) && collateralToken_.code.length > 0, "SOBY_VAULT: BAD_COLLATERAL");
        require(susd_ != address(0) && susd_.code.length > 0, "SOBY_VAULT: BAD_SUSD");
        require(valuation_ != address(0) && valuation_.code.length > 0, "SOBY_VAULT: BAD_VALUATION");
        require(ISOBYVaultERC20(collateralToken_).decimals() == 18, "SOBY_VAULT: COLLATERAL_DECIMALS");
        require(ISOBYVaultSUSD(susd_).decimals() == 18, "SOBY_VAULT: SUSD_DECIMALS");
        require(maxLtvBps_ > 0 && maxLtvBps_ <= 1_000, "SOBY_VAULT: LTV_TOO_HIGH");
        require(liquidationRatioBps_ >= 30_000, "SOBY_VAULT: LIQ_RATIO_TOO_LOW");
        require(liquidationBonusBps_ <= 500, "SOBY_VAULT: BONUS_TOO_HIGH");
        require(globalDebtCap_ > 0, "SOBY_VAULT: ZERO_CAP");

        collateralToken = ISOBYVaultERC20(collateralToken_);
        susd = ISOBYVaultSUSD(susd_);
        valuation = ISOBYMarketValuation(valuation_);
        admin = msg.sender;
        maxLtvBps = maxLtvBps_;
        liquidationRatioBps = liquidationRatioBps_;
        liquidationBonusBps = liquidationBonusBps_;
        globalDebtCap = globalDebtCap_;
        require(bootstrapDebtCap_ > 0, "SOBY_VAULT: BOOTSTRAP_CAP_ZERO");
        require(bootstrapDebtCap_ <= globalDebtCap_, "SOBY_VAULT: BOOTSTRAP_CAP_EXCEEDS_GLOBAL");
        bootstrapDebtCap = bootstrapDebtCap_;
    }

    function setPaused(bool value) external onlyAdmin {
        paused = value;
        emit PauseChanged(value);
    }

    function deposit(uint256 amount) external nonReentrant {
        require(amount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        _safeCollateralTransferFrom(msg.sender, amount);
        positions[msg.sender].collateral += amount;
        emit Deposited(msg.sender, amount);
    }

    /// @notice One-time, tightly capped bootstrap issuance to create the first SUSD-side pool inventory.
    /// @dev Admin-only, at least 100 WSOBY per SUSD by raw 18-decimal token units, and capped by
    ///      the independent immutable bootstrapDebtCap (which cannot exceed globalDebtCap).
    ///      This ratio is an explicit launch constraint, NOT a market/USD price.
    ///      Collateral and debt are booked to recipient; debt-backed withdrawal and liquidation
    ///      remain blocked until the real SOBY/SUSD TWAP becomes valid.
    function bootstrapIssue(
        uint256 collateralAmount,
        uint256 susdAmount,
        address recipient
    ) external onlyAdmin nonReentrant {
        require(!bootstrapUsed, "SOBY_VAULT: BOOTSTRAP_ALREADY_USED");
        require(!paused, "SOBY_VAULT: PAUSED");
        require(totalDebt == 0 && totalBadDebt == 0, "SOBY_VAULT: DEBT_ALREADY_EXISTS");
        require(recipient != address(0), "SOBY_VAULT: ZERO_RECIPIENT");
        require(collateralAmount > 0 && susdAmount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        require(susdAmount <= bootstrapDebtCap, "SOBY_VAULT: BOOTSTRAP_CAP");
        require(collateralAmount / MIN_BOOTSTRAP_WSOBY_PER_SUSD >= susdAmount, "SOBY_VAULT: BOOTSTRAP_COLLATERAL_TOO_LOW");

        // Set before external token calls; a revert rolls this state change back atomically.
        bootstrapUsed = true;
        _safeCollateralTransferFrom(msg.sender, collateralAmount);
        positions[recipient].collateral += collateralAmount;
        positions[recipient].debt += susdAmount;
        totalDebt += susdAmount;
        susd.mint(recipient, susdAmount);
        emit BootstrapIssued(recipient, collateralAmount, susdAmount);
    }

    /// @notice Borrow SUSD only when the SOBY/SUSD market valuation is healthy.
    function borrow(uint256 amount) external nonReentrant {
        require(!paused, "SOBY_VAULT: PAUSED");
        require(totalBadDebt == 0, "SOBY_VAULT: BAD_DEBT_OUTSTANDING");
        require(amount > 0, "SOBY_VAULT: ZERO_AMOUNT");
        Position storage p = positions[msg.sender];
        require(p.collateral > 0, "SOBY_VAULT: NO_COLLATERAL");
        require(totalDebt + amount <= globalDebtCap, "SOBY_VAULT: GLOBAL_CAP");

        (uint256 priceWad, bool valid) = valuation.collateralPriceSUSDWad();
        require(valid && priceWad > 0, "SOBY_VAULT: ORACLE_INVALID");
        uint256 collateralValueSUSD = p.collateral * priceWad / WAD;
        uint256 maxDebtSUSD = collateralValueSUSD * maxLtvBps / BPS;
        require(p.debt + amount <= maxDebtSUSD, "SOBY_VAULT: LTV_EXCEEDED");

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
            // A system-wide deficit freezes risk-increasing exits from every debt-bearing
            // position until the recorded bad debt is repaid. This prevents healthy
            // borrowers from withdrawing collateral while the vault is impaired.
            require(totalBadDebt == 0, "SOBY_VAULT: BAD_DEBT_OUTSTANDING");
            require(!paused, "SOBY_VAULT: PAUSED");
            (uint256 priceWad, bool valid) = valuation.collateralPriceSUSDWad();
            require(valid && priceWad > 0, "SOBY_VAULT: ORACLE_INVALID");
            uint256 remainingValueSUSD = remaining * priceWad / WAD;
            require(remainingValueSUSD * maxLtvBps / BPS >= p.debt, "SOBY_VAULT: WOULD_BREACH_LTV");
        }

        p.collateral = remaining;
        _safeTransfer(address(collateralToken), msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Liquidation is capped by available collateral; exhausted positions leave explicit bad debt.
    /// @dev The liquidator pays only the debt amount supportable by the collateral actually seized.
    ///      Any residual debt after full collateral exhaustion remains owed and freezes new borrowing.
    function liquidate(address account, uint256 requestedDebt) external nonReentrant {
        require(account != address(0) && requestedDebt > 0, "SOBY_VAULT: INVALID_LIQUIDATION");
        Position storage p = positions[account];
        require(p.debt > 0 && p.collateral > 0, "SOBY_VAULT: NO_LIQUIDATABLE_POSITION");

        // Liquidation is denominated in SUSD on BOTH sides. Do not gate it on the
        // independent SUSD/USD reference: a SUSD depeg must stop new borrowing,
        // but must not itself disable market-priced collateral settlement.
        (uint256 priceWad, bool valid) = valuation.liquidationPriceSUSDWad();
        require(valid && priceWad > 0, "SOBY_VAULT: LIQUIDATION_ORACLE_INVALID");
        uint256 collateralValueSUSD = p.collateral * priceWad / WAD;
        require(collateralValueSUSD * BPS < p.debt * liquidationRatioBps, "SOBY_VAULT: POSITION_HEALTHY");

        uint256 maxRepay = collateralValueSUSD * BPS / (BPS + liquidationBonusBps);
        uint256 debtToRepay = requestedDebt;
        if (debtToRepay > p.debt) debtToRepay = p.debt;
        if (debtToRepay > maxRepay) debtToRepay = maxRepay;
        require(debtToRepay > 0, "SOBY_VAULT: COLLATERAL_VALUE_TOO_LOW");

        uint256 collateralSeized = _collateralForDebt(debtToRepay, priceWad);
        // Rounding up in both conversions can exceed the conservative estimate by a few wei.
        while (collateralSeized > p.collateral && debtToRepay > 0) {
            debtToRepay -= 1;
            collateralSeized = debtToRepay == 0 ? 0 : _collateralForDebt(debtToRepay, priceWad);
        }
        require(debtToRepay > 0 && collateralSeized > 0, "SOBY_VAULT: NO_SAFE_LIQUIDATION");

        // Never sweep residual collateral for free. If the remainder cannot support
        // even 1 wei of SUSD repayment, retain it in the vault and classify the
        // remaining debt as a recorded deficit. A later price recovery may make
        // the dust liquidatable; until then new borrowing remains globally frozen.
        bool residualDustUnliquidatable;
        if (collateralSeized < p.collateral) {
            uint256 dust = p.collateral - collateralSeized;
            uint256 dustValueSUSD = dust * priceWad / WAD;
            uint256 dustRepayCapacity = dustValueSUSD * BPS / (BPS + liquidationBonusBps);
            residualDustUnliquidatable = dustRepayCapacity == 0;
        }

        _safeTransferFrom(address(susd), msg.sender, address(this), debtToRepay);
        susd.burnFrom(address(this), debtToRepay);
        p.debt -= debtToRepay;
        p.collateral -= collateralSeized;
        totalDebt -= debtToRepay;
        _reduceBadDebt(account, debtToRepay);
        _safeTransfer(address(collateralToken), msg.sender, collateralSeized);

        if ((p.collateral == 0 || residualDustUnliquidatable) && p.debt > 0) {
            uint256 alreadyRecorded = badDebtByAccount[account];
            uint256 newlyBad = p.debt > alreadyRecorded ? p.debt - alreadyRecorded : 0;
            if (newlyBad > 0) {
                badDebtByAccount[account] = alreadyRecorded + newlyBad;
                totalBadDebt += newlyBad;
                emit BadDebtRecorded(account, newlyBad, totalBadDebt);
            }
        }

        emit Liquidated(msg.sender, account, debtToRepay, collateralSeized);
    }

    function _collateralForDebt(uint256 debtAmount, uint256 priceWad) private view returns (uint256) {
        uint256 baseCollateral = (debtAmount * WAD - 1) / priceWad + 1;
        return (baseCollateral * (BPS + liquidationBonusBps) - 1) / BPS + 1;
    }

    function positionHealth(address account) external view returns (
        uint256 collateralValueSUSD,
        uint256 debt,
        uint256 collateralRatioBps,
        bool oracleValid
    ) {
        Position memory p = positions[account];
        debt = p.debt;
        (uint256 priceWad, bool valid) = valuation.collateralPriceSUSDWad();
        oracleValid = valid && priceWad > 0;
        if (!oracleValid) return (0, debt, 0, false);
        collateralValueSUSD = p.collateral * priceWad / WAD;
        if (debt == 0) return (collateralValueSUSD, 0, type(uint256).max, true);
        collateralRatioBps = collateralValueSUSD * BPS / debt;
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
        _reduceBadDebt(account, actual);
        emit Repaid(payer, account, actual);
    }

    function _reduceBadDebt(address account, uint256 amount) private {
        uint256 recordedBadDebt = badDebtByAccount[account];
        if (recordedBadDebt == 0) return;
        uint256 reduction = amount > recordedBadDebt ? recordedBadDebt : amount;
        badDebtByAccount[account] = recordedBadDebt - reduction;
        totalBadDebt -= reduction;
        emit BadDebtReduced(account, reduction, totalBadDebt);
    }

    function _safeCollateralTransferFrom(address from, uint256 amount) private {
        uint256 balanceBefore = collateralToken.balanceOf(address(this));
        _safeTransferFrom(address(collateralToken), from, address(this), amount);
        uint256 balanceAfter = collateralToken.balanceOf(address(this));
        require(
            balanceAfter >= balanceBefore && balanceAfter - balanceBefore == amount,
            "SOBY_VAULT: COLLATERAL_AMOUNT_MISMATCH"
        );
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
