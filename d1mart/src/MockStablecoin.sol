// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Minimal 6-decimal mock stablecoin for LOCAL tests only.
///         Stands in for USDG/USDT/USDC in the prototype; never deploy as money.
contract MockStablecoin {
    string public name;
    string public symbol;
    uint8 public constant decimals = 6;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory name_, string memory symbol_) {
        name = name_;
        symbol = symbol_;
    }

    function mint(address to, uint256 amount) external {
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _move(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external virtual returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        _move(from, to, amount);
        return true;
    }

    function _move(address from, address to, uint256 amount) internal {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}

/// @notice Fee-on-transfer variant used to prove the guard rejects tokens
///         that short-change the merchant.
contract MockFeeToken is MockStablecoin {
    constructor() MockStablecoin("Mock Fee Token", "mFEE") {}

    function transferFrom(address from, address to, uint256 amount) external override returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        allowance[from][msg.sender] = allowed - amount;
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount - amount / 100; // 1% skimmed
        emit Transfer(from, to, amount - amount / 100);
        return true;
    }
}

/// @notice Token whose transferFrom returns malformed (16-byte) returndata,
///         used to prove the guard rejects non-standard token responses.
contract MockMalformedToken is MockStablecoin {
    constructor() MockStablecoin("Mock Malformed", "mBAD") {}

    function transferFrom(address, address, uint256) external pure override returns (bool) {
        assembly {
            mstore(0, 1)
            return(0, 16)
        }
    }
}
