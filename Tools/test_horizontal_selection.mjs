// Test-only display witness, not a page format or a typesetter. Never put
// horizontal rates on v1 runs: a renderer ignoring them would silently lose ink.
// Run both checks on macOS: BAREN_TEST_APPLE_WEBKIT=1 node --test Tools/test_horizontal_selection.mjs
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import {fileURLToPath} from 'node:url';
import {prerenderHTML} from './prerender.mjs';

const sp = 65536;
const cm = JSON.parse(await readFile(new URL('../Sources/BarenCore/Resources/cm-display.json', import.meta.url))).cmr10;
// FourStepPaint controls: original pdfTeX 1.40.29, 10pt cmr10, 40/40/10
// autoexpand, weights 1000/500, 3pt glue plus/minus 20000sp. Deltas from
// natural measure in sp: -53159, +57891, +5243, -10651 respectively.
// The positions include physical font kerns, NOT another scale of the gap.
const lines = [
  {word:'AV', rates:[960,980], advances:[471860,481691], positions:[0,399041,1083163,1482204]},
  {word:'AB', rates:[1040,1020], advances:[511182,473499], positions:[0,511182,1181290,1692472]},
  {word:'To', rates:[1010,1000], advances:[478049,327681], positions:[0,423435,943501,1366936]},
  {word:'Pa', rates:[990,990], advances:[441550,324404], positions:[0,423345,949180,1372525]}
];
// Nominal cmap/hmtx advances (1000 units/em) in this display face. Logical
// advanceSP includes TeX rounding and is not a browser's unscaled width.
const widths = {A:750, V:750, B:708, T:722, o:500, P:680, a:500};
const pages = lines.map(({word, advances, positions}) => ({
  widthSP:48*sp, heightSP:24*sp, runs:positions.map((dx, i) => ({
    text:word[i%2], texFont:'cmr10', texSlot:word.charCodeAt(i%2), role:'body',
    xSP:4*sp+dx, ySP:14*sp, sizeSP:10*sp, advanceSP:advances[i%2]
  }))
}));
const input = version => '<script type="application/json" id="baren-document">' +
  JSON.stringify({version, units:'sp', pages}) + '</script>';
const stock = (await prerenderHTML(input(1))).match(/<svg\b[\s\S]*?<\/svg>/g);
const label = ({word}) => word + ' ' + word;

// Decorate only the positioned glyphs of these fixed SVG fixtures, leaving
// the stock inferred space and single text element per baseline in place.
function decorate(svg, row) {
  let index = 0;
  const result = svg.replace(/<tspan\b[^>]* data-tex-slot="(\d+)"[^>]*>/g, (tag, slot) => {
    const i = index++ % 2;
    assert.equal(Number(slot), row.word.charCodeAt(i));
    const width = 10 * widths[row.word[i]] * row.rates[i] / 1e6;
    return tag.slice(0, -1) + ' textLength="' + width + '" lengthAdjust="spacingAndGlyphs">';
  });
  assert.equal(index, 4);
  return result;
}
const adjusted = stock.map((svg, i) => decorate(svg, lines[i]));

test('horizontal display experiment preserves the existing positioned line and refuses v2 input', async () => {
  await assert.rejects(prerenderHTML(input(2)), /Unsupported Baren page document/);
  assert.equal(createHash('sha256').update(Buffer.from(cm.fonts[0], 'base64')).digest('hex'),
    '6283737beaadf8bf8a1d6fc85bf7d96ad3d02289956795abfc24ff3341e993a4');
  assert.equal(adjusted.length, lines.length);
  adjusted.forEach((svg, i) => {
    assert.equal(svg.replace(/ textLength="[\d.]+" lengthAdjust="spacingAndGlyphs"/g,''), stock[i]);
    assert.equal(svg.match(/<text\b/g)?.length, 1);
    assert.equal(svg.match(/<tspan\b/g)?.length, 5);
    assert.equal(svg.match(/data-inferred-space="true"/g)?.length, 1);
    assert.equal(svg.replace(/<[^>]*>/g,''), label(lines[i]));
    const pair = [[7.2,7.35], [7.8,7.2216], [7.2922,5], [6.732,4.95]][i];
    assert.deepEqual([...svg.matchAll(/ textLength="([\d.]+)"/g)].map(m => +m[1]),
      [...pair, ...pair]);
  });
});

const queries = [...lines.map(label), 'AVAV', 'A V A V', 'NoSuchLine'];
function inspect(svgs) {
  const html = '<!doctype html><meta charset="utf-8">' +
    '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; font-src data:; style-src \'unsafe-inline\'">' +
    '<style>@font-face{font-family:' + cm.id + 'v0;src:url(data:font/otf;base64,' + cm.fonts[0] + ') format("opentype")}' +
    'body{margin:0}svg{display:block;width:48px;height:24px}</style>' + svgs.join('');
  const script = fileURLToPath(new URL('test_horizontal_selection.swift', import.meta.url));
  const result = spawnSync('/usr/bin/swift', [script], {encoding:'utf8', timeout:60000,
    input:JSON.stringify({html, queries, family:cm.id + 'v0'})});
  if (result.error) throw result.error;
  assert.equal(result.status, 0, result.stderr || result.stdout);
  return JSON.parse(result.stdout);
}

test('Apple WebKit selection, find and glyph ranges preserve mixed expansion on one line', {
  skip: process.platform !== 'darwin' || process.env.BAREN_TEST_APPLE_WEBKIT !== '1'
    ? 'requires macOS 15+ with Swift and BAREN_TEST_APPLE_WEBKIT=1' : false
}, () => {
  const reference = inspect(stock);
  const probe = inspect(adjusted);
  for (const result of [reference, probe]) {
    assert.deepEqual(result.matches, queries.map((_, i) => i < lines.length));
    assert.equal(result.rows.length, lines.length);
  }
  // CSS pixel geometry, not a raster golden. 0.001 is above JS/WebKit float
  // rounding on these 48x24 viewports but below the smallest change (0.05).
  const near = (x,y) => assert.ok(Math.abs(x-y)<0.001, x + ' != ' + y);
  probe.rows.forEach(({whole, inner, middle, glyphs}, i) => {
    const control = reference.rows[i];
    assert.ok(whole === inner || whole === inner + '\n');
    assert.equal(whole, control.whole);
    assert.equal(control.inner, label(lines[i]));
    assert.equal(inner, control.inner);
    assert.equal(control.middle, inner.slice(1,4));
    assert.equal(middle, control.middle);
    assert.equal(glyphs.length, 4);
    glyphs.forEach(([x,y,w,h], j) => {
      const [left,top,width,height] = control.glyphs[j];
      near(left, pages[i].runs[j].xSP / sp);
      near(width, 10*widths[lines[i].word[j%2]] / 1000);
      assert.ok(height > 0);
      near(x,left); near(y,top); near(h,height);
      near(w,width*lines[i].rates[j%2]/1000);
    });
  });
});
