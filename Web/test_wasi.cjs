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

test('Swift WASM starts with at most 16 MiB of linear memory',
     {skip: !wasmPath}, async () => {
  // Budget for the linked data and stack in Tools/build_wasm.sh (Swift 6.4.3).
  // Importing full Foundation in a layout file also links the ICU data on WASI.
  const host = BarenWASI.createHost('');
  const {instance} = await WebAssembly.instantiate(fs.readFileSync(wasmPath),
    {wasi_snapshot_preview1: host.calls});
  const initial = instance.exports.memory.buffer.byteLength;
  assert.ok(initial <= 16 * 1024 * 1024, 'WASM starts at ' + initial + ' bytes');
});

// Exercise the editor's event handlers with an optional worker stand-in.
function studioUI(overrides = {}) {
  const vm = require('node:vm');
  const element = id => ({id, dataset:{}, children:[], addEventListener(){}, setAttribute(){},
    append(){}, add(){}, replaceChildren(){}, querySelectorAll(){return [];}});
  const html = fs.readFileSync(path.join(__dirname, 'editor.html'), 'utf8');
  const ui = Object.fromEntries(Array.from(html.matchAll(/\bid="([^"]+)"/g), ([,id]) => [id,element(id)]));
  ui.assets.textContent = JSON.stringify({
    reference:{'main.tex':'A'}, swift:{'main.tex':'A'}, proofs:{A:{pages:[{runs:[]}]}},
    readerDefaults:{paperWidthMM:210,paperHeightMM:297,marginsMM:{top:10,right:10,bottom:10,left:10}}
  });
  const document = {getElementById:id=>ui[id], querySelectorAll:()=>Object.values(ui),
    createElement:element, addEventListener(){}};
  const window = {BarenRenderer:{draw(){}}, addEventListener(){}};
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, 'app.js'),'utf8'), {
    document, window, location:{hash:'',protocol:'file:'}, URL:{createObjectURL:()=>''},
    Option:class {}, Blob, TextEncoder, TextDecoder, atob, btoa, ...overrides
  });
  ui['mode-swift'].onclick();
  return ui;
}

test('Studio only exports a current, resolved build and ignores cancelled replies', async () => {
  let worker;
  class Worker {
    constructor() { worker = this; }
    postMessage() {}
    terminate() { this.terminated = true; }
  }
  const ui = studioUI({
    Worker, setTimeout, clearTimeout, performance,
    WebAssembly:{compile:async () => ({}), Module:{exports:()=>[{name:'_start',kind:'function'}]}}
  });
  async function load() {
    ui.module.files = [new Blob(['test'])];
    await ui.module.onchange();
    assert.equal(ui.compile.disabled,false);
  }
  const result = (auxiliary,links) => ({data:{ok:true,auxiliary,
    document:{producer:'baren-swift',pages:[{runs:[]}],dviHyperrefLinks:links}}});
  const ready = {files:{'main.aux':'data'},status:'stable',passes:2,unresolved:[]};
  function check(enabled) {
    assert.equal(ui.save.disabled,!enabled);
    assert.equal(ui.print.disabled,!enabled);
    assert.equal(ui.aux.disabled,!enabled);
    assert.equal(ui.pages.dataset.printable,String(enabled));
    assert.equal(ui.export.disabled,false);
  }
  await load();
  await ui.compile.onclick();
  await worker.onmessage(result(ready));
  check(true);
  let complete;
  ui.module.files = [{name:'slow.wasm',size:1,arrayBuffer:()=>new Promise(resolve=>{ complete=resolve; })}];
  const slow = ui.module.onchange();
  assert.equal(ui.compile.disabled,true);
  check(false);
  ui.module.files = [{name:'chosen.wasm',size:1,arrayBuffer:async()=>new ArrayBuffer(1)}];
  await ui.module.onchange();
  complete(new ArrayBuffer(1));
  await slow;
  assert.match(ui.engine.textContent,/chosen[.]wasm/);
  assert.equal(ui.compile.disabled,false);
  check(false);
  await ui.compile.onclick();
  await worker.onmessage(result(ready));
  check(true);
  ui.module.files = [{name:'unreadable.wasm',size:1,arrayBuffer:async()=>{throw Error('Cannot read file');}}];
  await ui.module.onchange();
  assert.match(ui.status.textContent,/Cannot read file/);
  assert.equal(ui.compile.disabled,true);
  check(false);
  await load();
  await ui.compile.onclick();
  const pending = worker;
  ui.module.files = [{size:128*1048576+1,arrayBuffer:()=>assert.fail('read oversized module')}];
  await ui.module.onchange();
  assert.equal(pending.terminated,true);
  assert.match(ui.status.textContent,/128 MiB/);
  assert.equal(ui.compile.disabled,true);
  check(false);
  await load();
  for (const aux of [undefined, {...ready,status:'future'}, {...ready,status:'cycle'},
                     {...ready,status:'passLimit'}, {...ready,unresolved:['a']}]) {
    await ui.compile.onclick();
    await worker.onmessage(result(aux));
    check(false);
    assert.match(ui.status.textContent,/Preview only/);
  }
  await ui.compile.onclick();
  await worker.onmessage(result(ready,[{unresolved:true}]));
  check(false);
  await ui.compile.onclick();
  await worker.onmessage(result({...ready,status:'singlePass',passes:1}));
  check(true);
  await ui.compile.onclick();
  check(false);
  const late = worker;
  ui.source.value = 'a newer edit';
  ui.source.oninput();
  assert.equal(late.terminated,true);
  await late.onmessage(result(ready));
  check(false);
  await ui.compile.onclick();
  await worker.onmessage(result(ready));
  check(true);
  await ui.compile.onclick();
  ui.cancel.onclick();
  await worker.onmessage(result(ready));
  check(false);
  await ui.compile.onclick();
  const editing = worker;
  ui.readerEnabled.checked = true;
  for (const id of ['Width','Height','Top','Right','Bottom','Left','Scale']) {
    const field = ui['reader'+id];
    field.valueAsNumber = Number(field.value);
  }
  ui.readerLeft.valueAsNumber = 12.5;
  ui.readerPanel.oninput();
  assert.equal(editing.terminated,true);
  await editing.onmessage(result(ready));
  check(false);
  await ui.compile.onclick();
  const old = worker;
  await load();
  assert.equal(old.terminated,true);
  await old.onmessage(result(ready));
  check(false);
  await ui.compile.onclick();
  const wrong = result(ready);
  wrong.data.document.producer = 'reference-dvi';
  await worker.onmessage(wrong);
  assert.match(ui.status.textContent,/unexpected producer/);
  check(false);
  ui['mode-proof'].onclick();
  assert.equal(ui.print.disabled,false);
  ui['mode-swift'].onclick();
  check(false);
});

