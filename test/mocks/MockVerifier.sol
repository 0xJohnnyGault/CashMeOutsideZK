// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract MockVerifier {
  bool public willVerify = true;

  function setResult(bool newResult) external {
    willVerify = newResult;
  }

  function verifyProof(bytes calldata, uint256[] calldata) external view returns (bool) {
    return willVerify;
  }
}
