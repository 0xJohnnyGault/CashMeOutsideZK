// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import { CashMint } from "../contracts/CashMint.sol";
import { IPoseidon2 } from "../contracts/zk/IPoseidon.sol";
import { IVerifier } from "../contracts/zk/IVerifier.sol";
import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockPoseidon2 } from "./mocks/MockPoseidon2.sol";
import { MockVerifier } from "./mocks/MockVerifier.sol";

contract CashMintTest is Test {
  CashMint internal mint;
  MockERC20 internal usdc;
  MockERC20 internal dai;
  MockVerifier internal verifier;
  MockPoseidon2 internal poseidon;

  address internal admin = address(0xAD);
  address internal user = address(0xBEEF);

  bytes32[32] internal zeroes;

  function setUp() public {
    vm.startPrank(admin);

    usdc = new MockERC20("Mock USDC", "mUSDC", 6);
    dai = new MockERC20("Mock DAI", "mDAI", 18);
    verifier = new MockVerifier();
    poseidon = new MockPoseidon2();

    for (uint256 i = 0; i < zeroes.length; i++) {
      zeroes[i] = bytes32(uint256(i + 1));
    }

    mint = new CashMint(
      admin,
      IVerifier(address(verifier)),
      IVerifier(address(verifier)),
      IVerifier(address(verifier)),
      IPoseidon2(address(poseidon)),
      zeroes,
      16
    );

    mint.configureAsset(usdc, 1_000_000e6, true);
    mint.configureAsset(dai, 1_000_000e18, true);

    vm.stopPrank();

    vm.prank(admin);
    usdc.mint(user, 1_000_000e6);
    vm.prank(admin);
    dai.mint(user, 1_000_000e18);
  }

  function testMintSuccessUsdc() public {
    vm.startPrank(user);
    usdc.approve(address(mint), 1e6);

    uint256[] memory pubSignals = new uint256[](4);
    pubSignals[0] = uint256(keccak256("commitment"));
    pubSignals[1] = 1e6;
    pubSignals[2] = uint256(uint160(address(usdc)));
    pubSignals[3] = uint256(uint160(user));

    mint.mint(usdc, "", pubSignals, 1e6);

    assertEq(usdc.balanceOf(address(mint)), 1e6, "usdc not transferred");
    assertEq(mint.totalNotes(usdc), 1e6, "total notes incorrect");

    vm.stopPrank();
  }

  function testMintSuccessDai() public {
    vm.startPrank(user);
    dai.approve(address(mint), 1e18);

    uint256[] memory pubSignals = new uint256[](4);
    pubSignals[0] = uint256(keccak256("commitment"));
    pubSignals[1] = 1e18;
    pubSignals[2] = uint256(uint160(address(dai)));
    pubSignals[3] = uint256(uint160(user));

    mint.mint(dai, "", pubSignals, 1e18);

    assertEq(dai.balanceOf(address(mint)), 1e18, "dai not transferred");
    assertEq(mint.totalNotes(dai), 1e18, "total notes incorrect");

    vm.stopPrank();
  }

  function testRedeemMarksNullifier() public {
    testMintSuccessUsdc();

    address recipient = address(0xCAFE);
    uint256 amount = 1e6;
    uint256 contractBalanceBefore = usdc.balanceOf(address(mint));

    uint256[] memory pubSignals = new uint256[](6);
    pubSignals[0] = uint256(keccak256("nullifier"));
    pubSignals[1] = uint256(keccak256("commitment"));
    pubSignals[2] = amount;
    pubSignals[3] = uint256(mint.currentRoot());
    pubSignals[4] = uint256(uint160(recipient));
    pubSignals[5] = uint256(uint160(address(usdc)));

    vm.prank(user);
    mint.redeem(usdc, "", pubSignals, amount);

    assertTrue(mint.nullifierSpent(bytes32(pubSignals[0])), "nullifier not spent");
    assertEq(usdc.balanceOf(recipient), amount, "recipient not paid");
    assertEq(
      usdc.balanceOf(address(mint)), contractBalanceBefore - amount, "contract balance not reduced"
    );
    assertEq(mint.totalNotes(usdc), 0, "total notes not updated");
  }

  function testSwapConsumesNullifier() public {
    testMintSuccessUsdc();

    uint256[] memory pubSignals = new uint256[](6);
    pubSignals[0] = uint256(keccak256("nullifier"));
    pubSignals[1] = uint256(keccak256("oldCommit"));
    pubSignals[2] = uint256(keccak256("newCommit"));
    pubSignals[3] = 1e6;
    pubSignals[4] = uint256(mint.currentRoot());
    pubSignals[5] = uint256(uint160(address(usdc)));

    vm.prank(user);
    mint.swap(usdc, "", pubSignals, 1e6);

    assertTrue(mint.nullifierSpent(bytes32(pubSignals[0])), "nullifier not spent");
    assertEq(usdc.balanceOf(address(mint)), 1e6, "reserves changed");
    assertEq(mint.totalNotes(usdc), 1e6, "total notes changed");
  }
}