test('Studio accepts a local DVI alone and reports any supplied reference problems', async () => {
  let reply;
  const ui = studioUI({
    location:{protocol:'http:',hostname:'localhost',hash:''},
    fetch:async url=>({ok:true,json:async()=>url==='/api/capabilities' ? {reference:true} : reply}),
    AbortController, performance, setTimeout, clearTimeout
  });
  await new Promise(setImmediate);
  ui['mode-local'].onclick();
  assert.equal(ui.compile.disabled,false);
  const document = {producer:'reference-dvi',pages:[{runs:[]}]};
  async function render(extra) {
    reply = {ok:true,document,...extra};
    await ui.compile.onclick();
    await new Promise(setImmediate);
  }
  await render({});
  assert.equal(ui.print.disabled,false);
  await render({auxiliary:{status:'stable',passes:2,unresolved:['missing']}});
  assert.match(ui.status.textContent,/Unresolved references: missing/);
  assert.equal(ui.save.disabled,true);
  await render({auxiliary:{status:'unknown',passes:1,unresolved:[]}});
  assert.equal(ui.print.disabled,true);
  for (const missing of [{dviHyperrefLinks:[{unresolved:true}]}, {pdfOutlines:[{unresolved:true},{}]},
                         {pages:[{runs:[],pdfLinks:[{},{unresolved:true}]}]},
                         {pages:[{runs:[{link:'#a',unresolvedLink:true},{link:'#a',unresolvedLink:true}]}]}]) {
    await render({document:{...document,...missing}});
    assert.match(ui.status.textContent,/ 1 link\(s\) have no named destination/);
    assert.equal(ui.print.disabled,true);
    await render({});
    assert.equal(ui.print.disabled,false);
  }
  await render({});
  assert.equal(ui.print.disabled,false);
  const pending = ui.compile.onclick();
  ui.source.value = 'Changed while waiting';
  ui.source.oninput();
  await pending;
  await new Promise(setImmediate);
  assert.equal(ui.print.disabled,true);
});

test('Studio keeps the most recently chosen project if files finish in either order', async () => {
  for (const first of [0,1]) {
    const ui = studioUI();
    const pending = [], finish = [];
    for (let i=0; i<2; ++i) {
      ui.import.files = [{size:8,text:()=>new Promise(resolve=>{finish[i]=resolve;})}];
      pending.push(ui.import.onchange());
    }
    for (const i of [first,1-first]) {
      finish[i](JSON.stringify({entry:'main.tex',files:{'main.tex':'project '+i}}));
      await pending[i];
    }
    assert.equal(ui.source.value,'project 1');
    assert.equal(ui.statusbox.dataset.error,'false');
  }
});

test('Studio ignores a stale file error after a project change or edit', async () => {
  for (const change of ['project','edit']) {
    const ui = studioUI();
    let fail;
    ui.import.files = [{size:8,text:()=>new Promise((_,reject)=>{fail=reject;})}];
    const pending = ui.import.onchange();
    if (change==='project') {
      ui.import.files = [new Blob([JSON.stringify({entry:'main.tex',files:{'main.tex':'new'}})])];
      await ui.import.onchange();
    } else {
      ui.source.value = 'new';
      ui.source.oninput();
    }
    const current = ui.status.textContent;
    fail(Error('Cannot read the previous project'));
    await pending;
    assert.equal(ui.status.textContent,current);
    assert.equal(ui.statusbox.dataset.error,'false');
    assert.equal(ui.source.value,'new');
  }
});

test('Studio reports the current read error and keeps an empty selection inert', async () => {
  const ui = studioUI();
  let release;
  ui.import.files = [{size:8,text:()=>new Promise(resolve=>{release=resolve;})}];
  const pending = ui.import.onchange();
  ui.import.files = [];
  await ui.import.onchange();
  release(JSON.stringify({entry:'main.tex',files:{'main.tex':'pending'}}));
  await pending;
  assert.equal(ui.source.value,'pending');
  ui.import.files = [{size:8,text:async()=>{throw Error('Current project failed');}}];
  await ui.import.onchange();
  assert.match(ui.status.textContent,/Current project failed/);
  assert.equal(ui.statusbox.dataset.error,'true');
  assert.equal(ui.source.value,'pending');
});

