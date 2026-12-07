// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {TapeBurst,IProcessor,IBeacon} from './TapeBurst.sol';
/// @notice Experimental request-bound optimistic execution; no funds or automatic settlement.
contract TapeBurstV2 {
    enum Status { None, Open, Pending, Invalid, Finalized }
    struct Job { address requester; bytes32 inputHash; bytes32 traceHash; uint32 steps; uint64 deadline; uint8 initialState; uint8 finalState; Status status; }
    IProcessor public constant processor=IProcessor(address(bytes20(hex'8d574785bf20248f6343ada7e651f798cd7d98a1')));
    IBeacon public constant beacon=IBeacon(address(bytes20(hex'f70d1ed4f62cf3780157b0b421b7e2f45bd0991c')));
    address public constant expectedImplementation=address(bytes20(hex'977f217887e085d298cb3819cdad5a0ee35f29b2'));
    bytes32 public constant netlistHash=0x5633c7db8b707da4b95bd88b2759eabec58873ea41c579ca1ccac442cc48c9a5;
    TapeBurst public immutable referenceVerifier;
    uint64 public immutable window;
    uint256 public count;
    mapping(uint256=>Job) public jobs;
    error InvalidRequest(); error Integrity(); error NoViolation();
    event Requested(uint256 indexed id,address indexed requester,bytes32 inputHash,uint8 initialState,uint32 steps);
    event Committed(uint256 indexed id,bytes32 traceHash,uint8 finalState,uint64 deadline);
    event Invalidated(uint256 indexed id,uint32 indexed step,address challenger);
    event Finalized(uint256 indexed id);
    constructor(uint64 challengeWindow){
        if(block.chainid!=196||challengeWindow<1 hours||challengeWindow>30 days)revert InvalidRequest();
        if(beacon.implementation()!=expectedImplementation)revert Integrity();
        referenceVerifier=new TapeBurst(processor,beacon,1,netlistHash,challengeWindow);
        window=challengeWindow;
    }
    function checkIntegrity() public view {referenceVerifier.checkIntegrity();}
    function request(bytes calldata inputs,uint8 initial) external returns(uint256 id){
        checkIntegrity();uint256 n=inputs.length/2;
        if(n==0||n>1024||inputs.length!=2*n)revert InvalidRequest();
        for(uint256 i=0;i<n;i++)if(uint8(inputs[2*i+1])>15)revert InvalidRequest();
        id=++count;Job storage j=jobs[id];j.requester=msg.sender;j.inputHash=sha256(inputs);j.steps=uint32(n);j.initialState=initial;j.status=Status.Open;
        emit Requested(id,msg.sender,j.inputHash,initial,j.steps);
    }
    // Requester-only publication avoids permissionless claim squatting in this prototype.
    function commit(uint256 id,bytes calldata trace) external {
        Job storage j=jobs[id];
        if(j.status!=Status.Open||msg.sender!=j.requester||trace.length!=2*(uint256(j.steps)+1)||uint8(trace[0])!=j.initialState||trace[1]!=0)revert InvalidRequest();
        checkIntegrity();
        // Non-binary outputs are rejected on publication; trace hash binds all bytes.
        for(uint256 i=1;i<trace.length;i+=2)if(uint8(trace[i])>1)revert InvalidRequest();
        j.traceHash=sha256(trace);j.finalState=uint8(trace[trace.length-2]);j.deadline=uint64(block.timestamp)+window;j.status=Status.Pending;
        emit Committed(id,j.traceHash,j.finalState,j.deadline);
    }
    function challenge(uint256 id,uint32 i,bytes calldata inputs,bytes calldata trace) external {
        Job storage j=jobs[id];
        if(j.status!=Status.Pending||block.timestamp>=j.deadline||i>=j.steps||inputs.length!=2*uint256(j.steps)||trace.length!=inputs.length+2||sha256(inputs)!=j.inputHash||sha256(trace)!=j.traceHash)revert InvalidRequest();
        checkIntegrity();uint256 k=2*uint256(i);
        (bytes memory s,bytes memory o)=processor.step(1,trace[k:k+1],inputs[k:k+2]);
        if(s.length!=1||o.length!=1||uint8(o[0])>1)revert Integrity();
        if(s[0]==trace[k+2]&&o[0]==trace[k+3])revert NoViolation();
        j.status=Status.Invalid;emit Invalidated(id,i,msg.sender);
    }
    function finalize(uint256 id) external {
        Job storage j=jobs[id];if(j.status!=Status.Pending||block.timestamp<j.deadline)revert InvalidRequest();checkIntegrity();j.status=Status.Finalized;emit Finalized(id);
    }
    function result(uint256 id) external view returns(uint8){Job storage j=jobs[id];if(j.status!=Status.Finalized)revert InvalidRequest();checkIntegrity();return j.finalState;}
}
