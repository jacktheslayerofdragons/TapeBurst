// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {TapeBurst,IProcessor,IBeacon} from '../src/TapeBurst.sol';
interface Vm {function warp(uint256) external; function load(address,bytes32) external view returns(bytes32);}
contract TapeBurstForkTest {
    Vm constant vm=Vm(address(uint160(uint256(keccak256('hevm cheat code')))));
    IProcessor constant p=IProcessor(address(bytes20(hex'8d574785bf20248f6343ada7e651f798cd7d98a1')));
    IBeacon constant b=IBeacon(address(bytes20(hex'f70d1ed4f62cf3780157b0b421b7e2f45bd0991c')));
    bytes32 constant H=0x5633c7db8b707da4b95bd88b2759eabec58873ea41c579ca1ccac442cc48c9a5;
    TapeBurst t;
    event GasMeasurement(string label,uint256 gasUsed,uint256 steps);
    function setUp() public {
        require(block.chainid==196,'use X Layer pinned fork');
        require(address(uint160(uint256(vm.load(address(p),bytes32(uint256(keccak256('eip1967.proxy.beacon'))-1)))))==address(b),'beacon association mismatch');
        require(keccak256(p.netlist(1))==H,'netlist mismatch');
        t=new TapeBurst(p,b,1,H,1 hours);
    }
    function oracle(bytes memory inputs,uint8 initial) internal pure returns(bytes memory r){
        r=new bytes(inputs.length+2);r[0]=bytes1(initial);
        for(uint256 k;k<inputs.length;k+=2){uint8 s=uint8(r[k]);uint8 a=uint8(inputs[k]);bool ok=uint8(inputs[k+1])==15&&a>0&&a<=s;r[k+2]=bytes1(ok?s-a:s);r[k+3]=ok?bytes1(0x01):bytes1(0x00);}
    }
    function schedule(uint256 n) internal pure returns(bytes memory r){r=new bytes(n*2);for(uint256 i;i<n;i++){r[2*i]=bytes1(uint8(i%7));r[2*i+1]=i%13==0?bytes1(0x0b):bytes1(0x0f);}}
    function proof(bytes memory trace,uint32 i) internal pure returns(bytes32[] memory result){
        uint256 n=trace.length/2;uint256 w=TapeBurstWidth(n);uint256 depth;for(uint256 q=w;q>1;q/=2)depth++;
        result=new bytes32[](depth);bytes32[] memory a=new bytes32[](w);
        for(uint256 k;k<w;k++)a[k]=k<n?sha256(abi.encodePacked(bytes1(0x00),uint32(k),trace[2*k],trace[2*k+1])):sha256(abi.encodePacked(bytes1(0x02),uint32(k)));
        uint256 pos=i;for(uint256 d;d<depth;d++){result[d]=a[pos^1];for(uint256 k;k<w/2;k++)a[k]=sha256(abi.encodePacked(bytes1(0x01),a[2*k],a[2*k+1]));w/=2;pos/=2;}
    }
    function TapeBurstWidth(uint256 n) internal pure returns(uint256 w){w=1;while(w<n)w*=2;}
    function challengeData(uint256 id,uint32 i,bytes memory inp,bytes memory r) internal pure returns(bytes memory){uint256 k=2*uint256(i);return abi.encodeCall(TapeBurst.challenge,(id,i,inp,uint8(r[k]),uint8(r[k+1]),uint8(r[k+2]),uint8(r[k+3]),proof(r,i),proof(r,i+1)));}
    function status(uint256 id) internal view returns(TapeBurst.Status st){(,,,,,st)=t.jobs(id);}
    function testKnownRootAndActualTransitions() public {
        bytes memory inp=hex'280f140b3c0f010f';bytes memory r=oracle(inp,100);
        require(t.root(r)==0x8e5af009464e61a5cfce4a27c29ff1cf975583b5847a739df8c3ce8bfeec6e6a,'JS/Solidity root mismatch');
        for(uint256 k;k<inp.length;k+=2){(bytes memory s,bytes memory o)=p.step(1,abi.encodePacked(r[k]),abi.encodePacked(inp[k],inp[k+1]));require(s.length==1&&o.length==1&&s[0]==r[k+2]&&o[0]==r[k+3],'actual transition mismatch');}
    }
    function testHonestClaimAndFinality() public {
        bytes memory inp=schedule(16);bytes memory r=oracle(inp,100);uint256 id=t.commit(inp,r);
        (bool ok,bytes memory ret)=address(t).call(challengeData(id,3,inp,r));require(!ok&&bytes4(ret)==TapeBurst.NoViolation.selector,'honest step not protected');
        (ok,)=address(t).call(abi.encodeCall(t.finalize,(id)));require(!ok,'premature finality');
        vm.warp(block.timestamp+1 hours);t.finalize(id);require(status(id)==TapeBurst.Status.Finalized,'not finalized');
    }
    function testCorruptTraceAndWrongInputs() public {
        bytes memory inp=schedule(16);bytes memory r=oracle(inp,100);r[8]=bytes1(uint8(r[8])^1);uint256 id=t.commit(inp,r);
        bytes memory wrong=schedule(16);wrong[0]=0x01;
        (bool ok,)=address(t).call(challengeData(id,3,wrong,r));require(!ok,'wrong schedule accepted');
        bytes memory forged=oracle(inp,100);(ok,)=address(t).call(challengeData(id,3,inp,forged));require(!ok,'wrong proof accepted');
        bytes memory callData=challengeData(id,3,inp,r);(ok,)=address(t).call(callData);require(ok&&status(id)==TapeBurst.Status.Invalid,'fault not invalidated');
        (ok,)=address(t).call(callData);require(!ok,'duplicate challenge accepted');
        vm.warp(block.timestamp+1 hours);(ok,)=address(t).call(abi.encodeCall(t.finalize,(id)));require(!ok,'invalid job finalized');
    }
    function testOutputCorruption() public {
        bytes memory inp=schedule(4);bytes memory r=oracle(inp,100);r[3]=bytes1(uint8(r[3])^1);uint256 id=t.commit(inp,r);(bool ok,)=address(t).call(challengeData(id,0,inp,r));require(ok&&status(id)==TapeBurst.Status.Invalid,'output mismatch ignored');
    }
    function testLateChallenge() public {
        bytes memory inp=schedule(4);bytes memory r=oracle(inp,100);r[2]=bytes1(uint8(r[2])^1);uint256 id=t.commit(inp,r);vm.warp(block.timestamp+1 hours);(bool ok,)=address(t).call(challengeData(id,0,inp,r));require(!ok,'late challenge accepted');
        t.finalize(id);require(status(id)==TapeBurst.Status.Finalized,'optimistic semantics failed');
    }
    function testGasDirect64() public {
        bytes memory inp=schedule(64);bytes memory r=oracle(inp,255);uint256 start=gasleft();
        for(uint256 k;k<inp.length;k+=2){(bytes memory s,bytes memory o)=p.step(1,abi.encodePacked(r[k]),abi.encodePacked(inp[k],inp[k+1]));require(s.length==1&&o.length==1&&s[0]==r[k+2]&&o[0]==r[k+3],'direct mismatch');}
        emit GasMeasurement('direct loop 64 (warm within call)',start-gasleft(),64);
    }
    function testGasCommit64() public {
        bytes memory inp=schedule(64);bytes memory r=oracle(inp,255);uint256 start=gasleft();t.commit(inp,r);emit GasMeasurement('commit 64',start-gasleft(),64);
    }
    function testGasDispute64() public {
        bytes memory inp=schedule(64);bytes memory r=oracle(inp,255);r[66]=bytes1(uint8(r[66])^1);uint256 id=t.commit(inp,r);bytes memory data=challengeData(id,32,inp,r);uint256 start=gasleft();(bool ok,)=address(t).call(data);uint256 used=start-gasleft();require(ok,'challenge failed');emit GasMeasurement('dispute 64 (warm after commit)',used,64);
    }
    function testGasFinalize64() public {
        bytes memory inp=schedule(64);uint256 id=t.commit(inp,oracle(inp,255));vm.warp(block.timestamp+1 hours);uint256 start=gasleft();t.finalize(id);emit GasMeasurement('finalize 64 (warm after commit)',start-gasleft(),64);
    }

}