test('A project selection takes precedence over a pending source addition', async () => {
  const ui = studioUI();
  let loaded, added;
  ui.open.files = [{name:'extra.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{added=resolve;})}];
  const pending = ui.open.onchange();
  ui.import.files = [{size:8,text:()=>new Promise(resolve=>{loaded=resolve;})}];
  const project = ui.import.onchange();
  added(new Uint8Array([66]).buffer);
  await pending;
  loaded(JSON.stringify({entry:'main.tex',files:{'main.tex':'selected'}}));
  await project;
  assert.equal(ui.source.value,'selected');
  assert.equal(ui.statusbox.dataset.error,'false');
});

test('Studio keeps an earlier project out after the latest selection fails', async () => {
  const ui = studioUI();
  let complete;
  ui.import.files = [{size:8,text:()=>new Promise(resolve=>{complete=resolve;})}];
  const earlier = ui.import.onchange();
  ui.import.files = [{size:8,text:async()=>{throw Error('Latest read failed');}}];
  await ui.import.onchange();
  complete(JSON.stringify({entry:'main.tex',files:{'main.tex':'stale'}}));
  await earlier;
  assert.equal(ui.source.value,'A');
  assert.match(ui.status.textContent,/Latest read failed/);
  assert.equal(ui.statusbox.dataset.error,'true');
});

test('Studio checks the current mode and Wasm selection when a project read settles', async () => {
  for (const action of ['switch','return','reload']) for (const success of [true,false]) {
    const ui = studioUI({
      WebAssembly:{compile:async()=>({}),Module:{exports:()=>[{name:'_start',kind:'function'}]}}
    });
    let complete, fail;
    ui.import.files = [{size:8,text:()=>new Promise((resolve,reject)=>{complete=resolve;fail=reject;})}];
    const pending = ui.import.onchange();
    if (action==='reload') {
      ui.module.files = [new Blob(['replacement'])];
      await ui.module.onchange();
    } else {
      ui['mode-local'].onclick();
      if (action==='return') ui['mode-swift'].onclick();
    }
    const status = ui.status.textContent;
    if (success) complete(JSON.stringify({entry:'main.tex',files:{'main.tex':'loaded'}}));
    else fail(Error('Could not read'));
    await pending;
    if (action==='return') {
      assert.equal(ui.source.value,success?'loaded':'A');
      assert.equal(ui.statusbox.dataset.error,String(!success));
      if (!success) assert.match(ui.status.textContent,/Could not read/);
    } else {
      assert.equal(ui.source.value,'A');
      assert.equal(ui.status.textContent,status);
      if (action==='switch') {
        ui['mode-swift'].onclick();
        assert.equal(ui.source.value,'A');
        assert.equal(ui.statusbox.dataset.error,'false');
      }
    }
  }
});

test('Studio keeps UTF-8 additions editable and reports the latest addition error', async () => {
  const ui = studioUI();
  let first, second;
  ui.open.files = [{name:'a.tex',size:3,arrayBuffer:()=>new Promise(resolve=>{first=resolve;})}];
  const earlier = ui.open.onchange();
  ui.open.files = [{name:'b.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{second=resolve;})},
                   {name:'bad.exe',size:1}];
  const later = ui.open.onchange();
  first(new TextEncoder().encode('あ').buffer);
  await earlier;
  assert.equal(ui.source.value,'あ');
  assert.equal(ui.source.readOnly,false);
  second(new Uint8Array([66]).buffer);
  await later;
  assert.equal(ui.source.value,'あ');
  assert.equal(ui.statusbox.dataset.error,'true');
  assert.match(ui.status.textContent,/Select a TeX source/);
});

test('Studio drops obsolete file addition errors', async () => {
  for (const action of ['project','edit','addition']) {
    const ui = studioUI();
    let fail;
    ui.open.files = [{name:'a.tex',size:1,arrayBuffer:()=>new Promise((_,reject)=>{fail=reject;})}];
    const earlier = ui.open.onchange();
    if (action==='project') {
      ui.import.files = [new Blob([JSON.stringify({entry:'main.tex',files:{'main.tex':'new'}})])];
      await ui.import.onchange();
    } else if (action==='edit') {
      ui.source.value = 'new';
      ui.source.oninput();
    } else {
      ui.open.files = [{name:'b.tex',size:3,arrayBuffer:async()=>new TextEncoder().encode('new').buffer}];
      await ui.open.onchange();
    }
    const status = ui.status.textContent;
    fail(Error('Previous file failed'));
    await earlier;
    assert.equal(ui.source.value,'new');
    assert.equal(ui.status.textContent,status);
    assert.equal(ui.statusbox.dataset.error,'false');
  }
});

test('Studio preserves a fast addition error until an edit and ignores failures after an edit', async () => {
  for (const action of ['first','edit']) {
    const ui = studioUI();
    let finish, fail;
    ui.open.files = [{name:'first.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{finish=resolve;})}];
    const earlier = ui.open.onchange();
    ui.open.files = action==='first' ? [{name:'bad.exe',size:1}] :
      [{name:'second.tex',size:1,arrayBuffer:()=>new Promise((_,reject)=>{fail=reject;})}];
    const later = ui.open.onchange();
    if (action==='first') {
      await later;
      assert.match(ui.status.textContent,/Select a TeX source/);
    }
    finish(new Uint8Array([66]).buffer);
    await earlier;
    assert.equal(ui.source.value,'B');
    if (action==='first') {
      assert.equal(ui.statusbox.dataset.error,'true');
      assert.match(ui.status.textContent,/Select a TeX source/);
    }
    ui.source.value = 'edited';
    ui.source.oninput();
    if (action==='edit') {
      fail(Error('No longer current'));
      await later;
    }
    assert.equal(ui.statusbox.dataset.error,'false');
    assert.equal(ui.source.value,'edited');
  }
});

test('Studio reads an addition in its original mode and checks the destination at completion', async () => {
  for (const action of ['switch','return','reload']) {
    const ui = studioUI({
      WebAssembly:{compile:async()=>({}),Module:{exports:()=>[{name:'_start',kind:'function'}]}}
    });
    let first, last;
    ui.open.files = [{name:'raw.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{first=resolve;})},
                     {name:'last.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{last=resolve;})}];
    const pending = ui.open.onchange();
    if (action==='reload') {
      ui.module.files = [new Blob(['replacement'])];
      await ui.module.onchange();
    } else ui['mode-local'].onclick();
    first(new Uint8Array([255]).buffer);
    await new Promise(resolve=>setImmediate(resolve));
    assert.equal(typeof last,'function');
    if (action==='return') ui['mode-swift'].onclick();
    last(new Uint8Array([67]).buffer);
    await pending;
    if (action==='switch') ui['mode-swift'].onclick();
    assert.equal(ui.source.value,action==='return'?'\xff':'A');
    assert.equal(ui.source.readOnly,action==='return');
    assert.equal(ui.statusbox.dataset.error,'false');
  }
});

test('Studio keeps the first committed change when adding a file after choosing a project', async () => {
  for (const addFirst of [true,false]) {
    const ui = studioUI();
    let load, add;
    ui.import.files = [{size:8,text:()=>new Promise(resolve=>{load=resolve;})}];
    const project = ui.import.onchange();
    ui.open.files = [{name:'new.tex',size:1,arrayBuffer:()=>new Promise(resolve=>{add=resolve;})}];
    const addition = ui.open.onchange();
    const finishProject = () => { load(JSON.stringify({entry:'main.tex',files:{'main.tex':'new'}})); return project; };
    const finishAddition = () => { add(new Uint8Array([66]).buffer); return addition; };
    if (addFirst) { await finishAddition(); await finishProject(); }
    else { await finishProject(); await finishAddition(); }
    assert.equal(ui.source.value,addFirst?'B':'new');
    assert.equal(ui.statusbox.dataset.error,'false');
  }
});

function projectImporter() {
  const ui = studioUI();
  return async project => {
    ui.statusbox.dataset.error = 'pending';
    ui.import.files = [new Blob([JSON.stringify(project)])];
    await ui.import.onchange();
    if (ui.statusbox.dataset.error === 'true') throw new Error(ui.status.textContent);
    assert.equal(ui.statusbox.dataset.error,'false');
    assert.equal(ui.source.value,project.files[project.entry]);
  };
}

function projectWithText(text) {
  return {entry:'main.tex', files:{'main.tex':'A\\end','chapter.tex':text}};
}

test('Studio imports current and legacy projects without downgrading another operation', async () => {
  const read = projectImporter();
  const p = projectWithText('A');
  await read(p);
  await read({...p, operation:null});
  await read({...p, protocolVersion:1, operation:'compileProject'});
  for (const protocolVersion of [0, 2, '1', null, true]) {
    await assert.rejects(read({...p, protocolVersion}), /protocol version/);
    await assert.rejects(BarenWASI.compileProject(null, {...p, protocolVersion}), /protocol version/);
  }
  for (const operation of ['classicDVI', 'inspectExpansion', 'future', '']) {
    await assert.rejects(read({...p, operation}), /not an editable/);
  }
  await assert.rejects(read({...p, replayStop:{}}), /Diagnostic replay/);
  for (const method of ['compileProject','classicDVI','inspectExpansion']) {
    const request = selector => BarenWASI[method](null,{...p,operation:selector});
    for (const invalid of ['future','',0,false,{},[],method==='classicDVI'?'inspectExpansion':'classicDVI']) {
      await assert.rejects(request(invalid),/Unsupported Baren operation/);
    }
    await assert.rejects(BarenWASI[method](null,{...p,replayStop:{},operation:method}),/Diagnostic replay/);
    await assert.rejects(BarenWASI[method](null,{...p,protocolVersion:2}),/protocol version/);
  }
});

test('Studio passes installed locale data to Wasm and keeps explicit project files local', async () => {
  const name = 'locale-example.ini';
  const data = 'key = text\n';
  const html = fs.readFileSync(path.join(__dirname,'editor.html'),'utf8');
  const accept = html.match(/<input[^>]*id="open"[^>]*accept="([^"]+)"/)[1].split(',');
  for (const installed of [true,false]) {
    let request;
    class Worker {
      postMessage({project}) { request = project; }
      terminate() {}
    }
    const ui = studioUI({Worker, setTimeout, clearTimeout, performance,
      WebAssembly:{compile:async()=>({}),Module:{exports:()=>[{name:'_start',kind:'function'}]}}
    });
    ui.module.files = [new Blob(['module'])];
    await ui.module.onchange();
    const origin = 'texmf-dist/tex/generic/toolkit/locale/en/' + name;
    if (installed) {
      const project = {protocolVersion:1, entry:'main.tex', files:{'main.tex':'A',[name]:data},
        origins:{[name]:origin},distributionFiles:[name]};
      ui.import.files = [new Blob([JSON.stringify(project)])];
      await ui.import.onchange();
    } else {
      const bytes = new TextEncoder().encode(data);
      ui.open.files = [{name,size:bytes.length,arrayBuffer:async()=>bytes.buffer}];
      await ui.open.onchange();
    }
    assert.equal(ui.statusbox.dataset.error,'false',ui.status.textContent);
    assert.ok(accept.includes('.ini'));
    await ui.compile.onclick();
    try {
      assert.equal(request.files[name],data);
      assert.equal(request.origins?.[name],installed ? origin : undefined);
      assert.deepEqual(Array.from(request.distributionFiles || []),installed ? [name] : []);
    } finally { ui.cancel.onclick(); }
  }
  const read = projectImporter();
  await assert.rejects(read({entry:name,files:{[name]:data}}),/entry file/);
  for (const key of ['../'+name,name+'.bak',name+'.exe','dir//'+name]) {
    await assert.rejects(read({entry:'main.tex',files:{'main.tex':'A',[key]:data}}),/Invalid source/);
  }
  await assert.rejects(read({entry:'main.tex',files:{'main.tex':'A',[name]:'x'.repeat(1048577)}}),/1 MiB/);
});

test('Studio submits captured locale data to Local reference mode', async () => {
  const name = 'locale-example.ini';
  const origin = 'texmf-dist/tex/generic/toolkit/locale/en/' + name;
  const project = {entry:'main.tex',files:{'main.tex':'A',[name]:'key = text\n'},
    origins:{[name]:origin},distributionFiles:[name]};
  let request;
  const ui = studioUI({
    location:{protocol:'http:',hostname:'localhost',hash:''},
    fetch:async (url, options)=>{
      if (url === '/api/capabilities') return {ok:true,json:async()=>({reference:true})};
      assert.equal(url,'/api/reference');
      request = JSON.parse(options.body);
      return {ok:true,json:async()=>({ok:true,document:{producer:'reference-dvi',pages:[{runs:[]}]}})};
    },
    AbortController, performance, setTimeout, clearTimeout
  });
  await new Promise(setImmediate);
  ui['mode-local'].onclick();
  ui.import.files = [new Blob([JSON.stringify(project)])];
  await ui.import.onchange();
  await ui.compile.onclick();
  assert.deepEqual(request,project);
});

test('versioned host helpers accept their own selectors with an omitted replay', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const p = {entry:'main.tex', files:{'main.tex':'\\hbox{ABC}\\end'},
             fontProfile:'computer-modern', latexEngine:'latex', protocolVersion:1, replayStop:undefined};
  const compiled = await BarenWASI.compileProject(module,{...p,operation:'compileProject'});
  assert.equal(compiled.document.pages.length,1);
  const dvi = await BarenWASI.classicDVI(module,{...p,operation:'classicDVI'});
  assert.deepEqual([...dvi.subarray(0,2)],[247,2]);
  const report = await BarenWASI.inspectExpansion(module,{...p,operation:'inspectExpansion'});
  assert.ok(report);
  await assert.rejects(BarenWASI.classicDVI(module,{...p,replayStop:null}),/Diagnostic replay/);
});

test('the extended offline catalog keeps the built-in article identity separate', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const catalog = JSON.parse(fs.readFileSync(path.resolve(__dirname,'../Tools/tex-package-catalog.json'),'utf8'));
  assert.deepEqual(await BarenWASI.listPackages(module,{catalog}),catalog);
  const lookup = async name => (await BarenWASI.lookupPackage(module,{path:name,catalog})).candidates;
  const [original] = (await BarenWASI.lookupPackage(module,{path:'article.cls'})).candidates;
  const [article] = await lookup('article.cls');
  assert.equal(article.fileSHA256,original.fileSHA256);
  assert.notDeepEqual(article.id,original.id);
  assert.deepEqual((await lookup('report.cls')).map(x => x.id),[article.id]);
  assert.deepEqual((await lookup('amsmath.sty')).map(x => x.id.package),['amsmath']);
  assert.deepEqual(await lookup('./size10.clo'),[]);
});

test('partial releases retain project members without advertising them as available', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const index = JSON.parse(fs.readFileSync(path.resolve(__dirname,'../Tools/texlive-academic-2024.json'),'utf8'));
  const hyperref = index.releases.find(r => r.id.package === 'hyperref');
  const catalog = {formatVersion:2,releases:[hyperref]};
  assert.deepEqual(await BarenWASI.listPackages(module,{catalog}),catalog);
  const lookup = async path => (await BarenWASI.lookupPackage(module,{catalog,path})).candidates;
  assert.deepEqual(await lookup('hyperref.sty'),[]);
  assert.deepEqual((await lookup('nameref.sty')).map(c => c.id),[hyperref.id]);
  const other = {id:{...hyperref.id,package:'other'},dependencies:[],
                 files:[{path:'hyperref.sty',sha256:'a'.repeat(64)}]};
  const collision = await BarenWASI.lookupPackage(module,{path:'hyperref.sty',
    catalog:{formatVersion:2,releases:[hyperref,other]}});
  assert.equal(collision.ambiguous,true);
  assert.deepEqual(collision.candidates.map(c => c.id),[other.id]);
  for (const formatVersion of [1,3]) {
    await assert.rejects(BarenWASI.listPackages(module,{catalog:{...catalog,formatVersion}}),/catalog version/);
  }
});

test('raw WASI request dispatch refuses unsupported operations before compiling', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const p = projectWithText('A');
  async function raw(input) {
    const host = BarenWASI.createHost(JSON.stringify(input));
    const exit = new Error('WASI normal exit');
    const calls = {...host.calls, proc_exit(code) { assert.equal(code,0); throw exit; }};
    const w = await WebAssembly.instantiate(module,{wasi_snapshot_preview1:calls});
    host.attach(w.exports.memory);
    try { w.exports._start(); } catch (err) { if (err !== exit) throw err; }
    const result = JSON.parse(host.readOutput(1));
    if (process.env.BAREN_NATIVE_WASM) {
      const native = require('node:child_process').spawnSync(process.env.BAREN_NATIVE_WASM, [],
        {input:JSON.stringify(input),encoding:'utf8'});
      assert.equal(native.status,0,native.stderr);
      assert.deepEqual(result,JSON.parse(native.stdout));
    }
    return result;
  }
  const request = source => ({entry:'main.tex', files:{'main.tex':source}, includeMissingInput:true});
  for (const [source,missing] of [
    ['\\documentclass{article}', {path:'article.cls',projectOnly:false}],
    ['\\input{./chapter}', {path:'chapter.tex',projectOnly:true}],
    ['\\input{../private}', undefined],
    ['\\IfFileExists{other.sty}{A}{\\badmacro}', undefined],
    ['\\errmessage{Cannot read input: article.cls}', undefined]
  ]) {
    const input = request(source);
    const response = await raw(input);
    assert.equal(response.ok,false);
    assert.deepEqual(response.missingInput,missing);
    const legacy = await raw({...input,includeMissingInput:false});
    assert.deepEqual(legacy,{ok:false,error:response.error});
    await assert.rejects(BarenWASI.compileProject(module,input), error => {
      assert.equal(error.message,response.error);
      assert.deepEqual(error.missingInput,missing);
      return true;
    });
  }
  const root = await raw({entry:'root.tex',files:{},includeMissingInput:true});
  assert.equal(root.ok,false);
  assert.equal(root.missingInput,undefined);
  if (process.env.BAREN_NATIVE_CLI) {
    const {spawnSync} = require('node:child_process');
    const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'baren-input-'));
    try {
      const file = path.join(dir,'main.tex');
      const run = (...args) => spawnSync(process.env.BAREN_NATIVE_CLI, ['check',file,...args], {encoding:'utf8'});
      for (const source of ['\\documentclass{article}','\\input{./chapter}','\\errmessage{Cannot read input: article.cls}']) {
        fs.writeFileSync(file,source);
        const report = run('--diagnostic-json');
        assert.equal(report.status,1);
        assert.equal(report.stdout,'');
        const info = JSON.parse(report.stderr);
        assert.deepEqual(info,await raw(request(source)));
        const legacy = run();
        assert.equal(legacy.status,1);
        assert.equal(legacy.stderr,'baren: ' + info.error + '\n');
      }
    } finally { fs.rmSync(dir,{recursive:true,force:true}); }
  }
  const lookup = {operation:'lookupPackage',path:'article.cls'};
  const standard = await raw(lookup);
  assert.equal(standard.ok,true);
  const info = standard.packageLookup;
  assert.equal(info.candidates.length,1);
  assert.equal(info.candidates[0].id.version,'2024-06-29-v1.4n');
  assert.equal(info.candidates[0].fileSHA256,'44171ebeb4bbfd734a0fff29351073a0b51ed7407cd09dbd7a4530c669d3f833');
  assert.deepEqual(await BarenWASI.lookupPackage(module,{path:lookup.path}),info);
  for (const name of ['./article.cls','folder/article.cls','unknown.sty']) {
    const reply = await raw({...lookup,path:name});
    assert.deepEqual(reply.packageLookup,{path:name.replace(/^\.\//,''),projectOnly:name.startsWith('./'),
      ambiguous:false,candidates:[]});
  }
  const edition = (pkg,version) => ({id:{package:pkg,version,origin:'installed',location:'test'},
    files:[{path:'paper.cls',sha256:'a'.repeat(64)}],dependencies:[]});
  const catalog = {formatVersion:1,releases:[edition('classes','2'),edition('classes','1'),edition('other','1')]};
  const other = {...lookup,path:'paper.cls',catalog};
  const alternatives = (await raw(other)).packageLookup;
  assert.equal(alternatives.ambiguous,true);
  assert.deepEqual(alternatives.candidates.map(x => x.id.version),['1','2','1']);
  assert.deepEqual(await BarenWASI.lookupPackage(module,other),alternatives);
  const list = {operation:'listPackages'};
  const bundled = (await raw(list)).packageInventory;
  assert.equal(bundled.formatVersion,1);
  const classes = bundled.releases.find(r => r.id.package === 'latex-classes');
  assert.deepEqual(classes.id,info.candidates[0].id);
  assert.deepEqual(classes.files.map(f => f.path),['article.cls','size10.clo','size11.clo','size12.clo']);
  assert.equal(classes.files[0].sha256,info.candidates[0].fileSHA256);
  assert.deepEqual(await BarenWASI.listPackages(module),bundled);
  const inventory = await BarenWASI.listPackages(module,{catalog});
  assert.deepEqual(inventory,{formatVersion:1,releases:[catalog.releases[1],catalog.releases[0],catalog.releases[2]]});
  assert.deepEqual(await BarenWASI.lookupPackage(module,{...other,catalog:inventory}),alternatives);
  assert.deepEqual(await BarenWASI.listPackages(module,{catalog:{formatVersion:1,releases:[]}}),
                   {formatVersion:1,releases:[]});
  for (const bad of [{path:'article.cls'},{path:null},{catalog:null},{catalog:{...catalog,formatVersion:2}},
                     {entry:'main.tex'},{files:{}},{byteFiles:{}},{protocolVersion:2},{replayStop:null}]) {
    const reply = await raw({...list,...bad});
    assert.equal(reply.ok,false);
    assert.equal(reply.packageInventory,undefined);
    assert.equal(reply.document,undefined);
  }
  await assert.rejects(BarenWASI.listPackages(module,lookup),/Unsupported Baren operation/);
  await assert.rejects(BarenWASI.listPackages(module,{files:{}}),/cannot include project files/);
  for (const bad of [{path:'../article.cls'},{catalog:null},{catalog:{...catalog,formatVersion:2}},
                     {entry:'main.tex'},{files:{}},{byteFiles:{}},{protocolVersion:2}]) {
    const reply = await raw({...lookup,...bad});
    assert.equal(reply.ok,false);
    assert.equal(reply.packageLookup,undefined);
  }
  await assert.rejects(BarenWASI.lookupPackage(module,{...lookup,files:{}}),/cannot include project files/);
  if (process.env.BAREN_NATIVE_CLI) {
    const {spawnSync} = require('node:child_process');
    const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'baren-catalog-'));
    try {
      const file = path.join(dir,'catalog.json');
      const run = (...args) => spawnSync(process.env.BAREN_NATIVE_CLI,['lookup-package',...args],{encoding:'utf8'});
      fs.writeFileSync(file,JSON.stringify(catalog));
      const listCLI = (...args) => spawnSync(process.env.BAREN_NATIVE_CLI,['list-packages',...args],{encoding:'utf8'});
      assert.deepEqual(JSON.parse(listCLI().stdout),bundled);
      assert.deepEqual(JSON.parse(listCLI('--catalog',file).stdout),inventory);
      assert.equal(listCLI('paper.cls').status,1);
      assert.equal(listCLI('--catalog').status,1);
      assert.deepEqual(JSON.parse(run(lookup.path).stdout),info);
      assert.deepEqual(JSON.parse(run('paper.cls','--catalog',file).stdout),alternatives);
      fs.writeFileSync(file,JSON.stringify({...catalog,formatVersion:2}));
      assert.equal(run('paper.cls','--catalog',file).status,1);
      assert.equal(listCLI('--catalog',file).status,1);
    } finally { fs.rmSync(dir,{recursive:true,force:true}); }
  }
  const first = await raw(p);
  assert.equal(first.ok,true);
  assert.equal(first.document.version,1);
  assert.equal(first.document.units,'sp');
  assert.deepEqual(await raw({...p,operation:'compileProject',protocolVersion:1}),first);
  assert.deepEqual(await raw({...p,operation:null}),first);
  assert.deepEqual(await raw({...p,protocolVersion:1,extraField:true}),first);
  const dvi = await raw({protocolVersion:1,entry:'main.tex',files:{'main.tex':'\\hbox{ABC}\\end'},
                         fontProfile:'computer-modern',latexEngine:'latex',operation:'classicDVI'});
  assert.equal(dvi.ok,true);
  assert.deepEqual([...Buffer.from(dvi.dvi,'base64').subarray(0,2)],[247,2]);
  assert.equal(dvi.document,undefined);
  const expansion = await raw({...p,protocolVersion:1,operation:'inspectExpansion'});
  assert.equal(expansion.ok,true);
  assert.ok(expansion.inspection);
  assert.equal(expansion.document,undefined);
  const project = {entry:'main.tex',files:{'main.tex':'\\missingControl'},origins:{'main.tex':'main.tex'}};
  const stop = await raw({protocolVersion:1,replayStop:{project,found:['main.tex'],missing:[]}});
  assert.equal(stop.ok,false);
  assert.match(stop.error,/Unsupported control sequence \\missingControl/);
  assert.equal(stop.document,undefined);
  for(const [fields,expected] of [
    [{operation:'compileProjcet'},/Unsupported Baren operation/],
    [{operation:''},/Unsupported Baren operation/],
    [{operation:false},/Unsupported Baren operation/],
    [{operation:null,replayStop:{}},/Diagnostic replay/],
    [{protocolVersion:2,replayStop:{}},/protocol version/],
    [{operation:'classicDVI',replayStop:{}},/Diagnostic replay/],
    ...[0,2,null,'1',true].map(protocolVersion=>[{protocolVersion},/protocol version/])
  ]) {
    const result = await raw({...p,...fields});
    assert.equal(result.ok,false);
    assert.match(result.error,expected);
    assert.deepEqual(Object.keys(result).sort(),['error','ok']);
  }
});

