// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { AccessControl } from "@openzeppelin-contracts/access/AccessControl.sol";
import { IERC20 } from "@openzeppelin-contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin-contracts/token/ERC20/utils/SafeERC20.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";
import { ReentrancyGuard } from "@openzeppelin-contracts/utils/ReentrancyGuard.sol";

import { IPoseidon2 } from "./zk/IPoseidon.sol";
import { IVerifier } from "./zk/IVerifier.sol";

/// @title CashMint
/// @notice Custodies ERC20 deposits and issues zero-knowledge backed bearer notes across multiple assets.
/// Notes are represented by Poseidon commitments stored in an incremental Merkle tree.
contract CashMint is AccessControl, Pausable, ReentrancyGuard {
  using SafeERC20 for IERC20;

  /// @dev Roles for privileged operations.
  bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
  bytes32 public constant AUDITOR_ROLE = keccak256("AUDITOR_ROLE");

  /// @dev Struct representing a simple incremental Merkle tree state.
  struct TreeData {
    uint32 nextIndex;
    bytes32[32] zeroes;
    bytes32[32] filledSubtrees;
    bytes32 currentRoot;
  }

  struct AssetConfig {
    bool enabled;
    uint256 maxAmount;
  }

  IVerifier public mintVerifier;
  IVerifier public redeemVerifier;
  IVerifier public swapVerifier;
  IPoseidon2 public immutable poseidon2;

  uint8 public rootHistorySize;

  mapping(address => AssetConfig) public assetConfigs;
  mapping(address => uint256) public totalNotesByAsset;
  mapping(bytes32 => bool) public nullifierSpent;
  mapping(bytes32 => bool) public knownRoots;
  bytes32[] public rootHistory;

  TreeData private tree;

  event AssetConfigured(address indexed asset, uint256 maxAmount, bool enabled);
  event NoteMinted(
    address indexed asset,
    bytes32 indexed commitment,
    bytes32 indexed newRoot,
    uint256 amount,
    address minter
  );
  event NoteRedeemed(
    address indexed asset,
    bytes32 indexed nullifier,
    bytes32 indexed root,
    uint256 amount,
    address recipient
  );
  event NoteSwapped(
    address indexed asset,
    bytes32 indexed nullifier,
    bytes32 indexed oldCommitment,
    bytes32 newCommitment,
    bytes32 newRoot,
    uint256 amount
  );
  event VerifierUpdated(string verifierType, address oldVerifier, address newVerifier);

  constructor(
    address admin,
    IVerifier mintVerifier_,
    IVerifier redeemVerifier_,
    IVerifier swapVerifier_,
    IPoseidon2 poseidon2_,
    bytes32[32] memory zeroes,
    uint8 rootHistorySize_
  ) {
    require(admin != address(0), "admin zero");
    require(address(mintVerifier_) != address(0), "mintVerifier zero");
    require(address(redeemVerifier_) != address(0), "redeemVerifier zero");
    require(address(swapVerifier_) != address(0), "swapVerifier zero");
    require(address(poseidon2_) != address(0), "poseidon2 zero");
    require(rootHistorySize_ > 0, "root history zero");

    _grantRole(DEFAULT_ADMIN_ROLE, admin);
    _grantRole(PAUSER_ROLE, admin);

    mintVerifier = mintVerifier_;
    redeemVerifier = redeemVerifier_;
    swapVerifier = swapVerifier_;
    poseidon2 = poseidon2_;
    rootHistorySize = rootHistorySize_;

    bytes32 currentRoot_ = zeroes[zeroes.length - 1];
    for (uint256 i = 0; i < zeroes.length; i++) {
      tree.zeroes[i] = zeroes[i];
      tree.filledSubtrees[i] = zeroes[i];
    }
    tree.currentRoot = currentRoot_;
    rootHistory.push(currentRoot_);
    knownRoots[currentRoot_] = true;
  }

  // =================== External functions ===================

  /// @notice Enable or update an ERC20 asset supported by the mint.
  function configureAsset(IERC20 asset, uint256 maxAmount, bool enabled)
    external
    onlyRole(DEFAULT_ADMIN_ROLE)
  {
    address assetAddr = address(asset);
    require(assetAddr != address(0), "asset zero");
    require(maxAmount > 0 || !enabled, "max zero");

    assetConfigs[assetAddr] = AssetConfig({ enabled: enabled, maxAmount: maxAmount });

    emit AssetConfigured(assetAddr, maxAmount, enabled);
  }

  /// @notice Mint a new note by depositing an ERC20 asset and proving commitment correctness.
  /// @param asset ERC20 token being deposited.
  /// @param proof Groth16 proof bytes.
  /// @param pubSignals Public inputs: [commitment, amount, assetId, recipient].
  /// @param amount Denomination being minted (in token base units).
  function mint(IERC20 asset, bytes calldata proof, uint256[] calldata pubSignals, uint256 amount)
    external
    whenNotPaused
    nonReentrant
  {
    address assetAddr = address(asset);
    AssetConfig memory config = assetConfigs[assetAddr];
    require(config.enabled, "asset disabled");

    require(amount > 0, "amount zero");
    require(amount <= config.maxAmount, "amount too large");
    require(pubSignals.length == 4, "pubSignals len");

    bytes32 commitment = bytes32(pubSignals[0]);
    require(commitment != bytes32(0), "commitment zero");
    require(pubSignals[1] == amount, "amount mismatch");
    require(pubSignals[2] == _assetId(asset), "asset mismatch");

    bool valid = mintVerifier.verifyProof(proof, pubSignals);
    require(valid, "invalid mint proof");

    asset.safeTransferFrom(msg.sender, address(this), amount);

    bytes32 newRoot = _insert(commitment);
    totalNotesByAsset[assetAddr] += amount;

    emit NoteMinted(assetAddr, commitment, newRoot, amount, msg.sender);
  }

  /// @notice Redeem a note for an ERC20 asset by revealing its nullifier.
  /// @param asset ERC20 token being withdrawn.
  /// @param proof Groth16 proof bytes.
  /// @param pubSignals Public inputs: [nullifier, commitment, amount, root, recipient, assetId].
  /// @param amount Denomination being redeemed.
  function redeem(
    IERC20 asset,
    bytes calldata proof,
    uint256[] calldata pubSignals,
    uint256 amount
  ) external whenNotPaused nonReentrant {
    address assetAddr = address(asset);
    AssetConfig memory config = assetConfigs[assetAddr];
    require(config.enabled, "asset disabled");

    require(amount > 0, "amount zero");
    require(pubSignals.length == 6, "pubSignals len");
    require(pubSignals[2] == amount, "amount mismatch");
    require(pubSignals[5] == _assetId(asset), "asset mismatch");

    bytes32 nullifier = bytes32(pubSignals[0]);
    bytes32 root = bytes32(pubSignals[3]);
    address recipient = address(uint160(pubSignals[4]));

    require(recipient != address(0), "recipient zero");
    require(!nullifierSpent[nullifier], "nullifier used");
    require(knownRoots[root], "unknown root");

    bool valid = redeemVerifier.verifyProof(proof, pubSignals);
    require(valid, "invalid redeem proof");

    nullifierSpent[nullifier] = true;
    totalNotesByAsset[assetAddr] -= amount;

    asset.safeTransfer(recipient, amount);

    emit NoteRedeemed(assetAddr, nullifier, root, amount, recipient);
  }

  /// @notice Swap an existing note for a fresh commitment of the same asset and amount.
  /// @param asset ERC20 token associated with the note.
  /// @param proof Groth16 proof bytes.
  /// @param pubSignals Public inputs: [nullifier, oldCommitment, newCommitment, amount, root, assetId].
  /// @param amount Denomination being swapped.
  function swap(IERC20 asset, bytes calldata proof, uint256[] calldata pubSignals, uint256 amount)
    external
    whenNotPaused
    nonReentrant
  {
    address assetAddr = address(asset);
    AssetConfig memory config = assetConfigs[assetAddr];
    require(config.enabled, "asset disabled");

    require(amount > 0, "amount zero");
    require(pubSignals.length == 6, "pubSignals len");
    require(pubSignals[3] == amount, "amount mismatch");
    require(pubSignals[5] == _assetId(asset), "asset mismatch");

    bytes32 nullifier = bytes32(pubSignals[0]);
    bytes32 newCommitment = bytes32(pubSignals[2]);
    bytes32 root = bytes32(pubSignals[4]);

    require(!nullifierSpent[nullifier], "nullifier used");
    require(knownRoots[root], "unknown root");
    require(newCommitment != bytes32(0), "new commitment zero");

    bool valid = swapVerifier.verifyProof(proof, pubSignals);
    require(valid, "invalid swap proof");

    nullifierSpent[nullifier] = true;
    bytes32 newRoot = _insert(newCommitment);

    emit NoteSwapped(assetAddr, nullifier, bytes32(pubSignals[1]), newCommitment, newRoot, amount);
  }

  /// @notice Pause state-changing operations.
  function pause() external onlyRole(PAUSER_ROLE) {
    _pause();
  }

  /// @notice Unpause operations.
  function unpause() external onlyRole(PAUSER_ROLE) {
    _unpause();
  }

  /// @notice Update verifier addresses via admin governance.
  function setVerifier(bytes32 role, IVerifier newVerifier) external onlyRole(DEFAULT_ADMIN_ROLE) {
    require(address(newVerifier) != address(0), "verifier zero");

    if (role == keccak256("MINT")) {
      address old = address(mintVerifier);
      mintVerifier = newVerifier;
      emit VerifierUpdated("MINT", old, address(newVerifier));
    } else if (role == keccak256("REDEEM")) {
      address old = address(redeemVerifier);
      redeemVerifier = newVerifier;
      emit VerifierUpdated("REDEEM", old, address(newVerifier));
    } else if (role == keccak256("SWAP")) {
      address old = address(swapVerifier);
      swapVerifier = newVerifier;
      emit VerifierUpdated("SWAP", old, address(newVerifier));
    } else {
      revert("unknown role");
    }
  }

  /// @notice Mark a root as no longer valid (auditor hook).
  function invalidateRoot(bytes32 root) external onlyRole(AUDITOR_ROLE) {
    knownRoots[root] = false;
  }

  /// @notice Return the latest tree root.
  function currentRoot() external view returns (bytes32) {
    return tree.currentRoot;
  }

  /// @notice Return number of roots stored in history.
  function rootHistoryLength() external view returns (uint256) {
    return rootHistory.length;
  }

  /// @notice Return a historical Merkle root by index.
  function rootHistoryAt(uint256 index) external view returns (bytes32) {
    require(index < rootHistory.length, "root index");
    return rootHistory[index];
  }

  /// @notice Return reserves held for a given asset.
  function reserveBalance(IERC20 asset) external view returns (uint256) {
    return asset.balanceOf(address(this));
  }

  /// @notice Return outstanding notes for a given asset.
  function totalNotes(IERC20 asset) external view returns (uint256) {
    return totalNotesByAsset[address(asset)];
  }

  // =================== Internal helpers ===================

  function _insert(bytes32 commitment) internal returns (bytes32) {
    uint32 index = tree.nextIndex;
    require(index < 2 ** 32, "tree full");

    uint32 currentIndex = index;
    bytes32 currentHash = commitment;

    for (uint32 i = 0; i < 32; i++) {
      if (currentIndex % 2 == 0) {
        tree.filledSubtrees[i] = currentHash;
        currentHash = _poseidon2(currentHash, tree.zeroes[i]);
      } else {
        currentHash = _poseidon2(tree.filledSubtrees[i], currentHash);
      }
      currentIndex /= 2;
    }

    tree.nextIndex = index + 1;
    tree.currentRoot = currentHash;
    _storeRoot(currentHash);
    return currentHash;
  }

  function _storeRoot(bytes32 newRoot) internal {
    rootHistory.push(newRoot);
    knownRoots[newRoot] = true;

    if (rootHistory.length > rootHistorySize) {
      bytes32 oldRoot = rootHistory[0];
      knownRoots[oldRoot] = false;

      for (uint256 i = 0; i < rootHistory.length - 1; i++) {
        rootHistory[i] = rootHistory[i + 1];
      }
      rootHistory.pop();
    }
  }

  function _poseidon2(bytes32 left, bytes32 right) internal view returns (bytes32) {
    bytes32[2] memory inputs = [left, right];
    return poseidon2.poseidon(inputs);
  }

  function _assetId(IERC20 asset) internal pure returns (uint256) {
    return uint256(uint160(address(asset)));
  }
}
