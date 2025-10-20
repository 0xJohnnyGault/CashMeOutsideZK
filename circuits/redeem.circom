pragma circom 2.1.5;

include "./cashmint_common.circom";
include "circomlib/circuits/secp256k1/primitives.circom";

// Redeem circuit: proves ownership of an existing commitment and reveals a
// nullifier while enforcing power-of-two denomination and Merkle inclusion.
template CashMintRedeem(depth, denomBits) {
    // Public inputs
    signal input nullifier;
    signal input commitment;
    signal input amount;
    signal input root;
    signal input recipient; // encoded payout address
    signal input assetId;

    // Private inputs
    signal input secret;
    signal input salt;
    signal input siblings[depth];
    signal input pathIndices[depth];

    // Derive curve point from secret
    component h2p = Secp256k1HashToPoint();
    h2p.in <== secret;

    signal y_x <== h2p.out[0];
    signal y_y <== h2p.out[1];

    // Enforce amount is power of two
    component pow2 = IsPowerOfTwo(denomBits);
    pow2.value <== amount;

    // Range-check recipient and assetId to fit in 160 bits
    component rcRecipient = UintRangeCheck(160);
    rcRecipient.value <== recipient;

    component rcAsset = UintRangeCheck(160);
    rcAsset.value <== assetId;

    // Recompute commitment
    component commit = NoteCommitment();
    commit.y_x <== y_x;
    commit.y_y <== y_y;
    commit.amount <== amount;
    commit.assetId <== assetId;
    commit.salt <== salt;

    commitment === commit.commitment;

    // Compute nullifier bound to asset
    component nf = NoteNullifier();
    nf.secret <== secret;
    nf.assetId <== assetId;
    nullifier === nf.nullifier;

    // Merkle inclusion proof
    component proof = PoseidonMerkleProof(depth);
    proof.leaf <== commitment;
    proof.root <== root;
    for (var i = 0; i < depth; i++) {
        proof.siblings[i] <== siblings[i];
        proof.pathIndices[i] <== pathIndices[i];
    }
}

component main {public [nullifier, commitment, amount, root, recipient, assetId]} = CashMintRedeem(32, 64);
