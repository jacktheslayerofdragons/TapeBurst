#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

RPC=http://127.0.0.1:18545
UPSTREAM=https://rpc.xlayer.tech
BLOCK=77543004

mkdir -p evidence

if cast chain-id --rpc-url "$RPC" >/dev/null 2>&1; then
    echo "ERROR: RPC port already occupied"
    exit 1
fi

echo "===== STARTING X LAYER FORK ====="

anvil \
    --fork-url "$UPSTREAM" \
    --fork-block-number "$BLOCK" \
    --chain-id 196 \
    --host 127.0.0.1 \
    --port 18545 \
    > evidence/anvil.log 2>&1 &

ANVIL_PID=$!
trap 'kill "$ANVIL_PID" 2>/dev/null || true' EXIT

for i in $(seq 1 60); do
    if cast chain-id --rpc-url "$RPC" \
        >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

test "$(cast chain-id --rpc-url "$RPC")" = 196

echo "PASS: X Layer fork available"

# Use local Anvil accounts only.
ACCOUNTS=$(cast rpc --rpc-url "$RPC" eth_accounts)

REQUESTER=$(node -e \
'console.log(JSON.parse(process.argv[1])[0])' \
"$ACCOUNTS")

CHALLENGER=$(node -e \
'console.log(JSON.parse(process.argv[1])[1])' \
"$ACCOUNTS")

echo "Requester:  $REQUESTER"
echo "Challenger: $CHALLENGER"

echo "===== DEPLOYMENT ====="

forge create src/TapeBurstV2.sol:TapeBurstV2 \
    --rpc-url "$RPC" \
    --unlocked \
    --from "$REQUESTER" \
    --broadcast \
    --json \
    --constructor-args 3600 \
    > evidence/deployment.json

CONTRACT=$(node -p \
'require("./evidence/deployment.json").deployedTo')

echo "TapeBurst: $CONTRACT"

cast call "$CONTRACT" 'checkIntegrity()' \
    --rpc-url "$RPC"

echo "PASS: Processor integrity"

echo "===== CORRUPTED COMPUTATION ====="

INPUTS=$(node -p \
'require("./fixtures/watchtower-corrupt.json").inputs')

TRACE=$(node -p \
'require("./fixtures/watchtower-corrupt.json").trace')

INITIAL=$(node -p \
'require("./fixtures/watchtower-corrupt.json").initial')

cast send "$CONTRACT" \
    'request(bytes,uint8)' "$INPUTS" "$INITIAL" \
    --rpc-url "$RPC" \
    --from "$REQUESTER" \
    --unlocked --json \
    > evidence/request.json

ID=$(cast call "$CONTRACT" 'count()(uint256)' \
    --rpc-url "$RPC" | awk '{print $1}')

cast send "$CONTRACT" \
    'commit(uint256,bytes)' "$ID" "$TRACE" \
    --rpc-url "$RPC" \
    --from "$REQUESTER" \
    --unlocked --json \
    > evidence/commit.json

REQUEST_TX=$(node -p \
'require("./evidence/request.json").transactionHash')

COMMIT_TX=$(node -p \
'require("./evidence/commit.json").transactionHash')

echo "Job: $ID"
echo "Request transaction: $REQUEST_TX"
echo "Commit transaction:  $COMMIT_TX"

echo "===== RPC WATCHTOWER ====="

node scripts/rpc-watchtower.mjs \
    "$RPC" "$CONTRACT" "$ID" \
    "$REQUEST_TX" "$COMMIT_TX" 0 \
    > evidence/watchtower.json

node --input-type=module <<'JS'
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const r = JSON.parse(
    readFileSync('evidence/watchtower.json')
);

assert.equal(r.status, 'challengeable');
assert.equal(r.step, 512);
assert.equal(r.eligible, true);
assert.equal(r.preflight, 'passed');

console.log(JSON.stringify({
    status: r.status,
    step: r.step,
    eligible: r.eligible,
    preflight: r.preflight
}, null, 2));

console.log("PASS: Real RPC Watchtower");
JS

