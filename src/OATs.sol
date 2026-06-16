// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title OATs - the marketplace settlement & fee currency.
/// @notice Vanilla ERC-20 (no fee-on-transfer, no rebasing). Owner can mint.
///         Includes EIP-2612 permit so the frontend can do gasless approvals.
contract OATs is ERC20, ERC20Permit, Ownable {
    constructor(address initialOwner, uint256 initialSupply)
        ERC20("OATs", "OATS")
        ERC20Permit("OATs")
        Ownable(initialOwner)
    {
        if (initialSupply > 0) {
            _mint(initialOwner, initialSupply);
        }
    }

    /// @notice Mint new OATs. Owner-gated (e.g. treasury / faucet for local dev).
    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }
}
