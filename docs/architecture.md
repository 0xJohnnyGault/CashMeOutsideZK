# CashMint Architecture Specification

## Overview

CashMint is a non-custodial eCash mint deployed as an EVM smart contract that escrows ERC20 deposits and issues anonymous bearer notes backed 1:1 by reserves. Bearer notes are represented by commitments registered on-chain and zero-knowledge proofs that demonstrate note validity without revealing secrets. Users exchange notes peer-to-peer off-chain and interact with the contract only to mint new notes, redeem to ERC20, or atomically swap notes for fresh commitments.

- **Backing assets**: Any ERC20 approved via governance; asset metadata (enabled flag, max denomination) tracked per token address.
- **Denominations**: Powers of two in each asset’s base units to maximize anonymity sets and simplify constraint systems.
- **Proof system**: Groth16 SNARKs generated from audited Circom circuits. Trusted setup uses multi-party ceremony; parameters stored under `artifacts/`.
- **Commitments**: Poseidon hash commitments of `(y, amount, assetId, salt)` where `assetId` encodes the ERC20 address and `y` is the secp256k1 point derived from the note secret. Stored via incremental Merkle tree in the contract state.
- **Nullifiers**: Poseidon hash of `(secret, assetId)` to prevent cross-asset reuse. Revealed during redeem/swap to prevent double spends; tracked in contract storage.
- **Merkle tree**: Depth 32 incremental tree capturing all live commitments. Roots published on-chain; wallets synchronize via events.

## Participants

- **Depositor/Minter**: Locks USDC into the contract and receives new note commitments via ZK proof.
- **Bearer**: Holds off-chain representation `(secret, salt, amount, commitment, proof artifacts)` and can transfer to another party.
- **Redeemer**: Presents a valid note to withdraw underlying USDC.
- **Swapper**: Burns an existing note while minting a fresh note of equal denomination in one atomic proof.
- **Operator**: Multisig authorized for pause/unpause, verifier upgrades, and auditor alerts. No custody of user funds.
- **Auditor**: Optional role allowed to update whitelisted monitor addresses and trigger emergency pause if invariants fail.

## Assumptions & Threat Model

- All external callers may be malicious; inputs must be validated rigorously.
- Poseidon hash, secp256k1 hash-to-curve, and SNARK verifier circuits are trusted and audited.
- Trusted setup ceremony for Groth16 is secure; compromise would enable proof forgery.
- USDC contract operates as specified and cannot be paused or blacklisted for the mint.
- Reentrancy and cross-function ordering must be guarded; contract uses OpenZeppelin `ReentrancyGuard` and `Pausable`.
- zk proof verification uses canonical verifier; verification key immutably stored or upgradeable via timelocked governance.
- Off-chain wallets ensure secrets are random and proofs are generated correctly; compromised wallets can leak notes but not inflate supply.
- Relayers submitting transactions on behalf of users should not learn note secrets; proofs reveal only public inputs.

## Flow Specifications

### 1. Mint (Deposit → Note)

1. User approves CashMint to transfer `amount` of an enabled ERC20 and submits `mint(asset, amount, commitment, proof, merkleRoot, recipient)`.
2. Contract validates:
   - Asset is enabled and amount within configured limits.
   - Groth16 proof confirms knowledge of `(secret, salt)` such that:
     - `isPowerOfTwo(amount)` holds.
     - Commitment reconstructs with `(amount, assetId)` and provided recipient.
     - Merkle root corresponds to pre-insertion state (allows batching).
3. Contract pulls `amount` ERC20 via `SafeERC20.safeTransferFrom`.
4. Inserts `commitment` into incremental Merkle tree and emits `NoteMinted` with new root.
5. Updates accounting: `totalNotesByAsset[asset] += amount`; reserves held increase by same amount.

### 2. Off-chain Transfer

1. Sender packages note `(secret, salt, amount, commitment)` and shares privately with recipient.
2. Recipient verifies note locally against latest Merkle root using public verifier and ensures nullifier unused.
3. Recipient stores note for future redemption or swap; no on-chain action.

