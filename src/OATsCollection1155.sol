// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC1155} from "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title OATsCollection1155
/// @notice Minimal creator-owned ERC-1155 with EIP-2981 royalties for trading
///         multi-edition assets through OATsMarketplace.
contract OATsCollection1155 is ERC1155, ERC2981, Ownable {
    uint256 public constant MAX_ROYALTY_BPS = 1_000;

    error RoyaltyTooHigh();

    constructor(string memory uri_, address creator) ERC1155(uri_) Ownable(creator) {}

    function mint(address to, uint256 id, uint256 amount, uint96 royaltyBps)
        external
        onlyOwner
    {
        if (royaltyBps > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        _mint(to, id, amount, "");
        if (royaltyBps > 0) {
            _setTokenRoyalty(id, owner(), royaltyBps);
        }
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC1155, ERC2981)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}
