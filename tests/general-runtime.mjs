import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {compile,hex,bytes} from '../scripts/general-runtime.mjs';
import {decode,runtime} from '../scripts/runtime.mjs';
const netlist=readFileSync(new URL('../fixtures/netlist.hex',import.meta.url),'utf8').trim();
const g=compile({netlist,inputs:12,outputs:1,stateBits:8,elements:213}), old=runtime(decode(netlist));
let count=0;
for(let s=0;s<256;s++)for(let a=0;a<256;a++)for(let f=0;f<16;f++){const r=g.step(Buffer.from([s]),Buffer.from([a,f]));assert.deepEqual([r.state[0],r.output[0]],old(s,a,f));count++;}
const inv=compile({netlist:'0x00000002000002',inputs:1,outputs:1,stateBits:0,elements:1});assert.equal(hex(inv.step(bytes('0x'),bytes('0x00')).output),'0x01');assert.equal(hex(inv.step(bytes('0x'),bytes('0x01')).output),'0x00');assert.throws(()=>inv.step(bytes('0x'),bytes('0x02')));
const toggle=compile({netlist:'0x0100000300000002000002',inputs:0,outputs:1,stateBits:1,elements:2});assert.deepEqual(toggle.execute(bytes('0x00'),[bytes('0x'),bytes('0x')]),{finalState:'0x00',trace:[{state:'0x01',output:'0x01'},{state:'0x00',output:'0x00'}]});
const multi=compile({netlist:'0x0000000200000200000003000003',inputs:2,outputs:2,stateBits:0,elements:2});for(let i=0;i<4;i++)assert.equal(multi.step(bytes('0x'),Buffer.from([i])).output[0],3^i);
assert.throws(()=>compile({netlist:'0x02',inputs:1,outputs:1,stateBits:0,elements:1}));assert.throws(()=>compile({netlist:'0x00000003000002',inputs:1,outputs:1,stateBits:0,elements:1}));
console.log('PASS generalized runtime: '+count+' baseline comparisons, synthetic stateless/sequential/multi-output and rejection tests');
