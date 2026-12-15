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

test('pdfTeX converts a bounded EPS in memory and never accepts arbitrary stream 18 commands',
  {skip: !wasmPath}, async () => {
    const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
    const eps = '%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 30 10\n0 setgray 0 0 30 10 rectfill\n%%EOF';
    const source = String.raw`\documentclass{baren}\pagestyle{empty}
\begin{document}
\def\command{repstopdf --outfile=bar-eps-converted-to.pdf bar.eps}
\immediate\write18{\command}
\typeout{FILE=\pdffilemoddate{bar-eps-converted-to.pdf}}
\noindent A\pdfximage{bar-eps-converted-to.pdf}\pdfrefximage\pdflastximage B\end{document}`;
    const run = text => BarenWASI.compileProject(module, {
      entry:'main.tex', files:{'main.tex':text,'bar.eps':eps}, engineProfile:'pdftex',
      fileTimes:{'bar.eps':{seconds:1609459200,utcOffset:0}}
    });
    const {document,auxiliary} = await run(source);
    assert.ok(document.messages.includes('FILE=D:20210101000000Z'));
    assert.deepEqual(document.inputs, ['main.tex','bar.eps']);
    assert.deepEqual(document.pages[0].paintOrder.map(step => step.kind), ['run','path','run']);
    assert.equal(auxiliary.files['bar-eps-converted-to.pdf'], undefined);
    const clipped = await run(source.replace(String.raw`\pdfrefximage\pdflastximage`,
      String.raw`\setbox0=\hbox{\kern-2pt\pdfrefximage\pdflastximage}\wd0=10pt\pdfxform0\pdfrefxform\pdflastxform`));
    const crop = clipped.document.pages[0].paths[0];
    assert.equal(crop.clips.length, 2);
    const left = clip => clip.segments[0].pointsSP[0];
    assert.equal(left(crop.clips[0]) - left(crop.clips[1]), 2 * 65536);
    const scaled = await run(source.replace(String.raw`\pdfrefximage\pdflastximage`,
      String.raw`\setbox0=\hbox to0pt{\pdfrefximage\pdflastximage\hss}\pdfsave\pdfsetmatrix{2 0 0 3}\box0\pdfrestore`));
    const corners = path => path.segments[2].pointsSP.map((v, i) => v - path.segments[0].pointsSP[i]);
    const [width, height] = corners(document.pages[0].paths[0]);
    assert.deepEqual(corners(scaled.document.pages[0].paths[0]), [2 * width, 3 * height]);
    await assert.rejects(run(source.replace('repstopdf', 'other')), /Shell write stream is unavailable/);
  });

test('file dates come from captured input metadata on WASI', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const project = {entry: 'main.tex', files: {
    'main.tex': String.raw`\documentclass{baren}\begin{document}\typeout{FILE=[\pdffilemoddate{a.eps}][\pdffilemoddate{missing}]}A\end{document}`,
    'a.eps': 'data'
  }};
  await assert.rejects(BarenWASI.compileProject(module, project), /No modification time/);
  const fileTimes = {'a.eps': {seconds: 1609459200, utcOffset: 32400}};
  const result = await BarenWASI.compileProject(module, {...project, fileTimes});
  assert.ok(result.document.messages.includes("FILE=[D:20210101090000+09'00'][]"));
  await assert.rejects(BarenWASI.compileProject(module, {...project, fileTimes: {'absent': fileTimes['a.eps']}}),
    /Invalid input modification time/);
});

test('classic DVI preserves native bytes for Latin, JIS and Unicode fonts', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const {spawnSync} = require('node:child_process');
  const temp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'baren-dvi-'));
  try {
    for (const [engine, source, slots] of [
      ['latex', String.raw`\hbox{ABC}\end`, [65,66,67]],
      ['platex', String.raw`\jfont\j=min10 at 10pt \j\hbox{日本}\end`, [129,0x46,0x7c,129,0x4b,0x5c]],
      ['uplatex', String.raw`\jfont\j=upjisr-h at 10pt \j\hbox{日本}\end`, [129,0x65,0xe5,129,0x67,0x2c]]
    ]) {
      const project = {entry:'main.tex', files:{'main.tex':source}, fontProfile:'computer-modern', latexEngine:engine};
      const bytes = await BarenWASI.classicDVI(module, project);
      assert.ok(bytes instanceof Uint8Array);
      const output = Buffer.from(bytes);
      assert.deepEqual([...output.subarray(0, 2)], [247, 2]);
      assert.deepEqual([...output.subarray(-4)], [223, 223, 223, 223]);
      assert.ok(output.includes(Buffer.from(slots)));
      assert.equal(project.operation, undefined);
      if (process.env.BAREN_NATIVE_CLI) {
        const file = path.join(temp, project.entry);
        const dir = path.join(temp, engine);
        fs.writeFileSync(file, source);
        const native = spawnSync(process.env.BAREN_NATIVE_CLI, ['build', file, '--latex-engine', engine,
          '--font-profile', project.fontProfile, '--emit', 'dvi', '-o', dir], {encoding:'utf8'});
        assert.equal(native.status, 0, native.stderr);
        assert.deepEqual(output, fs.readFileSync(path.join(dir,'current','document.dvi')));
      }
    }
  } finally {
    fs.rmSync(temp, {recursive:true, force:true});
  }
});

