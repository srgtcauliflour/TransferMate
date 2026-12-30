const vm = require('node:vm'), fs = require('node:fs'), crypto = require('node:crypto')
const assert = require('node:assert/strict')
const context = vm.createContext({})
vm.runInContext(fs.readFileSync('build/Glyph.js','utf8'),context)
const digest = p=>crypto.createHash('sha256').update(p).digest().subarray(0,16)
function read(index) {
  const img = context.tmFrame(index)
  const result = context.tmRead(img.data,img.width,img.height)
  assert(result && !result.conflict)
  return result
}
for (const file of ['compact','multi','chunked','groups']) {
  const packet = file==='groups' ? crypto.randomBytes(2260*81+3) : fs.readFileSync('build/'+file+'.bin')
  const count = context.tmStart(packet,digest(packet))
  const total = Math.ceil(packet.length/2260)
  assert.equal(count,total+(total>1?Math.ceil(total/5):0))
  const drop = new Set()
  if (file==='multi') drop.add(1)
  if (file==='groups') {
    for(let i=0;i<16;i++) drop.add(i)
    drop.add(96)
  }
  let final
  for(let i=count-1;i>=0;i--) {
    if(drop.has(i)) continue
    const result=read(i)
    if(!result.bytes) assert.equal(read(i).received,result.received)
    else { final=result; break }
  }
  assert(final)
  assert.deepEqual(Buffer.from(final.id),digest(packet))
  assert.equal(final.recovered,drop.size)
  assert.deepEqual(Buffer.from(final.bytes),packet)
  console.log('PASS CauliGlyph',file,count,'frames including repairs, recovered',final.recovered)
}
assert.equal(context.tmRead(new Uint8Array(448*448*4),448,448),null)
// Switch away from a missed part, recover a different one with CP1,
// ignore its remaining repair frames and replay the missing part.
const parts = [0,1].map(i=>{
  const packet = crypto.randomBytes(80*2260)
  packet.write('TG2')
  packet.writeUInt32LE(i,12)
  return packet
})
context.tmStart(parts[0],digest(parts[0]))
for (let i=0;i<40;i++) read(i)
for (const [pass,packet] of parts.reverse().entries()) {
  assert.equal(context.tmStart(packet,digest(packet)),96)
  let final
  // On the second visit only the remaining half is visible.
  for(let i=pass?40:1;i<=(pass?79:80);i++) final=read(i)
  assert.deepEqual(Buffer.from(final.bytes),packet)
  const img=context.tmFrame(81)
  assert.equal(context.tmRead(img.data,img.width,img.height),null)
}
console.log('PASS CauliGlyph TG2 part changes, missing frames and replay')
