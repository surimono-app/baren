#!/usr/bin/env node
/** Materialize Baren's SVG pages and @page rules without a browser or network. */
import {createHash} from "node:crypto";
import {open, readFile, writeFile, mkdtemp, rm, rename, stat} from "node:fs/promises";
import path from "node:path";
import {pathToFileURL} from "node:url";
import vm from "node:vm";

const resources = new URL("../Sources/BarenCore/Resources/", import.meta.url);
const nsSVG = "http://www.w3.org/2000/svg";

function escapeText(text) {
  return String(text).replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

function escapeAttribute(text) {
  return escapeText(text).replaceAll('"', "&quot;");
}

// These are the node-construction operations used by the shared renderer. No
// navigation, networking, layout engine, or input-supplied program is involved.
class Element {
  constructor(tag, namespace = null) {
    this.tag = tag;
    this.namespace = namespace;
    this.attrs = new Map();
    this.dataset = {};
    this.style = {};
    this.children = [];
    this.textContent = "";
  }

  append(child) {
    if (child.tag === null) this.children.push(...child.children);
    else this.children.push(child);
  }

  get lastChild() {
    return this.children.at(-1) ?? null;
  }

  replaceChildren(fragment) {
    this.children.length = 0;
    this.append(fragment);
  }

  setAttribute(key, value) {
    this.attrs.set(key, String(value));
  }

  setAttributeNS(_namespace, key, value) {
    this.setAttribute(key, value);
  }

  serialize() {
    const attrs = new Map(this.attrs);
    if (this.id) attrs.set("id", this.id);
    if (this.className) attrs.set("class", this.className);
    if (this.tag === "svg" && this.namespace === nsSVG) {
      attrs.set("xmlns", nsSVG);
      attrs.set("xmlns:xlink", "http://www.w3.org/1999/xlink");
    }
    if (this.style.cssText) attrs.set("style", this.style.cssText);
    for (const [key, value] of Object.entries(this.dataset)) {
      attrs.set("data-" + key.replace(/[A-Z]/g, letter => "-" + letter.toLowerCase()), value);
    }
    const attributes = Array.from(attrs, ([key, value]) => ' ' + key + '="' + escapeAttribute(value) + '"').join("");
    const content = escapeText(this.textContent) + this.children.map(child => child.serialize()).join("");
    return "<" + this.tag + attributes + ">" + content + "</" + this.tag + ">";
  }
}

const localCatalogs = [{
  option: "newTXCatalog", flag: "--newtx-catalog", label: "NewTX", notice: "Notices/NewTX.md",
  accepts: name => /^(?:ntx|rm-qhv|ts1-qtm)/.test(name),
  digests: new Map([
    [3861655, "16abd3b07ded490b9af9abbad05fa4a0cd0b44ed1b47043580e050ad31945ddb"],
    [3136599, "b27011d8cfa9896ebddf21bef96951240d15e43581f7bc33f3f8b8801b2b802b"],
  ]),
}, {
  option: "psnfssMathCatalog", flag: "--psnfss-math-catalog", label: "PSNFSS math",
  notice: "Notices/PSNFSS-Times/Original-PSNFSS.md",
  accepts: name => /^zptmcm7[tmyv]$/.test(name),
  digests: new Map([[506183, "cfd59309772dc81445039ba621a50fb6f92de5d82cc2037cd59427601cc37856"]]),
}];

async function readLocal(path, {digests, label, notice}) {
  // Read at most one extra byte. The path must come from the caller, never
  // from manuscript data or font scripts in a previously exported page.
  const file = await open(path, "r");
  const length = Math.max(...digests.keys());
  const data = Buffer.alloc(length + 1);
  let total = 0;
  try {
    while (total < data.length) {
      const {bytesRead} = await file.read(data, total, data.length - total, null);
      if (!bytesRead) break;
      total += bytesRead;
    }
  } finally {
    await file.close();
  }
  const bytes = data.subarray(0, total);
  if (!digests.has(total) || createHash("sha256").update(bytes).digest("hex") !== digests.get(total)) {
    throw new Error("Unexpected " + label + " display catalog. See " + notice);
  }
  return JSON.parse(bytes.toString("utf8"));
}

function addLocal(cm, document, physicalFonts, catalog, {accepts, label, notice}) {
  const local = [...physicalFonts].filter(accepts);
  if (!local.length) return "";
  if (!catalog) throw new Error(label + " display catalog required. See " + notice);
  for (const name of local) {
    if (!Object.hasOwn(catalog.faces, name)) throw new Error("Missing " + label + " display face " + name);
    cm[name] = catalog.faces[name];
    physicalFonts.delete(name);
  }
  for (const page of document.pages) {
    for (const {texFont, texSlot, text} of page.runs) {
      if (!Object.hasOwn(catalog.faces, texFont)) continue;
      const face = catalog.faces[texFont];
      if (!Number.isInteger(texSlot) || texSlot < 0 || texSlot >= face.paths.length ||
          face.paths[texSlot] == null || (!face.paths[texSlot] && !Object.hasOwn(face.slots[texSlot], text))) {
        throw new Error("Unavailable " + label + " display slot in " + texFont);
      }
    }
  }
  return "\n" + catalog.notice;
}

export async function prerenderHTML(inputHTML, options = {}) {
  // Only the PageDocument is read from the input. Its \u003c escapes, made by
  // both the Swift and Python exporters, keep embedded '</script>' in JSON data.
  const data = /<script\s+type="application\/json"\s+id="baren-document"(?:\s+data-bitmap-origin="([^"]*)")?>([\s\S]*?)<\/script>/i.exec(inputHTML);
  if (!data) throw new Error('Expected Baren HTML containing the "baren-document" JSON block');
  const pageDocument = JSON.parse(data[2]);
  const bitmapOrigin = options.bitmapOrigin ?? data[1] ?? "metafont";
  const faces = new Set(pageDocument.pages.flatMap(page => page.runs.map(run => run.fontFace)));
  const [renderer, baseTemplate, font, slantedFont, boldFont, license] = await Promise.all([
    readFile(new URL("render.js", resources), "utf8"),
    readFile(new URL("page.html", resources), "utf8"),
    readFile(new URL("cmunrm.otf", resources)),
    faces.has("slanted") ? readFile(new URL("cmunsl.ttf", resources)) : null,
    faces.has("bold") ? readFile(new URL("cmunbx.ttf", resources)) : null,
    readFile(new URL("CMU-Fonts-OFL.txt", resources), "utf8"),
  ]);

  const physicalFonts = new Set(pageDocument.pages.flatMap(page => page.runs).map(run => run.texFont).filter(Boolean));
  if (faces.has("smallCaps")) physicalFonts.add("cmcsc10");
  if (faces.has("italic")) physicalFonts.add("cmti10");
  const needsECOriginal = [...physicalFonts].some(name => /^(?:ec|tc)/.test(name));
  const ecOriginal = needsECOriginal ? await readFile(new URL("EC-Original.zip", resources)) : null;
  const fontArchives = ecOriginal ? '<details class="screen-only"><summary>Font sources</summary><p>' +
    '<a download="EC-Original.zip" href="data:application/zip;base64,' + ecOriginal.toString("base64") + '">' +
    'Original EC font distribution and license (ZIP)</a></p></details>' : '';
  const cm = Object.create(null);
  // Rebuild the display catalog from trusted assets, just as Swift does.
  if (physicalFonts.delete("txsy")) {
    cm.txsy = JSON.parse(await readFile(new URL("BarenTXRing.json", resources), "utf8"));
  }
  for (const [name, file] of [["fa5free0regular", "BarenFACircleRegular.json"],
                              ["fa5free0solid", "BarenFACircleSolid.json"]]) {
    if (!physicalFonts.delete(name)) continue;
    for (const page of pageDocument.pages) {
      if (page.runs.some(run => run.texFont === name && run.texSlot !== 187)) {
        throw new Error("Unavailable Font Awesome display slot");
      }
    }
    cm[name] = JSON.parse(await readFile(new URL(file, resources), "utf8"));
  }
  let notices = license;
  for (const spec of localCatalogs) {
    const path = options[spec.option];
    const catalog = path == null ? null : await readLocal(path, spec);
    notices += addLocal(cm, pageDocument, physicalFonts, catalog, spec);
  }
  const isDvips = name => name === "phvb" || name === "ptmb";
  const isPSCompanion = name => /^(?:pcr|ptm).*8c$/.test(name);
  for (const [file, notice, accepts] of [
    ["BarenDvipsDisplay.json", "BarenDvips-License.txt", isDvips],
    ["cm-display.json", "AMS-Fonts-OFL.txt", name => !isDvips(name) && !/^(?:bbm|ec|tc|ptm|ppl|pcr|phv|(?:rm-)?lm)/.test(name)],
    ["BarenCompanionDisplay.json", "EC-Fonts-License.txt", name => name.startsWith("tc")],
    ["BarenBBMDisplay.json", "BarenBBM-License.txt", name => name.startsWith("bbm")],
    ["BarenECDisplay.json", "EC-Fonts-License.txt", name => name.startsWith("ec")],
    ["BarenPSNFSSTimesDisplay.json", "BarenPSNFSSTimes-License.txt", name => name.startsWith("ptm") && !isDvips(name) && !isPSCompanion(name)],
    ["BarenPSNFSSCourierDisplay.json", "BarenPSNFSSCourier-License.txt", name => name.startsWith("pcr") && !isPSCompanion(name)],
    ["BarenPSNFSSHelveticaDisplay.json", "BarenPSNFSSHelvetica-License.txt", name => name.startsWith("phv") && !isDvips(name)],
    ["BarenPSNFSSCompanionDisplay.json", "BarenPSNFSSCompanion-License.txt", isPSCompanion],
    ["BarenPSNFSSPalatinoDisplay.json", "BarenPSNFSSPalatino-License.txt", name => name.startsWith("ppl")],
    ["BarenLatinModernDisplay.json", "BarenLatinModern-License.txt", name => /^(?:rm-)?lm/.test(name)],
  ]) {
    const requested = [...physicalFonts].filter(accepts);
    if (!requested.length) continue;
    const catalog = JSON.parse(await readFile(new URL(file, resources), "utf8"));
    for (const name of requested) {
      if (!Object.hasOwn(catalog, name)) throw new Error("Unsupported TeX font or slot: " + name);
      cm[name] = catalog[name];
    }
    notices += "\n" + await readFile(new URL(notice, resources), "utf8");
  }
  let template = baseTemplate;
  const japanese = new Set(pageDocument.pages.flatMap(page => page.runs).map(run => run.japaneseFont).filter(Boolean));
  for (const [names, family, marker] of [
    [["jis", "min5", "min6", "min7", "min8", "min9", "min10", "upjisr-h", "ujlreq", "ujlreq-jidori"], "BarenJPMincho", "__BAREN_JP_FONT__"],
    [["jisg", "goth5", "goth6", "goth7", "goth8", "goth9", "goth10", "upjisg-h", "ujlreqg", "ujlreqg-jidori"], "BarenJPGothic", "__BAREN_JP_GOTHIC__"],
  ]) {
    if (names.some(name => japanese.has(name))) {
      const bytes = await readFile(new URL(family + ".woff2", resources));
      template = template.replace(marker, () => bytes.toString("base64"));
    } else {
      template = template.split("\n").filter(line => !line.includes(marker)).join("\n");
    }
  }
  if (japanese.size > 0) notices += "\n" + await readFile(new URL("HaranoAji-OFL.txt", resources), "utf8");
  const container = new Element("main");
  container.id = "pages";
  const document = {
    head: new Element("head"),
    documentElement: new Element("html"),
    createElement: tag => new Element(tag),
    createElementNS: (namespace, tag) => new Element(tag, namespace),
    createDocumentFragment: () => new Element(null),
    getElementById: id => id === "pages" ? container : null,
  };
  const context = vm.createContext({document, window: {BarenCM:cm}});
  new vm.Script(renderer, {filename: "BarenCore/Resources/render.js"}).runInContext(context);
  context.window.BarenRenderer.draw(pageDocument, container, {bitmapOrigin});
  if (options.hostPrint !== undefined) context.window.BarenRenderer.prepareForHostPrint(options.hostPrint);
  const paper = document.head.children.find(element => element.id === "baren-paper-style");
  if (!paper || document.documentElement.dataset.barenStatus !== "ready") {
    throw new Error("Renderer did not finish drawing the paper");
  }

  // The static HTML drops the page JSON. Keep the original integer dimensions
  // on each sheet, since CSS layout rounds to a fraction of a screen pixel.
  if (container.children.length !== pageDocument.pages.length) throw Error("Page count changed while drawing");
  container.children.forEach((sheet, index) => {
    if (sheet.dataset.barenPage !== String(index + 1)) throw Error("Page order changed while drawing");
    const {widthSP, heightSP, mediaWidthSP, mediaHeightSP} = pageDocument.pages[index];
    sheet.dataset.barenSheetSp = [widthSP, heightSP, mediaWidthSP ?? widthSP, mediaHeightSP ?? heightSP].join(" ");
  });

  // Static drawing still carries document-open settings for the PDF bridge.
  // Preserve only the typed metadata, never executable manuscript scripts.
  const documentView = pageDocument.documentView == null ? "" :
    '<script type="application/json" id="baren-document-view">' +
    JSON.stringify({documentView: pageDocument.documentView, pageCount: pageDocument.pages.length})
      .replaceAll('<', '\\u003c') + '</script>';

  // Substitute only into the trusted packaged template. Replacer functions
  // preserve text containing JavaScript replacement sequences such as '$&'.
  return template.split("\n").filter(line =>
    (boldFont || !line.includes("__BAREN_BOLD_FONT_DATA__")) &&
    (slantedFont || !line.includes("__BAREN_SLANTED_FONT_DATA__"))).join("\n")
    .replace("__BAREN_SLANTED_FONT_DATA__", () => slantedFont.toString("base64"))
    .replace("__BAREN_BOLD_FONT_DATA__", () => boldFont.toString("base64"))
    .replace("__BAREN_FONT_DATA__", () => font.toString("base64"))
    .replace("__BAREN_FONT_LICENSE__", () => notices.replaceAll("--", "- -"))
    .replace("__BAREN_FONT_ARCHIVES__", () => fontArchives)
    .replace('</head>', () => paper.serialize() + '</head>')
    .replace('<html lang="en">', '<html lang="en" data-baren-status="ready">')
    .replace('<main id="pages"></main>', () => container.serialize())
    .replace(/<noscript>[\s\S]*?<\/noscript>/, "")
    .replace(/<script type="application\/json" id="baren-document">__BAREN_PAGE_JSON__<\/script>/, () => documentView)
    .replace("<script>window.BarenCM=__BAREN_CM_DISPLAY__;</script>", "")
    .replace("<script>__BAREN_RENDERER__</script>", "");
}