test('classic DVI rejects incompatible profiles and keeps ordinary output separate', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const project = {entry:'main.tex', files:{'main.tex':'A\\end'}, fontProfile:'computer-modern', latexEngine:'latex'};
  const regular = await BarenWASI.compileProject(module, project);
  assert.ok(regular.document && regular.auxiliary);
  assert.equal(regular.dvi, undefined);
  await assert.rejects(BarenWASI.classicDVI(module, {...project, latexEngine:'pdflatex'}), /DVI output requires/);
  await assert.rejects(BarenWASI.classicDVI(module, {...project, fontProfile:'bundled'}), /DVI output requires/);
  await assert.rejects(BarenWASI.classicDVI(module, {...project, latexEngine:'platex', engineProfile:'uptex'}));
  await assert.rejects(BarenWASI.classicDVI(module, project, {outputBytes:8}), /output exceeded its limit/);
});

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


test('diagnostic replay independently fails and cannot produce a document', { skip: !wasmPath }, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  function replay(source, missing = []) {
    const project = {entry:'main.tex', files:{'main.tex':source}, origins:{'main.tex':'main.tex'}};
    return BarenWASI.compileProject(module, {replayStop:{project, found:['main.tex'], missing}});
  }
  await assert.rejects(replay('\\missingControl'), /main.tex:1:1: Unsupported control sequence \\missingControl/);
  await assert.rejects(replay('\\missingControl', ['extra.tex']), /input lookups differ/);
  await assert.rejects(replay('Hello'), /requires a stopped compilation/);
  if (process.env.BAREN_NATIVE_CLI) {
    const {spawnSync} = require('node:child_process');
    const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'baren-stop-'));
    try {
      const tree = path.join(tmp, 'dist');
      const pkg = path.join(tree, 'tex/latex/fixture');
      fs.mkdirSync(pkg, {recursive:true});
      fs.writeFileSync(path.join(pkg, 'shared.tex'), 'Example');
      const entry = path.join(tmp, 'main.tex');
      const body = '\\InputIfFileExists{shared.tex}{}{}\\InputIfFileExists{./shared.tex}{\\wrong}{\\expectedStop}';
      fs.writeFileSync(entry, Buffer.concat([Buffer.from([37,255,10]), Buffer.from(body)]));
      function capture(...extra) {
        const run = spawnSync(process.env.BAREN_NATIVE_CLI, ['project',entry,'--texmf',tree,'--replay-stop',...extra], {encoding:'utf8'});
        assert.equal(run.status, 1, run.stderr);
        return run;
      }
      const failure = capture();
      assert.match(failure.stderr, /expectedStop/);
      const packet = JSON.parse(failure.stdout);
      assert.deepEqual(packet.replayStop.project.distributionFiles, ['shared.tex']);
      assert.ok(packet.replayStop.project.byteFiles['main.tex']);
      assert.ok(packet.replayStop.missing.includes('./shared.tex'));
      const file = path.join(tmp,'stop.json');
      fs.writeFileSync(file, failure.stdout);
      const wasm = spawnSync(process.execPath, [path.resolve(__dirname,'../Tools/run_wasm.cjs'),'--full',file,wasmPath], {encoding:'utf8'});
      assert.equal(wasm.status, 1);
      assert.equal(wasm.stdout, '');
      assert.equal(wasm.stderr, failure.stderr.replace(/^baren:/, 'baren-wasm:'));
      assert.equal(capture('--replay-stop').stdout, '');
      fs.writeFileSync(entry, 'Hello');
      assert.equal(capture().stdout, '');
    } finally {
      fs.rmSync(tmp, {recursive:true});
    }
  }
});

test('a pinned job date fixes only the real-time clock', () => {
  const {calls,view} = harness('', {realtimeMilliseconds: 1735689600000});
  assert.equal(calls.clock_time_get(0, 0n, 8), 0);
  assert.equal(view.getBigUint64(8,true), 1735689600000000000n);
});
