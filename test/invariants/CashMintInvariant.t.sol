// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/StdInvariant.sol";
import "forge-std/Test.sol";

import { CashMint } from "../../contracts/CashMint.sol";
import { IPoseidon2 } from "../../contracts/zk/IPoseidon.sol";
import { IVerifier } from "../../contracts/zk/IVerifier.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";
import { MockPoseidon2 } from "../mocks/MockPoseidon2.sol";
import { MockVerifier } from "../mocks/MockVerifier.sol";

contract CashMintHandler is Test {
  CashMint mint;
  MockERC20 usdc;
  MockVerifier verifier;

  address public constant USER = address(0x1234);

  constructor(CashMint _mint, MockERC20 _usdc, MockVerifier _verifier) {
    mint = _mint;
    usdc = _usdc;
    verifier = _verifier;

    usdc.mint(USER, 10_000_000e6);
  }

  function mintNote(uint256 amount, uint256 commitmentSeed) external {
    amount = _normalizeAmount(amount);
    if (amount == 0) return;

    uint256[] memory pubSignals = new uint256[](4);
    pubSignals[0] = uint256(keccak256(abi.encode(commitmentSeed)));
    pubSignals[1] = amount;
    pubSignals[2] = uint256(uint160(address(usdc)));
    pubSignals[3] = uint256(uint160(USER));

    vm.startPrank(USER);
    usdc.approve(address(mint), amount);
    mint.mint(usdc, "", pubSignals, amount);
    vm.stopPrank();
  }

  function redeemNote(uint256 amount, uint256 nullifierSeed, uint256 rootIdx) external {
    amount = _normalizeAmount(amount);
    if (amount == 0) return;

    bytes32 root = mint.rootHistoryLength() == 0
      ? mint.currentRoot()
      : mint.rootHistoryAt(rootIdx % mint.rootHistoryLength());

    address recipient =
      address(uint160(uint256(keccak256(abi.encode(nullifierSeed, rootIdx))) & ((1 << 160) - 1)));
    if (recipient == address(0)) {
      recipient = USER;
    }

    uint256[] memory pubSignals = new uint256[](6);
    pubSignals[0] = uint256(keccak256(abi.encode(nullifierSeed)));
    pubSignals[1] = uint256(keccak256("commitment"));
    pubSignals[2] = amount;
    pubSignals[3] = uint256(root);
    pubSignals[4] = uint256(uint160(recipient));
    pubSignals[5] = uint256(uint160(address(usdc)));

    bytes32 nullifier = bytes32(pubSignals[0]);
    if (mint.nullifierSpent(nullifier)) return;

    vm.prank(USER);
    mint.redeem(usdc, "", pubSignals, amount);
  }

  function swapNote(uint256 amount, uint256 nullifierSeed, uint256 newCommitSeed, uint256 rootIdx)
    external
  {
    amount = _normalizeAmount(amount);
    if (amount == 0) return;

    bytes32 root = mint.rootHistoryLength() == 0
      ? mint.currentRoot()
      : mint.rootHistoryAt(rootIdx % mint.rootHistoryLength());

    uint256[] memory pubSignals = new uint256[](6);
    pubSignals[0] = uint256(keccak256(abi.encode(nullifierSeed)));
    pubSignals[1] = uint256(keccak256("oldCommit"));
    pubSignals[2] = uint256(keccak256(abi.encode(newCommitSeed)));
    pubSignals[3] = amount;
    pubSignals[4] = uint256(root);
    pubSignals[5] = uint256(uint160(address(usdc)));

    bytes32 nullifier = bytes32(pubSignals[0]);
    if (mint.nullifierSpent(nullifier)) return;

    vm.prank(USER);
    mint.swap(usdc, "", pubSignals, amount);
  }

  function _normalizeAmount(uint256 raw) internal pure returns (uint256) {
    uint256 denom = 10 ** (raw % 6);
    return denom == 0 ? 0 : denom * 1e6;
  }
}

contract CashMintInvariantTest is Test {
  CashMint mint;
  MockERC20 usdc;
  MockVerifier verifier;
  MockPoseidon2 poseidon;
  CashMintHandler handler;

  function setUp() public {
    address admin = address(this);

    usdc = new MockERC20("Mock USDC", "mUSDC", 6);
    verifier = new MockVerifier();
    poseidon = new MockPoseidon2();

    bytes32[32] memory zeroes;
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

    mint.configureAsset(usdc, 10_000_000e6, true);

    handler = new CashMintHandler(mint, usdc, verifier);

    targetContract(address(handler));
    targetSender(handler.USER());
  }

  function invariantReservesCoverNotes() public view {
    assertGe(usdc.balanceOf(address(mint)), mint.totalNotes(usdc), "reserves shortfall");
  }
}
