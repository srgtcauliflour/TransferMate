const vm = require('node:vm'), fs = require('node:fs'), crypto = require('node:crypto')
const assert = require('node:assert/strict')
const context = vm.createContext({})
vm.runInContext(fs.readFileSync('build/Glyph.js','utf8'),context)
for (const file of ['compact','multi']) {
  const packet = fs.readFileSync('build/'+file+'.bin')
  const id = crypto.createHash('sha256').update(packet).digest().subarray(0,16)
  const count = context.tmStart(packet, id)
  assert.equal(count, Math.ceil(packet.length/2260))
  const recovered = Buffer.alloc(packet.length)
  for (let index=count-1;index>=0;index--) {
    const image = context.tmFrame(index)
    const frame = context.tmRead(image.data, image.width, image.height)
    assert.equal(frame.index,index)
    assert.equal(frame.total,count)
    assert.deepEqual(Buffer.from(frame.id),id)
    recovered.set(frame.bytes,frame.index*frame.capacity)
  }
  assert.deepEqual(recovered,packet)
  console.log('PASS CauliGlyph',file,count,'frames')
}
assert.equal(context.tmRead(new Uint8Array(448*448*4),448,448),null)
