// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISUSDVaultBinding {
    function susd() external view returns (address);
}

/// @title SOBYA USD (SUSD)
/// @notice Non-rebasing 18-decimal token. Only its one-time configured vault may mint or burn.
/// @dev This contract is the SUSD token ledger; protocol denomination and collateralized supply controls are implemented by the configured vault and related market contracts.
contract SUSD {
    string public constant name = "SOBYA USD";
    string public constant symbol = "SUSD";
    uint8 public constant decimals = 18;

    address public immutable admin;
    address public vault;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed owner, address indexed spender, uint256 amount);
    event VaultConfigured(address indexed vault);

    modifier onlyAdmin() {
        require(msg.sender == admin, "SUSD: NOT_ADMIN");
        _;
    }

    modifier onlyVault() {
        require(msg.sender != address(0) && msg.sender == vault, "SUSD: NOT_VAULT");
        _;
    }

    constructor() {
        admin = msg.sender;
    }

    /// @notice Configure the vault exactly once. The admin cannot replace it afterwards.
    function configureVault(address vault_) external onlyAdmin {
        require(vault == address(0), "SUSD: VAULT_ALREADY_CONFIGURED");
        require(vault_ != address(0) && vault_.code.length > 0, "SUSD: INVALID_VAULT");
        require(ISUSDVaultBinding(vault_).susd() == address(this), "SUSD: VAULT_TOKEN_MISMATCH");
        vault = vault_;
        emit VaultConfigured(vault_);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        require(spender != address(0), "SUSD: ZERO_SPENDER");
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            require(allowed >= amount, "SUSD: INSUFFICIENT_ALLOWANCE");
            unchecked { allowance[from][msg.sender] = allowed - amount; }
            emit Approval(from, msg.sender, allowance[from][msg.sender]);
        }
        _transfer(from, to, amount);
        return true;
    }

    function mint(address to, uint256 amount) external onlyVault {
        require(to != address(0) && amount > 0, "SUSD: INVALID_MINT");
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    /// @dev The vault can burn only from accounts whose debt it has settled internally.
    function burnFrom(address account, uint256 amount) external onlyVault {
        require(account != address(0) && amount > 0, "SUSD: INVALID_BURN");
        require(balanceOf[account] >= amount, "SUSD: INSUFFICIENT_BALANCE");
        unchecked {
            balanceOf[account] -= amount;
            totalSupply -= amount;
        }
        emit Transfer(account, address(0), amount);
    }

    function _transfer(address from, address to, uint256 amount) private {
        require(to != address(0), "SUSD: ZERO_RECIPIENT");
        require(balanceOf[from] >= amount, "SUSD: INSUFFICIENT_BALANCE");
        unchecked { balanceOf[from] -= amount; }
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}
