// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {TapeBurstForkTest} from './TapeBurstFork.t.sol';
import {TapeBurstV2} from '../src/TapeBurstV2.sol';
contract OtherPublisher {function publish(TapeBurstV2 v,uint256 id,bytes calldata r) external {v.commit(id,r);}}
contract TapeBurstV2Test is TapeBurstForkTest {
    function fresh() internal returns(TapeBurstV2){return new TapeBurstV2(1 hours);}
    function testV2Honest() public {
        TapeBurstV2 v=fresh();bytes memory inp=schedule(16);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);v.commit(id,r);
        (bool ok,bytes memory ret)=address(v).call(abi.encodeCall(v.challenge,(id,0,inp,r)));require(!ok&&bytes4(ret)==TapeBurstV2.NoViolation.selector,'honest challenge');
        (ok,)=address(v).call(abi.encodeCall(v.result,(id)));require(!ok,'premature result');
        (ok,)=address(v).call(abi.encodeCall(v.finalize,(id)));require(!ok,'premature finalize');
        vm.warp(block.timestamp+1 hours);v.finalize(id);require(v.result(id)==uint8(r[r.length-2]),'result mismatch');
    }
    function testV2Binding() public {
        TapeBurstV2 v=fresh();bytes memory inp=schedule(4);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);
        OtherPublisher a=new OtherPublisher();(bool ok,)=address(a).call(abi.encodeCall(a.publish,(v,id,r)));require(!ok,'foreign publisher');
        r[0]=0x01;(ok,)=address(v).call(abi.encodeCall(v.commit,(id,r)));require(!ok,'wrong initial');r[0]=0xff;
        r[3]=0x02;(ok,)=address(v).call(abi.encodeCall(v.commit,(id,r)));require(!ok,'bad output');r=oracle(inp,255);v.commit(id,r);
        (ok,)=address(v).call(abi.encodeCall(v.commit,(id,r)));require(!ok,'duplicate commit');
    }
    function testV2Corrupt() public {
        TapeBurstV2 v=fresh();bytes memory inp=schedule(64);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);r[66]=bytes1(uint8(r[66])^1);v.commit(id,r);
        bytes memory wrong=schedule(64);wrong[0]=0x01;(bool ok,)=address(v).call(abi.encodeCall(v.challenge,(id,32,wrong,r)));require(!ok,'wrong inputs');
        (ok,)=address(v).call(abi.encodeCall(v.challenge,(id,32,inp,oracle(inp,255))));require(!ok,'wrong trace');
        v.challenge(id,32,inp,r);(ok,)=address(v).call(abi.encodeCall(v.challenge,(id,32,inp,r)));require(!ok,'duplicate challenge');
        vm.warp(block.timestamp+1 hours);(ok,)=address(v).call(abi.encodeCall(v.finalize,(id)));require(!ok,'invalid finalized');
    }
    function testV2OutputFault() public {TapeBurstV2 v=fresh();bytes memory inp=schedule(4);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);r[3]=bytes1(uint8(r[3])^1);v.commit(id,r);v.challenge(id,0,inp,r);}
    function testV2Late() public {TapeBurstV2 v=fresh();bytes memory inp=schedule(4);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);r[2]=bytes1(uint8(r[2])^1);v.commit(id,r);vm.warp(block.timestamp+1 hours);(bool ok,)=address(v).call(abi.encodeCall(v.challenge,(id,0,inp,r)));require(!ok,'late challenge');v.finalize(id);}
    function gasHonest(uint256 n) internal {TapeBurstV2 v=fresh();bytes memory inp=schedule(n);bytes memory r=oracle(inp,255);uint256 g=gasleft();uint256 id=v.request(inp,255);emit GasMeasurement('v2 request',g-gasleft(),n);g=gasleft();v.commit(id,r);emit GasMeasurement('v2 commit warm',g-gasleft(),n);vm.warp(block.timestamp+1 hours);g=gasleft();v.finalize(id);emit GasMeasurement('v2 finalize warm',g-gasleft(),n);}
    function gasChallenge(uint256 n) internal {TapeBurstV2 v=fresh();bytes memory inp=schedule(n);bytes memory r=oracle(inp,255);uint256 id=v.request(inp,255);uint32 i=uint32(n/2);r[2*(uint256(i)+1)]=bytes1(uint8(r[2*(uint256(i)+1)])^1);v.commit(id,r);uint256 g=gasleft();v.challenge(id,i,inp,r);emit GasMeasurement('v2 dispute warm',g-gasleft(),n);}
    function testV2GasHonest64() public {gasHonest(64);}
    function testV2GasHonest256() public {gasHonest(256);}
    function testV2GasHonest1024() public {gasHonest(1024);}
    function testV2GasChallenge64() public {gasChallenge(64);}
    function testV2GasChallenge256() public {gasChallenge(256);}
    function testV2GasChallenge1024() public {gasChallenge(1024);}
}
