// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
interface IProcessor {
    function circuitInfo(uint256 id) external view returns(uint32,uint32,uint32,uint32);
    function netlist(uint256 id) external view returns(bytes memory);
    function step(uint256 id, bytes calldata state, bytes calldata inputs) external view returns(bytes memory,bytes memory);
}
interface IBeacon { function implementation() external view returns(address); }
/// @notice Experimental fixed-format optimistic trace adjudicator; no funds or application settlement.
/// @dev Supports the known 12-input, 8-state, 1-output flat NAND/LATCH circuit only.
contract TapeBurst {
    enum Status { None, Pending, Invalid, Finalized }
    struct Job { bytes32 root; bytes32 inputHash; uint32 steps; uint64 deadline; uint8 finalState; Status status; }
    IProcessor public immutable processor; IBeacon public immutable beacon;
    address public immutable implementation; bytes32 public immutable implementationHash;
    bytes32 public immutable processorHash; bytes32 public immutable netlistHash;
    uint256 public immutable circuitId; uint64 public immutable window;
    uint256 public count; mapping(uint256 => Job) public jobs;
    event Committed(uint256 indexed id, bytes32 root, bytes32 inputHash, uint32 steps, uint64 deadline, uint8 finalState);
    event Invalidated(uint256 indexed id, uint32 indexed step, address challenger);
    event Finalized(uint256 indexed id);
    error InvalidRequest(); error Integrity(); error NoViolation();
    constructor(IProcessor p, IBeacon b, uint256 id, bytes32 hash, uint64 challengeWindow) {
        if(address(p).code.length==0 || address(b).code.length==0 || challengeWindow==0) revert InvalidRequest();
        processor=p; beacon=b; circuitId=id; netlistHash=hash; window=challengeWindow;
        implementation=b.implementation(); if(implementation.code.length==0) revert Integrity();
        implementationHash=implementation.codehash; processorHash=address(p).codehash; checkIntegrity();
        (uint32 ni,uint32 no,uint32 ns,uint32 gates)=p.circuitInfo(id);
        if(ni!=12||no!=1||ns!=8||gates!=213) revert Integrity();
        bytes memory code=p.netlist(id); uint256 offset; uint256 records; uint256 latches;
        while(offset<code.length){uint8 op=uint8(code[offset]); if(op==0)offset+=7;else if(op==1){offset+=4;latches++;}else revert Integrity();records++;}
        if(offset!=code.length||records!=213||latches!=8)revert Integrity();
    }
    function checkIntegrity() public view {
        if(address(processor).codehash!=processorHash||beacon.implementation()!=implementation||implementation.codehash!=implementationHash||keccak256(processor.netlist(circuitId))!=netlistHash)revert Integrity();
    }
    // Domain-separated SHA-256 leaves: 0x00 || uint32 index (big endian) || state || output.
    function leaf(uint32 i,uint8 s,uint8 o) public pure returns(bytes32){return sha256(abi.encodePacked(bytes1(0x00),i,s,o));}
    function pair(bytes32 a,bytes32 b) public pure returns(bytes32){return sha256(abi.encodePacked(bytes1(0x01),a,b));}
    function width(uint256 n) public pure returns(uint256 w){w=1;while(w<n)w*=2;}
    function root(bytes calldata trace) public pure returns(bytes32){
        uint256 n=trace.length/2;if(trace.length%2!=0||n<2||n>1025)revert InvalidRequest();uint256 w=width(n);bytes32[] memory nodes=new bytes32[](w);
        for(uint256 i;i<w;i++){if(i<n){uint8 o=uint8(trace[2*i+1]);if(o>1)revert InvalidRequest();nodes[i]=leaf(uint32(i),uint8(trace[2*i]),o);}else nodes[i]=sha256(abi.encodePacked(bytes1(0x02),uint32(i)));}
        while(w>1){for(uint256 i;i<w/2;i++)nodes[i]=pair(nodes[2*i],nodes[2*i+1]);w/=2;}return nodes[0];
    }
    function commit(bytes calldata inputs,bytes calldata trace) external returns(uint256 id){
        checkIntegrity();uint256 n=inputs.length/2;if(inputs.length%2!=0||n==0||n>1024||trace.length!=2*(n+1)||uint8(trace[1])!=0)revert InvalidRequest();
        for(uint256 i;i<n;i++)if(uint8(inputs[2*i+1])>15)revert InvalidRequest();
        bytes32 r=root(trace);id=++count;uint64 deadline=uint64(block.timestamp)+window;
        jobs[id]=Job(r,sha256(inputs),uint32(n),deadline,uint8(trace[2*n]),Status.Pending);
        emit Committed(id,r,sha256(inputs),uint32(n),deadline,uint8(trace[2*n]));
    }
    function included(bytes32 r,uint32 i,uint8 s,uint8 o,bytes32[] calldata proof,uint32 n) public pure returns(bool){
        if(i>n||o>1)return false;uint256 w=width(uint256(n)+1);uint256 depth;while(w>1){depth++;w/=2;}if(proof.length!=depth)return false;
        bytes32 h=leaf(i,s,o);uint256 k=i;for(uint256 j;j<proof.length;j++){h=k%2==0?pair(h,proof[j]):pair(proof[j],h);k/=2;}return h==r;
    }
    function challenge(uint256 id,uint32 i,bytes calldata inputs,uint8 beforeState,uint8 beforeOutput,uint8 afterState,uint8 afterOutput,bytes32[] calldata beforeProof,bytes32[] calldata afterProof) external {
        Job storage j=jobs[id];if(j.status!=Status.Pending||block.timestamp>=j.deadline||i>=j.steps||inputs.length!=2*uint256(j.steps)||sha256(inputs)!=j.inputHash)revert InvalidRequest();
        if(!included(j.root,i,beforeState,beforeOutput,beforeProof,j.steps)||!included(j.root,i+1,afterState,afterOutput,afterProof,j.steps))revert InvalidRequest();
        checkIntegrity();uint256 k=2*uint256(i);(bytes memory s,bytes memory o)=processor.step(circuitId,abi.encodePacked(beforeState),inputs[k:k+2]);
        if(s.length!=1||o.length!=1||uint8(o[0])>1)revert Integrity();
        if(uint8(s[0])==afterState&&uint8(o[0])==afterOutput)revert NoViolation();
        j.status=Status.Invalid;emit Invalidated(id,i,msg.sender);
    }
    function finalize(uint256 id) external {Job storage j=jobs[id];if(j.status!=Status.Pending||block.timestamp<j.deadline)revert InvalidRequest();checkIntegrity();j.status=Status.Finalized;emit Finalized(id);}
}
