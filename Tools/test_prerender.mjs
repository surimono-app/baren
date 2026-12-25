import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile, mkdtemp, rm, writeFile} from 'node:fs/promises';
import {spawnSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {runInNewContext} from 'node:vm';
import {prerenderHTML} from './prerender.mjs';

const pt = 65536;
const doc = {version: 1, units: 'sp', pages: [
  {widthSP: 200*pt, heightSP: 100*pt, anchors: [{id:'dest', xSP:pt, ySP:pt}],
    runs:[{text:'$&</script><em> & "字"', xSP:pt, ySP:2*pt, sizeSP:10*pt, advanceSP:pt,
           link:'#dest', source:{file:'a"<.tex',line:1,column:2}}],
    rules:[{xSP:pt,ySP:pt,widthSP:3*pt,heightSP:pt}],
    paintOrder:[{kind:'rule',index:0},{kind:'run',index:0}]},
  {widthSP: 300*pt, heightSP: 100*pt, runs:[]}
]};
const wrap = d => '<script>throw Error("input code was run")</script><script type="application/json" id="baren-document">' +
  JSON.stringify(d).replaceAll('<','\\u003c') + '</script>';

test('NewTX fonts require a verified local catalog even for previously exported HTML', async () => {
  const input = structuredClone(doc);
  Object.assign(input.pages[0].runs[0], {text:'A', texFont:'ntx-Regular-tlf-ot1', texSlot:65});
  input.newTXCatalog = import.meta.url;
  const untrusted = '<script>window.BarenCM={"ntx-Regular-tlf-ot1":{}}</script>' + wrap(input);
  await assert.rejects(prerenderHTML(untrusted), /NewTX display catalog required/);
  const options = {newTXCatalog:new URL(import.meta.url)};
  await assert.rejects(prerenderHTML(untrusted, options), /Unexpected NewTX/);
  await assert.rejects(prerenderHTML(wrap(doc), options), /Unexpected NewTX/);
});

async function embeddedDrawing(packet, glyphMetadata, faces = {}) {
  const element = name => ({
    name, children:[], dataset:{}, style:{}, attributes:{},
    setAttribute(key, value) { this.attributes[key] = value; },
    setAttributeNS(namespace, key, value) { this.setAttribute(key, value); },
    append(child) { this.children.push(child); },
    replaceChildren(fragment) { this.children = fragment.children; }
  });
  const pages = Object.assign(new EventTarget(), element('main'), {id:'pages'});
  if (glyphMetadata !== undefined) pages.dataset.barenGlyphMetadata = glyphMetadata;
  const embedded = {dataset:{}, textContent:JSON.stringify(packet)};
  const document = {
    documentElement:element('html'), head:element('head'), body:element('body'),
    createElement:element, createElementNS:(_, name) => element(name),
    createDocumentFragment:() => element('fragment'),
    getElementById(id) {
      if (id === 'baren-document') return embedded;
      if (id === 'pages') return pages;
      return this.head.children.find(node => node.id === id);
    }
  };
  const window = {BarenCM:faces};
  const file = new URL('../Sources/BarenCore/Resources/render.js', import.meta.url);
  runInNewContext(await readFile(file, 'utf8'), {window, document});
  assert.equal(embedded.textContent, JSON.stringify(packet));
  return {document, window, pages, embedded, element};
}

test('embedded paper can keep inspection fields in the page document without duplicating them on glyphs', async () => {
  const {cmr10} = JSON.parse(await readFile(new URL('../Sources/BarenCore/Resources/cm-display.json', import.meta.url)));
  const {ecrm1000} = JSON.parse(await readFile(new URL('../Sources/BarenCore/Resources/BarenECDisplay.json', import.meta.url)));
  const tex = {texFont:'cmr10', xSP:20*pt, ySP:5*pt, sizeSP:10*pt, advanceSP:5*pt};
  const packet = {...doc, pages:[...doc.pages, {widthSP:200*pt, heightSP:100*pt, runs:[
    {...tex, text:'A', texSlot:65, quarterTurns:1}, {...tex, xSP:40*pt, text:'', texSlot:0},
    {text:'字', xSP:50*pt, ySP:12*pt, sizeSP:10*pt, advanceSP:10*pt, japaneseFont:'ujlreqg', inkOffsetSP:0},
    {...tex, xSP:70*pt, text:'\u200b', texFont:'ecrm1000', texSlot:23, advanceSP:0}
  ]}]};
  const render = async marker => {
    const {pages, document} = await embeddedDrawing(packet, marker, {cmr10, ecrm1000});
    assert.equal(document.documentElement.dataset.barenStatus, 'ready', document.body.children[0]?.textContent);
    return JSON.parse(JSON.stringify(pages.children));
  };
  const normal = await render();
  assert.deepEqual(await render('unknown'), normal);
  const all = nodes => nodes.flatMap(node => [node, ...all(node.children)]);
  const glyphs = all(normal).filter(n => n.dataset.xSp !== undefined);
  assert.equal(glyphs.length, 5);
  assert.ok(all(normal).some(n => n.attributes['xlink:href'] === '#dest'));
  assert.ok(all(normal).some(n => n.attributes.transform?.includes('rotate(')));
  assert.equal(glyphs[0].dataset.source, 'a"<.tex:1:2');
  assert.equal(glyphs[0].dataset.advanceSp, String(pt));
  assert.equal(glyphs[1].dataset.texFont, 'cmr10');
  assert.equal(glyphs[1].dataset.texSlot, '65');
  assert.equal(glyphs[2].name, 'path');
  assert.equal(glyphs[3].dataset.jfm, 'ujlreqg');
  assert.equal(glyphs[4].attributes.class, 'baren-screen-glyph');
  assert.equal(all(normal).find(n => n.attributes.class === 'baren-print-glyph').textContent, '\ue017');
  for (const glyph of glyphs) {
    for (const key of ['xSp', 'ySp', 'advanceSp', 'role', 'source', 'texFont', 'texSlot']) delete glyph.dataset[key];
  }
  assert.deepEqual(await render('off'), normal);
  const invalid = {...doc, pages:[{...doc.pages[1], runs:[{...tex, xSP:0.5, text:'A', texSlot:65}]}]};
  const {document} = await embeddedDrawing(invalid, 'off', {cmr10});
  assert.equal(document.documentElement.dataset.barenStatus, 'error');
  assert.match(document.body.children[0].textContent, /Invalid sp/);
});

test('embedded pages exchange host print settings through the DOM and restore the original CSS', async () => {
  const {document, pages, window, embedded, element} = await embeddedDrawing({...doc, pages:[
    {widthSP:19579138, heightSP:27597261, runs:[]}
  ]});
  assert.equal(document.documentElement.dataset.barenStatus, 'ready');
  const style = document.getElementById('baren-paper-style');
  const paper = style.textContent;
  const sheet = pages.children[0];
  const request = value => {
    delete pages.dataset.barenPrintResult;
    pages.dataset.barenHostPrint = value;
    pages.dispatchEvent(new Event('baren-host-print'));
    assert.equal(Object.hasOwn(pages.dataset, 'barenHostPrint'), false);
    return pages.dataset.barenPrintResult;
  };
  const settings = JSON.stringify({widthBP:105*72/25.4, heightBP:148*72/25.4, pixelsPerPoint:1.25});
  for (const state of ['loading', 'error']) {
    document.documentElement.dataset.barenStatus = state;
    assert.equal(request(settings), 'error');
    assert.equal(style.textContent, paper);
  }
  document.documentElement.dataset.barenStatus = 'ready';
  assert.equal(request(settings), '1');
  const host = style.textContent;
  assert.doesNotMatch(host, /@page/);
  for (const invalid of ['{', 'null', '{}', '{"pixelsPerPoint":-1}']) {
    assert.equal(request(invalid), 'error');
    assert.equal(style.textContent, host);
  }
  assert.equal(request('restore'), 'restored');
  assert.equal(style.textContent, paper);
  assert.equal(pages.children[0], sheet);
  window.BarenRenderer.draw(JSON.parse(embedded.textContent), element());
  assert.equal(request(settings), 'error');
});

test('a fixed-sheet print host can supply its own matching paper', async () => {
  const hostPrint = {widthBP:105*72/25.4, heightBP:148*72/25.4, pixelsPerPoint:1.25};
  const media = {mediaWidthSP:19579138, mediaHeightSP:27597261};
  const sample = {...doc, pages:doc.pages.map(page => ({...page, ...media}))};
  const plain = await prerenderHTML(wrap(sample));
  const host = await prerenderHTML(wrap(sample), {hostPrint});
  assert.match(plain, /@page\{/);
  assert.doesNotMatch(host, /@page\b/);
  assert.match(host, /#pages \.page\{page:auto!important;width:372px!important;height:524px!important\}/);
  assert.match(host, /\.baren-print-glyph\{display:inline\}/);
  const body = html => html.slice(html.indexOf('<body>'));
  assert.equal(body(host), body(plain));
  await assert.rejects(prerenderHTML(wrap(doc), {hostPrint}), /one fixed paper size/);
  await assert.rejects(prerenderHTML(wrap({...doc, pages:[]}), {hostPrint}), /one fixed paper size/);
  for (const change of [{widthBP:hostPrint.widthBP + 72/72.27/pt}, {heightBP:NaN},
                        {pixelsPerPoint:0}, {pixelsPerPoint:1e300}, {widthBP:String(hostPrint.widthBP)}]) {
    await assert.rejects(prerenderHTML(wrap(sample), {hostPrint:{...hostPrint, ...change}}), /[Hh]ost/);
  }
});

test('fit-to-width hosts get a printable sheet without an extra fragment', async () => {
  const sp = mm => Math.round(mm * 72.27 / 25.4 * pt);
  for (const [w, h, expected] of [[148,210,525], [105,148,372], [210,148,744]]) {
    const paper = {widthSP:sp(w), heightSP:sp(h), runs:[]};
    const hostPrint = {widthBP:w*72/25.4, heightBP:h*72/25.4, pixelsPerPoint:1.25};
    const data = wrap({...doc, pages:[paper, paper]});
    const host = await prerenderHTML(data, {hostPrint});
    const [width, height] = [w,h].map(mm => Math.floor(mm*72/25.4*1.25));
    assert.ok(host.includes('width:' + width + 'px!important;height:' + height + 'px!important}'));
    const rule = host.match(/@media print\{#pages \.page\{width:(\d+)px!important\}\}/);
    assert.equal(rule ? Number(rule[1]) : width, expected);
    assert.ok(height * w <= expected * h);
    assert.equal(Boolean(rule), height * w > width * h);
    assert.doesNotMatch(await prerenderHTML(data), /@media print\{#pages \.page\{width:/);
  }
});

test('host printing follows only the current PNG decode and retries clear the error', async () => {
  const pending = [];
  class Image {
    decode() { return new Promise((resolve,reject) => pending.push({resolve,reject,src:this.src})); }
  }
  const element = () => ({
    children:[], dataset:{}, style:{}, setAttribute(){},
    append(child) { this.children.push(child); child.remove = () => this.children.splice(this.children.indexOf(child), 1); },
    replaceChildren(fragment) { this.children = fragment.children; }
  });
  const pages = Object.assign(new EventTarget(), element(), {id:'pages'});
  const document = {
    documentElement:element(), head:element(), body:element(), createElement:element, createElementNS:element,
    createDocumentFragment:element,
    getElementById(id) { return this.head.children.find(node => node.id === id); }
  };
  const window = {};
  const file = new URL('../Sources/BarenCore/Resources/render.js', import.meta.url);
  runInNewContext(await readFile(file, 'utf8'), {window, document, Image});
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC';
  const image = {asset:'png1',topLeft:{xSP:0,ySP:0},topRight:{xSP:pt,ySP:0},bottomLeft:{xSP:0,ySP:pt}};
  const page = {widthSP:19579138,heightSP:27597261,runs:[],images:[image],paintOrder:[{kind:'image',index:0}]};
  const sample = {...doc,pages:[page],rasterImages:{png1:{pixelWidth:1,pixelHeight:1,png}}};
  const draw = () => window.BarenRenderer.draw(sample, pages);
  const prepare = () => window.BarenRenderer.prepareForHostPrint({widthBP:105*72/25.4,heightBP:148*72/25.4,pixelsPerPoint:1.25});
  const flush = () => new Promise(resolve => setImmediate(resolve));
  const status = () => document.documentElement.dataset.barenStatus;
  draw();
  assert.equal(status(), 'loading');
  assert.throws(prepare, /not ready/);
  // The same bytes under another URL: WebKit must not print the bitmap decoded for this check.
  assert.equal(pending[0].src, 'data:image/png;base64,' + png + '#check');
  draw();
  pending[0].reject(new Error('stale'));
  await flush();
  assert.equal(status(), 'loading');
  assert.equal(document.body.children.length, 0);
  pending[1].reject(new Error('broken'));
  await flush();
  assert.equal(status(), 'error');
  assert.equal(document.body.children.length, 1);
  assert.throws(prepare, /not ready/);
  draw();
  assert.equal(document.body.children.length, 0);
  pending[2].resolve();
  await flush();
  assert.equal(status(), 'ready');
  assert.equal(prepare(), 1);
});

test('PNG definitions are shared across placements and sheets with distinct clips', async () => {
  const rasterImages = {png1:{pixelWidth:1, pixelHeight:1, png:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC'}};
  const point = (x,y) => ({xSP:x*pt,ySP:y*pt});
  const image = {asset:'png1',topLeft:point(11,10),topRight:point(21,9),bottomLeft:point(12,20)};
  const clip = {xSP:pt, ySP:pt*2, widthSP:pt*6, heightSP:pt*4, sourceWidthSP:pt*8, sourceHeightSP:pt*8};
  const page = {widthSP:200*pt, heightSP:100*pt, anchors:[{id:'baren-png-1',...point(10,10)}],
    runs:[], images:[image,{...image,clip}],rules:[{...point(1,1),widthSP:pt,heightSP:pt}],
    paintOrder:[{kind:'image',index:0},{kind:'rule',index:0},{kind:'image',index:1}]};
  const result = await prerenderHTML(wrap({...doc,rasterImages,pages:[page,{...page, anchors:[]}]}));
  const painted = result.slice(result.indexOf('<body>'));
  assert.equal((painted.match(/<image /g) || []).length,1);
  assert.equal((painted.match(/<use /g) || []).length,4);
  assert.equal((painted.match(/clip-path="url\(#baren-png-/g) || []).length,2);
  // The drawn URL has no fragment, so it stays apart from the one decoded as a check.
  assert.ok(painted.includes('href="data:image/png;base64,' + rasterImages.png1.png + '"'));
  assert.match(painted, /<use href="#baren-png-2"/);
  assert.match(painted, /transform="matrix\(10 -1 1 10 11 10\)"/);
  assert.match(painted, /<rect x="0.125" y="0.25" width="0.75" height="0.5"/);
  assert.ok(painted.indexOf('data-baren-image="0"') < painted.indexOf('<rect '));
  assert.ok(painted.indexOf('<rect ') < painted.indexOf('data-baren-image="1"'));
});

test('invalid PNG payloads, placements and missing paint operations are rejected', async () => {
  const asset = {pixelWidth:1, pixelHeight:1, png:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC'};
  const point = (x,y) => ({xSP:x*pt,ySP:y*pt});
  const image = {asset:'png1',topLeft:point(1,1),topRight:point(2,1),bottomLeft:point(1,2)};
  const order = {kind:'image',index:0};
  const leaf = {widthSP:200*pt, heightSP:100*pt, runs:[], images:[image],paintOrder:[order]};
  const render = (page, images = {png1:asset}) => prerenderHTML(wrap({...doc,pages:[page],rasterImages:images}));
  for (const change of [{png:"file:///image.png"}, {png:asset.png+"<svg"}, {pixelWidth:2},
                        {pixelHeight:0}, {pixelWidth:8000000}]) {
    await assert.rejects(render(leaf, {png1:{...asset,...change}}), /PNG/);
  }
  const alpha = {pixelWidth:3, pixelHeight:1, png:'iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg=='};
  const output = await render(leaf, {png1:alpha});
  assert.ok(output.includes('data:image/png;base64,' + alpha.png));
  // An RGBA scanline at this width exceeds 8 MiB by its filter byte.
  await assert.rejects(render(leaf, {png1:{...alpha, pixelWidth:2097152,
    png:'iVBORw0KGgoAAAANSUhEUgAgAAAAAAABCAYAAADo5nRPAAAADUlEQVR4nGNgZGJmAQAAGQAL51pGpAAAAABJRU5ErkJggg=='}}), /Invalid PNG resource/);
  for (const [index, value] of [[24,16], [25,4], [28,1]]) {
    const bytes = Buffer.from(asset.png, 'base64');
    bytes[index] = value;
    await assert.rejects(render(leaf, {png1:{...asset,png:bytes.toString('base64')}}), /PNG format/);
  }
  const clip = {xSP:0,ySP:0,widthSP:0,heightSP:pt,sourceWidthSP:pt,sourceHeightSP:pt};
  await assert.rejects(render({...leaf,images:[{...image,clip}]}), /Invalid image clip/);
  for (const change of [{asset:'toString'}, {asset:'https://invalid.example'}, {topRight:image.topLeft}]) {
    await assert.rejects(render({...leaf,images:[{...image,...change}]}), /PNG|sp:|clip/);
  }
  const mirror = await render({...leaf,images:[{...image,topRight:point(0,1)}]});
  assert.match(mirror, /transform="matrix\(-1 0 0 1 1 1\)"/);
  await assert.rejects(render({...leaf,paintOrder:[order,order]}), /PNG placement/);
  await assert.rejects(render({...leaf,paintOrder:[]}), /image in paint order/);
  await assert.rejects(render({...leaf,images:[],paintOrder:[]}), /Unused PNG/);
});

test('PNG validation charges each definition once and bounds the document at 64 MiB', async () => {
  // A zlib-encoded black RGB image. Each of 2048 rows has 4095 samples and a filter byte.
  const png = 'iVBORw0KGgoAAAANSUhEUgAABVUAAAgACAIAAACpbERsAAAf40lEQVR42uzBAQEAAACAkP6v7ggK'
    + 'A'.repeat(5458) + 'CA24MDAgAAAAAh/183J' + 'A'.repeat(5377) + 'CcBQeAAAG+30agAAAAAElFTkSuQmCC';
  const point = (x,y) => ({xSP:x*pt,ySP:y*pt});
  function render(count) {
    const rasterImages = {};
    const pages = [];
    for (let i=1; i<=count; i++) {
      const asset = 'png'+i;
      rasterImages[asset] = {pixelWidth:1365,pixelHeight:2048,png};
      const image = {asset,topLeft:point(1,1),topRight:point(2,1),bottomLeft:point(1,2)};
      pages.push({widthSP:200*pt, heightSP:100*pt, runs:[], images:[image],paintOrder:[{kind:'image',index:0}]});
    }
    return prerenderHTML(wrap({...doc,pages:[...pages,pages[0]],rasterImages}));
  }
  const html = await render(8);
  assert.equal((html.match(/<image /g) || []).length, 8);
  assert.equal((html.match(/<use /g) || []).length, 9);
  await assert.rejects(render(9), /Invalid PNG resource/);
});

test('catalog metadata survives HTML as one opaque UTF-8 packet', async () => {
  const pdfMetadataXML = '\ufeff<x v="&amp;">印刷 📎\r\n&lt;/script&gt;</x>\n';
  const html = await prerenderHTML(wrap({...doc, pdfMetadataXML}));
  assert.equal((html.match(/data-baren-pdf-metadata=/g) || []).length, 1);
  const attribute = html.match(/data-baren-pdf-metadata="([^"]+)"/)[1].replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
  assert.equal(JSON.parse(attribute), pdfMetadataXML);
  assert.ok(!html.includes('<x v='));
  assert.match(await prerenderHTML(wrap({...doc, pdfMetadataXML, dviMetadataPage:1})), /data-baren-pdf-metadata=/);
  for (const page of [0, null, -1, 1.5, '1', doc.pages.length + 1])
    await assert.rejects(prerenderHTML(wrap({...doc, pdfMetadataXML, dviMetadataPage:page})), /Invalid DVI metadata/);
  await assert.rejects(prerenderHTML(wrap({...doc, dviMetadataPage:1})), /Invalid DVI metadata/);
  const atLimit = '字'.repeat(349525) + 'A';
  assert.equal(Buffer.byteLength(atLimit), 1048576);
  assert.match(await prerenderHTML(wrap({...doc, pdfMetadataXML:atLimit})), /data-baren-pdf-metadata=/);
  for (const packet of [null, {}, '', '\0', '\ud800', '字'.repeat(349526)]) {
    await assert.rejects(prerenderHTML(wrap({...doc, pdfMetadataXML:packet})), /Invalid PDF metadata/);
  }
});

test('direct document information is text and is attached once to the first sheet', async () => {
  const pdfInfo = {Title:'本文 📄', Author:'A "B"', Subject:'<a> & </script>', TemplateVersion:'2027.1'};
  const html = await prerenderHTML(wrap({...doc, pdfInfo}));
  assert.equal((html.match(/data-baren-pdf-info=/g) || []).length, 1);
  const attribute = html.match(/data-baren-pdf-info="([^"]+)"/)[1].replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
  assert.deepEqual(JSON.parse(attribute), pdfInfo);
  assert.ok(!html.includes('<a> & </script>'));
  for (const invalid of [{}, null, [], {Title:3}, {Title:'x'.repeat(1025)}, {Title:'字'.repeat(512)},
                          {Title:'\ud800'}, {Subject:'\n'}, {Author:'a\0b'}, {OpenAction:'x'}]) {
    await assert.rejects(prerenderHTML(wrap({...doc, pdfInfo:invalid})), /Invalid PDF document information/);
  }
});

test('direct PDF bookmarks keep named actions and reject invalid preorder trees', async () => {
  const pages = [{widthSP:200*pt, heightSP:100*pt, anchors:[{id:'page.1', xSP:pt, ySP:pt}], runs:[], rules:[]}];
  const first = {target:'page.1', title:'Parent', count:-1, titleUTF16BE:true};
  const last = {target:'page.1', title:'項目 <1>', count:0};
  const build = entries => prerenderHTML(wrap({...doc, pages, pdfXYZDestinations:true, pdfOutlines:entries}));
  const html = await build([first, last]);
  await build([{...last, titleUTF16BE:true, title:'A'.repeat(509) + '😀'}]);
  await assert.rejects(build([{...last, titleUTF16BE:true, title:'A'.repeat(510) + '😀'}]), /PDF outline/);
  const encoded = html.match(/data-baren-pdf-outlines="([^"]+)"/)[1];
  assert.deepEqual(JSON.parse(encoded.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>')),
    [first, last]);
  for (const bad of [[], [first], [{...last, target:'missing'}], [{...last, action:'X'}], [{...last, count:0.5}],
      [{...last, titleUTF16BE:false}], [{...last, titleUTF16BE:1}], [{...last, titleUTF16BE:null}],
      [{...last, titleUTF16BE:true, title:'A'.repeat(512)}],
      [{...last, title:'\0'}], [...Array(65).fill(first), last]]) {
    await assert.rejects(build(bad), /PDF outline/);
  }
});

test('direct PDF page labels are checked before they reach the PDF bridge', async () => {
  const page = {widthSP:200*pt, heightSP:100*pt, runs:[], rules:[]};
  const pages = [page, page];
  const labels = [{index:0, style:'blank', start:1, prefixHex:'feff0041'}, {index:1, style:'D', start:7}];
  const build = (pdfPageLabels, more = {}) => prerenderHTML(wrap({...doc, pages, pdfPageLabels, ...more}));
  const html = await build(labels);
  assert.equal((html.match(/data-baren-pdf-page-labels=/g) || []).length, 1);
  const encoded = html.match(/data-baren-pdf-page-labels="([^"]+)"/)[1];
  assert.deepEqual(JSON.parse(encoded.replaceAll('&quot;', '"')), labels);
  assert.doesNotMatch(await prerenderHTML(wrap({...doc, pages})), /page-labels/);
  const table = JSON.parse(await readFile(new URL('../Tests/Fixtures/pdf-page-labels/cases.json', import.meta.url), 'utf8'));
  const sheets = Array(table.pages).fill(page);
  for (const rows of table.accept) await build(rows, {pages:sheets});
  // Swift ignores an unknown field. The renderer reads pages of its own version.
  for (const rows of [null, ...table.unknownFields, ...table.rejectDecoding, ...table.rejectExport]) {
    await assert.rejects(build(rows, {pages:sheets}), /Invalid PDF page labels/, JSON.stringify(rows).slice(0, 200));
  }
  const special = {xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref:{kind:'prolog'}};
  await assert.rejects(build(labels, {pages:[{...page, rules:[special]}, page]}), /Conflicting PDF page labels/);
  await assert.rejects(build(labels, {dviHyperrefDestinations:[]}), /Conflicting PDF page labels/);
  // The driver's own check reads a link table first.
  await assert.rejects(build(labels, {dviHyperrefLinks:[]}), /Invalid hdvips link table/);
});

test('page label limits accept their last value', async () => {
  const page = {widthSP:200*pt, heightSP:100*pt, runs:[], rules:[]};
  const build = (count, row) => prerenderHTML(wrap({...doc, pages:Array(count).fill(page),
    pdfPageLabels:Array.from({length:count}, (_, index) => ({index, style:'blank', start:1, ...row}))}));
  assert.match(await build(4096), /data-baren-pdf-page-labels=/);
  const long = {prefixHex:'41'.repeat(1024)};
  assert.match(await build(1024, long), /data-baren-pdf-page-labels=/);
  await assert.rejects(build(1025, long), /PDF page labels/);
});

test('direct PDF page destinations retain sp coordinates without link annotations', async () => {
  const pages = [{widthSP:200*pt, heightSP:100*pt, anchors:[{id:'page.1', xSP:pt, ySP:pt-1}], runs:[], rules:[]}];
  const html = await prerenderHTML(wrap({...doc, pages, pdfXYZDestinations:true}));
  assert.match(html, /data-baren-pdf-anchor-sp="65536 65535"/);
  assert.doesNotMatch(await prerenderHTML(wrap({...doc, pages})), /data-baren-pdf-anchor-sp=/);
  await assert.rejects(prerenderHTML(wrap({...doc, pages, pdfXYZDestinations:1})), /Invalid PDF destinations/);
});

test('direct PDF URI actions retain literal addresses and reject mixed targets', async () => {
  const edge = {target:'', leftSP:pt, topSP:pt, rightSP:2*pt, bottomSP:3*pt, appearance:{borderWidthBP:0}};
  const sample = data => wrap({...doc, pages:[{...doc.pages[0], pdfLinks:[{...edge, ...data}]}]});
  for (const uri of ['https://example.org/a(b)', 'mailto:test@example.org']) {
    const result = await prerenderHTML(sample({uri}));
    assert.ok(result.includes('href="' + uri + '"'));
    assert.match(result, /data-baren-pdf-link=/);
  }
  const plain = await prerenderHTML(sample({uri:'test@example.org'}));
  assert.match(plain, /aria-label="PDF URI test@example.org"/);
  assert.match(plain, /aria-disabled="true"/);
  assert.doesNotMatch(plain, /href="(?:mailto:)?test@example.org"/);
  for (const invalid of [{uri:'file:///tmp'}, {uri:null}, {uri:'relative'}, {uri:''}, {uri:'https://bad host'},
                         {uri:'https://example.org/', target:'dest'}, {uri:'test@127.0.0.1'}]) {
    await assert.rejects(prerenderHTML(sample(invalid)), /Invalid PDF link/);
  }
});

test('direct PDF links preserve the annotation edges and a forward destination without splitting the text', async () => {
  const edge = {target:'Hfootnote.1', leftSP:5*pt+1, topSP:8*pt+2, rightSP:13*pt+2, bottomSP:15*pt+3,
    appearance:{borderWidthBP:1, color:[1,0,0], highlight:'I'}};
  const page = {widthSP:200*pt, heightSP:100*pt, anchors:[], runs:[], rules:[]};
  const linked = l => wrap({...doc, pages:[{...page, pdfLinks:[l]},
    {...page, anchors:[{id:'Hfootnote.1', xSP:pt, ySP:pt}]}]});
  const html = await prerenderHTML(linked(edge));
  assert.match(html, /href="#Hfootnote\.1"/);
  assert.match(html, /aria-label="Go to page 2"/);
  assert.match(html, /data-baren-pdf-link=/);
  assert.match(html, /data-baren-pdf-anchor-sp="65536 65536"/);
  assert.match(html, /stroke="rgb\(255,0,0\)"/);
  const rect = html.match(/<rect [^>]*class="baren-pdf-hit"[^>]*>/)[0];
  for (const [attr, sp] of Object.entries({x:edge.leftSP, y:edge.topSP, width:8*pt+1, height:7*pt+1})) {
    assert.ok(rect.includes(attr + '="' + sp/pt + '"'));
  }
  assert.match(html, /@media print\{\.baren-pdf-hit:not\(\.baren-print-link\)\{stroke:none\}\}/);
  const print = await prerenderHTML(linked({...edge, appearance:{...edge.appearance, flags:4}}));
  assert.match(print, /class="baren-pdf-hit baren-print-link"/);
  const none = await prerenderHTML(linked({...edge, appearance:{borderWidthBP:0}}));
  assert.match(none, /stroke="none"/);
  const marker = {...edge, rightSP:edge.leftSP, bottomSP:edge.topSP, zeroAreaContinuation:true};
  const zero = await prerenderHTML(linked(marker));
  assert.match(zero, /data-baren-pdf-link=[^>]+zeroAreaContinuation/);
  assert.match(zero, /tabindex="-1"/);
  assert.match(zero, /<rect [^>]*pointer-events="none"[^>]*class="baren-pdf-hit"/);
  assert.match(rect, /pointer-events="all"/);
  for (const change of [{zeroAreaContinuation:true}, {rightSP:edge.leftSP}, {...marker,zeroAreaContinuation:1},
    {...marker,rightSP:edge.leftSP-1}, {target:'missing'}, {target:'https://example.org'}, {topSP:16*pt}, {leftSP:1.5},
    {appearance:{flags:8}}, {appearance:{color:[1,2,3]}}, {appearance:{highlight:'X'}}, {action:'external'}]) {
    await assert.rejects(prerenderHTML(linked({...edge, ...change})), /Invalid (?:sp: )?PDF link/);
  }
});

test('a link to a repeated page name goes to the only page that keeps it', async () => {
  const page = {widthSP:200*pt, heightSP:100*pt, anchors:[], runs:[], rules:[]};
  const link = {target:'page.1', leftSP:5*pt, topSP:8*pt, rightSP:13*pt, bottomSP:15*pt, appearance:{borderWidthBP:0}};
  const html = await prerenderHTML(wrap({...doc, pages:[{...page, anchors:[{id:'page.1', xSP:pt, ySP:pt}]},
    {...page, pdfLinks:[link]}, {...page, anchors:[{id:'page.2', xSP:pt, ySP:pt}]}]}));
  const sheets = html.split(/(?=<svg [^>]*viewBox)/).slice(1);
  assert.deepEqual(sheets.map(s => (s.match(/id="page\.\d"/g) || []).join()), ['id="page.1"', '', 'id="page.2"']);
  assert.match(sheets[1], /href="#page\.1"/);
  assert.match(sheets[1], /aria-label="Go to page 1"/);
});

test('missing direct PDF destinations keep the border and stay inert', async () => {
  const edge = {target:'lost', leftSP:5*pt, topSP:8*pt, rightSP:13*pt, bottomSP:15*pt,
    appearance:{borderWidthBP:1, color:[1,0,0]}, unresolved:true};
  const page = {widthSP:200*pt, heightSP:100*pt, anchors:[{id:'here', xSP:pt, ySP:pt}], runs:[], rules:[]};
  const linked = (...links) => prerenderHTML(wrap({...doc, pages:[{...page, pdfLinks:links}]}));
  const html = await linked(edge, {...edge, target:'here', unresolved:undefined});
  const [missing, valid] = html.match(/<a [^>]*data-baren-pdf-link=[^>]*><rect [^>]*>/g);
  assert.match(missing, /^<a aria-disabled="true" aria-label="Unresolved named destination"/);
  assert.doesNotMatch(missing, /href=/);
  assert.match(missing, /&quot;target&quot;:&quot;lost&quot;/);
  assert.match(missing, /&quot;unresolved&quot;:true/);
  assert.match(missing, /pointer-events="none"/);
  assert.match(missing, /stroke="rgb\(255,0,0\)"/);
  // The other link is drawn exactly as in a document without a missing name.
  assert.ok((await linked({...edge, target:'here', unresolved:undefined})).includes(valid));
  assert.match(valid, /href="#here"/);
  assert.doesNotMatch(valid, /aria-disabled|unresolved/);
  const empty = {...edge, rightSP:edge.leftSP, bottomSP:edge.topSP, zeroAreaContinuation:true};
  assert.match(await linked(empty), /<a aria-disabled="true"[^>]*aria-hidden="true"/);
  for (const [change, failure] of [
    [{unresolved:undefined}, /Invalid PDF link/], [{target:'here'}, /Invalid unresolved PDF link/],
    [{unresolved:false}, /Invalid unresolved PDF link/], [{unresolved:1}, /Invalid unresolved PDF link/],
    [{unresolved:null}, /Invalid unresolved PDF link/],
    [{uri:'https://example.org/'}, /Invalid unresolved PDF link/],
    [{target:'', uri:'https://example.org/'}, /Invalid unresolved PDF link/],
    [{target:''}, /Invalid PDF link/], [{target:'a b'}, /Invalid PDF link/], [{target:'pages'}, /Invalid PDF link/]
  ]) await assert.rejects(linked({...edge, ...change}), failure);
});

test('missing bookmark destinations keep their title and require an exact mark', async () => {
  const pages = [{widthSP:200*pt, heightSP:100*pt, anchors:[{id:'page.1', xSP:pt, ySP:pt}], runs:[], rules:[]}];
  const lost = {target:'lost', title:'Parent', count:1, titleUTF16BE:true, unresolved:true};
  const leaf = {target:'page.1', title:'Leaf', count:0};
  const build = entries => prerenderHTML(wrap({...doc, pages, pdfXYZDestinations:true, pdfOutlines:entries}));
  const encoded = (await build([lost, leaf])).match(/data-baren-pdf-outlines="([^"]+)"/)[1];
  assert.deepEqual(JSON.parse(encoded.replaceAll('&quot;', '"')), [lost, leaf]);
  for (const change of [{unresolved:undefined}, {unresolved:false}, {unresolved:1}, {target:'page.1'}, {target:'a b'},
                        {uri:'https://example.org/'}]) {
    await assert.rejects(build([{...lost, ...change}, leaf]), /PDF outline/);
  }
});

test('missing text links keep the glyphs without a target', async () => {
  const run = {text:'Jump', link:'#lost', xSP:pt, ySP:10*pt, sizeSP:10*pt, advanceSP:20*pt, unresolvedLink:true};
  const page = {widthSP:200*pt, heightSP:100*pt, anchors:[{id:'here', xSP:pt, ySP:pt}], rules:[]};
  const build = change => prerenderHTML(wrap({...doc, pages:[{...page, runs:[{...run, ...change}]}]}));
  const html = await build({});
  assert.match(html, /<a aria-disabled="true" aria-label="Jump"><text [^>]*>Jump<\/text><\/a>/);
  assert.doesNotMatch(html, /href="#lost"/);
  for (const change of [{unresolvedLink:false}, {unresolvedLink:1}, {link:'#here'}, {link:'https://example.org/'},
                        {link:undefined}, {link:''}]) {
    await assert.rejects(build(change), /Invalid unresolved PDF link/);
  }
  const empty = await build({link:'#'});
  assert.match(empty, /<a aria-disabled="true" aria-label="Jump"><text [^>]*>Jump<\/text><\/a>/);
  assert.doesNotMatch(empty, /href="#"/);
  await assert.rejects(build({link:'#', unresolvedLink:undefined}), /Invalid PDF link target/);
  for (const producer of ['baren-swift', 'reference-dvi', undefined]) {
    const page = {widthSP:200*pt, heightSP:100*pt, runs:[{...run, unresolvedLink:undefined}]};
    await assert.rejects(prerenderHTML(wrap({...doc, producer, pages:[page]})), /Invalid PDF link target/);
  }
});

test('text links reach a driver destination through its generated id', async () => {
  const mark = dviHyperref => ({xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref});
  const run = {text:'Jump', xSP:pt, ySP:10*pt, sizeSP:10*pt, advanceSP:20*pt};
  const build = (runs, hex) => prerenderHTML(wrap({version:1, units:'sp', pages:[{widthSP:100*pt, heightSP:120*pt,
    anchors:[{id:'here', xSP:pt, ySP:pt}], runs,
    rules:[mark({kind:'prolog'}), mark({kind:'start'}), mark({kind:'anchor', operand:12}),
      mark({kind:'destination', nameHex:hex})]}], dviHyperrefDestinations:[{page:1, nameHex:hex, xBP:3, yBP:4}]}));
  const html = await build([{...run, link:'#é/a'}, {...run, link:'#here'}], 'c3a92f61');
  assert.match(html, /<g id="baren-hdvips-1"/);
  assert.match(html, /<a href="#baren-hdvips-1" aria-label="Jump"/);
  assert.match(html, /<a href="#here" aria-label="Jump"/);
  // The driver protocol also admits an empty name.
  assert.match(await build([{...run, link:'#'}], ''), /<a href="#baren-hdvips-1" aria-label="Jump"/);
  await assert.rejects(build([{...run, link:'#é/a', unresolvedLink:true}], 'c3a92f61'), /Invalid unresolved PDF link/);
  // Neither a different encoding nor a generated id is a TeX name.
  for (const link of ['#é/a', '#baren-hdvips-1']) {
    await assert.rejects(build([{...run, link}], 'e92f61'), /Invalid PDF link target/);
    assert.match(await build([{...run, link, unresolvedLink:true}], 'e92f61'), /<a aria-disabled="true" aria-label="Jump"/);
  }
});

test('hdvips URI links keep the literal target and reject mixed or unsafe fields', async () => {
  const mark = dviHyperref => ({xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref});
  const sample = (uri, override = {}) => {
    const annotation = {nameHex:'', uri, color:[0, 1, 1], borderWidth:1, highlight:'I'};
    const area = {nameHex:'', uri, page:1, leftBP:7, bottomBP:48, rightBP:19, topBP:72, ...override};
    return {version:1, units:'sp', pages:[{widthSP:100*pt, heightSP:120*pt, runs:[],
      rules:[mark({kind:'prolog'}), mark({kind:'start'}), mark({kind:'rectangle'}),
        mark({kind:'annotation', annotation})]}], dviHyperrefDestinations:[], dviHyperrefLinks:[area]};
  };
  for (const uri of ['https://example.org/a%20b?x=two&b=3#c', 'http://localhost:8080/a_~',
                     'mailto:name.test+two@example.org', 'HTTPS://EXAMPLE.ORG', 'http://example.org/%C3%A9']) {
    const html = await prerenderHTML(wrap(sample(uri)));
    assert.ok(html.includes('<a href="' + uri.replaceAll('&', '&amp;') + '"'));
    assert.ok(html.includes('data-baren-hdvips-link='));
    await assert.rejects(prerenderHTML(wrap(sample(uri, {uri:'https://other.example/'}))), /Invalid hdvips link/);
    await assert.rejects(prerenderHTML(wrap(sample(uri, {nameHex:'61'}))), /Invalid hdvips link/);
  }
  for (const uri of ['', 'javascript:alert(1)', 'file:///a', 'https://u@host', 'https:///missing', 'http://:80',
                     'http://0x7f.1', 'https://2130706433/', 'https://1.2.3.4/', 'https://a.0xff/',
                    'https://a:0', 'http://a:65536', 'mailto:missing', 'mailto:a@b?cc=c', 'mailto:a..b@c',
                     'http://a/#a b', 'https://a/%0d', 'https://a/%7F', 'https://a/%5C', 'https://a/%', 'https://a/%+1',
                     'https://a/é', 'https://a/' + 'b'.repeat(1025), null, 1, {}]) {
    await assert.rejects(prerenderHTML(wrap(sample(uri))), /Invalid hdvips link/);
  }
});

test('missing hdvips annotations require a package and stay inert without an invented target', async () => {
  const mark = dviHyperref => ({xSP:4736287, ySP:4736287, widthSP:0, heightSP:0, dviHyperref});
  const annotation = {nameHex:'61', color:[1, 0, 0], borderWidth:1, highlight:'I'};
  const area = {nameHex:'61', page:1, leftBP:7, bottomBP:48, rightBP:19, topBP:72, unresolved:true};
  const rules = [mark({kind:'packageProlog'}), mark({kind:'distiller'}), mark({kind:'start'}),
    mark({kind:'line', operand:12}), mark({kind:'annotation', annotation})];
  const sample = {version:1, units:'sp', pages:[{widthSP:100*pt, heightSP:120*pt, runs:[], rules,
    paintOrder:rules.map((_,index) => ({kind:'rule',index}))}], dviHyperrefDestinations:[], dviHyperrefLinks:[area]};
  const html = await prerenderHTML(wrap(sample));
  assert.match(html, /<a aria-disabled="true" aria-label="Unresolved named destination"/);
  assert.doesNotMatch(html, /<a [^>]*href=/);
  assert.match(html, /pointer-events="none"/);
  for (const [mutate, failure] of [
    [d => { delete d.dviHyperrefLinks[0].unresolved; }, /Invalid hdvips link/],
    [d => { d.dviHyperrefLinks[0].unresolved = 1; }, /Invalid unresolved hdvips link/],
    [d => {
      const page = d.pages[0];
      page.rules[0].dviHyperref.kind = 'prolog';
      page.rules.splice(1, 1);
      page.paintOrder = page.rules.map((_,index) => ({kind:'rule',index}));
    }, /Invalid unresolved hdvips link/],
    [d => { d.dviHyperrefDestinations = [{page:1, nameHex:'61', xBP:3, yBP:4}]; },
      /Invalid unresolved hdvips link/],
    [d => { d.dviHyperrefLinks[0].nameHex = '62'; }, /Invalid hdvips link/]
  ]) {
    const bad = structuredClone(sample);
    mutate(bad);
    await assert.rejects(prerenderHTML(wrap(bad)), failure);
  }
});

test('hdvips link areas retain the device rectangle and reference the final generated id', async () => {
  const mark = dviHyperref => ({xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref});
  const annotation = {nameHex:'61', color:[1, 0, 0], borderWidth:1, highlight:'I'};
  const area = {nameHex:'61', page:1, leftBP:7, bottomBP:48, rightBP:19, topBP:72};
  const sample = {version:1, units:'sp', pages:[
    {widthSP:100*pt, heightSP:120*pt, runs:[], anchors:[{id:'baren-hdvips-1', xSP:1, ySP:1}],
     rules:[mark({kind:'prolog'}), mark({kind:'start'}), mark({kind:'line', operand:12}),
       mark({kind:'annotation', annotation})]},
    {widthSP:100*pt, heightSP:120*pt, runs:[], rules:[mark({kind:'start'}), mark({kind:'rectangle'}),
      mark({kind:'destination', nameHex:'61'})]}
  ], dviHyperrefDestinations:[{page:2, nameHex:'61', xBP:10, yBP:30}], dviHyperrefLinks:[area]};
  const html = await prerenderHTML(wrap(sample));
  assert.match(html, /<a href="#baren-hdvips-2"/);
  assert.match(html, /class="baren-hdvips-hit"/);
  assert.match(html, /stroke="rgb\(255,0,0\)"/);
  const data = html.match(/data-baren-hdvips-link="([^"]+)"/)[1].replaceAll('&quot;', '"');
  assert.deepEqual(JSON.parse(data), {...annotation, rectBP:[7,48,19,72]});
  for (const change of [
    doc => delete doc.dviHyperrefLinks,
    doc => delete doc.pages[0].rules[2].dviHyperref.operand,
    doc => doc.pages[0].rules[2].dviHyperref.operand = 20000,
    doc => doc.dviHyperrefLinks.push(area),
    doc => doc.dviHyperrefLinks[0].leftBP = 19,
    doc => doc.dviHyperrefLinks[0].page = 2,
    doc => doc.dviHyperrefLinks[0].nameHex = '62',
    doc => doc.pages[0].rules[3].dviHyperref.annotation.highlight = 'N/Bad',
    doc => doc.pages[0].rules[3].dviHyperref.annotation.borderWidth = -1,
    doc => doc.pages[0].rules[3].dviHyperref.annotation.color = [0, 0, 1.2],
    doc => doc.pages[0].rules[3].dviHyperref.pageLabels = []
  ]) {
    const bad = structuredClone(sample);
    change(bad);
    await assert.rejects(prerenderHTML(wrap(bad)), /hdvips/i);
  }
});

test('hdvips exports checked outlines and page labels in shipout order', async () => {
  const carrier = dviHyperref => ({xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref});
  const outline = (count, titleHex) => carrier({kind:'outline', outline:{count, nameHex:'61', titleHex}});
  const labels = [{index:0, style:'R', start:2}, {index:1, style:'D', start:1, prefixHex:'412d'}];
  const sample = {version:1, units:'sp', pages:[
    {widthSP:100*pt, heightSP:120*pt, runs:[],
     rules:[carrier({kind:'prolog'}), outline(-1, 'feff3042'), carrier({kind:'pageLabels', pageLabels:labels})]},
    {widthSP:100*pt, heightSP:120*pt, runs:[], rules:[outline(0, '4142'),
      carrier({kind:'start'}), carrier({kind:'rectangle'}), carrier({kind:'destination', nameHex:'61'})]}
  ], dviHyperrefDestinations:[{page:2, nameHex:'61', xBP:72, yBP:30}]};
  const html = await prerenderHTML(wrap(sample));
  assert.equal((html.match(/data-baren-hdvips-navigation=/g) || []).length, 1);
  const data = html.match(/data-baren-hdvips-navigation="([^"]+)"/)[1].replaceAll('&quot;', '"');
  assert.deepEqual(JSON.parse(data), {outlines:[{count:-1, nameHex:'61', titleHex:'feff3042'},
    {count:0, nameHex:'61', titleHex:'4142'}], labels});
  for (const change of [
    rule => rule[1].dviHyperref.outline.count = -2,
    rule => rule[1].dviHyperref.outline.titleHex = 'feffd802',
    rule => rule[1].dviHyperref.outline.nameHex = '62',
    rule => rule[1].dviHyperref.operand = 4,
    rule => rule[2].dviHyperref.pageLabels[0].style = 'bad',
    rule => rule[2].dviHyperref.pageLabels[1].index = 2,
    rule => rule[2].dviHyperref.pageLabels[1].prefixHex = '',
    rule => rule[2].dviHyperref.pageLabels[1].extra = 1,
    rule => rule.push(rule[2]),
    rule => rule[0].dviHyperref.outline = {}
  ]) {
    const invalid = structuredClone(sample);
    change(invalid.pages[0].rules);
    await assert.rejects(prerenderHTML(wrap(invalid)), /hdvips/i);
  }
});

test('hdvips uses final byte names, sheet coordinates and separate fragment ids', async () => {
  const carrier = dviHyperref => ({xSP:pt, ySP:pt, widthSP:0, heightSP:0, dviHyperref});
  const target = nameHex => carrier({kind:'destination', nameHex});
  const sample = {version:1, units:'sp', pages:[
    {widthSP:100*pt, heightSP:120*pt, runs:[], anchors:[{id:'baren-hdvips-1', xSP:pt, ySP:pt}],
      rules:[carrier({kind:'start'}), carrier({kind:'anchor',operand:12}), target(''), target('ff0028')]},
    {widthSP:100*pt, heightSP:120*pt, mediaHeightSP:150*pt, runs:[],
      rules:[carrier({kind:'prolog'}), carrier({kind:'start'}), carrier({kind:'rectangle'}), target('ff0028')]}
  ], dviHyperrefDestinations:[
    {page:1, nameHex:'', xBP:12.03124, yBP:-3.25},
    {page:2, nameHex:'ff0028', xBP:72, yBP:0}
  ]};
  const html = await prerenderHTML(wrap(sample));
  assert.equal((html.match(/data-baren-dest-hex=/g) || []).length, 2);
  assert.equal((html.match(/id="baren-hdvips-1"/g) || []).length, 1);
  assert.match(html, /id="baren-hdvips-2" data-baren-dest-hex="" data-baren-dest-x-bp="12.03124"/);
  assert.match(html, /data-baren-dest-hex="ff0028"[^>]+transform="translate\(72\.27 150\)"/);
  assert.doesNotMatch(html, /<rect\b|<text\b|ps:SDict/);
  const prefix = kind => ({...carrier({kind}), xSP:4736287, ySP:4736287});
  const headerPage = (...kinds) => ({...sample.pages[0], rules:kinds.map(prefix),
    paintOrder:kinds.map((_, index) => ({kind:'rule', index}))});
  const first = headerPage('packageProlog', 'distiller'), next = headerPage('distiller');
  const wrapped = pages => wrap({...sample, pages, dviHyperrefDestinations:[]});
  const withHeader = await prerenderHTML(wrapped([first, next]));
  assert.equal((withHeader.match(/data-baren-hdvips-docinfo="default"/g) || []).length, 1);
  const omitted = (flag, index = 0, info) => {
    const copy = structuredClone(first);
    const marker = copy.rules[index].dviHyperref;
    marker.omitsDocumentInfo = flag;
    if (info !== undefined) marker.documentInfo = info;
    return wrapped([copy]);
  };
  assert.doesNotMatch(await prerenderHTML(omitted(true)), /data-baren-hdvips-docinfo/);
  for (const flag of [false, null, 1, "true"])
    await assert.rejects(() => prerenderHTML(omitted(flag)));
  await assert.rejects(() => prerenderHTML(omitted(true, 1)));
  await assert.rejects(() => prerenderHTML(omitted(true, 0,
    {titleHex:'', subjectHex:'', authorHex:'', keywordsHex:''})));
  const leading = (count, headers, index = 0) => {
    const copy = structuredClone(first);
    copy.rules[index].dviHyperref.leadingHeaderCount = count;
    return wrap({...sample, pages:[copy], dviHyperrefDestinations:[], dviHeaderFiles:headers});
  };
  const backend = "l3backend-dvips.pro";
  assert.match(await prerenderHTML(leading(1,[backend])), /data-baren-hdvips-docinfo="default"/);
  for (const count of [null, 0, -1, 1.5, 2, "1"])
    await assert.rejects(() => prerenderHTML(leading(count,[backend])));
  await assert.rejects(() => prerenderHTML(leading(1,["other.pro"])));
  await assert.rejects(() => prerenderHTML(leading(1,[backend],1)));
  const scaled = structuredClone(first);
  for (const r of scaled.rules) r.xSP = r.ySP = 3789030;
  assert.match(await prerenderHTML(wrapped([scaled])), /data-baren-hdvips-docinfo="default"/);
  const attributed = structuredClone(first);
  const meta = {titleHex:'feff6e2f', subjectHex:'', authorHex:'41284229', keywordsHex:'feffd83dde80'};
  attributed.rules[0].dviHyperref.documentInfo = meta;
  assert.match(await prerenderHTML(wrapped([attributed])), /data-baren-hdvips-docinfo="hex:feff6e2f\/\/41284229\/feffd83dde80"/);
  const custom = structuredClone(attributed);
  custom.rules[0].dviHyperref.documentInfo.creatorHex = 'feff6771';
  assert.match(await prerenderHTML(wrapped([custom])), /data-baren-hdvips-docinfo="hex5:feff6e2f\/\/41284229\/feffd83dde80\/feff6771"/);
  const block = '61'.repeat(1024);
  const full = {titleHex:block, subjectHex:block, authorHex:block, keywordsHex:block, creatorHex:'62'.repeat(226)};
  custom.rules[0].dviHyperref.documentInfo = full;
  assert.match(await prerenderHTML(wrapped([custom])), /data-baren-hdvips-docinfo="hex5:/);
  for (const bad of [null, {}, {...meta, authorHex:'ff'}, {...meta, titleHex:'feffd8000062'},
                     {...meta, creatorHex:null}, {...meta, creatorHex:'feffd800'},
                     {...meta, creatorHex:'4c615465582077697468206879706572726566'}, {...full, creatorHex:'62'.repeat(227)},
                     {...meta, titleHex:'feffdc00'}, {...meta, keywordsHex:'feff0010'},
                     {...meta, titleHex:'61'.repeat(1025)}, {...meta, titleHex:'feff'},
                     {...meta, titleHex:'5c"/Title'}]) {
    const record = structuredClone(first);
    record.rules[0].dviHyperref.documentInfo = bad;
    await assert.rejects(() => prerenderHTML(wrapped([record])));
  }
  const misplaced = structuredClone(first);
  misplaced.rules[1].dviHyperref.documentInfo = meta;
  await assert.rejects(() => prerenderHTML(wrapped([misplaced])));
  const shifted = structuredClone(first);
  for (const r of shifted.rules) {
    r.xSP = 5195039; r.ySP = 4539679;
    r.dviHyperref.pageOffset = {xSP:458752, ySP:-196608, percent:100};
  }
  assert.match(await prerenderHTML(wrapped([shifted, next])), /data-baren-hdvips-docinfo="default"/);
  for (const invalid of [
    page => { page.rules[0].dviHyperref.pageOffset.xSP -= 1; },
    page => { page.rules[0].dviHyperref.pageOffset.percent = 200; },
    page => { page.rules[0].dviHyperref.pageOffset = null; },
    page => { page.rules[1].xSP += 1; page.rules[1].dviHyperref.pageOffset.xSP += 1; },
  ]) {
    const bad = structuredClone(shifted);
    invalid(bad);
    await assert.rejects(() => prerenderHTML(wrapped([bad])));
  }
  const duplicatePrefix = structuredClone(first);
  duplicatePrefix.paintOrder.push({kind:'rule', index:0});
  for (const pages of [[duplicatePrefix], [scaled, next], [next], [first, first], [headerPage('packageProlog')], [first, headerPage()],
                        [headerPage('distiller', 'packageProlog')], [first, headerPage('distiller', 'distiller')]]) {
    await assert.rejects(() => prerenderHTML(wrapped(pages)));
  }
  const discarded = {...sample, pages:[{...sample.pages[0], rules:[carrier({kind:'prolog'})]}],
    dviHyperrefDestinations:[]};
  assert.doesNotMatch(await prerenderHTML(wrap(discarded)), /data-baren-dest-hex=/);
  for (const breakDocument of [
    d => delete d.dviHyperrefDestinations,
    d => { d.dviHyperrefDestinations[1].page = 1; },
    d => { d.dviHyperrefDestinations[1].nameHex = 'FF0028'; },
    d => { d.dviHyperrefDestinations[1].xBP = '72'; },
    d => { d.dviHyperrefDestinations.push(d.dviHyperrefDestinations[0]); },
    d => { d.pages[1].rules.shift(); },
    d => { d.pages[0].rules[0].widthSP = 1; },
    d => { d.pages[0].rules[0].dviEmptySpecial = 'empty'; },
    d => { d.pages[0].rules[1].dviHyperref.operand = 32768; },
    d => { d.pages[1].rules[1].dviHyperref.kind = 'script'; },
    d => { d.pages[0].paintOrder = [1,2,3].map(index => ({kind:'rule',index})); },
    d => { d.pages[0].paintOrder = [0,0,1,2,3].map(index => ({kind:'rule',index})); }
  ]) {
    const bad = structuredClone(sample);
    breakDocument(bad);
    await assert.rejects(prerenderHTML(wrap(bad)), /hdvips/);
  }
});

test('empty DVI specials preserve the page without painting or splitting selectable text', async () => {
  const plain = {version:1, units:'sp', producer:'reference-dvi', pages:[{
    widthSP:100*pt, heightSP:120*pt,
    runs:[{text:'A',xSP:pt,ySP:10*pt,sizeSP:10*pt,advanceSP:5*pt},
          {text:'B',xSP:6*pt,ySP:10*pt,sizeSP:10*pt,advanceSP:5*pt}]
  }]};
  const special = structuredClone(plain);
  special.pages[0].rules = [{xSP:6*pt,ySP:10*pt,widthSP:0,heightSP:0,dviEmptySpecial:'empty'}];
  special.pages[0].paintOrder = [{kind:'run',index:0},{kind:'rule',index:0},{kind:'run',index:1}];
  assert.equal(await prerenderHTML(wrap(special)), await prerenderHTML(wrap(plain)));
  const empty = structuredClone(special);
  empty.pages[0].runs = [];
  empty.pages[0].paintOrder = [{kind:'rule',index:0}];
  const html = await prerenderHTML(wrap(empty));
  assert.equal((html.match(/data-baren-page=/g) || []).length, 1);
  assert.doesNotMatch(html, /<rect\b|<text\b/);
  for (const fields of [{dviEmptySpecial:'unknown'}, {dviEmptySpecial:null},
                        {widthSP:1}, {heightSP:-1}, {xSP:0.5}]) {
    const invalid = structuredClone(special);
    Object.assign(invalid.pages[0].rules[0], fields);
    await assert.rejects(prerenderHTML(wrap(invalid)), /Invalid/);
  }
});

test('font expansion scales individual text and outlines at their own TeX origins', async () => {
  const glyph = (text, x) => ({text, texFont:'cmr10', texSlot:text.charCodeAt(0),
    xSP:x*pt, ySP:20*pt, sizeSP:10*pt, advanceSP:5*pt});
  const draw = change => prerenderHTML(wrap({version:1,units:'sp',pages:[{widthSP:200*pt,heightSP:100*pt,
    runs:[glyph('A',25),{...glyph('B',30),horizontalPermille:1020,...change},glyph('C',35)]}]}));
  const html = await draw({});
  assert.match(html, /<g transform="translate\(30 0\) scale\(1\.02 1\) translate\(-30 0\)"><text /);
  assert.equal((html.match(/<text /g) || []).length,3);
  assert.match(html, />B<\/tspan><\/text><\/g><text /);
  const outline = await draw({text:'',texSlot:0,horizontalPermille:980,quarterTurns:1});
  assert.match(outline, /rotate\(-90 30 20\)"><g transform="translate\(30 0\) scale\(0\.98 1\) translate\(-30 0\)"><path /);
  for (const change of [{horizontalPermille:499}, {horizontalPermille:2001}, {horizontalPermille:980.5},
                        {horizontalPermille:'1020'}, {glyphOffsetsSP:[0]}, {texSlot:null}, {texFont:null},
                        {japaneseFont:'jis'}, {outlineSizeSP:1}, {inkOffsetSP:0}]) {
    await assert.rejects(draw(change), /Invalid expanded glyph/);
  }
});

test('expanded words retain spaces and original positions across changes in expansion', async () => {
  const glyph = (text, x, horizontalPermille) => ({text, texFont:'cmr10', texSlot:text.charCodeAt(0),
    xSP:x*pt, ySP:20*pt, sizeSP:10*pt, advanceSP:5*pt, horizontalPermille});
  const html = await prerenderHTML(wrap({version:1, units:'sp', pages:[{widthSP:200*pt, heightSP:100*pt,
    runs:[glyph('A',25,1020), glyph('B',33,1020), glyph('C',41,980), glyph('D',49)]}]}));
  assert.equal((html.match(/<text /g) || []).length,3);
  assert.equal((html.match(/data-inferred-space="true"/g) || []).length,3);
  const positions = [...html.matchAll(/<tspan x="([^"]+)" y="20"[^>]*>(.)<\/tspan>/g)];
  assert.equal(positions.map(m => m[2]).join(''), 'A B C D');
  const sheet = positions.map((m,i) => {
    const origin = i < 4 ? 25 : 41;
    return Math.round((origin + (Number(m[1])-origin) * (i < 4 ? 1.02 : i < 6 ? 0.98 : 1)) * pt);
  });
  assert.deepEqual(sheet,[25,30,33,38,41,46,49].map(x => x*pt));
});

test('an oblique TeX glyph keeps its baseline and cannot absorb adjacent letters', async () => {
  const glyph = (text, x) => ({text, texFont:'cmr10', texSlot:text.charCodeAt(0),
    xSP:x*pt, ySP:20*pt, sizeSP:10*pt, advanceSP:5*pt});
  const label = {...glyph('B',30),glyphMatrix:{x:0.8,y:-0.6}};
  const draw = change => prerenderHTML(wrap({version:1,units:'sp',pages:[{widthSP:200*pt,heightSP:100*pt,
    anchors:[{id:'rotated',xSP:pt,ySP:pt}],runs:[glyph('A',25),{...label,...change},glyph('C',35)]}]}));
  const html = await draw({});
  assert.match(html, /<g transform="translate\(30 20\) matrix\(0\.8 -0\.6 0\.6 0\.8 0 0\) translate\(-30 -20\)"><text /);
  assert.equal((html.match(/<text /g) || []).length,3);
  assert.match(html, />B<\/tspan><\/text><\/g><text /);
  const outline = await draw({text:'',texSlot:0,glyphMatrix:{x:0.4,y:-0.3}});
  assert.match(outline, /<g transform="translate\(30 20\) matrix\(0\.4 -0\.3 0\.3 0\.4 0 0\) translate\(-30 -20\)"><path /);
  assert.match(await draw({glyphMatrix:{x:1.1,y:0.5}}), /matrix\(1\.1 0\.5 -0\.5 1\.1 0 0\)/);
  for (const change of [{glyphMatrix:{x:1,y:0}}, {glyphMatrix:{x:'1',y:0.5}}, {glyphMatrix:[1,2]},
                        {glyphMatrix:{x:1.4,y:0.5}}, {quarterTurns:1}, {link:'#rotated'}, {glyphOffsetsSP:[0]},
                        {inkOffsetSP:0}, {texFont:null}, {texSlot:null}, {sizeSP:0}]) {
    await assert.rejects(draw(change), /Invalid oblique glyph/);
  }
});

test('quarter turns preserve selectable text, outline orientation and the link hit region', async () => {
  const glyph = (text, slot, x, y, quarterTurns) => ({text, texFont:'cmr10', texSlot:slot,
    xSP:x*pt, ySP:y*pt, sizeSP:10*pt, advanceSP:5*pt, quarterTurns});
  const document = {version:1, units:'sp', pages:[{widthSP:200*pt, heightSP:100*pt,
    anchors:[{id:'rotated', xSP:30*pt, ySP:15*pt}],
    runs:[{...glyph('A',65,30,20,1),link:'#rotated'},glyph('B',66,30,15,1),
      glyph('',0,40,25,2),glyph('C',67,50,30,3),glyph('D',68,60,40,0)]}]};
  const before = JSON.stringify(document);
  const html = await prerenderHTML(wrap(document));
  assert.match(html, /id="rotated" transform="translate\(30 15\)"/);
  assert.match(html, /<a href="#rotated"[^>]*><g transform="rotate\(-90 30 20\)"><text /);
  assert.match(html, /<g transform="rotate\(-90 30 15\)"><text /);
  assert.match(html, /<g transform="rotate\(-180 40 25\)"><path /);
  assert.match(html, /<g transform="rotate\(-270 50 30\)"><text /);
  assert.equal((html.match(/transform="rotate\(/g)||[]).length, 4);
  assert.equal((html.match(/data-x-sp=/g)||[]).length, 5);
  assert.equal(JSON.stringify(document), before);
  for (const quarterTurns of [-1,4,0.5,'1']) {
    const invalid = structuredClone(document);
    invalid.pages[0].runs[0].quarterTurns = quarterTurns;
    await assert.rejects(prerenderHTML(wrap(invalid)), /Invalid glyph rotation/);
  }
});

test('glyph Unicode metadata does not replace drawn text or alter static output', async () => {
  const document = {version:1, units:'sp', producer:'baren-swift', pages:[{
    widthSP:200*pt, heightSP:100*pt, runs:[
      {text:'A',texFont:'cmr10',texSlot:65,xSP:pt,ySP:20*pt,sizeSP:10*pt,advanceSP:5*pt,fillRGB:0x123456},
      {text:'fi',texFont:'cmr10',texSlot:12,xSP:6*pt,ySP:20*pt,sizeSP:10*pt,advanceSP:6*pt,link:'https://example.org'}
    ]
  }]};
  const registered = {...document, pdfGlyphToUnicodeMappings:{
    A:'D83DDE00', fi:'00580059', 'tfm:cmr10/A':null,
    '</script><script>throw Error("metadata")</script>':'D800'
  }};
  const original = JSON.stringify(registered);
  assert.equal(await prerenderHTML(wrap(registered)), await prerenderHTML(wrap(document)));
  assert.equal(JSON.stringify(registered), original);
});

test('explicit PK origin moves only bitmap ink and preserves Page IR coordinates', async () => {
  const run = (font, slot, text, x) => ({text, texFont:font, texSlot:slot,
    xSP:x*pt, ySP:20*pt, sizeSP:10*pt, advanceSP:5*pt});
  const document = {version:1, units:'sp', pages:[{widthSP:200*pt, heightSP:100*pt,
    runs:[run('ecrm1000',65,'A',1), run('tcrm1000',162,'¢',10), run('cmr10',65,'A',20)]}]};
  const before = JSON.stringify(document);
  const normal = await prerenderHTML(wrap(document));
  const pk = await prerenderHTML(wrap(document), {bitmapOrigin:'dvipdfmx'});
  const origins = html => [...html.matchAll(/<tspan\b[^>]*\bx="([^" ]+)" y="([^" ]+)"[^>]*data-x-sp="(\d+)"[^>]*data-y-sp="(\d+)"/g)]
    .map(match => match.slice(1).map(Number));
  assert.deepEqual(origins(normal), [[1,20,pt,20*pt],[10,20,10*pt,20*pt],[20,20,20*pt,20*pt]]);
  const moved = origins(pk);
  assert.equal(moved.length, 3);
  // Original GF postamble: 8.302200317382812 pixels per TeX point.
  assert.ok(Math.abs(moved[0][1] - (20+1/8.302200317382812)) < 1e-12);
  assert.ok(Math.abs(moved[1][1] - moved[0][1]) < 1e-12);
  assert.deepEqual(moved[2], [20,20,20*pt,20*pt]);
  assert.deepEqual(moved.map(row => row.slice(2)), origins(normal).map(row => row.slice(2)));
  assert.equal(JSON.stringify(document), before);
  assert.match(pk, /data-bitmap-origin="dvipdfmx"/);
});

test('bitmap origin encoded in dynamic HTML survives static conversion', async () => {
  const document = {version:1, units:'sp', pages:[{widthSP:200*pt,heightSP:100*pt,
    runs:[{text:'A',texFont:'ecrm1000',texSlot:65,xSP:pt,ySP:20*pt,sizeSP:10*pt,advanceSP:5*pt}]}]};
  const encoded = wrap(document).replace('id="baren-document">', 'id="baren-document" data-bitmap-origin="dvipdfmx">');
  assert.equal(await prerenderHTML(encoded), await prerenderHTML(wrap(document), {bitmapOrigin:'dvipdfmx'}));
  assert.equal(await prerenderHTML(encoded, {bitmapOrigin:'metafont'}), await prerenderHTML(wrap(document)));
});

test('bitmap accent vectors and text use the same requested origin', async () => {
  const run = (text,slot) => ({text,texFont:'ecrm1000',texSlot:slot,xSP:pt,ySP:20*pt,sizeSP:10*pt,advanceSP:5*pt});
  const document = {version:1,units:'sp',pages:[{widthSP:200*pt,heightSP:100*pt,runs:[run('',3),run('x\u0303',120)]}]};
  const html = await prerenderHTML(wrap(document), {bitmapOrigin:'dvipdfmx'});
  const vectorY = Number(html.match(/<path[^>]*transform="translate\(1 ([^ )]+)/)[1]);
  const textY = Number(html.match(/<tspan[^>]*x="1 6" y="([^"]+)"/)[1]);
  assert.equal(vectorY, textY);
  assert.ok(Math.abs(textY-(20+1/8.302200317382812)) < 1e-12);
});

test('unknown bitmap origins fail instead of silently changing the export policy', async () => {
  for (const bitmapOrigin of ['unknown','',false,42]) {
    await assert.rejects(prerenderHTML(wrap(doc), {bitmapOrigin}), /Unsupported bitmap origin/);
  }
  const encoded = wrap(doc).replace('id="baren-document">', 'id="baren-document" data-bitmap-origin="unknown">');
  await assert.rejects(prerenderHTML(encoded), /Unsupported bitmap origin/);
});

test('static EC output preserves the complete downloadable original font archive', async () => {
  const ec = {version:1, units:'sp', pages:[{widthSP:200*pt,heightSP:100*pt,
    runs:[{text:'A',texFont:'ecrm1000',texSlot:65,fontFace:'ecrm1000',
           xSP:pt,ySP:20*pt,sizeSP:10*pt,advanceSP:491400}]}]};
  const html = await prerenderHTML(wrap(ec));
  const encoded = html.match(/href="data:application\/zip;base64,([A-Za-z0-9+/=]+)"/);
  assert.ok(encoded);
  assert.deepEqual(Buffer.from(encoded[1], 'base64'),
    await readFile(new URL('../Notices/EC/ec-original.zip', import.meta.url)));
  assert.doesNotMatch(html, /__BAREN_FONT_ARCHIVES__|<script[\s>]/i);
});

test('static HTML preserves page sizes, drawing order, links, positions and escaped original text', async () => {
  const html = await prerenderHTML(wrap(doc));
  assert.doesNotMatch(html, /<script[\s>]/i);
  assert.doesNotMatch(html, /<noscript>/);
  assert.equal(html.match(/data-baren-page=/g).length, 2);
  assert.match(html, /@page baren0/);
  assert.match(html, /@page baren1/);
  assert.match(html, /<rect[^>]+><\/rect><a href="#dest"/);
  assert.match(html, /data-x-sp="65536"/);
  assert.match(html, /data-source="a&quot;&lt;.tex:1:2"/);
  assert.match(html, /\$&amp;&lt;\/script&gt;&lt;em&gt; &amp; "字"/);
  assert.match(html, /font\/otf;base64,/);
});

test('unknown version and malformed input fail', async () => {
  await assert.rejects(prerenderHTML(wrap({...doc,version:4})), /Unsupported/);
  await assert.rejects(prerenderHTML('<html/>'), /Expected Baren HTML/);
});

test('DVI projection separates baselines and reports spaces without moving real glyphs', async () => {
  const glyph = (text, x, y) => ({text, xSP:x, ySP:y, sizeSP:10*pt, advanceSP:5*pt});
  const reference = {version:1, units:'sp',producer:'reference-dvi',pages:[{
    widthSP:100*pt,heightSP:120*pt,
    runs:[glyph('A',pt,10*pt),glyph('B',6*pt,10*pt),glyph('C',14*pt,10*pt),glyph('Z',pt,20*pt)]
  }]};
  const html = await prerenderHTML(wrap(reference));
  assert.equal((html.match(/data-inferred-space="true"/g)||[]).length,1);
  assert.equal((html.match(/data-x-sp="/g)||[]).length,4);
  assert.equal((html.match(/<text /g)||[]).length,2);
  assert.match(html, /font-family="BarenRoman"/);
  assert.match(html, /<tspan x="11" y="10" data-inferred-space="true"> <\/tspan><tspan x="14" y="10"/);
});

test('literal TeX anchor IDs are URL-encoded once in SVG links', async () => {
  const page = {widthSP:200*pt,heightSP:100*pt,anchors:[{id:'item%20',xSP:pt,ySP:pt}],
    runs:[{text:'Jump',link:'#item%20',xSP:pt,ySP:pt,sizeSP:10*pt,advanceSP:10*pt}]};
  const result = await prerenderHTML(wrap({version:1,units:'sp',pages:[page]}));
  assert.match(result,/<g id="item%20"/);
  assert.match(result,/<a href="#item%2520"/);
});

function glyphDocument(runs) {
  return {version:1, units:'sp', producer:'baren-swift', pages:[{
    widthSP:200*pt, heightSP:100*pt, anchors:[{id:'target',xSP:pt,ySP:pt}], runs
  }]};
}

const wordRun = {text:'AVA',xSP:13.25*pt,ySP:20*pt,sizeSP:10*pt,advanceSP:19*pt};

test('each positioned word stays one selectable SVG text node with absolute glyph origins', async () => {
  const plain = {...wordRun, glyphOffsetsSP:[0,5.5*pt,12.75*pt]};
  const linked = {...wordRun, text:'WAVE',xSP:41.5*pt,advanceSP:26*pt,link:'#target',
                  glyphOffsetsSP:[0,8.25*pt,14*pt,20.125*pt]};
  const legacy = {...wordRun, text:'Legacy',xSP:93.75*pt};
  const html = await prerenderHTML(wrap(glyphDocument([plain, linked, legacy])));
  const svg = html.match(/<svg\b[^>]*>([\s\S]*?)<\/svg>/)[1];
  const words = [...svg.matchAll(/<text\b([^>]*)>([^<]*)<\/text>/g)];
  assert.deepEqual(words.map(match => match[2]), ['AVA','WAVE','Legacy']);
  assert.deepEqual(words.map(match => match[1].match(/\bx="([^"]+)"/)[1]),
                   ['13.25 18.75 26','41.5 49.75 55.5 61.625','93.75']);
  assert.equal((svg.match(/<a\b/g)||[]).length, 1);
  assert.match(svg, /<a\b[^>]*href="#target"[^>]*><text\b[^>]*>WAVE<\/text><\/a>/);
  assert.doesNotMatch(svg, /<tspan\b|aria-hidden="true"/);
});

test('origin counts follow Unicode scalar values when Page IR comes from another producer', async () => {
  const run = {...wordRun, text:'𝔸B',glyphOffsetsSP:[0,6*pt]};
  const html = await prerenderHTML(wrap(glyphDocument([run])));
  assert.match(html, /<text x="13.25 19.25"[^>]*>𝔸B<\/text>/);
});

test('present glyph origins must be a bounded, zero-based integer vector matching the run', async t => {
  const invalid = [
    ['too short', [0,pt], /origin count/],
    ['too long', [0,pt,2*pt,3*pt], /origin count/],
    ['nonzero first origin', [1,pt,2*pt], /origin count/],
    ['non-array', '0 1 2', /origin count/],
    ['fractional offset', [0,1.5,2*pt], /Invalid sp: glyph offset/],
    ['decimal string', [0,'12',2*pt], /Invalid sp: glyph offset/],
    ['unsafe integer', [0,Number.MAX_SAFE_INTEGER + 1,2*pt], /Invalid sp: glyph offset/],
    ['sum outside renderer range', [0,pt,2**40], /Invalid sp: glyph x/]
  ];
  for (const [label,glyphOffsetsSP,error] of invalid) {
    await t.test(label, async () => {
      await assert.rejects(prerenderHTML(wrap(glyphDocument([{...wordRun,glyphOffsetsSP}]))), error);
    });
  }
});

test('a document that has shipped zero pages produces a ready empty container', async () => {
  const html = await prerenderHTML(wrap({version:1,units:'sp',pages:[]}));
  assert.match(html, /<html\b[^>]*data-baren-status="ready"/);
  assert.match(html, /<main id="pages"><\/main>/);
  assert.doesNotMatch(html, /data-baren-page=|@page baren\d+/);
});

test('explicit TeX space glyphs keep their individual SVG positions', async () => {
  const page = structuredClone(doc.pages[0]);
  page.runs = [{text: 'A  B', xSP: pt, ySP: 2*pt, sizeSP: 10*pt, advanceSP: 20*pt,
                glyphOffsetsSP: [0,7*pt,10*pt,13*pt]}];
  delete page.paintOrder;
  const html = await prerenderHTML(wrap({...doc, pages:[page]}));
  assert.match(html, /<text[^>]*x="1 8 11 14"[^>]*xml:space="preserve"[^>]*>A  B<\/text>/);
});

test('raw CM variants keep fixed glyphs, ligatures and accents selectable while recipe parts remain vectors', async () => {
  const raw = (text, texFont, texSlot, x) => ({...wordRun, xSP:x*pt, text, texFont, texSlot});
  const html = await prerenderHTML(wrap(glyphDocument([
    raw('ffi','cmr10',14,1), raw('x\u0302','cmmi10',120,14), raw('√','cmex10',112,26),
    raw('','cmex10',117,34)
  ])));
  assert.match(html, /<tspan [^>]*data-tex-slot="14"[^>]*>ffi<\/tspan>/);
  assert.match(html, /<tspan [^>]*data-tex-slot="120"[^>]*>x̂<\/tspan>/);
  assert.match(html, /<tspan [^>]*data-tex-slot="112"[^>]*>√<\/tspan>/);
  assert.match(html, /<path [^>]*aria-hidden="true"[^>]*data-tex-slot="117"/);
  assert.match(html, /@font-face\{font-family:BarenForms\d+v\d+;src:url\(data:font\/otf;base64,/);
  assert.doesNotMatch(html, /window\.BarenCM|__BAREN_CM_DISPLAY__/);
});

test('T1 shaping respects individual EC typewriter cells and explicit sans ligatures', async () => {
  const run = (texFont, texSlot, text, xSP, advanceSP) => ({...wordRun, texFont, texSlot, text, xSP, advanceSP});
  const html = await prerenderHTML(wrap(glyphDocument([
    run('ectt1000', 102, 'f', pt, 343980),
    run('ectt1000', 105, 'i', pt + 343980, 343980),
    run('ecss1000', 28, 'fi', pt + 687960, 351260),
  ])));
  const glyphs = html.match(/<tspan [^>]*data-tex-font="ec[^>]+>[^<]+<\/tspan>/g);
  assert.equal(glyphs.length, 3);
  assert.match(glyphs[0], /'liga' 0;[^>]*data-x-sp="65536"[^>]*data-tex-slot="102">f</);
  assert.match(glyphs[1], /'liga' 0;[^>]*data-x-sp="409516"[^>]*data-tex-slot="105">i</);
  assert.match(glyphs[2], /'liga' 1;[^>]*data-x-sp="753496"[^>]*data-tex-slot="28">fi</);
});

test('T1 dotless accent bases retain logical i and j while bare dotless characters stay unchanged', async () => {
  const raw = (slot, text, x) => ({...wordRun, xSP:x*pt, text, texFont:'ecrm1000', texSlot:slot});
  const html = await prerenderHTML(wrap(glyphDocument([
    raw(25,'i\u0306',1), raw(26,'j\u0303',25), raw(25,'ı',50), raw(26,'ȷ',75)
  ])));
  assert.match(html, /data-tex-slot="25"[^>]*>ĭ<\/tspan>/u);
  assert.match(html, /data-tex-slot="26"[^>]*>j̃<\/tspan>/u);
  assert.match(html, /data-tex-slot="25"[^>]*>ı<\/tspan>/u);
  assert.match(html, /data-tex-slot="26"[^>]*>ȷ<\/tspan>/u);
  assert.match(html, /<tspan x="25 44" y="20" style="font-family:BarenEC\d+v2;/);
  assert.doesNotMatch(html, />ȷ̃<\/tspan>/u);
});

test('a combining mark has its own origin at the end of the advance of its base', async () => {
  // Without an origin of its own the mark is placed by the system. CoreText in macOS 26 raises it
  // above the base, and text extracted from the PDF then has spaces around it.
  const raw = (slot, text, x, extra) => ({...wordRun, xSP:x*pt, text, texFont:'ecrm1000', texSlot:slot, ...extra});
  const html = await prerenderHTML(wrap(glyphDocument([
    raw(101,'e\u0301',1), raw(99,'c\u0327',25), raw(120,'x\u0302\u0304',50), raw(101,'e',75),
    raw(101,'e\u0301',100, {horizontalPermille:500}), raw(28,'fi\u0302',125),
    raw(171,'\u{1f12f}\u0301',150, {texFont:'tcrm1000'})
  ])));
  const origins = text => html.match(new RegExp('<tspan x="([^"]*)" [^>]*>' + text + '</tspan>', 'u'))[1];
  assert.equal(origins('c\u0327'), '25 44');
  assert.equal(origins('x\u0302\u0304'), '50 69 69');
  assert.equal(origins('e'), '75');
  assert.deepEqual([...html.matchAll(/<tspan x="([^"]*)" [^>]*>e\u0301<\/tspan>/gu)].map(m => m[1]), ['1 20', '100 138']);
  // SVG counts characters, not UTF-16 units, so a base outside the BMP has one origin too.
  assert.equal(origins('\u{1f12f}\u0301'), '150 169');
  // Origins for single letters would break the ligature, so its mark stays with the glyph.
  assert.equal(origins('fi\u0302'), '125');
});

test('T1 wordmark uses its logical screen character and the same empty glyph through a print alias', async () => {
  const raw = (slot, text, x) => ({...wordRun, xSP:x*pt, text, texFont:'ecrm1000', texSlot:slot,
    advanceSP:slot === 23 ? 0 : wordRun.advanceSP});
  const html = await prerenderHTML(wrap(glyphDocument([
    raw(65,'A',1), raw(23,'\u200b',20), raw(23,'\u200b',20), raw(66,'B',20)
  ])));
  const svg = html.match(/<svg\b[^>]*>([\s\S]*?)<\/svg>/)[1];
  assert.equal((svg.match(/class="baren-screen-glyph"[^>]*>\u200b<\/tspan>/gu)||[]).length, 2);
  assert.equal((svg.match(/class="baren-print-glyph"[^>]*>\ue017<\/tspan>/gu)||[]).length, 2);
  assert.match(html, /\.baren-print-glyph\{display:none\}@media print\{\.baren-screen-glyph\{display:none\}\.baren-print-glyph\{display:inline\}\}/);
  assert.match(svg, /class="baren-screen-glyph"[^>]*data-tex-slot="23"/);
  // A caller cannot use the internal print alias as logical Page IR text.
  await assert.rejects(prerenderHTML(wrap(glyphDocument([raw(23,'\ue017',1)]))), /Missing TeX glyph outline/);
});

test('only empty print aliases join visible text while logical baselines keep their origins', async () => {
  const run = (slot,text,x,y) => ({text,texFont:'ecrm1000',texSlot:slot,
    xSP:x*pt,ySP:y*pt,sizeSP:10*pt,advanceSP:slot===23?0:5*pt});
  const document = glyphDocument([
    run(65,'A',1,10),run(23,'\u200b',1,20),run(23,'\u200b',30,30),
    run(23,'\u200b',30,30),run(66,'B',1,40),run(67,'C',9,40)
  ]);
  const before=JSON.stringify(document);
  const html=await prerenderHTML(wrap(document));
  const svg=html.match(/<svg\b[^>]*>([\s\S]*?)<\/svg>/)[1];
  const lines = [...svg.matchAll(/<text\b[^>]*>([\s\S]*?)<\/text>/g)].map(match => match[1]);
  assert.equal(lines.length,4);
  assert.equal((lines[0].match(/class="baren-print-glyph"/g)||[]).length,3);
  assert.doesNotMatch(lines[0],/class="baren-screen-glyph"/);
  assert.doesNotMatch(lines[1]+lines[2],/class="baren-print-glyph"/);
  assert.equal((lines[1].match(/class="baren-screen-glyph"/g)||[]).length,1);
  assert.equal((lines[2].match(/class="baren-screen-glyph"/g)||[]).length,2);
  assert.equal((svg.match(/data-inferred-space="true"/g)||[]).length,1);
  assert.match(svg,/<tspan x="6" y="40" data-inferred-space="true"> <\/tspan>/);
  const origins=[...svg.matchAll(/<tspan x="([^"]+)" y="([^"]+)"[^>]*data-x-sp="([^"]+)"[^>]*data-y-sp="([^"]+)"/g)]
    .map(m=>m.slice(1).map(Number));
  assert.deepEqual(origins,[[1,10,pt,10*pt],[1,20,pt,20*pt],[30,30,30*pt,30*pt],
    [30,30,30*pt,30*pt],[1,40,pt,40*pt],[9,40,9*pt,40*pt]]);
  assert.equal((svg.match(/class="baren-print-glyph"/g)||[]).length,3);
  assert.equal((svg.match(/class="baren-screen-glyph"/g)||[]).length,3);
  assert.equal(JSON.stringify(document),before);
});

test('ordinary baselines and equal-URL links retain separate text and link rectangles', async () => {
  const base={text:'A',texFont:'ecrm1000',texSlot:65,xSP:pt,ySP:10*pt,sizeSP:10*pt,advanceSP:5*pt};
  for(const change of [{},{sizeSP:12*pt},{fillRGB:0xff0000},{link:'#target'},{role:'heading'}]) {
    const html=await prerenderHTML(wrap(glyphDocument([base,{...base,ySP:20*pt,...change}])));
    assert.equal((html.match(/<text /g)||[]).length,2);
  }
  const linked=await prerenderHTML(wrap(glyphDocument([
    {...base,link:'https://example.com'},
    {...base,text:'B',texSlot:66,xSP:150*pt,ySP:90*pt,link:'https://example.com'}
  ])));
  assert.equal((linked.match(/<a href="https:\/\/example.com"/g)||[]).length,2);
  assert.equal((linked.match(/<text /g)||[]).length,2);
  const document=glyphDocument([base,{...base,ySP:20*pt}]);
  document.pages[0].rules=[{xSP:pt,ySP:15*pt,widthSP:10*pt,heightSP:pt}];
  document.pages[0].paintOrder=[{kind:'run',index:0},{kind:'rule',index:0},{kind:'run',index:1}];
  const html=await prerenderHTML(wrap(document));
  assert.match(html,/<\/text><rect[^>]*><\/rect><text /);
});

test('leading empty print aliases precede visible ink without moving the screen line', async () => {
  const base={texFont:'ecrm1000',xSP:pt,sizeSP:10*pt};
  const html=await prerenderHTML(wrap(glyphDocument([
    {...base,text:'\u200b',texSlot:23,ySP:10*pt,advanceSP:0},
    {...base,text:'A',texSlot:65,ySP:20*pt,advanceSP:5*pt}
  ])));
  const lines=[...html.matchAll(/<text\b[^>]*>([\s\S]*?)<\/text>/g)].map(match=>match[1]);
  assert.equal(lines.length,2);
  assert.match(lines[0],/class="baren-screen-glyph"/);
  assert.doesNotMatch(lines[0],/class="baren-print-glyph"/);
  assert.match(lines[1],/^<tspan x="1" y="10"[^>]*class="baren-print-glyph"[^>]*>\ue017<\/tspan><tspan x="1" y="20"/u);
});

test('empty print aliases never cross links, fonts, styles or intervening paint', async () => {
  const base={texFont:'ecrm1000',xSP:pt,sizeSP:10*pt};
  const visible={...base,text:'A',texSlot:65,ySP:10*pt,advanceSP:5*pt};
  const empty={...base,text:'\u200b',texSlot:23,ySP:20*pt,advanceSP:0};
  for(const change of [{sizeSP:12*pt},{fillRGB:0xff0000},{link:'#target'},
                       {role:'heading'},{texFont:'ecti1000'}]) {
    const html=await prerenderHTML(wrap(glyphDocument([visible,{...empty,...change}])));
    const lines=[...html.matchAll(/<text\b[^>]*>([\s\S]*?)<\/text>/g)].map(match=>match[1]);
    assert.doesNotMatch(lines[0],/class="baren-print-glyph"/);
    assert.match(lines[1],/class="baren-print-glyph"/);
  }
  const document=glyphDocument([visible,empty]);
  document.pages[0].rules=[{xSP:pt,ySP:15*pt,widthSP:10*pt,heightSP:pt}];
  document.pages[0].paintOrder=[{kind:'run',index:0},{kind:'rule',index:0},{kind:'run',index:1}];
  const html=await prerenderHTML(wrap(document));
  assert.match(html,/<\/text><rect[^>]*><\/rect><text [^>]*>[\s\S]*class="baren-print-glyph"/);
  assert.doesNotMatch(html.match(/<text\b[^>]*>([\s\S]*?)<\/text>/)[1],/class="baren-print-glyph"/);
});

test('the two Font Awesome circles are distinct and other slots remain unsupported', async () => {
  for (const [texFont, text, id] of [['fa5free0regular', '○', 'Regular'], ['fa5free0solid', '●', 'Solid']]) {
    const glyph = {...wordRun, texFont, text, texSlot:187};
    const html = await prerenderHTML(wrap(glyphDocument([glyph])));
    assert.match(html, /<path [^>]*A484 484 [^>]*data-tex-slot="187"/);
    assert.equal(html.includes('A391 391'), id === 'Regular');
    for (const texSlot of [0, 186, 188, '187', null]) {
      await assert.rejects(prerenderHTML(wrap(glyphDocument([{...glyph, texSlot}]))),
                           /Unavailable Font Awesome display slot/);
    }
  }
});

test('the TX text ring uses the bundled path and no other TX symbol slots', async () => {
  const tx = {...wordRun, text:'◯', texFont:'txsy', texSlot:13};
  const html = await prerenderHTML(wrap(glyphDocument([tx])));
  assert.match(html, /<path [^>]*A414 413 [^>]*A368 367 [^>]*aria-label="◯"[^>]*data-tex-font="txsy"[^>]*data-tex-slot="13"/);
  for (const texSlot of [0, 12, 14, '13']) {
    await assert.rejects(prerenderHTML(wrap(glyphDocument([{...tx, texSlot}]))),
                         /Missing TeX glyph outline|Unsupported TeX font or slot/);
  }
});

test('unsupported physical fonts and slot numbers report deterministic diagnostics', async () => {
  for (const [texFont, texSlot, text] of [['unknown', 12, 'x'], ['cmex10', 128, 'x'],
                                         ['__proto__', 0, 'x'], ['constructor', 0, 'x']]) {
    await assert.rejects(prerenderHTML(wrap(glyphDocument([{...wordRun, text, texFont, texSlot}]))),
                         /Unsupported (TeX font or slot|logical text)/);
  }
});

test('OT1 alternate punctuation and Polish stroke render at the recorded slots', async () => {
  const run = (font, slot, text, x) => ({...wordRun, xSP: x*pt, text, texFont:font, texSlot:slot});
  const html = await prerenderHTML(wrap(glyphDocument([
    run('cmr10',32,'',0), run('cmr10',60,'¡',10), run('cmr5',60,'<',20),
    run('cmcsc10',62,'>',30), run('cmcsc10',14,'¡',40), run('cmcsc10',15,'¿',50),
    run('cmex10',0,'Q',60), run('cmti10',36,'£',70)
  ])));
  assert.match(html, /<path [^>]*aria-hidden="true"[^>]*data-tex-font="cmr10"[^>]*data-tex-slot="32"/);
  assert.match(html, /data-tex-font="cmr5"[^>]*data-tex-slot="60"[^>]*>&lt;<\/tspan>/);
  assert.match(html, /data-tex-font="cmcsc10"[^>]*data-tex-slot="62"[^>]*>&gt;<\/tspan>/);
  assert.match(html, /data-tex-slot="14"[^>]*>¡<\/tspan>/);
  assert.match(html, /data-tex-slot="15"[^>]*>¿<\/tspan>/);
  assert.match(html, /<path [^>]*aria-label="Q"[^>]*data-tex-font="cmex10"[^>]*data-tex-slot="0"/);
  assert.match(html, /data-tex-font="cmti10"[^>]*data-tex-slot="36"[^>]*>£<\/tspan>/);
});

test('Latin Modern sterling uses the real OT1 slot above 127 and selectable text', async () => {
  const glyph = {...wordRun, text:'£', texFont:'rm-lmri10', texSlot:191};
  const html = await prerenderHTML(wrap(glyphDocument([glyph])));
  assert.match(html, /data-tex-slot="191"/);
  assert.match(html, />£<\/(?:tspan|text)>/);
  assert.match(html, /BarenLM/);
});

test('DvipsEncoding selects old physical names, slots and dedicated outlines', async () => {
  const runs = [['phvb',48,'0'], ['ptmb',174,'fi'], ['ptmb',208,'—']].map(
    ([texFont,texSlot,text], i) => ({...wordRun, texFont, texSlot, text, xSP:(i+1)*pt}));
  const html = await prerenderHTML(wrap(glyphDocument(runs)));
  assert.match(html, /font-family:BarenDvipsHerosphvb/);
  assert.match(html, /font-family:BarenDvipsTermesptmb/);
  assert.match(html, /data-tex-slot="174"/);
  assert.match(html, /GUST Font License/);
  assert.doesNotMatch(html, /BarenTermesptmb7t|BarenCursor/);
  const bad = {...runs[0], texFont:'phvb8r'};
  await assert.rejects(prerenderHTML(wrap(glyphDocument([bad]))), /Unsupported TeX font or slot/);
});

test('Courier uses the twelve original OT1 and T1 font names and only the selected Cursor outlines', async () => {
  for (const encoding of ['7t','8t']) {
    const names = ['r','ro','rc','b','bo','bc'].map(style => 'pcr' + style + encoding);
    const runs = names.map((texFont, index) => ({...wordRun, text:'A', texFont, texSlot:65, xSP:(index+1)*pt}));
    const html = await prerenderHTML(wrap(glyphDocument(runs)));
    for (const name of names) {
      assert.ok(html.includes('font-family:BarenCursor' + name));
      assert.ok(html.includes('data-tex-font="' + name + '"'));
    }
    assert.match(html, /TeX Gyre Cursor 2\.609/);
    assert.match(html, /GUST Font License/);
    assert.doesNotMatch(html, /BarenTermes|BarenPagella/);
    assert.ok(!html.includes('BarenCursorpcrr' + (encoding === '7t' ? '8t' : '7t')));
  }
  const run = {...wordRun, text:'A', texFont:'pcrr8r', texSlot:65};
  await assert.rejects(prerenderHTML(wrap(glyphDocument([run]))), /Unsupported TeX font or slot/);
});

test('Helvetica uses the twelve original OT1 and T1 font names and only the selected Heros outlines', async () => {
  for (const encoding of ['7t','8t']) {
    const names = ['r','ro','rc','b','bo','bc'].map(style => 'phv' + style + encoding);
    const runs = names.map((texFont, index) => ({...wordRun, text:'A', texFont, texSlot:65, xSP:(index+1)*pt}));
    const html = await prerenderHTML(wrap(glyphDocument(runs)));
    for (const name of names) {
      assert.ok(html.includes('font-family:BarenHeros' + name));
      assert.ok(html.includes('data-tex-font="' + name + '"'));
    }
    assert.match(html, /TeX Gyre Heros 2\.609/);
    assert.match(html, /GUST Font License/);
    assert.doesNotMatch(html, /BarenTermes|BarenPagella|BarenCursor/);
    assert.ok(!html.includes('BarenHerosphvr' + (encoding === '7t' ? '8t' : '7t')));
  }
  const run = {...wordRun, text:'A', texFont:'phvr8r', texSlot:65};
  await assert.rejects(prerenderHTML(wrap(glyphDocument([run]))), /Unsupported TeX font or slot/);
});

test('TS1 symbols use the PSNFSS companion catalog independently of the body encoding', async () => {
  const runs = ['ptmri8c', 'pcrbo8c'].map((texFont, i) =>
    ({...wordRun, text:'•', texFont, texSlot:136, xSP:(i+1)*pt}));
  const html = await prerenderHTML(wrap(glyphDocument(runs)));
  assert.match(html, /font-family:BarenTermesptmri8c/);
  assert.match(html, /font-family:BarenCursorpcrbo8c/);
  assert.match(html, /data-tex-slot="136"/);
  assert.match(html, /GUST Font License/);
  assert.doesNotMatch(html, /BarenTermesptmr7t|BarenCursorpcrbo8t/);
  const invalid = change => prerenderHTML(wrap(glyphDocument([{...runs[0], ...change}])));
  await assert.rejects(invalid({texFont:'pcrri8c'}), /Unsupported TeX font or slot/);
  await assert.rejects(invalid({text:'A', texSlot:65}), /Missing TeX glyph outline/);
});

test('all eight T1 Palatino faces use embedded Pagella derivatives and preserve glyph origins', async () => {
  const fonts = ['pplr8t','pplri8t','pplro8t','pplrc8t','pplb8t','pplbi8t','pplbo8t','pplbc8t'];
  const runs = fonts.flatMap((texFont, index) => [
    {...wordRun, text:'A', texFont, texSlot:65, xSP:(index+1)*pt},
    {...wordRun, text:'ffi', texFont, texSlot:30, xSP:(index+10)*pt},
  ]);
  const document = glyphDocument(runs);
  const original = JSON.stringify(document);
  const html = await prerenderHTML(wrap(document));
  for (const font of fonts) {
    assert.match(html, new RegExp('font-family:BarenPagella' + font + '(?:v[0-9]+)?;'));
    assert.match(html, new RegExp('data-tex-font="' + font + '"[^>]*data-tex-slot="30"[^>]*>ffi<\\/tspan>'));
  }
  const origins = [...html.matchAll(/<tspan\b[^>]*data-x-sp="(\d+)"[^>]*data-y-sp="(\d+)"/g)]
    .map(match => match.slice(1).map(Number));
  assert.deepEqual(origins, runs.map(run => [run.xSP, run.ySP]));
  assert.match(html, /TeX Gyre Pagella 2\.501/);
  assert.match(html, /GUST Font License/);
  assert.doesNotMatch(html, /BarenTermes|<script[\s>]/i);
  assert.equal(JSON.stringify(document), original);
});

test('Palatino static output rejects unprovided encodings and undeclared physical fonts', async () => {
  for (const texFont of ['pplr7t', 'pplr8r', 'pplunknown8t']) {
    const run = {...wordRun, text:'A', texFont, texSlot:65};
    await assert.rejects(prerenderHTML(wrap(glyphDocument([run]))), /Unsupported TeX font or slot/);
  }
});

test('Japanese jlreq glyphs use the matching local outline in static HTML', async () => {
  const glyph = {...wordRun, text:'‐', japaneseFont:'ujlreqg', inkOffsetSP:-245760};
  const html = await prerenderHTML(wrap(glyphDocument([glyph])));
  assert.match(html, /data-jfm="ujlreqg"/);
  assert.match(html, /font-family:BarenJPGothic/);
  assert.match(html, /data:font\/woff2;base64,/);
  assert.doesNotMatch(html, /__BAREN_JP_(FONT|GOTHIC)__/);
});

test('document ink is preserved for text and rules and must be a packed RGB number', async () => {
  const sample = structuredClone(doc);
  sample.pages[0].runs[0].fillRGB = 0x0080ff;
  sample.pages[0].rules[0].fillRGB = 0xffffbf;
  const html = await prerenderHTML(wrap(sample));
  assert.match(html, /<rect[^>]*fill="#ffffbf"/);
  assert.match(html, /<text[^>]*fill="#0080ff"/);
  sample.pages[0].runs[0].fillRGB = 'url(invalid)';
  await assert.rejects(prerenderHTML(wrap(sample)), /Invalid sRGB ink/);
});

test('static sheets retain distinct logical and physical dimensions in integer sp', async () => {
  const pages = [
    {widthSP:19579138, heightSP:27597261, runs:[]},
    {widthSP:4000*pt, heightSP:4000*pt, runs:[]},
    {widthSP:27597261, heightSP:39158276, mediaWidthSP:39158276, mediaHeightSP:27597261, runs:[]},
  ];
  const html = await prerenderHTML(wrap({version:1, units:'sp', producer:'baren-swift', pages}));
  assert.deepEqual(Array.from(html.matchAll(/data-baren-sheet-sp="([^"]+)"/g), match => match[1]),
    ['19579138 27597261 19579138 27597261','262144000 262144000 262144000 262144000',
     '27597261 39158276 39158276 27597261']);
  assert.doesNotMatch(html, /id="baren-document"/);
});

test('physical stock changes the sheet and SVG viewport without scaling TeX coordinates', async () => {
  const page = {widthSP:300*pt, heightSP:250*pt, mediaWidthSP:320*pt, mediaHeightSP:420*pt,
    runs:[{text:"A", xSP:13*pt, ySP:23*pt, sizeSP:10*pt, advanceSP:6*pt}]};
  const html = await prerenderHTML(wrap({version:1,units:'sp',producer:'baren-swift',pages:[page]}));
  assert.match(html, /viewBox="0 0 320 420"/);
  assert.match(html, /<text x="13" y="23"/);
  page.widthSP = 0;
  await assert.rejects(prerenderHTML(wrap({version:1,units:'sp',producer:'baren-swift',pages:[page]})), /Invalid page dimension/);
});

test('static HTML preserves DOCVIEW for PDF export without executing input scripts', async () => {
  const view = {pageMode:'UseOutlines', destination:{page:2, kind:'XYZ', parameters:[null,20.5,1.25]}};
  const html = await prerenderHTML(wrap({...doc, documentView:view}));
  const metadata = /<script type="application\/json" id="baren-document-view">([\s\S]*?)<\/script>/.exec(html);
  assert.ok(metadata);
  assert.deepEqual(JSON.parse(metadata[1]), {documentView:view,pageCount:2});
  assert.doesNotMatch(html, /input code was run/);
  assert.doesNotMatch(html, /id="baren-document"/);
  const withoutView = await prerenderHTML(wrap(doc));
  assert.equal(html.replace(metadata[0], ''), withoutView);
});


test('vector clips share only identical page-local geometry and rule', async () => {
  const shape = x => [{kind:'move',pointsSP:[0,0]},{kind:'line',pointsSP:[x,0]},
                      {kind:'line',pointsSP:[x,pt]},{kind:'close',pointsSP:[]}];
  const clip = x => ({segments:shape(x),evenOdd:false});
  const path = (...clips) => ({style:'fill',segments:shape(3*pt),rgb:0x123456,clips});
  function page(paths, anchors=[]) {
    return {widthSP:20*pt,heightSP:20*pt,runs:[],rules:[],anchors,paths,
            paintOrder:paths.map((_,index) => ({kind:'path',index}))};
  }
  const render = (...pages) => prerenderHTML(wrap({version:1,units:'sp',pages}));
  const a = clip(pt), b = {...a,evenOdd:true};
  const output = await render(
    page([path(a,b),path(structuredClone(a)),path(b,a),path(clip(pt+1))]),
    page([path(a)], [{id:'baren-pgf-clip-1',xSP:pt,ySP:pt}]));
  const refs = html => [...html.matchAll(/clip-path="url\(#baren-pgf-clip-(\d+)\)"/g)].map(m=>+m[1]);
  const ids = html => [...html.matchAll(/<clipPath id="baren-pgf-clip-(\d+)"/g)].map(m=>+m[1]);
  assert.deepEqual(ids(output), [2,3,7,8]);
  assert.deepEqual(refs(output), [2,3,2,3,2,7,8]);
  assert.match(output, /clip-path="url\(#baren-pgf-clip-2\)"><g clip-path="url\(#baren-pgf-clip-3\)">/);
  assert.equal((output.match(/clip-rule="evenodd"/g)||[]).length, 1);
  assert.equal((output.match(/fill="#123456"/g)||[]).length, 5);
  await assert.rejects(render(page([path(a),path(clip(0.1))])), /Invalid sp/);
  await assert.rejects(render(page([path(a),path({segments:[{kind:'move',pointsSP:[0]}]})])),
                       /Invalid vector path segment/);
  const many = Array.from({length:512}, (_,i) => path(clip(pt+i)));
  const full = await render(page([...many,path(clip(2*pt)),path(clip(2*pt)),path(a),path(clip(pt+511))]));
  assert.equal(ids(full).length,514);
  assert.deepEqual(refs(full).slice(-4),[513,514,1,512]);

  // "M0 0", one " L0 1" per segment and " Z". Vary the initial
  // coordinate to reach the exact character limits without rounding.
  const longClip = (lines, start) => ({
    segments:[{kind:'move',pointsSP:[start*pt,0]},
              ...Array(lines).fill({kind:'line',pointsSP:[0,pt]}),
              {kind:'close',pointsSP:[]}],
    evenOdd:false
  });
  const exact = longClip(13106,0), over = longClip(13106,10);
  const long = await render(page([path(exact),path(exact),path(over),path(over)]));
  assert.deepEqual(refs(long),[1,1,3,4]);
  // Each key occupies 65,528 path characters + 8 for "nonzero:".
  const four = [100,101,102,103].map(x => longClip(13104,x));
  const atLimit = await render(page([...four.map(x => path(x)),path(four[3]),path(a),path(a)]));
  assert.deepEqual(refs(atLimit),[1,2,3,4,6,7]);
});

test('successive paths under the same clips share one group and keep their paint order', async () => {
  const box = (x, evenOdd=false) => ({evenOdd, segments:[{kind:'move',pointsSP:[x*pt,0]},{kind:'line',pointsSP:[9*pt,0]},
    {kind:'line',pointsSP:[9*pt,9*pt]},{kind:'close',pointsSP:[]}]});
  const [a, b, c] = [box(0), box(1), box(2)];
  const mark = {xSP:pt, ySP:pt, widthSP:pt, heightSP:pt};
  const point = (x,y) => ({xSP:x*pt,ySP:y*pt});
  const rasterImages = {png1:{pixelWidth:1, pixelHeight:1, png:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC'}};
  // An array is a path with its clips. The others name an operation between paths.
  async function draw(items, change = {}) {
    const page = {widthSP:20*pt, heightSP:20*pt, runs:[], rules:[], images:[], paths:[], paintOrder:[]};
    const add = (kind, list, item) => { page.paintOrder.push({kind, index:list.length}); list.push(item); };
    items.forEach((item, index) => {
      if (Array.isArray(item)) add('path', page.paths, {style:'fill', segments:c.segments, rgb:index, clips:item, ...change[index]});
      else if (item === 'rule') add('rule', page.rules, mark);
      else if (item === 'run') add('run', page.runs, {text:'x', xSP:pt, ySP:pt, sizeSP:pt, advanceSP:pt});
      else add('image', page.images, {asset:'png1', topLeft:point(1,1), topRight:point(2,1), bottomLeft:point(1,2)});
    });
    const html = await prerenderHTML(wrap({version:1, units:'sp', pages:[page], ...(page.images.length && {rasterImages})}));
    // Read back everything painted in order, with the clips around it, and count the clip groups.
    const drawing = html.slice(html.indexOf('<svg ')).replace(/<defs>.*?<\/defs>/g, '');
    const open = [], painted = [], kinds = {rect:'rule', text:'run', use:'image'};
    let groups = 0;
    for (const [tag, name, attributes] of drawing.matchAll(/<\/?([a-z]+)([^>]*)>/g)) {
      if (tag.startsWith('</')) { if (name === 'g') open.pop(); continue; }
      const operation = name === 'path' ? Number.parseInt(attributes.match(/(?:fill|stroke)="#(\w+)"/)[1], 16) : kinds[name];
      if (operation !== undefined) painted.push([operation, ...open.filter(id => id)]);
      if (name !== 'g') continue;
      const id = attributes.match(/^ clip-path="url\(#(baren-pgf-clip-\d+)\)"$/)?.[1];
      if (id) ++groups;
      open.push(id);
    }
    return {html, groups, painted};
  }
  const defined = async (...clips) => {
    // Paint each clip once first. A definition also ends the open group.
    const items = clips.map(clip => [clip]);
    const {painted} = await draw(items);
    return {items, ids:painted.map(row => row[1])};
  };
  const {items, ids:[A, B, C]} = await defined(a, b, c);
  const check = async (rest, groups, chains) => {
    const drawn = await draw([...items, ...rest]);
    assert.equal(drawn.groups - items.length, groups);
    assert.deepEqual(drawn.painted.slice(items.length), rest.map((item, index) =>
      [Array.isArray(item) ? index + items.length : item, ...chains[index]]));
  };
  // A new object with the same shape is the same clip.
  await check([[a],[structuredClone(a)],[a]], 1, [[A],[A],[A]]);
  await check([[a],[b],[a]], 3, [[A],[B],[A]]);
  await check([[a],[],[a]], 2, [[A],[],[A]]);
  for (const between of ['rule', 'run', 'image']) await check([[a], between, [a]], 2, [[A],[],[A]]);
  // Nested clips share the outer part, and stop sharing at the first difference.
  await check([[a,b],[a,b],[a,c],[a],[a,c],[b,c],[b,a]], 7, [[A,B],[A,B],[A,C],[A],[A,C],[B,C],[B,A]]);
  await check([[a,a],[a],[a,a]], 3, [[A,A],[A],[A,A]]);
  // A path whose bounds may miss its clips keeps its own groups. WebKit then skips it as before.
  const shape = (...points) => [...points.map((p, i) => ({kind:i ? 'line' : 'move', pointsSP:p.map(v => Math.round(v*pt))})), {kind:'close', pointsSP:[]}];
  const window = (left, top, right, bottom) => ({evenOdd:false, segments:shape([left,top],[right,top],[right,bottom],[left,bottom])});
  const w = window(4, 4, 12, 12), inside = shape([5,5],[8,5],[8,8]);
  // Define the clips first, then count the groups of a path between two others.
  const groupsOf = async (segments, clips = [w]) =>
    (await draw([clips, [], clips, clips, clips], {2:{segments:inside}, 3:{segments}, 4:{segments:inside}})).groups / clips.length - 1;
  assert.equal(await groupsOf(shape([1,1],[5,1],[5,5])), 1);
  assert.equal(await groupsOf(shape([6,1],[6,20])), 1);
  for (const outside of [shape([1,5],[4,5],[4,8]), shape([1,5],[4.01,5],[4.01,8]), shape([12,5],[15,5],[15,8]),
                         shape([5,1],[8,1],[8,4]), shape([5,12],[8,12],[8,15]), shape([4,1],[4,20]), []]) {
    assert.equal(await groupsOf(outside), 3);
  }
  // Neither a control point nor a move without a line shows where the paint is.
  assert.equal(await groupsOf([{kind:'move',pointsSP:[pt,5*pt]},{kind:'curve',pointsSP:[6*pt,5*pt,6*pt,8*pt,pt,8*pt]}]), 3);
  assert.equal(await groupsOf([...shape([1,1],[2,1],[2,2]),{kind:'move',pointsSP:[6*pt,6*pt]}]), 3);
  // It has to enter the common part of nested clips. Otherwise not even the outer group is shared.
  assert.equal(await groupsOf(shape([4.5,4.5],[8,4.5],[4.5,8]), [w, window(6, 6, 12, 12)]), 1);
  assert.equal(await groupsOf(shape([4.5,8],[5.5,8],[5.5,9]), [w, window(6, 6, 12, 12)]), 3);
  // Only the bounds count. This triangle ends before the corner of the inner clip.
  assert.equal(await groupsOf(shape([4.5,4.5],[7,4.5],[4.5,7]), [w, window(6, 6, 12, 12)]), 1);
  // A rectangle that touches the left end of a circle.
  const k = 4 * 0.5523, circle = {evenOdd:false, segments:[[12,8], [12,8+k,8+k,12,8,12], [8-k,12,4,8+k,4,8],
    [4,8-k,8-k,4,8,4], [8+k,4,12,8-k,12,8]].map((p, i) => ({kind:i ? 'curve' : 'move', pointsSP:p.map(v => Math.round(v*pt))}))};
  assert.equal(await groupsOf(window(2, 5, 4, 11).segments, [circle]), 3);
  assert.equal(await groupsOf(window(2, 5, 5, 11).segments, [circle]), 1);
  // The bounds must overlap by more than the margin, also those of nested clips.
  for (const [overlap, groups] of [[4095, 3], [4096, 3], [4097, 1]]) {
    const part = overlap / pt;
    for (const [left, top] of [[2, 6], [6, 2], [12 - part, 6], [6, 12 - part]]) {
      assert.equal(await groupsOf(window(left, top, left === 2 ? 4 + part : 14, top === 2 ? 4 + part : 14).segments), groups);
    }
  }
  const across = window(3, 3, 20, 20).segments;
  for (const [overlap, shared] of [[1, false], [4096, false], [4097, true]]) {
    for (const inner of [window(12 - overlap / pt, 4, 20, 12), window(4, 12 - overlap / pt, 12, 20)]) {
      const nested = [w, inner];
      const {groups} = await draw([nested, [], nested, nested], {0:{segments:across}, 2:{segments:across}, 3:{segments:across}});
      assert.equal(groups, shared ? 4 : 6);
    }
  }
  // The fill rule is part of the clip.
  const odd = await draw([[a],[box(0, true)],[a],[a]]);
  assert.equal(odd.groups, 3);
  assert.notEqual(odd.painted[1][1], odd.painted[0][1]);
  // Every path keeps the attributes that it has without a clip.
  const line = {style:'stroke', widthSP:pt, lineCap:1, lineJoin:2, miterLimit:10, dashSP:[pt], dashPhaseSP:0};
  const styles = {0:{}, 1:{opacity:0.5}, 2:{...line, opacity:0.25}, 3:{...line, dashSP:[]},
    4:{...line, opacity:0.8, knockoutFill:{rgb:0xabcdef, evenOdd:true, opacity:0.4}}, 5:{style:'evenOdd'}};
  const plain = await draw([[],[],[],[],[],[]], styles), grouped = await draw([[a],[a],[a],[a],[a],[a]], styles);
  assert.deepEqual([plain.groups, grouped.groups], [0, 1]);
  const drawnPaths = ({html}) => html.replace(/<defs>.*?<\/defs>/g, '').match(/<path [^>]*>/g);
  assert.equal(new Set(drawnPaths(plain)).size, 6);
  assert.deepEqual(drawnPaths(grouped), drawnPaths(plain));
  // The same around a transparent path that is not shared.
  const apart = {...styles, 2:{...styles[2], segments:window(12, 5, 15, 8).segments}};
  const single = await draw([[],[],[],[],[],[]], apart), split = await draw([[a],[a],[a],[a],[a],[a]], apart);
  assert.equal(split.groups, 3);
  assert.deepEqual(split.painted.map(row => row[0]), [0, 1, 2, 3, 4, 5].map(index => index === 4 ? 0xabcdef : index));
  assert.deepEqual(drawnPaths(split), drawnPaths(single));
  // A repeated clip is still checked, also right after an equal one.
  const broken = structuredClone(a);
  broken.segments[0].pointsSP[0] = 0.5;
  await assert.rejects(draw([[a],[a],[broken]]), /Invalid sp/);
  await assert.rejects(draw([[a],[a],[{...a, segments:[{kind:'move',pointsSP:[0]}]}]]), /Invalid vector path segment/);
});

test('vector paint opacity follows the individual path style', async () => {
  const path = {style:'stroke',segments:[{kind:'move',pointsSP:[pt,pt]},{kind:'line',pointsSP:[3*pt,pt]}],
    rgb:0x112233,widthSP:pt,lineCap:0,lineJoin:0,miterLimit:10,dashSP:[],dashPhaseSP:0,clips:[]};
  const render = paths => prerenderHTML(wrap({version:1,units:'sp',pages:[{
    widthSP:20*pt,heightSP:20*pt,runs:[],rules:[],paths,paintOrder:paths.map((_,index)=>({kind:'path',index}))
  }]}));
  const result = await render([{...path,opacity:0.502},{...path,style:'fill',opacity:0},
    {...path,style:'evenOdd',opacity:0.2},path]);
  assert.match(result,/stroke-opacity="0\.502"/);
  assert.match(result,/fill-opacity="0"/);
  assert.match(result,/fill-opacity="0\.2"/);
  assert.equal((result.match(/-opacity="/g)||[]).length,3);
  const knockoutFill = {rgb:0xff0000,evenOdd:true,opacity:0.25};
  const combined = await render([{...path,opacity:0.5,knockoutFill,dashSP:[pt,pt]}]);
  assert.match(combined,/fill="#ff0000" stroke="#112233"[^>]*stroke-dasharray="1 1"/);
  assert.match(combined,/stroke-opacity="1" fill-rule="evenodd" fill-opacity="0.5" opacity="0.5"/);
  const zero = await render([{...path,opacity:0,knockoutFill:{...knockoutFill,opacity:0}}]);
  assert.match(zero,/fill-opacity="0" opacity="0"/);
  await assert.rejects(render([{...path,opacity:0.1,knockoutFill}]), /Invalid vector knockout/);
  await assert.rejects(render([{...path,opacity:0.5,style:'fill',knockoutFill}]), /Invalid vector knockout/);
  for (const opacity of [-1,1.01,null,'0.2']) {
    await assert.rejects(render([{...path,opacity:0.5,knockoutFill:{...knockoutFill,opacity}}]), /Invalid vector knockout/);
    await assert.rejects(render([{...path,opacity}]), /Invalid vector paint opacity/);
  }
});

test('precise PGF components survive SVG paths, text grouping and rules', async () => {
  const precise = [0.25, 0.5, 0.75];
  const glyph = (text, x, components) => ({text, texFont:'cmr10', texSlot:text.charCodeAt(0),
    xSP:x*pt, ySP:20*pt, sizeSP:10*pt, advanceSP:5*pt, fillRGB:0x4080bf,
    fillRGBComponents:components});
  const page = {widthSP:200*pt, heightSP:100*pt,
    runs:[glyph('A',1,precise), glyph('B',6,[0.251,0.5,0.75]), glyph('C',11,precise)],
    rules:[{xSP:pt,ySP:30*pt,widthSP:3*pt,heightSP:pt,fillRGB:0x4080bf,fillRGBComponents:precise}],
    paths:[{style:'stroke',segments:[{kind:'move',pointsSP:[pt,pt]},{kind:'line',pointsSP:[8*pt,pt]}],
      rgb:0x4080bf,rgbComponents:precise,widthSP:pt,lineCap:0,lineJoin:0,miterLimit:10,dashSP:[],dashPhaseSP:0,clips:[]}],
    paintOrder:[{kind:'path',index:0},{kind:'rule',index:0},{kind:'run',index:0},{kind:'run',index:1},{kind:'run',index:2}]};
  const input = {version:1,units:'sp',pages:[page]};
  const before = JSON.stringify(input);
  const html = await prerenderHTML(wrap(input));
  assert.match(html, /stroke="rgb\(25%,50%,75%\)"/);
  assert.match(html, /<rect[^>]*fill="rgb\(25%,50%,75%\)"/);
  assert.equal((html.match(/<text /g)||[]).length, 3, 'distinct precise inks must not share one text element');
  assert.match(html, /fill="rgb\(25.1%,50%,75%\)"/);
  assert.equal(JSON.stringify(input), before);
});

test('invalid precise RGB data fails before static output is accepted', async () => {
  const glyph = {text:'A',xSP:pt,ySP:20*pt,sizeSP:10*pt,advanceSP:5*pt,fillRGB:0x4080bf};
  for (const components of [[],[0,1],[0,0,0,1],[-0.1,0,0],[0,1.1,0],[0,null,0],[0,'0.5',1],[0,0,0]]) {
    const input = {version:1,units:'sp',pages:[{widthSP:200*pt,heightSP:100*pt,
      runs:[{...glyph,fillRGBComponents:components}]}]};
    await assert.rejects(prerenderHTML(wrap(input)), /sRGB components|packed projection/);
  }
});

test('PSNFSS math CLI rejects duplicate paths and output aliases before conversion', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'baren-math-'));
  t.after(() => rm(dir, {recursive:true, force:true}));
  const input = join(dir, 'input.html'), font = join(dir, 'font.json');
  await writeFile(input, wrap(doc));
  await writeFile(font, 'untouched');
  const script = fileURLToPath(new URL('./prerender.mjs', import.meta.url));
  const option = ['--psnfss-math-catalog', font];
  for (const [args, expected] of [
    [[font, ...option], /PSNFSS math catalog and output refer to the same file/],
    [[join(dir, 'out.html'), ...option, ...option], /Usage:/],
  ]) {
    const result = spawnSync(process.execPath, [script, input, '-o', ...args], {encoding:'utf8'});
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, expected);
    assert.equal(await readFile(font, 'utf8'), 'untouched');
  }
});

test('PSNFSS math requires a local source selected outside the document', async () => {
  const input = structuredClone(doc);
  Object.assign(input.pages[0].runs[0], {text:'Γ', texFont:'zptmcm7m', texSlot:0});
  input.psnfssMathCatalog = import.meta.url;
  const untrusted = '<script>window.BarenCM={"zptmcm7m":{}}</script>' + wrap(input);
  await assert.rejects(prerenderHTML(untrusted), /PSNFSS math display catalog required/);
  const options = {psnfssMathCatalog:new URL(import.meta.url)};
  await assert.rejects(prerenderHTML(untrusted, options), /Unexpected PSNFSS math/);
  await assert.rejects(prerenderHTML(wrap(doc), options), /Unexpected PSNFSS math/);
});

test('local mathptmx catalog selects the requested font and rejects missing ink',
  {skip: !process.env.BAREN_TEST_PSNFSS_MATH_CATALOG}, async () => {
    const options = {psnfssMathCatalog:process.env.BAREN_TEST_PSNFSS_MATH_CATALOG};
    const input = structuredClone(doc);
    const run = input.pages[0].runs[0];
    Object.assign(run, {text:'∅', texFont:'zptmcm7y', texSlot:59});
    const html = await prerenderHTML(wrap(input), options);
    assert.match(html, /data-tex-font="zptmcm7y" data-tex-slot="59"[^>]*>∅/);
    assert.match(html, /BarenLocalzptmcm7y/);
    assert.doesNotMatch(html, /BarenLocalzptmcm7m/);
    for (const texSlot of [113, 256, -1, true, '59', undefined]) {
      run.texSlot = texSlot;
      await assert.rejects(prerenderHTML(wrap(input), options), /Unavailable PSNFSS math display slot/);
    }
  });
