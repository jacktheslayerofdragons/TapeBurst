// Flat TAP-02 NAND/LATCH evaluator; canonical LSB-first packed bytes.
const check=(v,m)=>{if(!v)throw Error(m)};
export const hex=b=>'0x'+Array.from(b,x=>x.toString(16).padStart(2,'0')).join('');
export function bytes(s){check(typeof s==='string'&&/^0x(?:[0-9a-f]{2})*$/i.test(s),'Invalid hex');return Uint8Array.from(s.slice(2).match(/../g)||[],x=>parseInt(x,16));}
const size=n=>Math.ceil(n/8);
function canonical(b,n){check(b instanceof Uint8Array&&b.length===size(n),'Packed length mismatch');check(!n||!(n%8)||(b.at(-1)>>(n%8))===0,'Noncanonical high bits');}
const bit=(b,i)=>(b[i>>3]>>(i&7))&1;
const set=(b,i,v)=>{b[i>>3]|=v<<(i&7)};
export function compile({netlist,inputs,outputs,stateBits,elements}){
 check([inputs,outputs,stateBits,elements].every(n=>Number.isSafeInteger(n)&&n>=0&&n<=65536),'Invalid dimensions');
 const b=bytes(netlist),base=inputs+2,records=[],latches=[];
 for(let i=0;i<b.length;){const op=b[i],len=op===0?7:op===1?4:0;check(len&&i+len<=b.length,'Unsupported or truncated opcode');const a=(b[i+1]*65536+b[i+2]*256+b[i+3]),c=op===0?(b[i+4]*65536+b[i+5]*256+b[i+6]):0;const k=base+records.length; if(op===0)check(a<k&&c<k,'Forward NAND reference');else latches.push([k,a]);records.push([op,a,c]);i+=len;check(records.length<=elements,'Element count mismatch');}
 const total=base+records.length;check(records.length===elements&&latches.length===stateBits&&outputs<=total,'Circuit shape mismatch');check(latches.every(([,a])=>a<total),'Invalid latch reference');
 function step(state,input){canonical(state,stateBits);canonical(input,inputs);const s=new Uint8Array(total);s[1]=1;for(let i=0;i<inputs;i++)s[i+2]=bit(input,i);for(let i=0;i<latches.length;i++)s[latches[i][0]]=bit(state,i);for(let i=0;i<records.length;i++){const [op,a,c]=records[i];if(op===0)s[base+i]=1-(s[a]&s[c]);}const next=new Uint8Array(size(stateBits)),out=new Uint8Array(size(outputs));for(let i=0;i<stateBits;i++)set(next,i,s[latches[i][1]]);for(let i=0;i<outputs;i++)set(out,i,s[total-outputs+i]);return {state:next,output:out};}
 function execute(initial,sequence){canonical(initial,stateBits);check(Array.isArray(sequence)&&sequence.length<=65536,'Invalid sequence');let state=new Uint8Array(initial);const trace=[];for(const input of sequence){const r=step(state,input);trace.push({state:hex(r.state),output:hex(r.output)});state=r.state;}return {finalState:hex(state),trace};}
 return {step,execute};
}