test('compileProject rejects unknown PageDocument headers from a module', async () => {
  // A minimal command host stub writes one envelope using the actual WASI
  // fd_write path. Validation must run even for an otherwise successful reply.
  const vm = require('node:vm');
  const wasm = {
    Memory:WebAssembly.Memory,
    async instantiate(document, {wasi_snapshot_preview1:imports}) {
      const memory = new WebAssembly.Memory({initial:1});
      return {exports:{memory, _start() {
        const view = new DataView(memory.buffer);
        const data = new TextEncoder().encode(JSON.stringify({ok:true,document}));
        new Uint8Array(memory.buffer).set(data,32);
        view.setUint32(0,32,true);
        view.setUint32(4,data.length,true);
        assert.equal(imports.fd_write(1,0,1,16),0);
        assert.equal(view.getUint32(16,true),data.length);
      }}};
    }
  };
  const context = {TextEncoder,TextDecoder,WebAssembly:wasm};
  vm.runInNewContext(fs.readFileSync(path.join(__dirname,'wasi-host.js'),'utf8'),context);
  const compile = document => context.BarenWASI.compileProject(document,projectWithText('A'));
  const v1 = {version:1,units:'sp',pages:[]};
  await assert.rejects(context.BarenWASI.compileProject(v1,{...projectWithText('A'),replayStop:{}}),
                       /Diagnostic replay cannot return/);
  assert.equal((await compile({...v1,additionalField:true})).document.additionalField,true);
  for (const fields of [{version:2},{version:'1'},{units:'pt'},{units:null},{pages:{}}]) {
    await assert.rejects(compile({...v1,...fields}),/Unsupported Baren page document/);
  }
});

