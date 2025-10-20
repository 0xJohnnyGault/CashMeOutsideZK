pragma circom 2.1.5;

include "./cashmint_common.circom";
include "circomlib/circuits/secp256k1/primitives.circom";

// Swap circuit: burns an existing commitment by revealing its nullifier and
// simultaneously proves knowledge of a freshly minted commitment with identical
// denomination and asset binding.
template CashMintSwap(depth, denomBits) {
    // Public inputs
    signal input nullifier;
    signal input oldCommitment;
    signal input newCommitment;
    signal input amount;
    signal input root;
    signal input assetId;

    // Private inputs
    signal input secret;
    signal input salt;
    signal input newSecret;
    signal input newSalt;
    signal input siblings[depth];
    signal input pathIndices[depth];

    // Validate old note
    component oldH2P = Secp256k1HashToPoint();
    oldH2P.in <== secret;
    signal old_x <== oldH2P.out[0];
    signal old_y <== oldH2P.out[1];

    component pow2 = IsPowerOfTwo(denomBits);
    pow2.value <== amount;

    component assetRange = UintRangeCheck(160);
    assetRange.value <== assetId;

    component oldCommit = NoteCommitment();
    oldCommit.y_x <== old_x;
    oldCommit.y_y <== old_y;
    oldCommit.amount <== amount;
    oldCommit.assetId <== assetId;
    oldCommit.salt <== salt;

    oldCommitment === oldCommit.commitment;

    component nf = NoteNullifier();
    nf.secret <== secret;
    nf.assetId <== assetId;
    nullifier === nf.nullifier;

    component proof = PoseidonMerkleProof(depth);
    proof.leaf <== oldCommitment;
    proof.root <== root;
    for (var i = 0; i < depth; i++) {
        proof.siblings[i] <== siblings[i];
        proof.pathIndices[i] <== pathIndices[i];
    }

    // Validate new note commitment
    component newH2P = Secp256k1HashToPoint();
    newH2P.in <== newSecret;
    signal new_x <== newH2P.out[0];
    signal new_y <== newH2P.out[1];

    component newCommit = NoteCommitment();
    newCommit.y_x <== new_x;
    newCommit.y_y <== new_y;
    newCommit.amount <== amount;
    newCommit.assetId <== assetId;
    newCommit.salt <== newSalt;

    newCommitment === newCommit.commitment;
}

component main {public [nullifier, oldCommitment, newCommitment, amount, root, assetId]} = CashMintSwap(32, 64);
