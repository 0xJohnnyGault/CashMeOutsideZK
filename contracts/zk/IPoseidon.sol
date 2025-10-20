// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IPoseidon2
/// @notice External interface for Poseidon hash contracts with two inputs.
interface IPoseidon2 {
  /// @notice Compute Poseidon hash over two field elements.
  function poseidon(bytes32[2] calldata inputs) external view returns (bytes32);
}
