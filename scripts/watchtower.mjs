import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {decode,runtime,firstMismatch} from './runtime.mjs';
const hex=b=>'0x'+b.toString('hex');
const digest=b=>hex(createHash('sha256').update(b).digest());
const parse=(s)=>{if(typeof s!=='string'||!/^0x(?:[0-9a-f]{2})+$/i.test(s))throw Error('Invalid hex');return Buffer.from(s.slice(2),'hex');};
const run=runtime(decode(readFileSync(new URL('../fixtures/netlist.hex',import.meta.url),'utf8').trim()));
export function inspect(job){
 const inputs=parse(job.inputs),trace=parse(job.trace);
 if(!/^\d+$/.test(String(job.id))||BigInt(job.id)<=0n||BigInt(job.id)>=2n**256n)throw Error('Invalid job ID');
 if(inputs.length<2||inputs.length>2048||inputs.length%2||trace.length!==inputs.length+2||!Number.isInteger(job.initial)||job.initial<0||job.initial>255||trace[0]!==job.initial||trace[1]!==0)throw Error('Invalid request or trace');
 for(let i=1;i<inputs.length;i+=2)if(inputs[i]>15)throw Error('Invalid input flags');
 for(let i=1;i<trace.length;i+=2)if(trace[i]>1)throw Error('Invalid output');
 if(digest(inputs)!==job.inputHash?.toLowerCase()||digest(trace)!==job.traceHash?.toLowerCase())throw Error('Commitment mismatch');
 const step=firstMismatch(run,inputs,trace);
 return {id:String(job.id),steps:inputs.length/2,status:step===-1?'consistent':'challengeable',step,challenge:step===-1?null:{signature:'challenge(uint256,uint32,bytes,bytes)',args:[String(job.id),String(step),hex(inputs),hex(trace)]}};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){try{console.log(JSON.stringify(inspect(JSON.parse(readFileSync(process.argv[2],'utf8'))),null,2));}catch(e){console.error(e.message);process.exitCode=1;}}
