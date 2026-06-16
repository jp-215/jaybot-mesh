// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {OATs} from "../src/OATs.sol";
import {OATsMarketplace} from "../src/OATsMarketplace.sol";
import {OATsCollection} from "../src/OATsCollection.sol";
import {OATsCollection1155} from "../src/OATsCollection1155.sol";

/// @notice Local v1 deploy: OATs token -> Marketplace -> sample collections.
contract Deploy is Script {
    function run() external {
        uint256 pk = vm.envOr("PRIVATE_KEY", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80));
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);

        // 1. OATs settlement currency (1B initial supply to deployer/treasury).
        OATs oats = new OATs(deployer, 1_000_000_000 ether);

        // 2. Marketplace: 2.5% fee, deployer as fee recipient + owner.
        OATsMarketplace market = new OATsMarketplace(address(oats), deployer, 250, deployer);

        // 3. Sample collections (creator = deployer for local demo).
        OATsCollection art = new OATsCollection("OATs Art", "OART", deployer);
        OATsCollection1155 editions = new OATsCollection1155("ipfs://oats/{id}", deployer);

        vm.stopBroadcast();

        console2.log("OATs           :", address(oats));
        console2.log("Marketplace    :", address(market));
        console2.log("Collection721  :", address(art));
        console2.log("Collection1155 :", address(editions));
        console2.log("Deployer/Owner :", deployer);
    }
}
