// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721URIStorage} from
    "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// @title OATsCollection
/// @notice Creator-owned ERC-721 with per-token URIs, EIP-2981 royalties, and
///         voucher-based lazy minting. The creator signs a NFTVoucher off-chain;
///         the token is only minted on-chain when someone redeems it (so the
///         creator pays no upfront gas). Designed to pair with OATsMarketplace.
contract OATsCollection is ERC721URIStorage, ERC2981, Ownable, EIP712 {
    /// @dev A signed promise to mint `tokenId` with `uri` to whoever redeems it.
    struct NFTVoucher {
        uint256 tokenId;
        string uri;
        uint96 royaltyBps; // per-token royalty (e.g. 500 = 5%)
    }

    bytes32 public constant VOUCHER_TYPEHASH =
        keccak256("NFTVoucher(uint256 tokenId,string uri,uint96 royaltyBps)");

    uint256 public constant MAX_ROYALTY_BPS = 1_000; // 10% cap

    mapping(uint256 => bool) public minted;

    error AlreadyMinted();
    error RoyaltyTooHigh();
    error NotCreator();

    constructor(string memory name_, string memory symbol_, address creator)
        ERC721(name_, symbol_)
        Ownable(creator)
        EIP712(name_, "1")
    {}

    // --- direct mint (creator pays gas) ---

    function mint(address to, uint256 tokenId, string calldata uri, uint96 royaltyBps)
        external
        onlyOwner
    {
        _doMint(to, tokenId, uri, royaltyBps);
    }

    // --- lazy mint (redeemer pays gas) ---

    function voucherHash(NFTVoucher calldata v) public view returns (bytes32) {
        return _hashTypedDataV4(
            keccak256(
                abi.encode(VOUCHER_TYPEHASH, v.tokenId, keccak256(bytes(v.uri)), v.royaltyBps)
            )
        );
    }

    /// @notice Redeem a creator-signed voucher: mints to `to`. The creator (owner)
    ///         must have signed the voucher. Marketplace can call this in a batch
    ///         flow, or a buyer can redeem directly.
    function redeem(address to, NFTVoucher calldata v, bytes calldata signature) external {
        address signer = ECDSA.recover(voucherHash(v), signature);
        if (signer != owner()) revert NotCreator();
        _doMint(to, v.tokenId, v.uri, v.royaltyBps);
    }

    function _doMint(address to, uint256 tokenId, string memory uri, uint96 royaltyBps)
        internal
    {
        if (minted[tokenId]) revert AlreadyMinted();
        if (royaltyBps > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        minted[tokenId] = true;
        _safeMint(to, tokenId);
        _setTokenURI(tokenId, uri);
        if (royaltyBps > 0) {
            _setTokenRoyalty(tokenId, owner(), royaltyBps);
        }
    }

    // --- overrides ---

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721URIStorage, ERC2981)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}
