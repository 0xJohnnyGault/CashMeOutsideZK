// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IVerifier
/// @notice Minimal Groth16 verifier interface used by CashMint.
interface IVerifier {
  /// @notice Verify a Groth16 proof with arbitrary public inputs.
  /// @param proof The ABI-encoded proof data.
  /// @param pubSignals The array of public inputs expected by the circuit.
  /// @return True if the proof is valid.
  function verifyProof(bytes calldata proof, uint256[] calldata pubSignals)
    external
    view
    returns (bool);
}