function textBoundaries() {
  const japanese = '文'.repeat(349525);
  return [[japanese,true], [japanese+'a',true], [japanese+'文',false], ['文'.repeat(400000),false],
    ['a'.repeat(1048576),true], ['a'.repeat(1048577),false],
    ['𠮷'.repeat(262144),true], ['𠮷'.repeat(262144)+'a',false]];
}

test('project import enforces 1 MiB per text file in UTF-8 bytes', async () => {
  const read = projectImporter();
  for (const [text, allowed] of textBoundaries()) {
    const result = read({...projectWithText(text), entry:'chapter.tex'});
    if (allowed) await result;
    else await assert.rejects(result,/1 MiB.*chapter\.tex/);
  }
});

test('project import rejects lone surrogates instead of replacing them', async () => {
  const read = projectImporter();
  for (const text of ['\uD800','a\uDC00']) {
    await assert.rejects(read(projectWithText(text)), /Invalid Unicode.*chapter\.tex/);
  }
});

function mixedProject(extra) {
  const project = projectWithText('文'.repeat(349525)+'a');
  for (let i=0; i<6; ++i) project.files[i+'.tex'] = 'x'.repeat(1048576);
  const remaining = 1048576 - Buffer.byteLength(project.files['main.tex']);
  project.byteFiles = {'raw.tex':Buffer.alloc(remaining+extra).toString('base64')};
  return project;
}

