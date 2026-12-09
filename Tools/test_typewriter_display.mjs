import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {prerenderHTML} from './prerender.mjs';

const catalog = JSON.parse(await readFile(new URL('../Sources/BarenCore/Resources/cm-display.json', import.meta.url)));
const wrap = doc => '<script type="application/json" id="baren-document">' + JSON.stringify(doc) + '</script>';

test('italic and slanted typewriter outlines render their physical slots without face substitution', async () => {
  for (const font of ['cmitt10', 'cmsltt10']) {
    const face = catalog[font];
    assert.equal(face.glyphNames[34], 'quotedbl');
    assert.equal(face.glyphNames[92], 'backslash');
    assert.equal(face.glyphNames[94], 'asciicircum');
    assert.equal(face.glyphNames[126], 'asciitilde');
    assert.equal(face.glyphNames[36], font === 'cmitt10' ? 'sterling' : 'dollar');
    assert.notEqual(face.id, catalog.cmtt10.id);
    assert.notDeepEqual(face.paths, catalog.cmtt10.paths);
    const symbols = [['A',65], ['"',34], ['\\',92], ['^',94], ['~',126],
                     [font === 'cmitt10' ? '£' : '$',36]];
    const doc = {version:1, units:'sp', pages:[{widthSP:100*65536, heightSP:100*65536,
      runs:symbols.map(([text, texSlot], index) => ({text, texFont:font, texSlot,
        xSP:(10+index*6)*65536, ySP:20*65536, sizeSP:10*65536, advanceSP:6*65536}))}]};
    const html = await prerenderHTML(wrap(doc));
    assert.match(html, new RegExp('font-family:' + face.id + 'v0'));
    assert.equal((html.match(/data-x-sp=/g) || []).length, symbols.length);
    assert.match(html, /data-x-sp="655360" data-y-sp="1310720"/);
  }
});
