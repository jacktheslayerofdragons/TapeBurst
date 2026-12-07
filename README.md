# TapeBurst v0.1 — feasibility experiment

Execute fast. Verify on-chain.

A deliberately narrow optimistic trace prototype for a real registered TapeOut circuit. Independent project; AgentLock remains unchanged. No deployment or real asset transfer required. Not a rollup, production protocol, validity proof or general-purpose TapeOut runtime.

## Scope and trust

- Supports the 213-element flat NAND/LATCH circuit, 12 input bits, 8 state bits, 1 output bit. No REF or general circuit support yet. The local fixture is regenerated from the prior AgentLock compiler algorithm, not fetched from RPC in this environment.
- A job is a self-contained claim chosen by its submitter: initial state, input schedule and claimed state/output trace. It is not bound to an external application's authorized state or input source. Each state/output leaf uses SHA-256 with its index, and a separate input hash binds the schedule. Commit computes the root from the entire trace, so both trace and inputs are available in transaction calldata; historical calldata retrieval is still required. Maximum 1,024 transitions. Root generation on-chain is intentionally O(N); no claim of sublinear commitment cost.
- A challenger identifies an incorrect transition locally and supplies two adjacent Merkle proofs and the original input sequence. The contract calls the registered TapeOut processor's `step` and invalidates the claim on mismatch. No interactive bisection is needed for this small, fully published trace. No challenge bonds, slashing, rewards, or payments. Anyone can challenge. An unchallenged incorrect trace can finalize; this is explicitly tested. No claim of guaranteed correctness without an honest challenger and timely inclusion.
- Pinned processor bytecode, beacon implementation and implementation bytecode, and netlist hash checked at commit/challenge/finalize. The fork test independently checks the actual EIP-1967 beacon slot. The contract cannot read another contract's storage directly and does not prove beacon association at construction. The chosen deployment is a known fixture, not arbitrary untrusted processors. Upgrade away and back between checks, dependency on RPC/historical data, censorship, evaluator failure, and absence of economic incentives remain limitations. No funds should rely on this prototype.
- Local runtime benchmark only measures execution, not Merkle hashing, RPC or settlement. Gas test call-region measurements exclude transaction intrinsic/calldata gas, and warm/cold differences matter. Compare total commit + finalize + challenge costs (if disputed) before claiming savings. The commit and challenge publish O(N) calldata; future work could optimize input availability proofs.

## Run local tests

Requires Node 22; no npm dependencies.

```
node scripts/fixture.mjs
node tests/runtime.mjs
```

## Pinned X Layer fork (read-only RPC; never broadcast)

Requires Foundry and an archive-capable RPC. Chain 196, block 77543004. Existing AgentLock processor circuit 1 is the known reference. No fees or transistor burns.

```
RPC=https://rpc.xlayer.tech
BLOCK=77543004
P=0x8d574785bf20248f6343ada7e651f798cd7d98a1
cast chain-id --rpc-url "$RPC"
cast call "$P" 'circuitInfo(uint256)(uint32,uint32,uint32,uint32)' 1 --rpc-url "$RPC" --block "$BLOCK"
cast call "$P" 'netlist(uint256)(bytes)' 1 --rpc-url "$RPC" --block "$BLOCK" > /tmp/tapeburst-chain.hex
# Exact bytes comparison (ignore case and newline only)
test "$(tr '[:upper:]' '[:lower:]' < fixtures/netlist.hex | tr -d '\n\r')" = "$(tr '[:upper:]' '[:lower:]' < /tmp/tapeburst-chain.hex | tr -d '\n\r')" && echo 'PASS fixture equals registered netlist'
cast keccak "$(cat fixtures/netlist.hex)"
forge test --match-contract TapeBurstForkTest --fork-url "$RPC" --fork-block-number "$BLOCK" --threads 1 --compute-units-per-second 50 --rpc-timeout 120 -vv
```

Expected netlist hash: `0x5633c7db8b707da4b95bd88b2759eabec58873ea41c579ca1ccac442cc48c9a5`. Stop if fixture or beacon mismatches. The fork test suite is provided but has not been compiled or run in the authoring environment (Foundry unavailable). The local runtime test has been run.

## Reference

TAP-02: https://github.com/TapeOutProtocol/TAPs/blob/main/TAPs/TAP-02.md . Existing circuit provenance: https://github.com/jj199-lab/agentlock .

## v0.2 experimental alternative

Original v0.1 files retained unchanged. `src/TapeBurstV2.sol` binds each request to its creator, initial state and SHA-256 input digest. Only that creator can publish one trace. The complete inputs and trace are published in request/commit calldata; the contract stores their digests. A challenger resubmits both complete byte strings and an index; the actual processor evaluates one transition. No Merkle tree reconstruction is needed. This deliberately trades succinct inclusion proofs for linear challenge calldata and hashing. The output validation loop also remains linear. No funds, bonds, job marketplace, automatic watching, reorg handling or production finality guarantee. A dishonest unchallenged claim can finalize. A proxy upgrade can block use; transient upgrades cannot be ruled out by point-in-time checks. Known processor/beacon/implementation addresses pinned; fork setup verifies the beacon storage slot. No arbitrary circuits or REF support.

`node tests/watchtower.mjs` generates a synthetic corrupt fixture and exercises replay. `node scripts/watchtower.mjs fixtures/watchtower-corrupt.json` produces challenge arguments without broadcasting. For a real job, obtain the request/commit transaction inputs and compare hashes and initial state with the contract job storage; the CLI does not fetch chain data or authenticate the supplied JSON itself.

Run Solidity checks on chain 196 fork block 77543004: `forge test --match-contract TapeBurstV2Test --match-test 'testV2.*' --fork-url https://rpc.xlayer.tech --fork-block-number 77543004 --threads 1 -vv`. For gas events use `--match-test 'testV2Gas.*' -vvvv`. Compare request + commit + finalize against v0.1 commit + finalize, and request + commit + challenge against v0.1 commit + challenge. Warm call-region gas only; not transaction receipts. Deployment and RPC overhead excluded. Solidity not compiled in package creation environment.

## v0.3 — RPC Watchtower (read-only preview)

The Solidity contracts are unchanged from v0.2. Use a trusted deployment of TapeBurstV2 on X Layer (or a local chain-196 fork with a deployed instance). The watcher accepts two direct successful transactions to that instance, reconstructs their calldata, checks indexed job events, request parameters, digests and processor integrity against a confirmation-depth snapshot, replays the known fixed circuit and preflights a challenge via eth_call. It does not discover jobs, authenticate arbitrary contract bytecode, handle internal calls, sign, broadcast or continuously poll. The selected RPC is trusted; confirmation depth is not a finality guarantee. A snapshot or preflight can become stale. No new deployment is included.

```sh
node tests/rpc-watchtower.mjs
node scripts/rpc-watchtower.mjs "$RPC" "$TAPEBURST_ADDRESS" "$JOB_ID" "$REQUEST_TX" "$COMMIT_TX" 12
```

The CLI requires Node 22 and Foundry cast for ABI selectors and event topic hashes. For a local fork, use depth 0 only for testing. The mock transport tests use synthetic selectors, not live Ethereum RPC. Real integration remains to be validated. Use only the trusted v0.2 deployment; matching ABI alone is not authentication. This is not an automated monitoring service and does not solve the honest-challenger assumption.
