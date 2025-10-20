pragma circom 2.1.5;

include "circomlib/circuits/poseidon.circom";
include "circomlib/circuits/num2bits.circom";

// Shared components and helpers for CashMint circuits.
// These circuits rely on Poseidon hash as the primitive for note commitments,
// nullifiers, and Merkle tree hashing. Replace with audited circuits prior to
// production deployments.

// Computes Poseidon-based commitment for a note using
// (y_x, y_y, amount, assetId, salt).
template NoteCommitment() {
    signal input y_x;
    signal input y_y;
    signal input amount;
    signal input assetId;
    signal input salt;
    signal output commitment;

    component hasher = Poseidon(5);
    hasher.inputs[0] <== y_x;
    hasher.inputs[1] <== y_y;
    hasher.inputs[2] <== amount;
    hasher.inputs[3] <== assetId;
    hasher.inputs[4] <== salt;

    commitment <== hasher.out;
}

// Derives note nullifier from secret and asset identifier to avoid cross-asset reuse.
template NoteNullifier() {
    signal input secret;
    signal input assetId;
    signal output nullifier;

    component hasher = Poseidon(2);
    hasher.inputs[0] <== secret;
    hasher.inputs[1] <== assetId;

    nullifier <== hasher.out;
}

// Ensures the provided value is a power of two within the specified bit width.
template IsPowerOfTwo(bitLength) {
    signal input value;

    component bits = Num2Bits(bitLength);
    bits.in <== value;

    signal sum;
    sum <== 0;
    for (var i = 0; i < bitLength; i++) {
        sum <== sum + bits.out[i];
    }

    // Value must be non-zero.
    sum === 1;
}

// Poseidon-based incremental Merkle proof checker.
template PoseidonMerkleProof(depth) {
    signal input leaf;
    signal input root;
    signal input siblings[depth];
    signal input pathIndices[depth];

    signal hash;
    hash <== leaf;

    for (var i = 0; i < depth; i++) {
        // Constrain pathIndices to binary (0 or 1).
        pathIndices[i] * (pathIndices[i] - 1) === 0;

        signal left;
        signal right;

        left <== (1 - pathIndices[i]) * hash + pathIndices[i] * siblings[i];
        right <== pathIndices[i] * hash + (1 - pathIndices[i]) * siblings[i];

        component hasher = Poseidon(2);
        hasher.inputs[0] <== left;
        hasher.inputs[1] <== right;

        hash <== hasher.out;
    }

    hash === root;
}

// Range check ensuring a value fits within `bitLength` bits (value < 2^bitLength).
template UintRangeCheck(bitLength) {
    signal input value;

    component bits = Num2Bits(bitLength);
    bits.in <== value;
}
