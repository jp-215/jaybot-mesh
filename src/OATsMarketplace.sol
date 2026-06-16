// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title OATsMarketplace
/// @notice Lean Seaport-style NFT marketplace.
///         - Orders are signed off-chain (EIP-712), settled on-chain (decentralized).
///         - All trades are priced & settled in OATs (single-currency).
///         - Protocol fee (default 2.5%) skimmed to feeRecipient in OATs.
///         - Creator royalties honored via EIP-2981 when the collection supports it.
///         - Supports ERC-721 and ERC-1155 sell orders.
contract OATsMarketplace is EIP712, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum ItemType {
        ERC721,
        ERC1155
    }

    /// @dev A signed listing: seller offers `tokenId` (amount for 1155) from `collection`
    ///      for `price` OATs. Buyer fulfills by paying OATs.
    struct Order {
        address seller;
        address collection;
        ItemType itemType;
        uint256 tokenId;
        uint256 amount; // 1 for ERC721; >=1 for ERC1155
        uint256 price; // total OATs the buyer pays
        uint256 nonce; // per-seller replay protection
        uint256 expiry; // unix ts; 0 = no expiry
    }

    bytes32 private constant ORDER_TYPEHASH = keccak256(
        "Order(address seller,address collection,uint8 itemType,uint256 tokenId,uint256 amount,uint256 price,uint256 nonce,uint256 expiry)"
    );

    bytes4 private constant INTERFACE_ID_ERC2981 = 0x2a55205a;
    uint256 public constant BPS_DENOMINATOR = 10_000;

    IERC20 public immutable oats;

    uint96 public feeBps; // protocol fee in basis points (250 = 2.5%)
    address public feeRecipient;

    /// @dev seller => nonce => used. Cancellation & replay protection.
    mapping(address => mapping(uint256 => bool)) public nonceUsed;

    event FeeUpdated(uint96 feeBps, address feeRecipient);
    event OrderCancelled(address indexed seller, uint256 indexed nonce);
    event OrderFilled(
        address indexed seller,
        address indexed buyer,
        address indexed collection,
        uint256 tokenId,
        uint256 amount,
        uint256 price,
        uint256 protocolFee,
        uint256 royalty
    );

    error InvalidSignature();
    error OrderExpired();
    error NonceAlreadyUsed();
    error FeeTooHigh();
    error ZeroAddress();
    error BadAmount();

    constructor(address oats_, address feeRecipient_, uint96 feeBps_, address owner_)
        EIP712("OATsMarketplace", "1")
        Ownable(owner_)
    {
        if (oats_ == address(0) || feeRecipient_ == address(0)) revert ZeroAddress();
        if (feeBps_ > 1_000) revert FeeTooHigh(); // cap fee at 10%
        oats = IERC20(oats_);
        feeRecipient = feeRecipient_;
        feeBps = feeBps_;
        emit FeeUpdated(feeBps_, feeRecipient_);
    }

    // --- admin ---

    function setFee(uint96 feeBps_, address feeRecipient_) external onlyOwner {
        if (feeBps_ > 1_000) revert FeeTooHigh();
        if (feeRecipient_ == address(0)) revert ZeroAddress();
        feeBps = feeBps_;
        feeRecipient = feeRecipient_;
        emit FeeUpdated(feeBps_, feeRecipient_);
    }

    // --- seller actions ---

    /// @notice Cancel a signed order by burning its nonce on-chain.
    function cancel(uint256 nonce) external {
        nonceUsed[msg.sender][nonce] = true;
        emit OrderCancelled(msg.sender, nonce);
    }

    // --- core settlement ---

    /// @notice Buyer fulfills a seller's off-chain signed order, paying in OATs.
    /// @param order The signed order.
    /// @param signature Seller's EIP-712 signature over `order`.
    function fulfillOrder(Order calldata order, bytes calldata signature)
        external
        nonReentrant
    {
        if (order.amount == 0) revert BadAmount();
        if (order.expiry != 0 && block.timestamp > order.expiry) revert OrderExpired();
        if (nonceUsed[order.seller][order.nonce]) revert NonceAlreadyUsed();

        // Verify seller signature over the order.
        bytes32 digest = _hashOrder(order);
        address signer = ECDSA.recover(digest, signature);
        if (signer != order.seller) revert InvalidSignature();

        // Consume nonce (single-fill orders).
        nonceUsed[order.seller][order.nonce] = true;

        // --- payment split (all in OATs) ---
        uint256 price = order.price;
        uint256 protocolFee = (price * feeBps) / BPS_DENOMINATOR;
        uint256 royalty;
        address royaltyReceiver;

        (royaltyReceiver, royalty) = _royaltyInfo(order.collection, order.tokenId, price);
        // Guard against malformed royalties exceeding remainder.
        if (royalty + protocolFee > price) {
            royalty = price - protocolFee;
        }
        uint256 sellerProceeds = price - protocolFee - royalty;

        // Pull full price from buyer, then distribute. (buyer must approve OATs.)
        oats.safeTransferFrom(msg.sender, address(this), price);
        if (protocolFee > 0) oats.safeTransfer(feeRecipient, protocolFee);
        if (royalty > 0 && royaltyReceiver != address(0)) {
            oats.safeTransfer(royaltyReceiver, royalty);
        }
        if (sellerProceeds > 0) oats.safeTransfer(order.seller, sellerProceeds);

        // --- deliver NFT from seller to buyer (seller must approve marketplace) ---
        if (order.itemType == ItemType.ERC721) {
            IERC721(order.collection).safeTransferFrom(order.seller, msg.sender, order.tokenId);
        } else {
            IERC1155(order.collection).safeTransferFrom(
                order.seller, msg.sender, order.tokenId, order.amount, ""
            );
        }

        emit OrderFilled(
            order.seller,
            msg.sender,
            order.collection,
            order.tokenId,
            order.amount,
            price,
            protocolFee,
            royalty
        );
    }

    // --- views / helpers ---

    function hashOrder(Order calldata order) external view returns (bytes32) {
        return _hashOrder(order);
    }

    function _hashOrder(Order calldata order) internal view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(
                ORDER_TYPEHASH,
                order.seller,
                order.collection,
                uint8(order.itemType),
                order.tokenId,
                order.amount,
                order.price,
                order.nonce,
                order.expiry
            )
        );
        return _hashTypedDataV4(structHash);
    }

    function _royaltyInfo(address collection, uint256 tokenId, uint256 salePrice)
        internal
        view
        returns (address receiver, uint256 amount)
    {
        // Only query if the collection advertises EIP-2981.
        try IERC165(collection).supportsInterface(INTERFACE_ID_ERC2981) returns (bool ok) {
            if (!ok) return (address(0), 0);
        } catch {
            return (address(0), 0);
        }
        try IERC2981(collection).royaltyInfo(tokenId, salePrice) returns (
            address r, uint256 a
        ) {
            return (r, a);
        } catch {
            return (address(0), 0);
        }
    }
}