test('project import counts text and original bytes once toward 8 MiB', async () => {
  const read = projectImporter();
  await read(mixedProject(0));
  await assert.rejects(read(mixedProject(1)),/8 MiB/);
});

function withRasters(extra = false) {
  const project = mixedProject(0);
  const png = Buffer.alloc(1048576);
  Buffer.from('89504e470d0a1a0a0000000d49484452','hex').copy(png);
  Buffer.from('0000000049454e44ae426082','hex').copy(png,png.length-12);
  const encoded = png.toString('base64');
  for (let i=0; i<(extra ? 9 : 8); ++i) project.byteFiles['figure'+i+'.png'] = encoded;
  return project;
}

test('binary PNG storage stays separate from TeX, font metrics and ordinary byte files', async () => {
  const read = projectImporter();
  const full = withRasters();
  await read(full);
  await assert.rejects(read(withRasters(true)), /PNG.*8 MiB/);
  const raw = full.byteFiles['figure0.png'];
  for (const [name,bytes] of [['bad.png','AA=='],['bad.tex',raw],['bad.pdf',raw],['bad.tfm',raw]]) {
    const packet = mixedProject(0);
    packet.byteFiles[name] = bytes;
    await assert.rejects(read(packet), /8 MiB/);
  }
  await read({...projectWithText(''),byteFiles:{'plot.pdf':'AA==','font.tfm':'AA=='}});
  await assert.rejects(read({...projectWithText(''),byteFiles:{'../plot.png':raw}}), /Invalid byte source/);
});

