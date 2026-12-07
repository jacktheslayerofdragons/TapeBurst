import {execFileSync} from 'node:child_process';
import {pathToFileURL} from 'node:url';
import {inspect} from './watchtower.mjs';
const assert=(ok,msg)=>{if(!ok)throw Error(msg)};
const word=x=>BigInt(x).toString(16).padStart(64,'0');
const addr=x=>{assert(/^0x[0-9a-f]{40}$/i.test(x),'Invalid address');return x.toLowerCase()};
const hash=x=>{assert(/^0x[0-9a-f]{64}$/i.test(x),'Invalid transaction hash');return x.toLowerCase()};
const body=x=>{assert(typeof x==='string'&&/^0x(?:[0-9a-f]{2})*$/i.test(x),'Invalid ABI hex');return x.slice(2).toLowerCase()};
const w=(b,i)=>{assert(b.length>=64*(i+1),'Truncated ABI');return b.slice(64*i,64*(i+1))};
const num=(b,i)=>BigInt('0x'+w(b,i));
function dynamic(b,index){assert(num(b,index)===64n,'Noncanonical offset');const n=num(b,2);assert(n<=2050n,'Oversized bytes');const len=Number(n)*2;const end=192+Math.ceil(len/64)*64;assert(b.length===end&&/^0*$/.test(b.slice(192+len)),'Noncanonical ABI length/padding');return '0x'+b.slice(192,192+len)}
export async function audit({rpc,sig,eventTopic,contract,requestTx,commitTx,id,confirmations=12}){
 contract=addr(contract);requestTx=hash(requestTx);commitTx=hash(commitTx);id=BigInt(id);assert(id>0n&&id<2n**256n,'Invalid job id');assert(Number.isSafeInteger(confirmations)&&confirmations>=0,'Invalid confirmations');
 assert(BigInt(await rpc('eth_chainId',[]))===196n,'Wrong chain');
 const tip=BigInt(await rpc('eth_blockNumber',[]));assert(tip>=BigInt(confirmations),'Insufficient blocks');const block='0x'+(tip-BigInt(confirmations)).toString(16);
 const snapshot=await rpc('eth_getBlockByNumber',[block,false]);assert(snapshot?.hash,'Missing snapshot');
 async function tx(h,signature){const t=await rpc('eth_getTransactionByHash',[h]),r=await rpc('eth_getTransactionReceipt',[h]);assert(t&&r&&hash(t.hash)===h&&hash(r.transactionHash)===h&&r.status==='0x1'&&addr(t.to)===contract&&addr(r.to)===contract,'Unsuccessful or foreign transaction');assert(t.blockHash===r.blockHash&&t.blockNumber===r.blockNumber&&BigInt(r.blockNumber)<=BigInt(block),'Unconfirmed transaction');const canonical=await rpc('eth_getBlockByNumber',[r.blockNumber,false]);assert(canonical?.hash===r.blockHash,'Noncanonical transaction');const selector=sig(signature).toLowerCase();assert(/^0x[0-9a-f]{8}$/.test(selector)&&t.input.toLowerCase().startsWith(selector),'Wrong function');return {t,r,b:body('0x'+t.input.slice(10))};}
 const a=await tx(requestTx,'request(bytes,uint8)'),c=await tx(commitTx,'commit(uint256,bytes)');assert(BigInt(a.r.blockNumber)<BigInt(c.r.blockNumber)||(a.r.blockNumber===c.r.blockNumber&&BigInt(a.r.transactionIndex)<BigInt(c.r.transactionIndex)),'Wrong transaction order');
 const inputs=dynamic(a.b,0),trace=dynamic(c.b,1),initial=Number(num(a.b,1));assert(num(c.b,0)===id&&initial<=255,'Wrong job or initial');
 // Read contract state at the same confirmed snapshot. Request receipt must contain an event with this indexed ID; digest/state checks below bind the actual payload.
 const topic='0x'+word(id);assert(a.r.logs.some(l=>addr(l.address)===contract&&l.topics[0]?.toLowerCase()===eventTopic('Requested(uint256,address,bytes32,uint8,uint32)')&&l.topics[1]?.toLowerCase()===topic),'Request ID absent from receipt');
 assert(c.r.logs.some(l=>addr(l.address)===contract&&l.topics[0]?.toLowerCase()===eventTopic('Committed(uint256,bytes32,uint8,uint64)')&&l.topics[1]?.toLowerCase()===topic),'Commit ID absent from receipt');
 const call=async data=>rpc('eth_call',[{to:contract,data},block]);await call(sig('checkIntegrity()'));
 const j=body(await call(sig('jobs(uint256)')+word(id)));assert(j.length===512,'Unexpected job ABI');
 const requester='0x'+w(j,0).slice(24);assert(addr(a.t.from)===requester&&addr(c.t.from)===requester,'Requester mismatch');assert(num(j,3)===BigInt((inputs.length-2)/4)&&num(j,5)===BigInt(initial),'Job parameter mismatch');assert(num(j,7)>=2n&&num(j,7)<=4n,'Job not committed');assert(num(j,6)===BigInt('0x'+trace.slice(-4,-2)),'Final state mismatch');
 const result=inspect({id:String(id),inputs,trace,initial,inputHash:'0x'+w(j,1),traceHash:'0x'+w(j,2)});
 const live=await rpc('eth_getBlockByNumber',['latest',false]);const latestJob=body(await rpc('eth_call',[{to:contract,data:sig('jobs(uint256)')+word(id)},'latest']));const eligible=num(j,7)===2n&&num(latestJob,7)===2n&&latestJob===j&&BigInt(live.timestamp)<num(j,4);
 assert((await rpc('eth_getBlockByNumber',[block,false]))?.hash===snapshot.hash,'Snapshot reorg');
 let preflight='not applicable';if(eligible&&result.challenge){const data=execChallenge(result.challenge.args,sig);try{await rpc('eth_call',[{to:contract,data},'latest']);preflight='passed';}catch(e){preflight='failed: '+e.message;}}
 return {...result,contract,block,blockHash:snapshot.hash,deadline:String(num(j,4)),onchainStatus:['None','Open','Pending','Invalid','Finalized'][Number(num(j,7))],eligible,preflight,warning:'Read-only snapshot; no signing or broadcast. Recheck integrity and status before submitting.'};
}
export function execChallenge([id,i,inputs,trace],sig){const dyn=x=>{const b=body(x);return word(b.length/2)+b.padEnd(Math.ceil(b.length/64)*64,'0')};const a=dyn(inputs),b=dyn(trace);return sig('challenge(uint256,uint32,bytes,bytes)')+word(id)+word(i)+word(128)+word(128+a.length/2)+a+b}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){try{const [url,contract,id,requestTx,commitTx,depth='12']=process.argv.slice(2);let k=0;const rpc=async(method,params)=>{const r=await fetch(url,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({jsonrpc:'2.0',id:++k,method,params}),signal:AbortSignal.timeout(30000)});assert(r.ok,'RPC HTTP '+r.status);const j=await r.json();if(j.error)throw Error(j.error.message);return j.result};const cache=new Map();const sig=s=>{if(!cache.has(s))cache.set(s,execFileSync('cast',['sig',s],{encoding:'utf8'}).trim());return cache.get(s)};console.log(JSON.stringify(await audit({rpc,sig,eventTopic:s=>execFileSync('cast',['keccak',s],{encoding:'utf8'}).trim().toLowerCase(),contract,id,requestTx,commitTx,confirmations:Number(depth)}),null,2));}catch(e){console.error(e.message);process.exitCode=1}}