### 3. Redeem (Note → ERC20)

1. Bearer prepares proof with recipient binding and submits `redeem(asset, amount, nullifier, commitment, proof, merkleProof, recipient)` where `recipient` and `assetId` are encoded as Groth16 public inputs.
2. Contract checks:
   - Asset is enabled.
   - `nullifier` not previously marked spent.
   - `commitment` exists in tree via Merkle proof.
   - Groth16 proof asserts knowledge of `(secret, salt)` linking nullifier and commitment, enforces amount, constrains `recipient`, and matches `assetId` to `asset`.
3. Marks `nullifier` as spent and deletes commitment via Merkle update.
4. Transfers `amount` of the ERC20 to the proven `recipient` using `SafeERC20.safeTransfer`.
5. Emits `NoteRedeemed` and updates `totalNotesByAsset[asset] -= amount`.

### 4. Swap (Old Note → New Note)

1. Bearer desires fresh note; submits `swap(asset, amount, nullifier, oldCommitment, newCommitment, proof, merkleProof)`.
2. Contract validates proof that simultaneously:
   - Old commitment exists, matches amount/asset, and hashes to provided nullifier.
   - New commitment is correctly formed with new secret/salt, same amount and asset.
3. Marks nullifier spent and removes old commitment; inserts `newCommitment` and emits `NoteSwapped`.
4. `totalNotesByAsset[asset]` remains constant; no token transfer occurs.

## Invariants

- **I1: Reserves >= Outstanding Notes**: `ERC20.balanceOf(address(this)) >= totalNotesByAsset[asset]` for every configured asset.
- **I2: Nullifier Uniqueness**: Each nullifier can only be used once; contract reverts on reuse.
- **I3: Commitment Authenticity**: Only commitments validated by Groth16 proof can enter the tree.
- **I4: Denomination Integrity**: Amounts must be powers of two within configured bounds.
- **I5: Pause Safety**: When paused, mint/swap/redeem are disabled; only admin and view functions respond.
- **I6: Proof Verifier Consistency**: Verifier address updates go through timelocked governance and cannot introduce inconsistent verification keys mid-transaction.

## Security Controls

- Receivers are bound inside the Groth16 proof for redemption to prevent front-running or recipient hijacking by builders/miners.
- `ReentrancyGuard` on external state-changing functions.
- `Pausable` with multisig admin; emergency pause accessible to auditor role.
- `AccessControl` roles: `DEFAULT_ADMIN_ROLE`, `PAUSER_ROLE`, `AUDITOR_ROLE`.
- Rate limiting (optional) via configurable per-block deposit cap to reduce flash loan risk.
- Events for monitoring: `NoteMinted`, `NoteRedeemed`, `NoteSwapped`, `Paused`, `Unpaused`, `VerifierUpdated`.
- Off-chain monitoring recommended to ensure `I1` and `I2` hold; auditor hook to pause on discrepancy.

## Data Structures

- **Merkle Tree**: Stored as arrays of level nodes; updates via incremental appends. Tree state tracked through `currentRoot` and history of recent roots for proof validation.
- **Mappings**:
  - `mapping(bytes32 => bool) public nullifierSpent;`
  - `mapping(bytes32 => bool) public isKnownRoot;` (for recent Merkle roots)
- **Verifier**: Interface to Groth16 verifier contract exposing `verifyProof`.

## Gas Considerations

- Poseidon-based circuits reduce constraints vs keccak.
- Tree updates batched to minimize storage writes; consider using Utreexo-inspired accumulators on L2 for further savings.
- Suggest deployment on zkRollup (e.g., Scroll, zkSync) for lower per-proof costs.

## Open Questions

- Trusted setup ceremony details and parameter refresh cadence.
- Integration hooks for cross-chain bridge representation of notes.
- Support for variable denominations beyond powers of two if anonymity pools allow.