test('Swift WASM applies the PNG allowance after decoding a project larger than 12 MiB',
     {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const full = withRasters();
  assert.ok(Buffer.byteLength(JSON.stringify(full)) > 12*1048576);
  assert.equal((await BarenWASI.compileProject(module,full)).document.pages.length,1);
  await assert.rejects(BarenWASI.compileProject(module,withRasters(true)), /Job input limit/);
  full.files['main.tex'] += 'x';
  await assert.rejects(BarenWASI.compileProject(module,full), /Job input limit/);
});

function measuredProject(extra) {
  return {...mixedProject(extra-3), stockTimesMetric:'AA==', stockT1Metrics:{ecrm1095:'AQ==',pplr8t:'Ag=='}};
}

function namedT1Project() {
  const sizes = '0500 0600 0700 0800 0900 1000 1095 1200 1440 1728 2074 2488 2986 3583'.split(' ');
  const names = [
    'ptmrc8t','ptmri8t','ptmb8t','ptmbc8t','ptmbi8t','pcrr8t','pcrb8t',
    'pplr8t','pplrc8t','pplri8t','pplb8t','pplbc8t','pplbi8t',
    ...sizes.flatMap(size=>['ecrm','ecsl','ecbx','ecti','ecbi'].map(face=>face+size)),
    ...sizes.slice(3).map(size=>'ectt'+size)
  ];
  const stockT1Metrics = Object.fromEntries(names.map(name=>[name,'AA==']));
  return {...projectWithText(''),stockTimesMetric:'AQ==',stockT1Metrics};
}

test('project import keeps named T1 evidence within byte limits and outside source paths', async () => {
  const read = projectImporter();
  await read(measuredProject(0));
  await assert.rejects(read(measuredProject(1)), /8 MiB/);
  const base = projectWithText('');
  for (const stockT1Metrics of [[], 3, {ptmr8t:''}, {'../ecrm1095':''}, {ecrm1100:''}, {ecsl1100:''}, {pplri9t:''}, {ectt0500:''}, {ectt0600:''}, {ectt0700:''}, {pcrri8t:''}, {ecbl1000:''}, {ecbx1100:''},
    {ecrm1095:null}, {pplr8t:'Ab=='}, {ptmrc8t:Buffer.alloc(1048577).toString('base64')}]) {
    await assert.rejects(read({...base,stockT1Metrics}), /stock T1/);
  }
  await read(namedT1Project());
});

