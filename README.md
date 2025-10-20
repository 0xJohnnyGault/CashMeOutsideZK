# CashMeOutside: zk-Based Bearer eCash on EVM

CashMeOutside is a peer-to-peer eCash protocol inspired by Cashu but implemented as a trust-minimized smart contract on an EVM chain. Users deposit approved ERC20s into the contract and receive anonymous bearer notes represented by Poseidon commitments. Notes can be transferred off-chain, redeemed for the underlying token, or swapped atomically for fresh notes of the same denomination. Zero-knowledge proofs (Groth16) enforce correct minting, redemption, and swapping while preserving user privacy.

## Highlights

- **Multi-asset support**: Governance-configured ERC20s with per-asset denomination caps.
- **Smart contract mint**: No off-chain mint server or private signing keys.
- **ZK-backed notes**: Groth16 circuits ensure commitments and nullifiers are valid without revealing secrets.
- **Double-spend protection**: Nullifiers prevent reuse of spent notes and are scoped by asset.
- **Foundry toolchain**: Comprehensive tests (unit, fuzz, invariants) ensure reserve safety and nullifier correctness.
- **Deployment tooling**: Forge script with environment-driven configuration for multi-network rollouts.

## Repository Layout

- `contracts/CashMint.sol` — Main custody contract implementing multi-asset mint, redeem, swap, pause, and governance controls.
- `contracts/zk/` — Interfaces for Groth16 verifier contracts (`IVerifier.sol`) and Poseidon hash adapter (`IPoseidon.sol`).
- `circuits/` — Circom circuits (`mint.circom`, `redeem.circom`, `swap.circom`) plus shared utilities binding asset and recipient data.
- `docs/architecture.md` — Protocol specification, threat model, and invariants.
- `script/DeployCashMint.s.sol` — Forge deployment script.
- `test/` — Foundry tests, including mocks for verifiers/Poseidon/ERC20s and invariant tests.
- `artifacts/` — Placeholder directory for proving keys, verification keys, and Solidity verifiers generated via `snarkjs`.

## Protocol Overview

### Mint

1. Wallet derives a random secret and salt, computes a Poseidon commitment, and generates a Groth16 proof using `circuits/mint.circom` (public inputs: commitment, amount, assetId, recipient).
2. User approves the chosen ERC20 and calls `mint(asset, proof, pubSignals, amount)`.
3. Contract verifies proof via `mintVerifier`, pulls ERC20 with `SafeERC20`, inserts commitment into the Merkle tree, updates `totalNotesByAsset`, and emits `NoteMinted`.

### Redeem

1. Holder prepares proof with `circuits/redeem.circom`, revealing nullifier while proving inclusion in Merkle root and binding recipient + asset.
2. Calls `redeem(asset, proof, pubSignals, amount)` where `pubSignals` = `[nullifier, commitment, amount, root, recipient, assetId]`.
3. Contract checks nullifier unused, root is known, asset matches configuration, proof valid; marks nullifier spent, reduces `totalNotesByAsset`, transfers ERC20 to recipient, emits `NoteRedeemed`.

### Swap

1. Holder generates proof from `circuits/swap.circom` linking old commitment and new commitment with same amount and asset.
2. Invokes `swap(asset, proof, pubSignals, amount)` (`pubSignals` = `[nullifier, oldCommitment, newCommitment, amount, root, assetId]`).
3. Contract marks nullifier spent, inserts new commitment, keeps reserves unchanged, emits `NoteSwapped`.

### Data Structures & Security

- **Merkle Tree**: Incremental Poseidon-based tree tracking valid commitments. Contract stores a sliding window of roots (`rootHistorySize`) and exposes `currentRoot()` for wallets.
- **Nullifiers**: Poseidon hash of `secret` + `assetId`; `nullifierSpent` mapping enforces single use across assets.
- **Roles**: `DEFAULT_ADMIN_ROLE`, `PAUSER_ROLE`, and `AUDITOR_ROLE`. Admin configures assets/verifiers; pauser halts mint/swap/redeem; auditor can invalidate compromised roots.
- **Poseidon Hashing**: Contract delegates to on-chain Poseidon implementation via `IPoseidon2`. Circuits and contract must share identical parameters.

Refer to `docs/architecture.md` for a full threat model, assumptions, and invariant list (reserve coverage, nullifier uniqueness, denomination integrity, etc.).

## Circuits & Proof Generation

1. Install Circom and snarkjs.
2. Compile circuits:
   ```bash
   circom circuits/mint.circom --r1cs --wasm --sym -o artifacts/
   circom circuits/redeem.circom --r1cs --wasm --sym -o artifacts/
   circom circuits/swap.circom --r1cs --wasm --sym -o artifacts/
   ```
3. Run trusted setup ceremonies (Groth16) for each circuit and export Solidity verifiers into `contracts/zk/`.
4. Regenerate artifacts whenever circuit changes; update contract to reference new verifier addresses.

## Testing

- Install Foundry (`forge`, `cast`).
- Run unit tests:
  ```bash
  forge test
  ```
- Unit tests in `test/CashMint.t.sol` validate mint, redeem, and swap flows across multiple ERC20s with mock verifiers and Poseidon.
- Invariant tests in `test/invariants/CashMintInvariant.t.sol` ensure reserves always cover outstanding notes and nullifiers cannot be reused.
- Extend tests with live verifiers once real proofs are available to catch integration regressions.

## Deployment

1. Configure environment variables:
   ```bash
   export CASHMINT_ADMIN=<admin_address>
   export CASHMINT_POSEIDON2=<poseidon_contract>
   export CASHMINT_MINT_VERIFIER=<verifier_address>
   export CASHMINT_REDEEM_VERIFIER=<verifier_address>
   export CASHMINT_SWAP_VERIFIER=<verifier_address>
   export CASHMINT_ROOT_HISTORY=<history_size>
   ```
2. Deploy using Forge:
   ```bash
   forge script script/DeployCashMint.s.sol:DeployCashMint \
     --rpc-url $RPC_URL \
     --broadcast
   ```
3. After deployment, call `configureAsset` for each ERC20 you wish to support, assign roles (`PAUSER_ROLE`, `AUDITOR_ROLE`), and verify reserves via `reserveBalance(asset)`.

## Future Enhancements

- Integrate real Groth16 verifiers and automate verification-key deployment.
- Support batched mint/redeem to reduce gas per note.
- Add relayer/metatx support for anonymous interaction.
- Explore cross-chain bridging for note portability.
- Migrate to universal-setup proof systems (e.g., Plonk, Halo2) to remove trusted setup.

## References

- [Cashu Protocol](https://github.com/cashubtc/nuts)
- [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts)
- [Circom Documentation](https://docs.circom.io/)
- [Foundry Book](https://book.getfoundry.sh/)
