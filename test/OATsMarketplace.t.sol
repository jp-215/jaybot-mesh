// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {OATs} from "../src/OATs.sol";
import {OATsMarketplace} from "../src/OATsMarketplace.sol";
import {OATsCollection} from "../src/OATsCollection.sol";
import {OATsCollection1155} from "../src/OATsCollection1155.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";

contract OATsMarketplaceTest is Test {
    OATs oats;
    OATsMarketplace market;
    OATsCollection coll;
    OATsCollection1155 coll1155;

    address deployer = address(0xD);
    address feeRecipient = address(0xFEE);

    uint256 creatorPk = 0xA11CE;
    uint256 buyerPk = 0xCA11;
    address creator;
    address buyer;

    uint96 constant FEE_BPS = 250;     // 2.5%
    uint96 constant ROYALTY_BPS = 500; // 5%

    function setUp() public {
        creator = vm.addr(creatorPk);
        buyer = vm.addr(buyerPk);

        vm.startPrank(deployer);
        oats = new OATs(deployer, 0);
        market = new OATsMarketplace(address(oats), feeRecipient, FEE_BPS, deployer);
        oats.mint(buyer, 1_000_000 ether);
        vm.stopPrank();

        coll = new OATsCollection("Art", "ART", creator);
        coll1155 = new OATsCollection1155("ipfs://base/{id}", creator);
    }

    function _signOrder(OATsMarketplace.Order memory o, uint256 pk)
        internal view returns (bytes memory)
    {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, market.hashOrder(o));
        return abi.encodePacked(r, s, v);
    }

    // ---------- collection: direct mint + royalties ----------

    function test_collection_mintAndRoyalty() public {
        vm.prank(creator);
        coll.mint(creator, 1, "ipfs://t1", ROYALTY_BPS);
        assertEq(coll.ownerOf(1), creator);
        (address recv, uint256 amt) = coll.royaltyInfo(1, 10_000);
        assertEq(recv, creator);
        assertEq(amt, 500); // 5% of 10000
    }

    // ---------- collection: voucher lazy mint ----------

    function test_collection_voucherRedeem() public {
        OATsCollection.NFTVoucher memory v = OATsCollection.NFTVoucher({
            tokenId: 42,
            uri: "ipfs://lazy",
            royaltyBps: ROYALTY_BPS
        });
        (uint8 vv, bytes32 r, bytes32 s) = vm.sign(creatorPk, coll.voucherHash(v));
        bytes memory sig = abi.encodePacked(r, s, vv);

        // buyer redeems creator-signed voucher -> mints to buyer
        vm.prank(buyer);
        coll.redeem(buyer, v, sig);
        assertEq(coll.ownerOf(42), buyer);
    }

    function test_collection_voucher_badSigner() public {
        OATsCollection.NFTVoucher memory v = OATsCollection.NFTVoucher({
            tokenId: 7, uri: "ipfs://x", royaltyBps: 0
        });
        (uint8 vv, bytes32 r, bytes32 s) = vm.sign(buyerPk, coll.voucherHash(v)); // wrong signer
        bytes memory sig = abi.encodePacked(r, s, vv);
        vm.prank(buyer);
        vm.expectRevert(OATsCollection.NotCreator.selector);
        coll.redeem(buyer, v, sig);
    }

    // ---------- marketplace: ERC721 fill with fee + royalty split ----------

    function test_fulfill721_splitsFeeRoyaltyProceeds() public {
        vm.prank(creator);
        coll.mint(creator, 1, "ipfs://t1", ROYALTY_BPS);
        vm.prank(creator);
        coll.setApprovalForAll(address(market), true);

        uint256 price = 1_000 ether;
        OATsMarketplace.Order memory order = OATsMarketplace.Order({
            seller: creator,
            collection: address(coll),
            itemType: OATsMarketplace.ItemType.ERC721,
            tokenId: 1,
            amount: 1,
            price: price,
            nonce: 1,
            expiry: 0
        });
        bytes memory sig = _signOrder(order, creatorPk);

        vm.prank(buyer);
        oats.approve(address(market), price);
        vm.prank(buyer);
        market.fulfillOrder(order, sig);

        assertEq(IERC721(address(coll)).ownerOf(1), buyer);

        uint256 fee = (price * FEE_BPS) / 10_000;         // 25
        uint256 royalty = (price * ROYALTY_BPS) / 10_000; // 50
        uint256 proceeds = price - fee - royalty;          // 925
        assertEq(oats.balanceOf(feeRecipient), fee, "fee");
        assertEq(oats.balanceOf(creator), royalty + proceeds, "creator total");
        assertEq(oats.balanceOf(buyer), 1_000_000 ether - price, "buyer debited");
    }

    // ---------- marketplace: ERC1155 fill ----------

    function test_fulfill1155() public {
        vm.prank(creator);
        coll1155.mint(creator, 5, 10, ROYALTY_BPS);
        vm.prank(creator);
        coll1155.setApprovalForAll(address(market), true);

        uint256 price = 200 ether;
        OATsMarketplace.Order memory order = OATsMarketplace.Order({
            seller: creator,
            collection: address(coll1155),
            itemType: OATsMarketplace.ItemType.ERC1155,
            tokenId: 5,
            amount: 3,
            price: price,
            nonce: 11,
            expiry: 0
        });
        bytes memory sig = _signOrder(order, creatorPk);

        vm.prank(buyer);
        oats.approve(address(market), price);
        vm.prank(buyer);
        market.fulfillOrder(order, sig);

        assertEq(IERC1155(address(coll1155)).balanceOf(buyer, 5), 3);
        assertEq(IERC1155(address(coll1155)).balanceOf(creator, 5), 7);
        assertEq(oats.balanceOf(feeRecipient), (price * FEE_BPS) / 10_000);
    }

    // ---------- marketplace: revert paths ----------

    function _order721(uint256 tokenId, uint256 price, uint256 nonce, uint256 expiry)
        internal view returns (OATsMarketplace.Order memory)
    {
        return OATsMarketplace.Order({
            seller: creator,
            collection: address(coll),
            itemType: OATsMarketplace.ItemType.ERC721,
            tokenId: tokenId,
            amount: 1,
            price: price,
            nonce: nonce,
            expiry: expiry
        });
    }

    function _mintAndApprove(uint256 tokenId) internal {
        vm.prank(creator);
        coll.mint(creator, tokenId, "ipfs://t", ROYALTY_BPS);
        vm.prank(creator);
        coll.setApprovalForAll(address(market), true);
        vm.prank(buyer);
        oats.approve(address(market), 1_000 ether);
    }

    function test_revert_replayNonce() public {
        _mintAndApprove(1);
        OATsMarketplace.Order memory o = _order721(1, 100 ether, 7, 0);
        bytes memory sig = _signOrder(o, creatorPk);
        vm.prank(buyer);
        market.fulfillOrder(o, sig);
        vm.prank(buyer);
        vm.expectRevert(OATsMarketplace.NonceAlreadyUsed.selector);
        market.fulfillOrder(o, sig);
    }

    function test_revert_cancelled() public {
        _mintAndApprove(2);
        OATsMarketplace.Order memory o = _order721(2, 100 ether, 9, 0);
        bytes memory sig = _signOrder(o, creatorPk);
        vm.prank(creator);
        market.cancel(9);
        vm.prank(buyer);
        vm.expectRevert(OATsMarketplace.NonceAlreadyUsed.selector);
        market.fulfillOrder(o, sig);
    }

    function test_revert_badSignature() public {
        _mintAndApprove(3);
        OATsMarketplace.Order memory o = _order721(3, 100 ether, 3, 0);
        bytes memory sig = _signOrder(o, buyerPk); // wrong signer
        vm.prank(buyer);
        vm.expectRevert(OATsMarketplace.InvalidSignature.selector);
        market.fulfillOrder(o, sig);
    }

    function test_revert_expired() public {
        _mintAndApprove(4);
        OATsMarketplace.Order memory o = _order721(4, 100 ether, 4, block.timestamp + 100);
        bytes memory sig = _signOrder(o, creatorPk);
        vm.warp(block.timestamp + 200);
        vm.prank(buyer);
        vm.expectRevert(OATsMarketplace.OrderExpired.selector);
        market.fulfillOrder(o, sig);
    }

    function test_setFee_ownerAndCap() public {
        vm.prank(deployer);
        market.setFee(300, feeRecipient);
        assertEq(market.feeBps(), 300);
        vm.prank(deployer);
        vm.expectRevert(OATsMarketplace.FeeTooHigh.selector);
        market.setFee(1_001, feeRecipient);
    }
}