STEP=$(node -p \
'require("./evidence/watchtower.json").step')

echo "===== CHALLENGE TRANSACTION ====="

cast send "$CONTRACT" \
    'challenge(uint256,uint32,bytes,bytes)' \
    "$ID" "$STEP" "$INPUTS" "$TRACE" \
    --rpc-url "$RPC" \
    --from "$CHALLENGER" \
    --unlocked --json \
    > evidence/challenge.json

JOB=$(cast call "$CONTRACT" \
    'jobs(uint256)(address,bytes32,bytes32,uint32,uint64,uint8,uint8,uint8)' \
    "$ID" --rpc-url "$RPC")

echo "$JOB"

STATUS=$(echo "$JOB" | tail -n 1 | awk '{print $1}')
test "$STATUS" = 3

echo "PASS: Corrupted job invalidated"

if cast call "$CONTRACT" \
    'result(uint256)(uint8)' "$ID" \
    --rpc-url "$RPC" >/dev/null 2>&1; then
    echo "FAIL: Invalid job exposed a result"
    exit 1
fi

echo "PASS: Invalid result inaccessible"

echo "===== HONEST COMPUTATION ====="

cast send "$CONTRACT" \
    'request(bytes,uint8)' 0x000b 255 \
    --rpc-url "$RPC" \
    --from "$REQUESTER" \
    --unlocked --json \
    > evidence/honest-request.json

HONEST_ID=$(cast call "$CONTRACT" \
    'count()(uint256)' --rpc-url "$RPC" \
    | awk '{print $1}')

cast send "$CONTRACT" \
    'commit(uint256,bytes)' "$HONEST_ID" 0xff00ff00 \
    --rpc-url "$RPC" \
    --from "$REQUESTER" \
    --unlocked --json \
    > evidence/honest-commit.json

HONEST_REQUEST_TX=$(node -p \
'require("./evidence/honest-request.json").transactionHash')

HONEST_COMMIT_TX=$(node -p \
'require("./evidence/honest-commit.json").transactionHash')

node scripts/rpc-watchtower.mjs \
    "$RPC" "$CONTRACT" "$HONEST_ID" \
    "$HONEST_REQUEST_TX" "$HONEST_COMMIT_TX" 0 \
    > evidence/honest-watchtower.json

node --input-type=module <<'JS'
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const r = JSON.parse(
    readFileSync('evidence/honest-watchtower.json')
);

assert.equal(r.challenge == null, true);
console.log("Honest Watchtower status:", r.status);
console.log("PASS: No challenge generated");
JS

echo "===== CHALLENGE WINDOW ====="

if cast call "$CONTRACT" \
    'finalize(uint256)' "$HONEST_ID" \
    --rpc-url "$RPC" >/dev/null 2>&1; then
    echo "FAIL: Premature finalization"
    exit 1
fi

echo "PASS: Premature finalization rejected"

cast rpc --rpc-url "$RPC" evm_increaseTime 3601
cast rpc --rpc-url "$RPC" evm_mine

cast send "$CONTRACT" \
    'finalize(uint256)' "$HONEST_ID" \
    --rpc-url "$RPC" \
    --from "$REQUESTER" \
    --unlocked --json \
    > evidence/honest-finalize.json

RESULT=$(cast call "$CONTRACT" \
    'result(uint256)(uint8)' "$HONEST_ID" \
    --rpc-url "$RPC" | awk '{print $1}')

test "$RESULT" = 255

echo "PASS: Honest computation finalized"
echo "Final state: $RESULT"

echo "===== TRANSACTION GAS RECEIPTS ====="

node --input-type=module <<'JS'
import {readFileSync} from 'node:fs';

for (const file of [
    'request',
    'commit',
    'challenge',
    'honest-request',
    'honest-commit',
    'honest-finalize'
]) {
    const r = JSON.parse(
        readFileSync(`evidence/${file}.json`)
    );
    console.log(file, BigInt(r.gasUsed).toString());
}
JS

echo "===== INTEGRATION COMPLETE ====="
