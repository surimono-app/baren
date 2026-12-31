(() => {
  "use strict";
  const assets = JSON.parse(document.getElementById("assets").textContent);
  const ui = Object.fromEntries([...document.querySelectorAll("[id]")].map(el => [el.id, el]));
  ui.notices.textContent = assets.notices;
  for (const archive of assets.noticeArchives || []) {
    const paragraph = document.createElement("p"), button = document.createElement("button");
    button.type = "button";
    button.textContent = archive.label;
    button.onclick = () => {
      const bytes = Uint8Array.from(atob(archive.base64), char => char.charCodeAt(0));
      download(new Blob([bytes], {type: "application/zip"}), archive.filename);
    };
    paragraph.append(button); ui.notices.before(paragraph);
  }
  if (assets.wasm) {
    ui["source-download"].hidden = false;
    ui["source-zip"].onclick = () => {
      const bytes = Uint8Array.from(atob(ui["compiler-source"].textContent), char => char.charCodeAt(0));
      download(new Blob([bytes], {type: "application/zip"}), "Baren-" + assets.sourceVersion + "-Source.zip");
    };
  }
  const copy = src => Object.assign(Object.create(null),src);
  const examples = new Map([["#compact-handout", assets.platexChapters], ["#platex-proof", assets.platexChapters], ["#japanese-chapters", assets.japaneseChapters],["#reader-code",assets.readerCode],["#reader-times",assets.readerTimes],["#bibliography",assets.bibliography],["#reader-columns",assets.readerColumns],["#reader-layout",assets.readerExample],["#japanese-inline-math",assets.japaneseInlineMath],["#japanese-paragraphs",assets.japaneseParagraphs],["#japanese-boxes",assets.japaneseBoxes],["#class-options",assets.options],["#font-sizes",assets.typeproof],["#display-glue",assets.displayglue],["#references",assets.references],["#linebreaks",assets.linebreaks],["#contents",assets.contentsLab],["#computer-modern",assets.computerModern],["#latin-modern",assets.latinModern]]);
  const isPLaTeX = ["#platex-proof", "#compact-handout"].includes(location.hash);
  const declaredEngine = {"#compact-handout":"platex", "#platex-proof":"platex", "#japanese-chapters":"uplatex"}[location.hash];
  const modes = {
    swift:{latexEngine:declaredEngine, generateBibliography:location.hash === "#bibliography" ? true : undefined, files:copy(examples.get(location.hash) || assets.swift), readerLayout:location.hash === "#compact-handout" ? assets.compactHandout : ["#reader-code","#reader-times","#reader-layout","#reader-columns"].includes(location.hash) ? assets.readerDefaults : undefined, engineProfile:isPLaTeX ? "ptex" : ["#japanese-chapters", "#reader-layout", "#reader-columns", "#japanese-boxes", "#japanese-paragraphs", "#japanese-inline-math"].includes(location.hash) ? "uptex" : undefined, fontProfile:["#compact-handout", "#platex-proof", "#japanese-chapters", "#reader-code", "#reader-times", "#bibliography", "#reader-columns", "#reader-layout", "#computer-modern", "#latin-modern", "#japanese-inline-math"].includes(location.hash) ? "computer-modern" : undefined, name:"Swift / WASM", caption:"Compile manuscripts, classes, and packages with Swift inside this browser worker."},
    local:{files:copy(assets.reference), name:"Local reference LaTeX", caption:"Send the manuscript and class to reference LaTeX on this computer and display its DVI."},
    proof:{files:copy(assets.reference), name:"Reference DVI samples", caption:"Compare the same manuscript at widths of 300 pt and 240 pt."}
  };
  for (const state of Object.values(modes)) Object.assign(state,{entry:"main.tex",selected:"main.tex",revision:0,shown:-1,doc:null,report:"",error:false});
  let mode, variant = "A", active, module = null, moduleBytes = null, moduleName = "", loading = false, loadId = 0, local = false, touched = false;
  const workerURL = URL.createObjectURL(new Blob([assets.worker],{type:"text/javascript"}));
  const state = () => modes[mode];
  function canRun() { return mode === "swift" ? Boolean(module) : mode === "local" && local; }
  function report(message, error = false) {
    const s = state(); s.report = message; s.error = error;
    ui.status.textContent = message; ui.statusbox.dataset.error = String(error);
  }
  function missingLinks(doc) {
    const marked = items => (items ?? []).filter(item => item.unresolved).length;
    // A text link has one run per glyph. Count its destination only once.
    const names = new Set();
    let count = marked(doc.dviHyperrefLinks) + marked(doc.pdfOutlines);
    for (const page of doc.pages ?? []) {
      count += marked(page.pdfLinks);
      for (const run of page.runs ?? []) if (run.unresolvedLink) names.add(run.link);
    }
    return count + names.size;
  }
  function controls() {
    const proof = mode === "proof", s = state();
    for (const id of ["swift","local","proof"]) ui["mode-"+id].setAttribute("aria-pressed",String(mode === id));
    ui.cancel.hidden = !active;
    ui.compile.hidden = proof;
    ui.readerPanel.hidden = mode !== "swift";
    ui.export.disabled = Boolean(s.readerInvalid);
    ui.compile.disabled = Boolean(s.readerInvalid) || Boolean(active) || !canRun() || (mode === "swift" && loading);
    ui.moduleLabel.hidden = mode !== "swift";
    ui.a.hidden = ui.b.hidden = !proof; ui.a.setAttribute("aria-pressed",String(variant === "A")); ui.b.setAttribute("aria-pressed",String(variant === "B"));
    for (const id of ["openLabel","importLabel","export"]) ui[id].hidden = proof;
    ui.source.readOnly = proof || Object.hasOwn(s.byteFiles || {}, s.selected);
    ui.sourceTitle.textContent = proof ? "Reference source" : ui.source.readOnly ? "Original bytes (read-only)" : "Source";
    const current = s.doc && s.shown === s.revision;
    const printable = Boolean(current && !s.provisional && !active);
    ui.print.disabled = ui.save.disabled = !printable;
    // The browser's own Print command can bypass a disabled toolbar button.
    ui.pages.dataset.printable = String(printable);
    ui.aux.hidden = !s.auxiliary || Object.keys(s.auxiliary.files || {}).length === 0;
    ui.aux.disabled = ui.save.disabled;
    ui.engine.textContent = mode === "swift" ? (loading ? "Loading Wasm…" : module ? moduleName : "Open a compiled baren.wasm module to start.") :
      mode === "local" ? (local ? "Connected to local TeX Live" : "Open this page through the included local server to enable reference compilation.") : "Two-page documents previously compiled with reference LaTeX";
    if (s.latexEngine && mode === "swift") ui.engine.textContent += " · Declared engine " + s.latexEngine;
    const label = proof ? "Reference " + variant : !current ? "Previous revision" : s.provisional ? "Preview only" : s.name;
    ui["proof-note"].textContent = s.doc ? label + " · " + s.doc.pages.length + " pages" : "";
  }
  function tabs() {
    const s = state();
    ui.tabs.replaceChildren();
    const names = [...Object.keys(s.files), ...Object.keys(s.byteFiles || {})];
    const entry = names.indexOf(s.entry);
    if (entry > 0) names.unshift(...names.splice(entry, 1));
    function select(name) {
      s.selected = name;
      ui.source.value = Object.hasOwn(s.files, name) ? s.files[name] : atob(s.byteFiles?.[name] || "");
      ui.source.setAttribute("aria-label", name + " contents");
      controls();
    }
    // Full TeX projects can have hundreds of dependencies. Keep the
    // manuscript visible and use the native keyboard navigation for long lists.
    if (names.length > 6) {
      const picker = document.createElement("select");
      picker.setAttribute("aria-label", "Project file");
      for (const name of names) picker.add(new Option(name, name));
      picker.value = s.selected;
      picker.onchange = () => select(picker.value);
      ui.tabs.append(picker);
    } else {
      for (const name of names) {
        const b = document.createElement("button"); b.type = "button"; b.textContent = name;
        b.setAttribute("aria-pressed", String(name === s.selected));
        b.onclick = () => {
          for (const button of ui.tabs.children) button.setAttribute("aria-pressed", String(button === b));
          select(name);
        };
        ui.tabs.append(b);
      }
    }
    ui.fileCount.textContent = names.length + (names.length === 1 ? " file" : " files");
    select(s.selected);
  }
  function fit() {
    const width = Math.max(ui.pages.clientWidth - 26, 100);
    // Each page has a fixed physical size. Read all sizes before changing any
    // frame so a long document needs just one layout pass for these reads.
    const sizes = Array.from(ui.pages.querySelectorAll(".stageframe"), frame => {
      const page = frame.firstElementChild;
      return {frame, page, width: page.offsetWidth, height: page.offsetHeight};
    });
    for (const item of sizes) {
      const scale = Math.min(width / item.width, 1.6);
      if (!Number.isFinite(scale) || scale <= 0) continue;
      item.page.style.transform = "scale(" + scale + ")";
      item.frame.style.width = (item.width * scale) + "px";
      item.frame.style.height = (item.height * scale) + "px";
    }
  }
  function show(doc) {
    ui.details.textContent = "Select a character to inspect its position and advance width.";
    if (!doc) {
      const p = document.createElement("p"); p.id = "placeholder"; p.textContent = "Composed pages appear here."; ui.pages.replaceChildren(p);
      return;
    }
    window.BarenRenderer.draw(doc,ui.pages);
    for (const page of [...ui.pages.children]) {
      const frame = document.createElement("div"); frame.className = "stageframe";
      page.replaceWith(frame); frame.append(page);
    }
    fit();
  }
  ui.pages.addEventListener("click",e => {
    const t = e.target.closest("[data-x-sp]");
    if (!t) return;
    ui.details.textContent = "“"+t.textContent+"” baseline ("+t.dataset.xSp+", "+t.dataset.ySp+") sp; advance "+t.dataset.advanceSp+" sp" + (t.dataset.source ? " · "+t.dataset.source : "");
  });
  function stop(notify = true) {
    if (!active) return;
    const job = active; active = null;
    clearTimeout(job.timer); job.abort?.abort(); job.worker?.terminate();
    if (notify) report("Compilation cancelled.");
    controls();
  }
  function choose(which) {
    stop(false); mode = which;
    syncReaderSettings();
    const s = state(); ui.caption.textContent = s.caption; tabs(); show(s.doc); report(s.report,s.error); controls();
  }
  function proof(which) {
    variant = which; const s = modes.proof;
    s.files = copy(assets.reference);
    if (which === "B") {
      s.files["fieldnote.cls"] = s.files["fieldnote.cls"].replace("{300pt}","{240pt}");
      s.files["fieldhead.sty"] = s.files["fieldhead.sty"].replace("FIELD A","FIELD B");
    }
    s.doc = assets.proofs[which]; s.shown = s.revision;
    const lines = new Set(s.doc.pages[0].runs.map(r => r.ySP)).size - 1;
    s.report = "Text width: "+(which==="A"?"300":"240")+" pt. The first page has "+lines+" text lines.";
    if (mode === "proof") choose("proof");
  }
  function changed({addition = false} = {}) {
    stop(false);
    const s = state(); s.revision++;
    if (!addition) s.latestAddition = null;
    // A later selection can fail before an earlier addition finishes.
    if (!addition || !s.error || s.latestAddition?.error !== s.report)
      report("The source has changed. Compile to update the preview.");
    controls();
  }
  const edges = ["top", "right", "bottom", "left"];
  const marginInput = edge => ui["reader" + edge[0].toUpperCase() + edge.slice(1)];
  function validReaderLayout(layout) {
    if (!layout || !layout.marginsMM) return false;
    const {paperWidthMM: w, paperHeightMM: h, marginsMM: m} = layout;
    const scale = layout.textScalePercent ?? 100;
    return Number.isInteger(scale) && scale >= 80 && scale <= 200
      && (layout.compactHandout == null || typeof layout.compactHandout === "boolean")
      && Number.isFinite(w) && Number.isFinite(h)
      && edges.every(edge => Number.isFinite(m[edge]) && m[edge] >= 0)
      && w > m.left + m.right && h > m.top + m.bottom;
  }
  function syncReaderSettings() {
    const s = state(), saved = s.readerLayout, layout = saved || assets.readerDefaults;
    s.readerInvalid = false;
    ui.readerEnabled.checked = Boolean(saved);
    ui.readerFields.disabled = !saved;
    ui.readerWidth.value = layout.paperWidthMM;
    ui.readerHeight.value = layout.paperHeightMM;
    ui.readerScale.value = layout.textScalePercent ?? 100;
    ui.readerCompact.checked = layout.compactHandout === true;
    for (const edge of edges) marginInput(edge).value = layout.marginsMM[edge];
    if (saved) ui.readerPanel.open = true;
  }
  ui.readerPanel.oninput = () => {
    if (mode !== "swift") return;
    const s = state();
    ui.readerFields.disabled = !ui.readerEnabled.checked;
    const layout = {paperWidthMM:ui.readerWidth.valueAsNumber, paperHeightMM:ui.readerHeight.valueAsNumber,
                    textScalePercent:ui.readerScale.valueAsNumber,
                    marginsMM:Object.fromEntries(edges.map(edge => [edge, marginInput(edge).valueAsNumber]))};
    if (ui.readerCompact.checked) layout.compactHandout = true;
    s.readerInvalid = ui.readerEnabled.checked && !validReaderLayout(layout);
    if (!s.readerInvalid) s.readerLayout = ui.readerEnabled.checked ? layout : undefined;
    changed();
    if (s.readerInvalid) report("Choose margins that leave a positive text area and an integer text scale from 80% to 200%.", true);
  };
  ui.source.oninput = () => {
    if (mode === "proof") return;
    const s = state();
    s.files[s.selected] = ui.source.value;
    if (s.fileTimes && Object.hasOwn(s.fileTimes, s.selected)) {
      s.fileTimes[s.selected] = {seconds: Math.floor(Date.now() / 1000), utcOffset: 0};
    }
    changed();
  };
  const pendingFaces = new Map();
  async function loadFaces(doc) {
    const packs = assets.latinModernFonts;
    const needed = new Set();
    for (const page of doc.pages) {
      for (const run of page.runs) {
        if (run.texFont && Object.hasOwn(packs, run.texFont) && !Object.hasOwn(window.BarenCM, run.texFont)) {
          needed.add(run.texFont);
        }
      }
    }
    await Promise.all(Array.from(needed, name => {
      if (!pendingFaces.has(name)) {
        const bytes = Uint8Array.from(atob(packs[name]), ch => ch.charCodeAt(0));
        const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
        const decoded = new Response(stream).json().then(face => { window.BarenCM[name] = face; });
        pendingFaces.set(name, decoded.finally(() => pendingFaces.delete(name)));
      }
      return pendingFaces.get(name);
    }));
  }
  async function execute() {
    if (!canRun() || state().readerInvalid || active || (mode === "swift" && loading)) return;
    const s = state(), currentMode = mode, rev = s.revision;
    const project = {entry:s.entry,files:copy(s.files),byteFiles:s.byteFiles,origins:s.origins,fileTimes:s.fileTimes && copy(s.fileTimes),distributionFiles:s.distributionFiles,stockTimesMetric:s.stockTimesMetric,stockT1Metrics:s.stockT1Metrics,fontProfile:s.fontProfile,engineProfile:s.engineProfile,latexEngine:s.latexEngine,readerLayout:s.readerLayout,generateBibliography:s.generateBibliography,generateIndex:s.generateIndex,indexStyle:s.indexStyle,maxPasses:s.maxPasses};
    // Only a successful result for this attempt can restore export.
    s.shown = -1;
    const job = {}; active = job;
    const started = performance.now();
    const finish = async result => {
      if (active !== job || currentMode !== mode) return;
      if (!result.ok) { stop(false); report(String(result.error || "Compilation failed."),true); return; }
      try {
        const expected = currentMode === "swift" ? "baren-swift" : "reference-dvi";
        if (result.document?.producer !== expected) throw Error("The page data has an unexpected producer.");
        await loadFaces(result.document);
        if (active !== job || currentMode !== mode) return;
        const aux = result.auxiliary;
        const missing = missingLinks(result.document);
        let refs = "", provisional = Boolean(missing);
        // The local reference server returns only the DVI document.
        // If a host supplies reference details, honor them in either mode.
        if (currentMode === "swift" || aux != null) {
          const known = aux && ["singlePass","stable","cycle","passLimit"].includes(aux.status) &&
            Number.isInteger(aux.passes) && aux.passes > 0 && Array.isArray(aux.unresolved);
          if (!known) {
            provisional = true;
            refs = " The compiler did not report a known reference status.";
          } else {
            const unstable = aux.status === "cycle" || aux.status === "passLimit";
            if (unstable || aux.unresolved.length || aux.passes > 1) refs = " Cross-references: "+aux.passes+" passes.";
            if (unstable) refs += " Reference values have not converged.";
            if (aux.unresolved.length) refs += " Unresolved references: "+aux.unresolved.join(", ")+".";
            if (unstable || aux.unresolved.length) provisional = true;
          }
        }
        if (missing) refs += " " + missing + " link(s) have no named destination.";
        if (provisional) refs += " Preview only. Resolve references and compile again before printing or saving output.";
        show(result.document);
        s.doc = result.document; s.shown = rev; s.provisional = provisional; s.auxiliary = aux;
        const ms = Math.round(performance.now()-started);
        report(s.name+" compiled "+s.doc.pages.length+" pages in "+ms+" ms."+refs);
      } catch (error) {
        if (active !== job || currentMode !== mode) return;
        report(error.message,true);
      }
      if (active === job) stop(false);
    };
    job.timer = setTimeout(() => finish({ok:false,error:"Compilation stopped after 60 seconds."}),60000);
    controls(); report(s.name+" is compiling…");
    try {
      if (currentMode === "swift") {
        const worker = new Worker(workerURL); job.worker = worker;
        worker.onmessage = e => finish(e.data);
        worker.onerror = e => finish({ok:false,error:e.message || "Could not start the worker."});
        try { worker.postMessage({module,project}); }
        catch (err) {
          if (err.name !== "DataCloneError") throw err;
          worker.postMessage({bytes:moduleBytes,project});
        }
      } else {
        job.abort = new AbortController();
        const response = await fetch("/api/reference",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(project),signal:job.abort.signal});
        let result;
        try { result = await response.json(); } catch { throw new Error("Invalid reference-server response (HTTP "+response.status+")."); }
        if (!response.ok && result.ok !== false) throw new Error("Reference-server error (HTTP "+response.status+").");
        finish(result);
      }
    } catch (err) { finish({ok:false,error:err.message}); }
  }
  async function loadModule(read, label, autoRun) {
    // Reserve this selection before reading bytes. A slower previous
    // selection (including the bundled module) must never replace it.
    if (mode === "swift") stop(false);
    modes.swift.shown = -1;
    const token = ++loadId; loading = true; module = null; moduleBytes = null; controls();
    try {
      const raw = await read();
      if (token !== loadId) return;
      const compiled = await WebAssembly.compile(raw);
      if (!WebAssembly.Module.exports(compiled).some(e => e.name === "_start" && e.kind === "function")) throw Error("The module does not export the WASI command entry point _start.");
      if (token !== loadId) return;
      module = compiled; moduleBytes = raw; moduleName = label;
      if (mode === "swift") report("Swift module loaded.");
    } catch (e) {
      if (token !== loadId) return;
      modes.swift.report = "Could not load the Wasm module. " + e.message; modes.swift.error = true;
      if (mode === "swift") report(modes.swift.report,true);
    } finally {
      if (token === loadId) { loading = false; controls(); if (autoRun && module && mode === "swift") execute(); }
    }
  }
  function save(name, data) {
    download(new Blob([JSON.stringify(data,null,2)], {type:"application/json"}), name);
  }
  function download(blob, name) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a"); a.href = url; a.download = name; a.click();
    setTimeout(() => URL.revokeObjectURL(url),1000);
  }
  const fileByteLimit = 1024 * 1024;
  const base64Limit = 4 * Math.ceil(fileByteLimit / 3);
  function validName(name, binary = false) {
    if (typeof name !== "string" || name.length > 255 || !/^[A-Za-z0-9_./-]+\.[A-Za-z0-9]+$/.test(name) ||
        !name.split("/").every(part => part && part !== "." && part !== "..")) return false;
    return /\.(tex|sty|cls|clo|def|cfg|ini|fd|ldf|ltx|rtx|sto|txt|aux|toc|ind|bbl|bib|bst|eps)$/.test(name) ||
      (binary && /\.(png|pdf|tfm)$/.test(name));
  }
  // Match TeXInputFile's storage classification. The compiler validates
  // the complete stream at the point where the image is used.
  function hasPNGEnvelope(name, bytes) {
    return name.endsWith(".png") && bytes.length >= 45 &&
      bytes.startsWith("\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR") &&
      bytes.endsWith("\x00\x00\x00\x00IEND\xae\x42\x60\x82");
  }
  function projectFiles(data) {
    // Studio handles editable projects. Import must never silently drop
    // an operation it cannot perform or downgrade a future format.
    if (data?.protocolVersion !== undefined && data.protocolVersion !== 1) {
      throw Error("Unsupported Baren request protocol version. Expected 1.");
    }
    if (data?.operation != null && data.operation !== "compileProject") {
      throw Error("This operation is not an editable Baren project.");
    }
    if (data && Object.hasOwn(data, "replayStop")) throw Error("Diagnostic replay is not an editable Baren project.");
    if (!data || !validName(data.entry) || !data.entry.endsWith(".tex") || !data.files || typeof data.files !== "object" || Array.isArray(data.files)) throw Error("Provide project JSON with a .tex entry file.");
    const entries = Object.entries(data.files);
    const byteFiles = data.byteFiles ?? {};
    if (typeof byteFiles !== "object" || Array.isArray(byteFiles)) throw Error("byteFiles must contain original bytes encoded as Base64.");
    const bytes = Object.entries(byteFiles);
    if (bytes.length && mode !== "swift") throw Error("Open projects with non-UTF-8 bytes in Swift / WASM mode.");
    if (entries.length + bytes.length > 256 || !(Object.hasOwn(data.files,data.entry) || Object.hasOwn(byteFiles,data.entry))) throw Error("Provide at most 256 files, including the entry file.");
    const encoder = new TextEncoder();
    let total = 0, raster = 0;
    for (const [name, text] of entries) {
      if (!validName(name) || typeof text !== "string") throw Error("Invalid source name or type: "+name);
      // In Unicode mode the range matches only unpaired surrogates. Encoding
      // one would silently replace it, while Swift rejects the JSON string.
      if (/[\uD800-\uDFFF]/u.test(text)) throw Error("Invalid Unicode in source: "+name);
      const size = encoder.encode(text).byteLength;
      if (size > fileByteLimit) throw Error("Input exceeds 1 MiB: "+name);
      total += size;
    }
    for (const [name, base64] of bytes) {
      if (!validName(name,true) || Object.hasOwn(data.files,name) || typeof base64 !== "string" || base64.length > base64Limit) throw Error("Invalid byte source: "+name);
      let binary;
      try { binary = atob(base64); } catch { throw Error("Could not decode Base64 source: "+name); }
      if (binary.length > fileByteLimit || btoa(binary) !== base64) throw Error("Invalid byte count or Base64 encoding: "+name);
      if (hasPNGEnvelope(name,binary)) raster += binary.length;
      else total += binary.length;
    }
    const addMetric = (value, label) => {
      if (typeof value !== "string" || value.length > base64Limit) throw Error("Invalid stock "+label+" metric.");
      let binary;
      try { binary = atob(value); } catch { throw Error("Could not decode the stock "+label+" metric."); }
      if (binary.length > fileByteLimit || btoa(binary) !== value) throw Error("Invalid stock "+label+" metric size or Base64.");
      total += binary.length;
    };
    const stockTimesMetric = data.stockTimesMetric ?? undefined;
    if (stockTimesMetric !== undefined) addMetric(stockTimesMetric,"Times");
    const metrics = data.stockT1Metrics ?? {};
    if (typeof metrics !== "object" || Array.isArray(metrics)) throw Error("Invalid stock T1 metrics.");
    // Mirror StockT1Metric.faces. ptmr8t retains its original wire field.
    const fixed = /^(?:ptm(?:rc|ri|b|bc|bi)|ppl[rb][ci]?|pcr[rb])8t$/;
    const ec = /^ec(rm|sl|bx|ti|bi|tt)(0500|0600|0700|0800|0900|1000|1095|1200|1440|1728|2074|2488|2986|3583)$/;
    for (const [name, value] of Object.entries(metrics)) {
      const face = ec.exec(name);
      if (!fixed.test(name) && (!face || (face[1] === "tt" && Number(face[2]) < 800))) {
        throw Error("Invalid stock T1 metric name: "+name);
      }
      addMetric(value,"T1");
    }
    const stockT1Metrics = Object.keys(metrics).length ? copy(metrics) : undefined;
    if (total > 8 * fileByteLimit) throw Error("The project excluding binary PNGs must not exceed 8 MiB.");
    if (raster > 8 * fileByteLimit) throw Error("Binary PNGs must not exceed 8 MiB in total.");
    const origins = data.origins ?? {};
    if (typeof origins !== "object" || Array.isArray(origins)) throw Error("Check the project origin metadata.");
    const hasInput = name => Object.hasOwn(data.files,name) || Object.hasOwn(byteFiles,name);
    for (const [name, origin] of Object.entries(origins)) {
      if (!hasInput(name) || typeof origin !== "string") throw Error("Invalid source origin: "+name);
    }
    const fileTimes = data.fileTimes ?? {};
    if (typeof fileTimes !== "object" || Array.isArray(fileTimes)) throw Error("Check the input timestamps.");
    for (const [name, value] of Object.entries(fileTimes)) {
      if (!hasInput(name) || !Number.isSafeInteger(value?.seconds) || value.seconds < -62135596800 ||
          value.seconds > 253402300799 || !Number.isInteger(value.utcOffset) ||
          Math.abs(value.utcOffset) >= 86400 || value.utcOffset % 60 !== 0) {
        throw Error("Invalid input timestamp: "+name);
      }
    }
    const distributionFiles = data.distributionFiles ?? [];
    if (!Array.isArray(distributionFiles) || distributionFiles.length > 256 || distributionFiles.some(name => typeof name !== "string" || !hasInput(name)) || new Set(distributionFiles).size !== distributionFiles.length) throw Error("Check the distribution input list.");

    if (data.fontProfile != null && !["bundled","computer-modern"].includes(data.fontProfile)) throw Error("Choose a supported font profile.");
    if (data.latexEngine != null) {
      if (!["pdflatex","latex","uplatex","platex","xelatex","lualatex"].includes(data.latexEngine)) throw Error("Check the declared LaTeX engine.");
    }
    if (mode === "local" && ((data.latexEngine && data.latexEngine !== "pdflatex") || (data.engineProfile && data.engineProfile !== "standard"))) throw Error("Local reference mode accepts pdfLaTeX projects only.");
    if (data.engineProfile != null && !["standard","pdftex","dvi","ptex","uptex"].includes(data.engineProfile)) throw Error("Choose a supported engine profile.");
    if (data.generateBibliography != null && typeof data.generateBibliography !== "boolean") throw Error("generateBibliography must be a Boolean.");
    if (data.generateBibliography && mode !== "swift") throw Error("Open projects with bibliography generation in Swift / WASM mode.");
    if (data.generateIndex != null && typeof data.generateIndex !== "boolean") throw Error("generateIndex must be a Boolean.");
    if (data.maxPasses != null && (!Number.isInteger(data.maxPasses) || data.maxPasses < 1 || data.maxPasses > 8)) throw Error("The pass limit must be an integer from 1 through 8.");
    if (data.indexStyle != null && (typeof data.indexStyle !== "string" || encoder.encode(data.indexStyle).byteLength > 65536)) throw Error("The index style must be a string no larger than 64 KiB.");
    if ((data.generateIndex || data.indexStyle != null) && mode !== "swift") throw Error("Open projects with index generation in Swift / WASM mode.");
    if (data.readerLayout != null && !validReaderLayout(data.readerLayout)) throw Error("Check the paper dimensions, margins, and text scale.");
    if (data.readerLayout != null && mode !== "swift") throw Error("Open projects with a reader layout in Swift / WASM mode.");
    return {entry:data.entry,files:copy(data.files),fileTimes:Object.keys(fileTimes).length ? copy(fileTimes) : undefined,byteFiles:bytes.length ? copy(byteFiles) : undefined,origins:Object.keys(origins).length ? copy(origins) : undefined,distributionFiles:distributionFiles.length ? [...distributionFiles] : undefined,stockTimesMetric,stockT1Metrics,fontProfile:data.fontProfile,engineProfile:data.engineProfile,latexEngine:data.latexEngine,readerLayout:data.readerLayout,generateBibliography:data.generateBibliography,generateIndex:data.generateIndex,indexStyle:data.indexStyle,maxPasses:data.maxPasses};
  }
  async function fileAction(input, task) {
    const files = [...input.files]; input.value = "";
    if (!files.length) return;
    const s = state(), revision = s.revision, id = loadId;
    // A new project supersedes earlier reads before any file can finish.
    const adding = input === ui.open;
    if (adding) s.latestAddition = {};
    else s.projectRead = {};
    const project = s.projectRead, addition = s.latestAddition;
    const current = () => state() === s && id === loadId && s.projectRead === project;
    const valid = () => current() && s.revision === revision;
    try { await task(files, valid); }
    catch (error) {
      // A previous addition can finish first. It changes the revision,
      // but an error from the latest addition is still relevant.
      if (adding ? current() && s.latestAddition === addition : valid()) {
        if (adding) addition.error = error.message;
        report(error.message,true);
      }
    }
  }
  ui.open.onchange = () => fileAction(ui.open, async (files, valid) => {
    const s = state(), staged = copy(s.files), byteFiles = copy(s.byteFiles), fileTimes = copy(s.fileTimes);
    for (const file of files) {
      if (!validName(file.name) || file.size > fileByteLimit) throw Error("Select a TeX source, class, package, auxiliary file or EPS image no larger than 1 MiB.");
      if (Object.hasOwn(staged,file.name) || Object.hasOwn(byteFiles,file.name)) throw Error("A source file already has this name: "+file.name);
      const data = new Uint8Array(await file.arrayBuffer());
      if (Number.isSafeInteger(file.lastModified)) {
        fileTimes[file.name] = {seconds: Math.floor(file.lastModified / 1000), utcOffset: 0};
      }
      try { staged[file.name] = new TextDecoder("utf-8", {fatal:true, ignoreBOM:true}).decode(data); }
      catch {
        if (s !== modes.swift) throw Error("Open non-UTF-8 source in Swift / WASM mode.");
        let binary = "";
        for (let i = 0; i < data.length; i += 16384) binary += String.fromCharCode(...data.subarray(i, i + 16384));
        byteFiles[file.name] = btoa(binary);
      }
    }
    const checked = projectFiles({entry:s.entry,files:staged,byteFiles,origins:s.origins,fileTimes,distributionFiles:s.distributionFiles,stockTimesMetric:s.stockTimesMetric,stockT1Metrics:s.stockT1Metrics});
    if (valid()) { s.files = checked.files; s.byteFiles = checked.byteFiles; s.fileTimes = checked.fileTimes; s.origins = checked.origins; s.distributionFiles = checked.distributionFiles; s.selected = files[0].name; tabs(); changed({addition:true}); }
  });
  ui.import.onchange = () => fileAction(ui.import, async ([file], valid) => {
    if (file.size > 24*1048576) throw Error("Project JSON must not exceed 24 MiB.");
    const files = projectFiles(JSON.parse(await file.text()));
    if (valid()) { state().files = files.files; state().byteFiles = files.byteFiles; state().fileTimes = files.fileTimes; state().origins = files.origins; state().distributionFiles = files.distributionFiles; state().stockTimesMetric = files.stockTimesMetric; state().stockT1Metrics = files.stockT1Metrics; state().fontProfile = files.fontProfile; state().engineProfile = files.engineProfile; state().latexEngine = files.latexEngine; state().readerLayout = files.readerLayout; state().generateBibliography = files.generateBibliography; state().generateIndex = files.generateIndex; state().indexStyle = files.indexStyle; state().maxPasses = files.maxPasses; state().entry = files.entry; state().selected = files.entry; syncReaderSettings(); tabs(); changed(); }
  });
  ui.module.onchange = () => {
    const file = ui.module.files[0]; ui.module.value = "";
    if (file) return loadModule(() => {
      if (file.size > 128*1048576) throw Error("Wasm modules must not exceed 128 MiB.");
      return file.arrayBuffer();
    },file.name,false);
  };
  ui.export.onclick = () => save("baren-project.json",{entry:state().entry,files:state().files,byteFiles:state().byteFiles,fileTimes:state().fileTimes,origins:state().origins,distributionFiles:state().distributionFiles,stockTimesMetric:state().stockTimesMetric,stockT1Metrics:state().stockT1Metrics,fontProfile:state().fontProfile,engineProfile:state().engineProfile,latexEngine:state().latexEngine,readerLayout:state().readerLayout,generateBibliography:state().generateBibliography,generateIndex:state().generateIndex,indexStyle:state().indexStyle,maxPasses:state().maxPasses});
  ui.aux.onclick = () => { if (!ui.aux.disabled && state().auxiliary) save("auxiliary.json",state().auxiliary); };
  ui.save.onclick = () => { if (!ui.save.disabled) save("pages.json",state().doc); };
  ui.print.onclick = () => { if (!ui.print.disabled) window.print(); };
  for (const key of Object.keys(modes)) ui["mode-"+key].onclick = () => { touched = true; choose(key); };
  ui.a.onclick = () => proof("A"); ui.b.onclick = () => proof("B");
  ui.compile.onclick = execute; ui.cancel.onclick = () => stop();
  document.addEventListener("keydown",event => {
    if ((event.ctrlKey || event.metaKey) && event.key === "Enter" && mode !== "proof") { event.preventDefault(); execute(); }
  });
  window.addEventListener("resize",fit);
  window.addEventListener("pagehide",() => stop(false));
  proof("A"); choose(assets.wasm ? "swift" : "proof");
  if (assets.wasm) {
    const raw = atob(assets.wasm);
    const bytes = new Uint8Array(raw.length);
    for (let i=0; i<raw.length; i++) bytes[i] = raw.charCodeAt(i);
    loadModule(async () => {
      try {
        const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
        return await new Response(stream).arrayBuffer();
      } catch (err) {
        throw Error("Could not decompress the bundled module. You can also open baren.wasm directly. "+err.message);
      }
    },"Bundled Swift module · "+assets.wasmSHA256.slice(0,12),true);
  }
  // Avoid even probing the local service when opened as a file or from a public host.
  if (/^https?:$/.test(location.protocol) && ["127.0.0.1","localhost","[::1]"].includes(location.hostname)) {
    fetch("/api/capabilities",{cache:"no-store"}).then(r => r.ok ? r.json() : {}).then(caps => {
      local = caps.reference === true; controls();
      if (local && !touched && !assets.wasm) { choose("local"); execute(); }
    }).catch(() => {});
  }
})();
