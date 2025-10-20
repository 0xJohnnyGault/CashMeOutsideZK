pragma circom 2.1.5;

include "./cashmint_common.circom";
include "circomlib/circuits/secp256k1/primitives.circom";

// Mint circuit: proves knowledge of a secret that hashes to a secp256k1 point
// and derives a commitment for a new note while enforcing power-of-two amount
// and binding to an asset and optional recipient.
template CashMintMint(depth, denomBits) {
    // Public inputs
    signal input commitment;
    signal input amount;
    signal input assetId;
    signal input recipient;

    // Private inputs
    signal input secret;      // scalar for hash-to-curve
    signal input salt;        // randomness for commitment

    // Derive curve point from secret
    component h2p = Secp256k1HashToPoint();
    h2p.in <== secret;

    signal y_x <== h2p.out[0];
    signal y_y <== h2p.out[1];

    // Enforce power-of-two denomination
    component pow2 = IsPowerOfTwo(denomBits);
    pow2.value <== amount;

    // Range-check assetId and recipient to 160 bits (EVM address size)
    component assetRange = UintRangeCheck(160);
    assetRange.value <== assetId;

    component recipientRange = UintRangeCheck(160);
    recipientRange.value <== recipient;

    // Recompute commitment
    component commit = NoteCommitment();
    commit.y_x <== y_x;
    commit.y_y <== y_y;
    commit.amount <== amount;
    commit.assetId <== assetId;
    commit.salt <== salt;

    commitment === commit.commitment;
}

component main {public [commitment, amount, assetId, recipient]} = CashMintMint(32, 64);
