const vm = require('node:vm'), fs = require('node:fs'), crypto = require('node:crypto')
const {spawnSync} = require('node:child_process')
const assert = require('node:assert/strict')
const app = vm.createContext({})
vm.runInContext(fs.readFileSync('build/Glyph.js','utf8'),app)
const packet=crypto.randomBytes(2260*8-33)
const digest=crypto.createHash('sha256').update(packet).digest().subarray(0,16)
assert.equal(app.tmStart(packet,digest),10)
const arrays=[Buffer.from(app.tmPalette())]
for(const i of [0,1,3,4,5,7,8,9]) {
  arrays.push(Buffer.from(app.tmGrid(i)),Buffer.from(app.tmFrame(i).data))
}
const test=spawnSync('build/optics',[],{input:Buffer.concat(arrays)})
assert.equal(test.status,0,test.stderr?.toString() || String(test.error))
assert.equal(test.stdout.length,8*8160)
assert.equal(app.tmSymbols(new Uint8Array(8160)),null)
let frame
for(let n=0;n<8;n++) {
  frame=app.tmSymbols(test.stdout.subarray(n*8160,(n+1)*8160))
  assert(frame && !frame.conflict)
}
assert.equal(frame.recovered,2)
assert.deepEqual(Buffer.from(frame.bytes),packet)
assert.deepEqual(Buffer.from(frame.id),digest)
console.log('PASS native pixels match CauliGlyph, four orientations, dimming, two missing frames')
