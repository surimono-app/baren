const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
require('./wasi-host.js');

function harness(input, options) {
  const host = BarenWASI.createHost(input, options);
  const memory = new WebAssembly.Memory({initial:1});
  host.attach(memory);
  return {calls:host.calls, bytes:new Uint8Array(memory.buffer), view:new DataView(memory.buffer), host};
}

test('multiple iovec reads preserve UTF-8 and report EOF; denied filesystem has no preopens', () => {
  const {calls,view,bytes} = harness('文abc');
  view.setUint32(0,32,true); view.setUint32(4,3,true);
  view.setUint32(8,64,true); view.setUint32(12,8,true);
  assert.equal(calls.fd_read(0,0,2,20),0);
  assert.equal(view.getUint32(20,true),6);
  assert.equal(Buffer.from(bytes.subarray(32,35)).toString(),'文');
  assert.equal(Buffer.from(bytes.subarray(64,67)).toString(),'abc');
  assert.equal(calls.fd_read(0,0,2,20),0);
  assert.equal(view.getUint32(20,true),0);
  assert.equal(calls.fd_prestat_get(3,96),8);
  assert.equal(calls.path_open(),8);
  assert.equal(calls.fd_read(1,0,1,20),8);
  assert.equal(calls.fd_close(0),0);
  assert.equal(calls.fd_read(0,0,1,20),8);
});

test('captures stdout and stderr separately, including UTF-8 split across writes', () => {
  const {calls,view,bytes,host} = harness('',{outputBytes:6});
  bytes.set(Buffer.from('文XY'),50);
  view.setUint32(0,50,true); view.setUint32(4,1,true);
  assert.equal(calls.fd_write(1,0,1,20),0);
  view.setUint32(0,51,true); view.setUint32(4,2,true);
  assert.equal(calls.fd_write(1,0,1,20),0);
  view.setUint32(0,53,true);
  assert.equal(calls.fd_write(2,0,1,20),0);
  assert.equal(host.readOutput(1),'文'); assert.equal(host.readOutput(2),'XY');
  assert.throws(() => calls.fd_write(1,0,1,20),/limit/);
});

const wasmPath = process.env.BAREN_WASM;
test('a group-heavy document fits the fixed WASM memory bound without dropping glyph boundaries', { skip: !wasmPath }, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const source = count => '\\documentclass{baren}\\begin{document}\n' + '{}'.repeat(count) +
    '\nA{}V f{}fi {\\hbadness=700\\setbox0=\\hbox{f{}fi}\\copy0} $x_2$\\end{document}';
  const run = count => BarenWASI.compileProject(module, {
    entry: 'main.tex', fontProfile: 'computer-modern', files: {'main.tex': source(count)}
  });
  const control = await run(1);
  // This retains more than 262,144 group-boundary events. Storing the largest
  // math/paragraph snapshot inline in every event used to exhaust 256 MiB
  // while Array grew, even though this manuscript paints only a few glyphs.
  const heavy = await run(140000);
  assert.deepEqual(heavy, control);
  const body = heavy.document.pages[0].runs.filter(run => run.role === 'body');
  assert.deepEqual(body.slice(0, 4).map(run => run.texSlot), [65, 86, 102, 12]);
  assert.equal(body[1].xSP, body[0].xSP + body[0].advanceSP);
});

test('real Swift WASM processes isolated projects and fails explicitly on invalid input', { skip: !wasmPath }, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const root = path.resolve(__dirname,'../Examples/fieldnote');
  const files = Object.fromEntries(fs.readdirSync(root).map(name => [name,fs.readFileSync(path.join(root,name),'utf8')]));
  const changed = {...files,
    'fieldnote.cls':files['fieldnote.cls'].replace('300pt','170pt'),
    'fieldhead.sty':files['fieldhead.sty'].replace('FIELD A','WASM EDIT')
  };
  const run = input => BarenWASI.run(module,{entry:'main.tex',files:input});
  const [a,b,again] = await Promise.all([run(files),run(changed),run(files)]);
  assert.equal(a.producer,'baren-swift'); assert.equal(a.pages.length,2);
  assert.deepEqual(a,again);
  assert.ok(a.pages.every(p => p.runs.some(r => r.role==='header' && r.text==='FIELD A')));
  assert.ok(b.pages.every(p => p.runs.some(r => r.role==='header' && r.text==='WASM EDIT')));
  assert.notDeepEqual(a.pages[0].runs.filter(r=>r.role==='body').map(r=>r.ySP),
                      b.pages[0].runs.filter(r=>r.role==='body').map(r=>r.ySP));
  assert.ok(a.pages.some(p=>p.rules.length && p.runs.some(r=>r.role==='math')));
  await assert.rejects(run({'main.tex':'\\unknowncommand'}),/unknowncommand/);
  assert.deepEqual(await run(files),a);
  if (process.env.BAREN_NATIVE_PAGES) {
    assert.deepEqual(a,JSON.parse(fs.readFileSync(process.env.BAREN_NATIVE_PAGES,'utf8')));
  }
});


test('a pinned job date fixes only the real-time clock', () => {
  const {calls,view} = harness('', {realtimeMilliseconds: 1735689600000});
  assert.equal(calls.clock_time_get(0, 0n, 8), 0);
  assert.equal(view.getBigUint64(8,true), 1735689600000000000n);
});