async function main(args) {
  const options = {};
  const usage = "Usage: node Tools/prerender.mjs INPUT.html -o OUTPUT.html [--bitmap-origin metafont|dvipdfmx] [--newtx-catalog FILE] [--psnfss-math-catalog FILE]";
  if (args.length < 3 || args[1] !== "-o") throw new Error(usage);
  for (let i = 3; i < args.length; i += 2) {
    if (!args[i + 1]) throw new Error(usage);
    if (args[i] === "--bitmap-origin" && options.bitmapOrigin == null) options.bitmapOrigin = args[i + 1];
    else {
      const spec = localCatalogs.find(item => item.flag === args[i]);
      if (!spec || options[spec.option] != null) throw new Error(usage);
      options[spec.option] = args[i + 1];
    }
  }
  const [source, , target] = args;
  const existing = await stat(target).catch(err => {
    if (err.code !== "ENOENT") throw err;
    return null;
  });
  const input = await stat(source);
  if (existing && existing.ino === input.ino && existing.dev === input.dev) {
    throw new Error("Input and output refer to the same file");
  }
  for (const {option, label} of localCatalogs) {
    if (!existing || !options[option]) continue;
    const sourceFont = await stat(options[option]);
    if (sourceFont.ino === existing.ino && sourceFont.dev === existing.dev) {
      throw new Error(label + " catalog and output refer to the same file");
    }
  }
  const result = await prerenderHTML(await readFile(source, "utf8"), options);
  const temporary = await mkdtemp(path.join(path.dirname(path.resolve(target)), ".baren-static-"));
  try {
    const filename = path.join(temporary, "output.html");
    await writeFile(filename, result, "utf8");
    await rename(filename, target);
  } finally {
    await rm(temporary, {recursive: true, force: true});
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main(process.argv.slice(2)).catch(err => {
    console.error("baren-prerender: " + err.message);
    process.exitCode = 1;
  });
}