test('Swift WASM validates named T1 evidence alongside the legacy Times field', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  const all = namedT1Project();
  await projectImporter()(all);
  assert.equal((await BarenWASI.compileProject(module,all)).document.pages.length,1);
  assert.equal((await BarenWASI.compileProject(module,measuredProject(0))).document.pages.length,1);
  await assert.rejects(BarenWASI.compileProject(module,measuredProject(1)),/exceeds the project input limit/);
  for (const name of ['ptmr8t','../ecrm1095','ecrm1100','ecsl1100','pplri9t','ectt0500','ectt0600','ectt0700','pcrri8t','ecbl1000','ecbx1100']) {
    await assert.rejects(BarenWASI.compileProject(module,{...projectWithText(''),stockT1Metrics:{[name]:''}}),
      /Invalid stock T1 metric name/);
  }
});

test('Swift WASM agrees with the editor at UTF-8 file boundaries', {skip: !wasmPath}, async () => {
  const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
  for (const [text, allowed] of textBoundaries()) {
    const result = BarenWASI.compileProject(module, projectWithText(text));
    if (allowed) assert.equal((await result).document.pages.length,1);
    else await assert.rejects(result,/1 MiB.*chapter\.tex/);
  }
  await assert.rejects(BarenWASI.compileProject(module,projectWithText('\uD800')),/JSON|corrupted/);
  assert.equal((await BarenWASI.compileProject(module,mixedProject(0))).document.pages.length,1);
  await assert.rejects(BarenWASI.compileProject(module,mixedProject(1)),/Job input limit/);
});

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

test('page JSON preserves path and glyph batches, paint order and embedded PNG data',
  {skip: !wasmPath}, async () => {
    const module = await WebAssembly.compile(fs.readFileSync(wasmPath));
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg==';
    const boxes = Array.from({length:513}, (_, i) => '\\pdfliteral{q '+i+' 0 1 1 re f Q}').join('');
    const source = '\\documentclass{baren}\\pagestyle{empty}\\begin{document}' +
        '\\pdfximage{tile.png}\\noindent\\pdfrefximage\\pdflastximage' +
        boxes + 'A'.repeat(259) + '\\par\\newpage\\noindent End\\end{document}';
    const request = {entry:'main.tex',fontProfile:'computer-modern',engineProfile:'pdftex',
      files:{'main.tex':source},byteFiles:{'tile.png':png}};
    const result = await BarenWASI.compileProject(module,request);
    const doc = result.document, [first, last] = doc.pages;
    assert.equal(doc.pages.length,2);
    assert.equal(first.paths.length,513);
    const start = first.paths[0].segments[0].pointsSP[0];
    for (const [i, p] of first.paths.entries()) {
      assert.equal(p.segments[0].pointsSP[0],start + Math.round(i * 65781.76));
    }
    assert.equal(first.runs.length,259);
    assert.equal(first.runs.map(g => g.text).join(''),'A'.repeat(259));
    assert.equal(first.paintOrder.length,773);
    assert.equal(last.runs.map(g => g.text).join(''),'End');
    assert.equal('paths' in last,false);
    assert.equal('paintOrder' in last,false);
    assert.equal(Object.values(doc.rasterImages).length,1);
    assert.equal(Object.values(doc.rasterImages)[0].png,png);
    if (process.env.BAREN_NATIVE_WASM) {
      const native = require('node:child_process').spawnSync(process.env.BAREN_NATIVE_WASM,[],
        {input:JSON.stringify(request),encoding:'utf8',maxBuffer:4*1024*1024});
      assert.equal(native.status,0,native.stderr);
      assert.deepEqual(result,JSON.parse(native.stdout));
    }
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

test('Studio keeps installed and local substyles in the compiler request', async () => {
  let received;
  class Worker {
    postMessage({project}) { received = project; }
    terminate() {}
  }
  const ui = studioUI({Worker, setTimeout, clearTimeout, performance,
    WebAssembly:{compile:async()=>({}),Module:{exports:()=>[{name:'_start',kind:'function'}]}}
  });
  ui.module.files = [new Blob(['module'])];
  await ui.module.onchange();
  const project = {entry:'main.tex', files:{'main.tex':'A', 'caption-special.sto':'style'},
    byteFiles:{'aps4-2.rtx':'/w=='}, distributionFiles:['aps4-2.rtx'],
    origins:{'caption-special.sto':'caption-special.sto', 'aps4-2.rtx':'texmf-dist/tex/latex/toolkit/aps4-2.rtx'}};
  ui.import.files = [new Blob([JSON.stringify(project)])];
  await ui.import.onchange();
  assert.equal(ui.statusbox.dataset.error,'false',ui.status.textContent);
  await ui.compile.onclick();
  try {
    assert.equal(received.files['caption-special.sto'],'style');
    assert.equal(received.byteFiles['aps4-2.rtx'],'/w==');
    assert.deepEqual(Array.from(received.distributionFiles),['aps4-2.rtx']);
    assert.equal(received.origins['aps4-2.rtx'],project.origins['aps4-2.rtx']);
    assert.equal(received.origins['caption-special.sto'],'caption-special.sto');
  } finally { ui.cancel.onclick(); }
});

test('Studio accepts substyle additions and keeps the project entry restricted to TeX', async () => {
  const html = fs.readFileSync(path.join(__dirname,'editor.html'),'utf8');
  const accepted = html.match(/<input[^>]*id="open"[^>]*accept="([^"]+)"/)[1].split(',');
  const read = projectImporter();
  for (const ext of ['rtx','sto']) {
    const ui = studioUI(), name = 'substyle.' + ext;
    ui.open.files = [{name,size:3,arrayBuffer:async()=>new TextEncoder().encode(ext).buffer}];
    await ui.open.onchange();
    assert.equal(ui.statusbox.dataset.error,'false',ui.status.textContent);
    assert.equal(ui.source.value,ext);
    assert.equal(ui.source.readOnly,false);
    assert.ok(accepted.includes('.' + ext));
    await read({entry:'main.tex',files:{'main.tex':'A',[name]:'B'}});
    await assert.rejects(read({entry:name,files:{[name]:'B'}}),/entry file/);
    for (const invalid of ['../'+name,name+'.bak','a//'+name]) {
      await assert.rejects(read({entry:'main.tex',files:{'main.tex':'A',[invalid]:'B'}}),/Invalid source/);
    }
  }
});
