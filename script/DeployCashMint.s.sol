// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";

import { CashMint } from "../contracts/CashMint.sol";
import { IPoseidon2 } from "../contracts/zk/IPoseidon.sol";
import { IVerifier } from "../contracts/zk/IVerifier.sol";
import { IERC20 } from "@openzeppelin-contracts/token/ERC20/IERC20.sol";

contract DeployCashMint is Script {
  struct Config {
    address admin;
    address mintVerifier;
    address redeemVerifier;
    address swapVerifier;
    address poseidon2;
    uint8 rootHistorySize;
  }

  struct AssetConfigInput {
    address asset;
    uint256 maxAmount;
    bool enabled;
  }

  function loadConfig() internal view returns (Config memory cfg) {
    cfg.admin = vm.envAddress("CASHMINT_ADMIN");
    cfg.mintVerifier = vm.envAddress("CASHMINT_MINT_VERIFIER");
    cfg.redeemVerifier = vm.envAddress("CASHMINT_REDEEM_VERIFIER");
    cfg.swapVerifier = vm.envAddress("CASHMINT_SWAP_VERIFIER");
    cfg.poseidon2 = vm.envAddress("CASHMINT_POSEIDON2");
    cfg.rootHistorySize = uint8(vm.envUint("CASHMINT_ROOT_HISTORY"));
  }

  function loadAssets() internal view returns (AssetConfigInput[] memory assets) {
    uint256 count = vm.envUint("CASHMINT_ASSET_COUNT");
    assets = new AssetConfigInput[](count);
    for (uint256 i = 0; i < count; i++) {
      string memory suffix = vm.toString(i);
      assets[i] = AssetConfigInput({
        asset: vm.envAddress(string.concat("CASHMINT_ASSET_", suffix)),
        maxAmount: vm.envUint(string.concat("CASHMINT_ASSET_", suffix, "_MAX")),
        enabled: vm.envBool(string.concat("CASHMINT_ASSET_", suffix, "_ENABLED"))
      });
    }
  }

  function run() external {
    Config memory cfg = loadConfig();
    require(cfg.admin != address(0), "admin zero");

    AssetConfigInput[] memory assets = loadAssets();

    vm.startBroadcast();

    bytes32[32] memory zeroes = _defaultZeroes();

    CashMint cashMint = new CashMint(
      cfg.admin,
      IVerifier(cfg.mintVerifier),
      IVerifier(cfg.redeemVerifier),
      IVerifier(cfg.swapVerifier),
      IPoseidon2(cfg.poseidon2),
      zeroes,
      cfg.rootHistorySize
    );

    for (uint256 i = 0; i < assets.length; i++) {
      AssetConfigInput memory assetCfg = assets[i];
      if (assetCfg.asset != address(0)) {
        cashMint.configureAsset(IERC20(assetCfg.asset), assetCfg.maxAmount, assetCfg.enabled);
      }
    }

    vm.stopBroadcast();

    console2.log("CashMint deployed at", address(cashMint));
  }

  function _defaultZeroes() internal pure returns (bytes32[32] memory zeroes) {
    for (uint256 i = 0; i < zeroes.length; i++) {
      zeroes[i] = keccak256(abi.encodePacked("ZERO", i));
    }
  }
}
