(() => {
  "use strict";
  const SP = 65536, PT_PER_IN = 72.27;
  const ns = "http://www.w3.org/2000/svg";
  const make = (name, attrs = {}) => {
    const el = document.createElementNS(ns, name);
    for (const [key, value] of Object.entries(attrs)) el.setAttribute(key, String(value));
    return el;
  };
  const integer = (x, name) => {
    if (!Number.isSafeInteger(x) || Math.abs(x) > 2 ** 40) throw new Error("Invalid sp: " + name);
    return x;
  };
  const unit = (x, field) => integer(x, field) / SP;
  const paperExtent = (sp, field) => {
    const points = unit(sp, field);
    if (points <= 0 || points > 4000) throw new Error("Invalid page dimension: " + field);
    return points;
  };
  const ink = (rgb, components) => {
    if (rgb != null && (!Number.isInteger(rgb) || rgb < 0 || rgb > 0xffffff)) {
      throw new Error("Invalid sRGB ink");
    }
    if (components != null) {
      if (!Array.isArray(components) || components.length !== 3 ||
          !components.every(value => Number.isFinite(value) && value >= 0 && value <= 1)) {
        throw new Error("Invalid sRGB components");
      }
      const packed = components.reduce((value, channel) => (value << 8) | Math.round(channel * 255), 0);
      if (rgb != null && packed !== rgb) throw new Error("RGB components do not match their packed projection");
      return "rgb(" + components.map(value => String(value * 100) + "%").join(",") + ")";
    }
    return rgb == null ? "currentColor" : "#" + rgb.toString(16).padStart(6, "0");
  };
  const sameInk = (a, b) => ink(a.fillRGB, a.fillRGBComponents) === ink(b.fillRGB, b.fillRGBComponents);
  // Literal hdvips and pdfTeX URI actions, using the same ASCII grammar as HDvipsAnnotation.
  const driverURI = s => {
    if (typeof s !== "string" || s.length > 1024 || /[^\x21-\x7e]/.test(s)) return false;
    const host = h => h.length <= 253 && !/(?:^|\.)(?:[0-9]+|0x[0-9a-f]*)$/i.test(h) && h.split(".").every(l =>
      /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(l));
    const mail = /^mailto:([a-z0-9._+-]{1,64})@([a-z0-9.-]+)$/i.exec(s);
    if (mail) return host(mail[2]) && !/^\.|\.$|\.\./.test(mail[1]);
    const web = /^https?:\/\/([a-z0-9.-]+)(?::([0-9]{1,5}))?([/?#][a-z0-9\-._~:/?#@!$&'()*+,;=%]*)?$/i.exec(s);
    return !!web && host(web[1]) && (!web[2] || (+web[2] > 0 && +web[2] <= 65535)) &&
      !/%(?![0-9a-f]{2})|%(?:[01][0-9a-f]|7f|5c)/i.test(web[3] || "");
  };
  const linkURL = (s) => {
    if (typeof s !== "string" || /[\x00-\x1f\x7f]/.test(s)) return null;
    // PageDocument stores the literal TeX anchor name. Escape it exactly once
    // for the URL fragment; the SVG element keeps the unescaped id.
    if (s.startsWith("#")) return s.length > 1 ? "#" + encodeURIComponent(s.slice(1)) : null;
    return /^(https?:\/\/|mailto:)/i.test(s) ? s : null;
  };
  function validPDFText(value) {
    return typeof value === "string" && !/[\x00-\x1f\x7f]/.test(value) && !/[\ud800-\udfff]/u.test(value) &&
      value.length <= (/[^\x20-\x7e]/.test(value) ? 511 : 1024);
  }

  function validPDFTarget(target) {
    return typeof target === "string" && target.length && target.length <= 256 && !/[^A-Za-z0-9*:._-]/.test(target) &&
      !["pages", "baren-document", "baren-document-view", "baren-paper-style"].includes(target);
  }

  function directPDFMetadata(xml) {
    if (xml === undefined) return;
    if (typeof xml !== "string" || !xml || xml.length > 1048576 ||
        /[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff]/u.test(xml)) throw new Error("Invalid PDF metadata");
    let bytes = 0;
    for (const scalar of xml) {
      const code = scalar.codePointAt(0);
      bytes += code < 128 ? 1 : code < 2048 ? 2 : code < 65536 ? 3 : 4;
      if (bytes > 1048576) throw new Error("Invalid PDF metadata size");
    }
    // JSON protects embedded line endings when the sheet is serialized as HTML.
    return JSON.stringify(xml);
  }

  function directPDFInfo(fields) {
    if (fields === undefined) return;
    const names = ["Author", "Title", "Subject", "Creator", "Keywords", "Producer", "TemplateVersion"];
    if (!fields || typeof fields !== "object" || Array.isArray(fields) || !Object.keys(fields).length ||
        Object.entries(fields).some(([key, value]) => !names.includes(key) || !validPDFText(value))) {
      throw new Error("Invalid PDF document information");
    }
    return JSON.stringify(fields);
  }

  function directPDFOutlines(doc) {
    const items = doc.pdfOutlines;
    if (items === undefined) return;
    if (!doc.pdfXYZDestinations || !Array.isArray(items) || !items.length || items.length > 65535 ||
        doc.dviHyperrefDestinations !== undefined) throw new Error("Invalid PDF outlines");
    const names = new Set(), remaining = [];
    for (const page of doc.pages) for (const {id} of page.anchors || []) {
      if (names.has(id)) throw new Error("Invalid PDF outline target table");
      names.add(id);
    }
    let size = 0;
    for (const item of items) {
      const {target, title, count, unresolved} = item || {};
      if (!validPDFTarget(target) || names.has(target) !== (unresolved === undefined) ||
          (unresolved !== undefined && unresolved !== true) || !validPDFText(title) || !title ||
          !Number.isInteger(count) || Math.abs(count) > 65535 ||
          (item.titleUTF16BE !== undefined && (item.titleUTF16BE !== true || title.length > 511)) ||
          Object.keys(item).length !== 3 + (item.titleUTF16BE === true) + (unresolved === true) ||
          (size += target.length + title.length + 32) > 4194304) throw new Error("Invalid PDF outline");
      if (remaining.length) --remaining[remaining.length - 1];
      if (count) remaining.push(Math.abs(count));
      if (remaining.length > 64) throw new Error("Excessive PDF outline depth");
      while (remaining.at(-1) === 0) remaining.pop();
    }
    if (remaining.length) throw new Error("Incomplete PDF outline tree");
    return JSON.stringify(items);
  }

  // Both drivers declare the same ranges for the printed file. The labels
  // name pages in a PDF viewer and change nothing on the sheets.
  function pageLabelRanges(entries, pageCount, driver) {
    const error = "Invalid " + driver + " page labels";
    if (!Array.isArray(entries) || !entries.length || entries.length > 4096 ||
        entries[0]?.index !== 0) throw new Error(error);
    let previous = -1, digits = 0;
    return entries.map(row => {
      const {index, style, start, prefixHex} = row || {};
      if (!Number.isInteger(index) || index <= previous || index >= pageCount ||
          !Number.isInteger(start) || start < 1 || start > 2147483647 ||
          !["D", "R", "r", "A", "a", "blank"].includes(style) || (style === "blank" && start !== 1) ||
          (prefixHex !== undefined && (!prefixHex || !validDriverText(prefixHex))) ||
          Object.keys(row).length !== (prefixHex === undefined ? 3 : 4) ||
          (digits += prefixHex?.length ?? 0) > 2097152) throw new Error(error);
      previous = index;
      return {index, style, start, prefixHex};
    });
  }

  function directPDFPageLabels(doc) {
    if (doc.pdfPageLabels === undefined) return;
    if (doc.dviHyperrefDestinations !== undefined || doc.dviHyperrefLinks !== undefined ||
        doc.pages.some(page => (page.rules || []).some(rule => Object.hasOwn(rule, "dviHyperref")))) {
      throw new Error("Conflicting PDF page labels");
    }
    return JSON.stringify(pageLabelRanges(doc.pdfPageLabels, doc.pages.length, "PDF"));
  }

  // Direct-PDF edges are already in the same top-down frame as the page.
  // Do not infer a link's height from the glyph outlines or split the text.
  function directPDFLinks(doc, hasPDFLinks) {
    const targets = new Map();
    if (hasPDFLinks) {
      doc.pages.forEach((p, index) => {
        for (const a of p.anchors || []) {
          if (typeof a.id !== "string" || targets.has(a.id)) throw new Error("Invalid PDF link target table");
          targets.set(a.id, index + 1);
        }
      });
    }
    return (svg, links) => {
      if (links === undefined) return;
      if (!Array.isArray(links) || !links.length || links.length > 65535) throw new Error("Invalid PDF links");
      for (const link of links) {
        const {target, uri, unresolved, appearance, leftSP, topSP, rightSP, bottomSP} = link || {};
        const {borderWidthBP = 1, color = [0, 0, 0], highlight = "I", flags} = appearance || {};
        const page = targets.get(target);
        if (unresolved !== undefined && (unresolved !== true || uri !== undefined || page)) {
          throw new Error("Invalid unresolved PDF link");
        }
        // A bare mailbox in a PDF URI is a relative reference. Keep it for
        // PDF output without exposing a file-relative href in an HTML view.
        const mailbox = typeof uri === "string" && driverURI("mailto:" + uri);
        const validAction = uri === undefined ? (page || unresolved) && validPDFTarget(target)
                                              : target === "" && (driverURI(uri) || mailbox);
        if (!validAction ||
            !appearance || typeof appearance !== "object" || Array.isArray(appearance) ||
            Object.keys(appearance).some(k => !["borderWidthBP", "color", "highlight", "flags"].includes(k)) ||
            Object.keys(link).some(k => !["target", "uri", "appearance", "leftSP", "topSP", "rightSP", "bottomSP", "zeroAreaContinuation", "unresolved"].includes(k)) ||
            ![0, 1].includes(borderWidthBP) || !["N", "I", "O", "P"].includes(highlight) ||
            (flags !== undefined && flags !== 4) || !Array.isArray(color) || color.length !== 3 ||
            color.some(value => !Number.isFinite(value) || value < 0 || value > 1)) {
          throw new Error("Invalid PDF link");
        }
        const left = unit(leftSP, "PDF link left"), top = unit(topSP, "PDF link top");
        const width = unit(rightSP, "PDF link right") - left, height = unit(bottomSP, "PDF link bottom") - top;
        const zeroArea = width === 0 || height === 0;
        if (width < 0 || height < 0 || link.zeroAreaContinuation !== (zeroArea ? true : undefined))
          throw new Error("Invalid PDF link rectangle");
        const href = uri ?? "#" + encodeURIComponent(target);
        const label = mailbox ? "PDF URI " + uri : uri ?? "Go to page " + page;
        const attrs = unresolved
          ? {"aria-disabled":"true", "aria-label":"Unresolved named destination"}
          : {...(mailbox ? {} : {href}), "aria-label":label};
        const a = make("a", {...attrs, "data-baren-pdf-link":JSON.stringify(link)});
        if (mailbox) {
          a.setAttribute("aria-disabled", "true");
        } else if (!unresolved) {
          a.setAttributeNS("http://www.w3.org/1999/xlink", "xlink:href", href);
        }
        if (zeroArea) {
          a.setAttribute("aria-hidden", "true");
          a.setAttribute("tabindex", "-1");
          a.setAttribute("pointer-events", "none");
        }
        const stroke = borderWidthBP ? "rgb(" + color.map(c => Math.round(c * 255)).join(",") + ")" : "none";
        a.append(make("rect", {x:left, y:top, width, height, fill:"transparent", "pointer-events":zeroArea || mailbox || unresolved ? "none" : "all",
          stroke, "stroke-width":borderWidthBP * PT_PER_IN / 72, class:flags === 4 ? "baren-pdf-hit baren-print-link" : "baren-pdf-hit"}));
        svg.append(a);
      }
    };
  }

  // Named destinations from the 600 dpi driver use PDF coordinates and
  // arbitrary byte names. Reserve separate, safe fragment ids. Keep a map
  // back to the exact bytes (including the empty name) on each SVG target.
  const rawName = value => typeof value === "string" && value.length <= 2048 &&
    value.length % 2 === 0 && !/[^0-9a-f]/.test(value);
  function validDriverText(hex) {
    if (!rawName(hex)) return false;
    if (!hex.startsWith("feff")) {
      for (let i = 0; i < hex.length; i += 2) {
        const c = Number.parseInt(hex.slice(i, i + 2), 16);
        if (c < 32 || c > 126) return false;
      }
      return true;
    }
    if (hex.length <= 4 || hex.length % 4) return false;
    let low = false;
    for (let i = 4; i < hex.length; i += 4) {
      const c = Number.parseInt(hex.slice(i, i + 4), 16);
      if (c < 32 || c === 127 || low !== (c >= 0xdc00 && c <= 0xdfff)) return false;
      low = c >= 0xd800 && c <= 0xdbff;
    }
    return !low;
  }
  function driverInfo(info) {
    if (info === undefined) return "default";
    if (!info || typeof info !== "object") throw new Error("Invalid hdvips document information");
    const fields = [info.titleHex, info.subjectHex, info.authorHex, info.keywordsHex];
    // Carry only checked hex strings through the DOM, never interpolated TeX
    // or PostScript. Preserve BOM and literal bytes for the PDF writer.
    const custom = Object.hasOwn(info, "creatorHex");
    if (custom) fields.push(info.creatorHex);
    // The fixed driver syntax takes 119 bytes. Each hex pair becomes
    // four octal characters in the 17408-byte DVI special.
    if (!fields.every(validDriverText) || (!custom && !fields.some(Boolean)) ||
        (custom && info.creatorHex === "4c615465582077697468206879706572726566") ||
        fields.reduce((sum, field) => sum + field.length, 0) > 2 * 4322)
      throw new Error("Invalid hdvips document information");
    return (custom ? "hex5:" : "hex:") + fields.join("/");
  }
  function driverTargets(doc, occupiedIDs) {
    const targets = new Map(), pending = new Map();
    const rows = doc.dviHyperrefDestinations, unpainted = new Set();
    for (const page of doc.pages) {
      for (const r of page.rules || []) {
        if (Object.hasOwn(r, "dviHyperref")) unpainted.add(r);
      }
    }
    const prefix = new Set();
    const packageUsed = [...unpainted].some(r => r.dviHyperref?.kind === "packageProlog");
    let documentInfo;
    if (packageUsed) {
      let documentScale;
      doc.pages.forEach((page, index) => {
        let originX, originY;
        const expected = index === 0 ? ["packageProlog", "distiller"] : ["distiller"];
        expected.forEach((kind, i) => {
          const item = page.paintOrder?.[i];
          const r = item?.kind === "rule" ? page.rules?.[item.index] : null;
          const offset = r?.dviHyperref?.pageOffset;
          let x = 0, y = 0, scale = Math.round(r?.xSP * 100 / 4736287);
          if (offset !== undefined) {
            if (!offset || ![offset.xSP, offset.ySP].every(n => Number.isInteger(n) && Math.abs(n) <= 1073741823) ||
                (offset.xSP === 0 && offset.ySP === 0)) throw new Error("Invalid hdvips shipout offset");
            x = offset.xSP; y = offset.ySP; scale = offset.percent;
          }
          originX ??= x; originY ??= y; documentScale ??= scale;
          const scaled = delta => {
            const raw = (4736287 + delta) * scale;
            return Math.sign(raw) * Math.round(Math.abs(raw) / 100);
          };
          if (r?.dviHyperref?.kind !== kind || x !== originX || y !== originY ||
              !Number.isInteger(scale) || scale < 80 || scale > 200 || scale !== documentScale ||
              r.xSP !== scaled(x) || r.ySP !== scaled(y) ||
              (page.dviBoxRanges?.[0]?.first ?? expected.length) < expected.length) {
            throw new Error("Invalid hdvips page prefix");
          }
          if (kind === "packageProlog") {
            const count = r.dviHyperref.leadingHeaderCount;
            const headers = doc.dviHeaderFiles;
            if (count !== undefined && (!Number.isInteger(count) || count < 1 || !Array.isArray(headers) ||
                headers.length > 1024 || count > headers.length || headers.some(name => name !== "l3backend-dvips.pro")))
              throw new Error("Invalid hdvips leading header count");
            if (r.dviHyperref.omitsDocumentInfo === undefined) {
              documentInfo = driverInfo(r.dviHyperref.documentInfo);
            } else if (r.dviHyperref.omitsDocumentInfo !== true || r.dviHyperref.documentInfo !== undefined) {
              throw new Error("Invalid omitted hdvips document information");
            }
          }
          prefix.add(r);
        });
      });
    }
    let serial = 0, prologs = 0;
    const instructions = unpainted.size;
    if (rows !== undefined) {
      if (!Array.isArray(rows) || rows.length > 65535) throw new Error("Invalid hdvips destination table");
      for (const row of rows) {
        if (!row || !rawName(row.nameHex) || pending.has(row.nameHex) ||
            !Number.isInteger(row.page) || row.page < 1 || row.page > doc.pages.length ||
            ![row.xBP, row.yBP].every(value => Number.isFinite(value) && Math.abs(value) <= 4000000)) {
          throw new Error("Invalid hdvips destination");
        }
        let id;
        do { id = "baren-hdvips-" + (++serial); } while (occupiedIDs.has(id));
        occupiedIDs.add(id);
        if (!targets.has(row.page)) targets.set(row.page, []);
        targets.get(row.page).push({id, row});
        pending.set(row.nameHex, {expected: row.page, seen: 0, id});
      }
    }
    const outlines = [], remaining = [];
    let labels, dataBytes = 0;
    function outline(item) {
      const {nameHex, titleHex, count} = item || {};
      if (!rawName(nameHex) || !nameHex || nameHex.match(/../g).includes("00") || !pending.has(nameHex) ||
          !titleHex || !validDriverText(titleHex) || !Number.isInteger(count) || Math.abs(count) > 65535 ||
          outlines.length >= 65535) throw new Error("Invalid hdvips outline entry");
      dataBytes += nameHex.length + titleHex.length + 32;
      if (dataBytes > 16 * 1024 * 1024) throw new Error("Excessive hdvips outline data");
      if (remaining.length) --remaining[remaining.length - 1];
      if (count) remaining.push(Math.abs(count));
      if (remaining.length > 64) throw new Error("Excessive hdvips outline depth");
      while (remaining.at(-1) === 0) remaining.pop();
      outlines.push({count, nameHex, titleHex});
    }
    function pageLabels(entries) {
      if (labels) throw new Error("Invalid hdvips page labels");
      labels = pageLabelRanges(entries, doc.pages.length, "hdvips");
    }
    const links = doc.dviHyperrefLinks;
    if (links !== undefined && (!Array.isArray(links) || !links.length || links.length > 65535)) {
      throw new Error("Invalid hdvips link table");
    }
    let linkIndex = 0;
    function annotation(item, page) {
      const link = links?.[linkIndex++];
      const {nameHex, uri, color, borderWidth, highlight} = item || {};
      const {leftBP, bottomBP, rightBP, topBP} = link || {};
      const unresolved = link?.unresolved;
      if (unresolved !== undefined &&
          (!packageUsed || unresolved !== true || uri !== undefined || pending.has(nameHex))) {
        throw new Error("Invalid unresolved hdvips link");
      }
      const target = uri === undefined
        ? rawName(nameHex) && nameHex && !nameHex.match(/../g).includes("00") &&
          (unresolved ? {} : pending.get(nameHex))
        : nameHex === "" && driverURI(uri) && {};
      if (!target || uri !== link?.uri ||
          !Array.isArray(color) || color.length !== 3 || color.some(n => !Number.isFinite(n) || n < 0 || n > 1) ||
          !Number.isFinite(borderWidth) || borderWidth < 0 || borderWidth > 32 ||
          !["N", "I", "P", "O"].includes(highlight) || link?.nameHex !== nameHex || link?.page !== page ||
          ![leftBP, bottomBP, rightBP, topBP].every(x => Number.isFinite(x) && Math.abs(x) <= 4000000) ||
          leftBP >= rightBP || bottomBP >= topBP) throw new Error("Invalid hdvips link");
      return {id:target.id, page:target.expected, data:{nameHex, uri, unresolved, color, borderWidth, highlight,
        rectBP:[leftBP, bottomBP, rightBP, topBP]}};
    }
    function consume(r, page) {
      const item = r.dviHyperref;
      if (!item || (item.pageOffset !== undefined && !prefix.has(r)) ||
          ((item.documentInfo !== undefined || item.omitsDocumentInfo !== undefined) && item.kind !== "packageProlog") ||
          (item.leadingHeaderCount !== undefined && item.kind !== "packageProlog") ||
          (item.annotation !== undefined && item.kind !== "annotation") ||
          (item.outline !== undefined && item.kind !== "outline") ||
          (item.pageLabels !== undefined && item.kind !== "pageLabels") ||
          Object.hasOwn(r, "dviEmptySpecial") || r.widthSP !== 0 || r.heightSP !== 0 ||
          r.fillRGB != null || r.fillRGBComponents != null) throw new Error("Invalid hdvips carrier");
      unit(r.xSP, "hdvips x"); unit(r.ySP, "hdvips y");
      if (!unpainted.delete(r)) throw new Error("Repeated hdvips paint operation");
      if (item.kind === "annotation") {
        if (item.nameHex !== undefined || item.operand !== undefined) throw new Error("Invalid hdvips annotation");
        return annotation(item.annotation, page);
      }
      if (item.kind === "outline" || item.kind === "pageLabels") {
        if (item.nameHex !== undefined || item.operand !== undefined) throw new Error("Invalid hdvips navigation");
        if (item.kind === "outline") outline(item.outline);
        else pageLabels(item.pageLabels);
      } else if (item.kind === "anchor" || item.kind === "line" || item.kind === "border") {
        if (!Number.isFinite(item.operand) || Math.abs(item.operand) > 16384 || item.nameHex !== undefined) {
          throw new Error("Invalid hdvips operand");
        }
      } else if (item.kind === "destination") {
        if (!rawName(item.nameHex) || !pending.has(item.nameHex) || item.operand !== undefined) {
          throw new Error("Invalid hdvips name");
        }
        // The last shipped occurrence of a name wins, including across pages.
        pending.get(item.nameHex).seen = page;
      } else {
        if ((!prefix.has(r) && !["prolog", "start", "rectangle"].includes(item.kind)) ||
            item.operand !== undefined || item.nameHex !== undefined) throw new Error("Invalid hdvips instruction");
        if (item.kind === "prolog" || item.kind === "packageProlog") ++prologs;
      }
    }
    function finish(firstSheet) {
      if (linkIndex !== (links?.length ?? 0)) throw new Error("Inconsistent hdvips link table");
      if (remaining.length) throw new Error("Incomplete hdvips outline tree");
      if (unpainted.size || (instructions ? (!prologs || prologs > 1024 || !rows) : rows !== undefined) ||
          [...pending.values()].some(item => item.expected !== item.seen)) {
        throw new Error("Inconsistent hdvips destinations");
      }
      if (outlines.length || labels) {
        firstSheet.setAttribute("data-baren-hdvips-navigation", JSON.stringify({outlines, labels}));
      }
    }
    const textTarget = name => pending.get(encodeURIComponent(name).replace(/%(..)|./g,
      (match, hex) => hex ? hex.toLowerCase() : match.charCodeAt(0).toString(16)))?.id;
    return {targets, consume, finish, documentInfo, textTarget};
  }
  // A fixed-sheet print host already owns the paper and hardware margins.
  // Keep its sizing opt-in. The ordinary browser and PDF routes need @page.
  let activePaper, imageNotice;
  function prepareForHostPrint({widthBP, heightBP, pixelsPerPoint}) {
    if (document.documentElement.dataset.barenStatus !== "ready") throw new Error("Page resources are not ready");
    const paper = activePaper;
    if (!paper || !paper.size || !paper.count || paper.container.id !== "pages" ||
        paper.container.children.length !== paper.count) throw new Error("Expected one fixed paper size");
    const {w, h} = paper.size;
    if (![widthBP, heightBP, pixelsPerPoint].every(x => Number.isFinite(x) && x > 0) ||
        Math.round(widthBP * PT_PER_IN * SP / 72) !== w * SP ||
        Math.round(heightBP * PT_PER_IN * SP / 72) !== h * SP) {
      throw new Error("Host paper does not match the document");
    }
    const width = Math.floor(widthBP * pixelsPerPoint), height = Math.floor(heightBP * pixelsPerPoint);
    // A fit-to-width host paginates against the scaled height. Independent
    // flooring can make the sheet taller than the paper at that scale
    // (524 x 744 on 148 x 210 mm), inserting an extra blank sheet. Round
    // the print width up only when needed. Never crop the SVG's bottom.
    const printWidth = height * widthBP > width * heightBP ? Math.ceil(widthBP * pixelsPerPoint) : width;
    if (![width, height, printWidth].every(x => Number.isSafeInteger(x) && x > 0 && x <= 2 ** 24)) {
      throw new Error("Invalid host print dimensions");
    }
    // Retain the SVG coordinates, selected fonts and print-only glyphs.
    // Only this document's sheets change size. Inline styles stay intact.
    paper.style.textContent = paper.fontCSS + "#pages .page{page:auto!important;width:" +
      width + "px!important;height:" + height + "px!important}" +
      (printWidth === width ? "" : "@media print{#pages .page{width:" + printWidth + "px!important}}");
    return paper.count;
  }
  function restoreDocumentPaper() {
    if (activePaper) activePaper.style.textContent = activePaper.documentCSS;
  }

  function draw(doc, container, options = {}) {
    const bitmapOrigin = options.bitmapOrigin ?? "metafont";
    // Embedded paper views can retain the full run data in their document instead
    // of duplicating inspection fields in the DOM. Standalone pages keep them.
    const inspectGlyphs = options.glyphMetadata !== false;
    if (!["metafont", "dvipdfmx"].includes(bitmapOrigin)) throw new Error("Unsupported bitmap origin");
    if (!doc || doc.version !== 1 || doc.units !== "sp" || !Array.isArray(doc.pages) ||
        doc.pages.length > 4096) throw new Error("Unsupported Baren page document");
    let runCount = 0;
    const output = document.createDocumentFragment();
    const sizes = new Map(), fontStyles = new Map();
    function useFont(face, variant) {
      const family = face.id + "v" + variant;
      if (!fontStyles.has(family)) {
        const woff = face.format === "woff2";
        fontStyles.set(family, "@font-face{font-family:" + family + ";src:url(data:font/" +
          (woff ? "woff2" : "otf") + ";base64," + face.fonts[variant] + ") format('" +
          (woff ? "woff2" : "opentype") + "');font-weight:normal;font-style:normal;font-display:block}");
      }
      return family;
    }
    const occupiedIDs = new Set(doc.pages.flatMap(page => (page.anchors || []).map(anchor => String(anchor.id))));
    const anchorIDs = new Set(occupiedIDs);
    const driver = driverTargets(doc, occupiedIDs);
    // A text link names a page anchor or a driver destination. The second
    // kind has a generated id. Undefined means that no page has the name.
    const isTextTarget = link => typeof link === "string" && link.startsWith("#");
    const textTarget = link => {
      const name = link.slice(1);
      return anchorIDs.has(name) ? name : driver.textTarget(name);
    };
    const pdfInfo = directPDFInfo(doc.pdfInfo);
    const pdfMetadata = directPDFMetadata(doc.pdfMetadataXML);
    if (doc.dviMetadataPage !== undefined && (!pdfMetadata || !Number.isInteger(doc.dviMetadataPage) ||
        doc.dviMetadataPage < 1 || doc.dviMetadataPage > doc.pages.length))
      throw new Error("Invalid DVI metadata page");
    if (pdfMetadata && (driver.documentInfo || !doc.pages.length)) throw new Error("Conflicting PDF metadata");
    if (pdfInfo && (driver.documentInfo || !doc.pages.length)) throw new Error("Conflicting PDF document information");
    if (doc.pdfXYZDestinations !== undefined && doc.pdfXYZDestinations !== true) throw new Error("Invalid PDF destinations");
    const pdfOutlines = directPDFOutlines(doc);
    const pdfPageLabels = directPDFPageLabels(doc);
    const hasPDFLinks = doc.pages.some(p => p.pdfLinks !== undefined);
    const addPDFLinks = directPDFLinks(doc, hasPDFLinks);
    // Put each original PNG in one definition. A manuscript may ship an
    // object many times. Never copy a data URL for each placement.
    const rasters = new Map();
    const imageLoads = [];
    let imageSerial = 0, imageCount = 0, decodedBytes = 0, encodedBytes = 0;
    const rasterTable = doc.rasterImages ?? {};
    if (typeof rasterTable !== "object" || Array.isArray(rasterTable)) throw new Error("Invalid PNG table");
    function imageID() {
      let id;
      do { id = "baren-png-" + (++imageSerial); } while (occupiedIDs.has(id));
      return id;
    }
    function rasterDefinition(svg, asset) {
      if (rasters.has(asset)) return rasters.get(asset);
      if (typeof asset !== "string" || !/^png[1-9][0-9]{0,4}$/.test(asset) ||
          !Object.hasOwn(rasterTable, asset) || rasters.size >= 4096) throw new Error("Missing PNG resource");
      const {pixelWidth:w, pixelHeight:h, png} = rasterTable[asset];
      if (!Number.isSafeInteger(w) || !Number.isSafeInteger(h) || w < 1 || h < 1 ||
          typeof png !== "string" ||
          png.length < 60 || png.length > 1398104 || png.length % 4 !== 0 ||
          (encodedBytes += png.length) > 11200000 || !/^[a-zA-Z0-9+/]+={0,2}$/.test(png) ||
          !png.startsWith("iVBORw0KGgoAAAANSUhEUg")) throw new Error("Invalid PNG resource");
      // Also check the fixed IHDR fields in the browserless renderer. The
      // compiler validates all chunks, their CRCs, the zlib stream and filters.
      const digits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
      function byte(offset) {
        const bit = offset * 8, start = Math.floor(bit / 6);
        const pair = digits.indexOf(png[start]) * 64 + digits.indexOf(png[start + 1]);
        return (pair >> (4 - bit % 6)) & 255;
      }
      function word(i) { return byte(i)*16777216 + byte(i+1)*65536 + byte(i+2)*256 + byte(i+3); }
      const format = word(24);
      if (word(16) !== w || word(20) !== h || (format !== 0x08020000 && format !== 0x08060000) || byte(28) !== 0) {
        throw new Error("Unexpected PNG format or dimensions");
      }
      const channels = format === 0x08060000 ? 4 : 3;
      // Match RGBPNG's per-image limit and PDFImageStore's document
      // limit. Reused placements share one definition and one charge.
      const scanlines = (channels*w+1)*h;
      if (scanlines > 8*1024*1024 || (decodedBytes += scanlines) > 64*1024*1024) {
        throw new Error("Invalid PNG resource");
      }
      const id = imageID(), href = "data:image/png;base64," + png;
      if (typeof Image === "function") imageLoads.push(href);
      const defs = make("defs");
      defs.append(make("image", {id, width:1, height:1, preserveAspectRatio:"none", href, "data-baren-raster":asset}));
      svg.append(defs);
      rasters.set(asset, id);
      return id;
    }
    let clipSerial = 0, firstSheet;
    doc.pages.forEach((page, idx) => {
      const layoutWidth = paperExtent(page.widthSP, "paper width"), layoutHeight = paperExtent(page.heightSP, "paper height");
      const w = page.mediaWidthSP == null ? layoutWidth : paperExtent(page.mediaWidthSP, "media width");
      const h = page.mediaHeightSP == null ? layoutHeight : paperExtent(page.mediaHeightSP, "media height");
      if (!Array.isArray(page.runs)) throw new Error("Invalid page");
      const sizeKey = w + "/" + h;
      const pageName = sizes.get(sizeKey)?.name ?? ("baren" + sizes.size);
      sizes.set(sizeKey, {name: pageName, w, h});
      const sheet = document.createElement("section");
      firstSheet ??= sheet;
      sheet.className = "page"; sheet.dataset.barenPage = String(idx + 1);
      sheet.dataset.bitmapOrigin = bitmapOrigin;
      if (pdfOutlines && idx === 0) sheet.setAttribute("data-baren-pdf-outlines", pdfOutlines);
      if (pdfPageLabels && idx === 0) sheet.setAttribute("data-baren-pdf-page-labels", pdfPageLabels);
      if (pdfInfo && idx === 0) sheet.setAttribute("data-baren-pdf-info", pdfInfo);
      if (pdfMetadata && idx === 0) sheet.setAttribute("data-baren-pdf-metadata", pdfMetadata);
      if (driver.documentInfo && idx === 0) sheet.setAttribute("data-baren-hdvips-docinfo", driver.documentInfo);
      sheet.setAttribute("aria-label", "Page " + (idx + 1));
      sheet.style.cssText = "width:" + w/PT_PER_IN + "in;height:" + h/PT_PER_IN + "in;page:" + pageName;
      const svg = make("svg", {viewBox: "0 0 " + w + " " + h, role: "group", "aria-label":"Page " + (idx+1)});
      sheet.append(svg);
      for (const a of page.anchors || []) {
        const anchor = make("g", {id: String(a.id), transform:"translate(" + unit(a.xSP,"x") + " " + unit(a.ySP,"y") + ")"});
        // A direct PDF uses the same TeX coordinate frame for every
        // destination, including those with no incoming link on this page.
        if (hasPDFLinks || doc.pdfXYZDestinations) anchor.setAttribute("data-baren-pdf-anchor-sp", a.xSP + " " + a.ySP);
        svg.append(anchor);
      }
      for (const {id, row} of driver.targets.get(idx + 1) || []) {
        const x = row.xBP * PT_PER_IN / 72, y = h - row.yBP * PT_PER_IN / 72;
        svg.append(make("g", {id, "data-baren-dest-hex":row.nameHex, "data-baren-dest-x-bp":row.xBP,
          "data-baren-dest-y-bp":row.yBP, transform:"translate(" + x + " " + y + ")"}));
      }
      // Overlay the actual device rectangles after all page ink, without
      // splitting a selectable line or relying on glyph metrics for links.
      const hitAreas = [];
      function addLink({id, page, data}) {
        const [x0, y0, x1, y1] = data.rectBP;
        const factor = PT_PER_IN / 72;
        const href = data.uri ?? "#" + id;
        const label = data.uri ?? "Go to page " + page;
        const attrs = data.unresolved
          ? {"aria-disabled":"true", "aria-label":"Unresolved named destination"}
          : {href, "aria-label":label};
        const a = make("a", {...attrs, "data-baren-hdvips-link":JSON.stringify(data)});
        if (!data.unresolved) a.setAttributeNS("http://www.w3.org/1999/xlink", "xlink:href", href);
        const stroke = data.borderWidth ? "rgb(" + data.color.map(x => Math.round(x * 255)).join(",") + ")" : "none";
        a.append(make("rect", {x:x0*factor, y:h-y1*factor, width:(x1-x0)*factor, height:(y1-y0)*factor,
          fill:"transparent", "pointer-events":data.unresolved ? "none" : "all", stroke, "stroke-width":data.borderWidth*factor,
          class:"baren-hdvips-hit"}));
        svg.append(a);
      }
      function addRule(r) {
        if (Object.hasOwn(r, "dviHyperref")) {
          const hit = driver.consume(r, idx + 1);
          if (hit) hitAreas.push(hit);
          return;
        }
        if (Object.hasOwn(r, "dviEmptySpecial")) {
          if (r.dviEmptySpecial !== "empty" || r.widthSP !== 0 || r.heightSP !== 0) {
            throw new Error("Invalid empty DVI special carrier");
          }
          unit(r.xSP, "empty special x"); unit(r.ySP, "empty special y");
          return;
        }
        endLine();
        svg.append(make("rect", {x:unit(r.xSP,"x"), y:unit(r.ySP,"y"),
          width:unit(r.widthSP,"width"), height:unit(r.heightSP,"height"), fill:ink(r.fillRGB, r.fillRGBComponents)}));
      }
      function pathData(segments) {
        return segments.map(segment => {
          const spec = {move:["M",2], line:["L",2], curve:["C",6], close:["Z",0]}[segment.kind];
          if (!spec || !Array.isArray(segment.pointsSP) || segment.pointsSP.length !== spec[1]) {
            throw new Error("Invalid vector path segment");
          }
          return spec[0] + segment.pointsSP.map(point => unit(point, "path coordinate")).join(" ");
        }).join(" ");
      }
      // A page may be transferred, printed or removed independently. Keep
      // references within its SVG, and never reuse a clip across pages.
      const vectorClips = new Map();
      let clipKeyUnits = 0;
      function vectorClip(clip) {
        // Check every occurrence, even when an earlier path had the same
        // geometry. Maintain the serial sequence and anchor collision rules.
        let id;
        do { id = "baren-pgf-clip-" + (++clipSerial); } while (occupiedIDs.has(id));
        const d = pathData(clip.segments), rule = clip.evenOdd ? "evenodd" : "nonzero";
        // Keys contain the exact path as rendered, with an unambiguous rule.
        // When full, keep drawing new shapes without growing the index.
        if (d.length <= 65536) {
          const key = rule + ":" + d;
          const existing = vectorClips.get(key);
          if (existing !== undefined) return existing;
          if (vectorClips.size < 512 && clipKeyUnits + key.length <= 262144) {
            vectorClips.set(key, id);
            clipKeyUnits += key.length;
          }
        }
        const cp = make("clipPath", {id, clipPathUnits:"userSpaceOnUse"});
        cp.append(make("path", {d, "clip-rule":rule}));
        const defs = make("defs"); defs.append(cp); svg.append(defs);
        return id;
      }
      // Successive paths under the same clips share one group. WebKit resolves
      // a clip once per group. These groups have no other attribute, and the
      // paint of a path, including its opacity, stays on the path.
      const clipGroups = new WeakMap();
      // WebKit does not paint a group when its bounds miss the bounds of the
      // clip. In a shared group it would paint such a path, and antialiasing
      // could leave ink on the edge. Share only when the bounds overlap, so
      // that WebKit would have painted a group of its own. This does not tell
      // whether the shapes meet. Bounds use the end points of drawn segments,
      // which never exceed the real extent. The margin covers rounding.
      function meetsClipBounds(path) {
        const margin = 4096;
        const extent = segments => {
          let from, x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
          for (const {kind, pointsSP} of segments) {
            if (!pointsSP?.length) continue;
            const to = pointsSP.slice(-2);
            if (kind !== "move" && from) for (const [x, y] of [from, to]) {
              x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y);
            }
            from = to;
          }
          return [x0, y0, x1, y1];
        };
        let left = -Infinity, top = -Infinity, right = Infinity, bottom = Infinity;
        for (const {segments} of path.clips) {
          const [x0, y0, x1, y1] = extent(segments);
          left = Math.max(left, x0); top = Math.max(top, y0); right = Math.min(right, x1); bottom = Math.min(bottom, y1);
        }
        const [x0, y0, x1, y1] = extent(path.segments);
        return left + margin < right && top + margin < bottom &&
          x0 + margin < right && x1 - margin > left &&
          y0 + margin < bottom && y1 - margin > top;
      }
      function addPath(path) {
        const attrs = {d:pathData(path.segments)};
        if (path.style === "stroke") {
          if (![0,1,2].includes(path.lineCap) || ![0,1,2].includes(path.lineJoin) ||
              !Number.isFinite(path.miterLimit) || path.miterLimit < 1) throw new Error("Invalid vector line style");
          Object.assign(attrs, {fill:"none", stroke:ink(path.rgb, path.rgbComponents), "stroke-width":unit(path.widthSP,"stroke width"),
            "stroke-linecap":["butt","round","square"][path.lineCap],
            "stroke-linejoin":["miter","round","bevel"][path.lineJoin], "stroke-miterlimit":path.miterLimit});
          if (path.dashSP.length) {
            attrs["stroke-dasharray"] = path.dashSP.map(v => unit(v,"dash length")).join(" ");
            attrs["stroke-dashoffset"] = unit(path.dashPhaseSP,"dash phase");
          }
        } else if (path.style === "fill" || path.style === "evenOdd") {
          attrs.fill = ink(path.rgb, path.rgbComponents); attrs["fill-rule"] = path.style === "evenOdd" ? "evenodd" : "nonzero";
        } else throw new Error("Invalid vector path style");
        if (path.opacity !== undefined) {
          if (!Number.isFinite(path.opacity) || path.opacity < 0 || path.opacity > 1) {
            throw new Error("Invalid vector paint opacity");
          }
          attrs[path.style === "stroke" ? "stroke-opacity" : "fill-opacity"] = path.opacity;
        }
        let target = svg;
        const shares = path.clips.length > 0 && meetsClipBounds(path);
        for (const clip of path.clips) {
          const id = vectorClip(clip);
          // Only the last element can take the path without changing the paint order.
          const last = target.lastChild;
          if (shares && last && clipGroups.get(last) === id) { target = last; continue; }
          const group = make("g",{"clip-path":"url(#"+id+")"});
          if (shares) clipGroups.set(group, id);
          target.append(group); target = group;
        }
        if (path.knockoutFill !== undefined) {
          const fill = path.knockoutFill;
          if (path.style !== "stroke" || !fill || typeof fill.evenOdd !== "boolean" ||
              !Number.isFinite(path.opacity) || !Number.isFinite(fill.opacity) ||
              fill.opacity < 0 || fill.opacity > path.opacity) {
            throw new Error("Invalid vector knockout fill");
          }
          // Paint an opaque outline before applying the common opacity.
          // This also survives printing where WebKit can omit SVG masks.
          attrs.fill = ink(fill.rgb, fill.rgbComponents);
          attrs["fill-rule"] = fill.evenOdd ? "evenodd" : "nonzero";
          attrs["fill-opacity"] = path.opacity === 0 ? 0 : fill.opacity / path.opacity;
          attrs["stroke-opacity"] = 1;
          attrs.opacity = path.opacity;
        }
        target.append(make("path",attrs));
      }
      let line = null, previous = null, lineRecord = null, textBarrier = 0;
      const textLines = [];
      function endLine() { line = null; previous = null; lineRecord = null; ++textBarrier; }
      function appendDrawable(node, r) {
        // Expansion acts on the font's own horizontal axis before any
        // rotation. Keep the absolute TeX baseline origin fixed.
        if (r.horizontalPermille != null) {
          const x = unit(r.xSP,"expansion x");
          const group = make("g", {transform:"translate(" + x + " 0) scale(" +
            r.horizontalPermille/1000 + " 1) translate(" + (-x) + " 0)"});
          group.append(node); node = group;
        }
        if (r.glyphMatrix != null) {
          const {x:a, y:b} = r.glyphMatrix;
          const x = unit(r.xSP,"matrix x"), y = unit(r.ySP,"matrix y");
          const group = make("g", {transform:"translate(" + x + " " + y + ") matrix(" +
            [a,b,-b,a,0,0].join(" ") + ") translate(" + (-x) + " " + (-y) + ")"});
          group.append(node); node = group;
        } else if (r.quarterTurns) {
          const group = make("g", {transform:"rotate(" + (-90 * r.quarterTurns) + " " +
            unit(r.xSP,"rotation x") + " " + unit(r.ySP,"rotation y") + ")"});
          group.append(node); node = group;
        }
        if (r.unresolvedLink) {
          const a = make("a", {"aria-disabled":"true", "aria-label":r.text});
          a.append(node); svg.append(a); return;
        }
        const target = linkURL(isTextTarget(r.link) ? "#" + textTarget(r.link) : r.link);
        if (!target) { svg.append(node); return; }
        const a = make("a", {href:target, "aria-label":r.text});
        a.setAttributeNS("http://www.w3.org/1999/xlink","xlink:href",target);
        a.append(node); svg.append(a);
      }
      function annotate(t, r) {
        if (!inspectGlyphs) return;
        t.dataset.xSp = String(r.xSP); t.dataset.ySp = String(r.ySP);
        t.dataset.advanceSp = String(r.advanceSP); t.dataset.role = r.role || "body";
        if (r.source) t.dataset.source = r.source.file + ":" + r.source.line + ":" + r.source.column;
      }
      function groupGlyph(r, lineAttrs, glyphAttrs, glyphText = r.text, printText = null) {
        const gap = previous ? r.xSP - previous.xSP - previous.advanceSP : 0;
        const sameBaseline = previous && r.ySP === previous.ySP;
        // Separate visible baselines preserve copied line breaks and each
        // link's own hit rectangle. Only empty print aliases may later move.
        const continuation = line && sameBaseline && !r.quarterTurns && !previous.quarterTurns &&
            !r.glyphMatrix && !previous.glyphMatrix && r.sizeSP === previous.sizeSP &&
            r.link === previous.link && sameInk(r, previous) && Boolean(r.texFont) === Boolean(previous.texFont) &&
            (r.texFont || r.fontFace === previous.fontFace) && r.role === previous.role &&
            r.xSP >= previous.xSP && gap <= r.sizeSP * 1.5;
        // A shared scale group is anchored at the first glyph. Map each
        // absolute position back to its local coordinates exactly once.
        function localX(x) {
          const first = lineRecord.run;
          if (first.horizontalPermille == null) return x;
          const origin = first.xSP / SP;
          return origin + (x - origin) * 1000 / first.horizontalPermille;
        }
        // Preserve interword space on the previous text node even when
        // the next glyph has a different efcode or is not expanded.
        if (continuation && gap > r.sizeSP * 0.12 && !/\s/.test(previous.text + r.text)) {
          // DVI and positioned TeX runs encode glue as movement. A separate
          // selectable space never changes the absolute origin of a real glyph.
          const space = make("tspan", {x:localX((previous.xSP + previous.advanceSP)/SP), y:glyphAttrs.y});
          space.dataset.inferredSpace = "true";
          space.textContent = " ";
          line.append(space);
          lineRecord.children.push(space); lineRecord.zeroOnly = false;
        }
        if (!continuation || r.horizontalPermille !== previous.horizontalPermille) {
          line = make("text", lineAttrs);
          line.setAttributeNS("http://www.w3.org/XML/1998/namespace", "xml:space", "preserve");
          appendDrawable(line, r);
          lineRecord = {element:line, run:r, barrier:textBarrier, children:[], aliases:[],
            style:glyphAttrs.style, uniformStyle:true, zeroOnly:true, visible:false, changed:false};
          textLines.push(lineRecord);
        }
        if (r.horizontalPermille != null) {
          glyphAttrs.x = String(glyphAttrs.x).split(" ").map(x => localX(Number(x))).join(" ");
        }
        lineRecord.uniformStyle &&= lineRecord.style === glyphAttrs.style;
        lineRecord.zeroOnly &&= printText !== null && r.advanceSP === 0;
        lineRecord.visible ||= printText === null && r.advanceSP !== 0 && /\S/u.test(glyphText);
        const glyph = make("tspan", glyphAttrs);
        glyph.textContent = glyphText; annotate(glyph, r);
        if (glyphText !== r.text) glyph.setAttribute("aria-label", r.text);
        if (inspectGlyphs && r.texFont) { glyph.dataset.texFont = r.texFont; glyph.dataset.texSlot = String(r.texSlot); }
        if (printText !== null) {
          // The screen retains the logical character. On print the packaged
          // font paints its same zero-width glyph through a non-ignorable
          // alias; the font's canonical cmap keeps the PDF Unicode value.
          glyph.setAttribute("class", "baren-screen-glyph");
          const printed = make("tspan", {...glyphAttrs, class:"baren-print-glyph", "aria-hidden":"true"});
          printed.textContent = printText;
          printed.dataset.barenPrintLogical = glyphText;
          line.append(glyph); line.append(printed);
          lineRecord.children.push(glyph, printed); lineRecord.aliases.push(printed);
        } else { line.append(glyph); lineRecord.children.push(glyph); }
        previous = r;
      }
      function retainEmptyPrintLines() {
        let host = null, pending = [], previousLine = null;
        const compatible = (a, b) => a.barrier === b.barrier && a.uniformStyle && b.uniformStyle &&
          a.style === b.style && !a.run.link && !b.run.link &&
          a.run.horizontalPermille == null && b.run.horizontalPermille == null &&
          a.run.sizeSP === b.run.sizeSP && sameInk(a.run, b.run) && a.run.role === b.run.role &&
          Boolean(a.run.texFont) === Boolean(b.run.texFont) &&
          (a.run.texFont || a.run.fontFace === b.run.fontFace);
        function takeAliases(source) {
          const aliases = new Set(source.aliases);
          source.children = source.children.filter(child => !aliases.has(child));
          source.changed = true;
          return source.aliases;
        }
        for (const current of textLines) {
          if (!previousLine || !compatible(previousLine, current)) { host = null; pending = []; }
          if (!current.run.link && current.uniformStyle && current.visible) {
            if (pending.length) {
              const aliases = pending.flatMap(takeAliases);
              current.children = aliases.concat(current.children); current.changed = true;
              pending = [];
            }
            host = current;
          } else if (!current.run.link && current.uniformStyle && current.zeroOnly) {
            if (host) {
              for (const alias of takeAliases(current)) host.children.push(alias);
              host.changed = true;
            } else { pending.push(current); }
          } else { host = null; pending = []; }
          previousLine = current;
        }
        // Cairo omits empty-glyph-only drawing calls. Move each existing
        // print alias once into a compatible visible call, retaining its x/y.
        // Logical screen glyphs and all linked lines stay in their own text.
        for (const record of textLines) if (record.changed) {
          const fragment = document.createDocumentFragment();
          for (const child of record.children) fragment.append(child);
          record.element.replaceChildren(fragment);
        }
      }
      function addRun(r) {
        if (++runCount > 250000 || typeof r.text !== "string" || r.text.length > 500000) throw new Error("Glyph run limit exceeded");
        const x = unit(r.xSP,"x"), size = unit(r.sizeSP,"font size");
        let y = unit(r.ySP,"y");
        integer(r.advanceSP,"advance");
        const missing = isTextTarget(r.link) && textTarget(r.link) === undefined;
        if (r.unresolvedLink === undefined ? missing : r.unresolvedLink !== true || !missing)
          throw new Error(r.unresolvedLink === undefined ? "Invalid PDF link target" : "Invalid unresolved PDF link");
        if (r.quarterTurns != null && (!Number.isInteger(r.quarterTurns) || r.quarterTurns < 0 || r.quarterTurns > 3))
          throw new Error("Invalid glyph rotation");
        if (r.glyphMatrix != null) {
          const {x:a, y:b} = r.glyphMatrix;
          if (![a,b].every(value => Number.isFinite(value) && value !== 0) || a*a + b*b > 2 ||
              r.quarterTurns != null || r.link != null || r.japaneseFont != null || r.inkOffsetSP != null ||
              r.glyphOffsetsSP != null || r.texFont == null || r.texSlot == null)
            throw new Error("Invalid oblique glyph");
          const extent = r.sizeSP * Math.sqrt(a*a + b*b);
          if (extent < 1 || extent >= 2 ** 27) throw new Error("Invalid oblique glyph size");
        }
        if (r.horizontalPermille != null && (!Number.isInteger(r.horizontalPermille) ||
            r.horizontalPermille < 500 || r.horizontalPermille > 2000 || r.texFont == null ||
            r.texSlot == null || r.japaneseFont != null || r.inkOffsetSP != null ||
            r.outlineSizeSP != null || r.japaneseDVICharacter != null || r.glyphOffsetsSP != null))
          throw new Error("Invalid expanded glyph");
        if (r.quarterTurns || r.glyphMatrix) endLine();
        // SVG/PDF engines may ignore page-level CSS on SVG text. The font
        // attribute also lets standalone SVG select the matching packaged face.
        const attrs = {x, y, "font-family":"BarenRoman", "font-size":size, fill:ink(r.fillRGB, r.fillRGBComponents)};
        const db = window.BarenCM || {};
        if (r.japaneseFont != null) {
          const family = ["jis", "min5", "min6", "min7", "min8", "min9", "min10", "upjisr-h", "ujlreq", "ujlreq-jidori"].includes(r.japaneseFont) ? "BarenJPMincho" :
                         ["jisg", "goth5", "goth6", "goth7", "goth8", "goth9", "goth10", "upjisg-h", "ujlreqg", "ujlreqg-jidori"].includes(r.japaneseFont) ? "BarenJPGothic" : null;
          if (!family || Array.from(r.text).length !== 1) throw new Error("Unsupported Japanese glyph");
          endLine();
          const glyph = make("text", {...attrs, "font-size":r.outlineSizeSP == null ? size : unit(r.outlineSizeSP, "VF font size"),
            x:unit(r.xSP + integer(r.inkOffsetSP, "VF movement"), "ink x"),
            style:"font-family:" + family + ";font-kerning:none", lang:"ja"});
          glyph.textContent = r.text;
          glyph.dataset.jfm = r.japaneseFont;
          annotate(glyph, r); appendDrawable(glyph, r); return;
        }
        if (r.texFont != null || r.texSlot != null) {
          const face = Object.hasOwn(db, r.texFont) ? db[r.texFont] : undefined;
          if (!face || !Number.isInteger(r.texSlot) || r.texSlot < 0 || r.texSlot >= face.slots.length)
            throw new Error("Unsupported TeX font or slot: " + r.texFont + "/" + r.texSlot);
          // GF contours retain their original mathematical coordinates. PK
          // output in dvipdfmx uses the upper edge of the reference pixel.
          // Apply that explicit output convention equally to SVG and print;
          // annotations retain the unchanged logical Page IR coordinates.
          if (bitmapOrigin === "dvipdfmx" && face.bitmapPixelSizeEM != null) {
            const pixel = face.bitmapPixelSizeEM;
            if (!Array.isArray(pixel) || pixel.length !== 2 ||
                pixel.some(value => !Number.isFinite(value) || value <= 0 || value > 1)) {
              throw new Error("Invalid bitmap pixel dimensions");
            }
            y += size * pixel[1];
            attrs.y = y;
          } else if (bitmapOrigin === "dvipdfmx" && /^(?:ec|tc)/.test(r.texFont)) {
            throw new Error("Missing bitmap pixel dimensions for " + r.texFont);
          }
          const mapping = face.slots[r.texSlot];
          const base = r.text.replace(/[\u0300-\u0304\u0306-\u0308\u030a-\u030c\u0327\u20d7]+$/u, "");
          // An OT1 accent uses a dotless physical glyph for the logical i or j.
          // Keep that glyph as selectable PDF text with its combining mark.
          let physicalBase = base;
          if (r.text !== base && !Object.hasOwn(mapping, base)) {
            if (base === "i" && Object.hasOwn(mapping, "ı")) physicalBase = "ı";
            if (base === "j" && Object.hasOwn(mapping, "ȷ")) physicalBase = "ȷ";
          }
          if (r.text && Object.hasOwn(mapping, physicalBase)) {
            const family = useFont(face, mapping[physicalBase]);
            attrs.style = "font-family:" + family + ";font-feature-settings:'liga' " +
              (r.text.length > 1 ? "1" : "0") + ";font-kerning:none";
            // Give each zero-width mark its own origin at the end of the
            // advance, so PDF text selection preserves the surrounding word.
            // Otherwise CoreText may raise the mark above its base. Origins
            // for the letters of a ligature would break it, so it keeps one.
            const marks = r.text.slice(base.length);
            const glyphX = marks && Array.from(base).length === 1 ?
              [x, ...Array.from(marks, () => unit(r.xSP + r.advanceSP, "combining mark"))].join(" ") : x;
            const alias = face.printAliases?.[r.texSlot];
            groupGlyph(r, attrs, {x:glyphX, y, style:attrs.style}, physicalBase + marks,
              alias?.logical === r.text ? alias.paint : null);
            return;
          }
          endLine();
          const path = face.paths[r.texSlot];
          if (typeof path !== "string") throw new Error("Missing TeX glyph outline");
          const element = make("path", {d:path, transform:"translate(" + x + " " + y + ") scale(" +
            size/1000 + " " + -size/1000 + ")", fill:ink(r.fillRGB, r.fillRGBComponents)});
          if (r.text) {
            element.setAttribute("role", "img");
            element.setAttribute("aria-label", r.text);
          } else { element.setAttribute("aria-hidden", "true"); }
          if (inspectGlyphs) {
            element.dataset.texFont = r.texFont;
            element.dataset.texSlot = String(r.texSlot);
          }
          annotate(element, r); appendDrawable(element, r);
          return;
        }
        if (r.fontFace === "smallCaps" || r.fontFace === "italic") {
          const face = db[r.fontFace === "smallCaps" ? "cmcsc10" : "cmti10"];
          if (!face) throw new Error("Missing embedded font: " + r.fontFace);
          attrs.style = "font-family:" + useFont(face, 0);
        }
        if (r.fontFace === "slanted") attrs["font-style"] = "oblique";
        if (r.fontFace === "bold") attrs["font-weight"] = "700";
        if (r.fontFace != null && !["regular","bold","slanted","smallCaps","italic"].includes(r.fontFace)) throw new Error("Unsupported glyph run font face");
        if (r.glyphOffsetsSP != null) {
          if (!Array.isArray(r.glyphOffsetsSP) || r.glyphOffsetsSP.length !== Array.from(r.text).length ||
              r.glyphOffsetsSP[0] !== 0) throw new Error("Invalid glyph origin count");
          attrs.x = r.glyphOffsetsSP.map(offset => unit(r.xSP + integer(offset, "glyph offset"), "glyph x")).join(" ");
        }
        if (doc.producer !== "reference-dvi" || r.text.length !== 1 || r.link) {
          endLine();
          const text = make("text", attrs);
          if (r.text.includes(" ")) text.setAttributeNS("http://www.w3.org/XML/1998/namespace", "xml:space", "preserve");
          text.textContent = r.text; annotate(text, r); appendDrawable(text, r);
          return;
        }
        groupGlyph(r, attrs, {x, y});
      }
      const images = page.images ?? [];
      if (!Array.isArray(images)) throw new Error("Invalid image list");
      const placed = new Set();
      function addImage(index) {
        if (!Number.isSafeInteger(index) || index < 0 || index >= images.length ||
            placed.has(index) || ++imageCount > 16384) throw new Error("Invalid PNG placement");
        placed.add(index);
        const image = images[index];
        const anchor = p => [unit(p.xSP, "image x"), unit(p.ySP, "image y")];
        const [x, y] = anchor(image.topLeft);
        const [right, top] = anchor(image.topRight), [left, bottom] = anchor(image.bottomLeft);
        const a = right - x, b = top - y, c = left - x, d = bottom - y;
        if (a*d - b*c === 0) throw new Error("Collapsed PNG placement");
        const group = make("g", {"data-baren-image":index, transform:"matrix(" + [a,b,c,d,x,y].join(" ") + ")"});
        if (image.clip != null) {
          const clip = image.clip, id = imageID();
          const w = integer(clip.sourceWidthSP,"source width"), h = integer(clip.sourceHeightSP,"source height");
          const width = integer(clip.widthSP,"clip width"), height = integer(clip.heightSP,"clip height");
          if ([w,h,width,height].some(n => n <= 0)) throw new Error("Invalid image clip");
          const cp = make("clipPath", {id, clipPathUnits:"userSpaceOnUse"});
          cp.append(make("rect", {x:integer(clip.xSP,"clip x")/w, y:integer(clip.ySP,"clip y")/h,
                                  width:width/w, height:height/h}));
          const defs = make("defs"); defs.append(cp); svg.append(defs);
          group.setAttribute("clip-path", "url(#" + id + ")");
        }
        group.append(make("use", {href:"#" + rasterDefinition(svg, image.asset)}));
        svg.append(group);
      }
      if (Array.isArray(page.paintOrder)) {
        for (const item of page.paintOrder) {
          if (item.kind === "rule") addRule(page.rules[item.index]);
          else if (item.kind === "run") addRun(page.runs[item.index]);
          else if (item.kind === "image") { endLine(); addImage(item.index); }
          else if (item.kind === "path") { endLine(); addPath(page.paths[item.index]); }
          else throw new Error("Unknown paint operation");
        }
      } else {
        for (const r of page.rules || []) addRule(r);
        for (const r of page.runs) addRun(r);
      }
      if (placed.size !== images.length) throw new Error("Missing image in paint order");
      retainEmptyPrintLines();
      for (const hit of hitAreas) addLink(hit);
      addPDFLinks(svg, page.pdfLinks);
      output.append(sheet);
    });
    if (rasters.size !== Object.keys(rasterTable).length) throw new Error("Unused PNG resource");
    driver.finish(firstSheet);
    let style = document.getElementById("baren-paper-style");
    if (!style) { style = document.createElement("style"); style.id = "baren-paper-style"; document.head.append(style); }
    const css = s => "size:" + s.w/PT_PER_IN + "in " + s.h/PT_PER_IN + "in;margin:0";
    const fontCSS = [...fontStyles.values()].join("\n") +
      ".baren-print-glyph{display:none}@media print{.baren-screen-glyph{display:none}.baren-print-glyph{display:inline}}";
    const documentCSS = fontCSS +
      (hasPDFLinks ? "@media print{.baren-pdf-hit:not(.baren-print-link){stroke:none}}" : "") +
      (doc.dviHyperrefLinks ? "@media print{.baren-hdvips-hit{stroke:none}}" : "") +
      (sizes.size === 0 ? "" : "@page{" + css(sizes.values().next().value) + "}" +
      [...sizes.values()].map(s => "@page " + s.name + "{" + css(s) + "}").join(""));
    style.textContent = documentCSS;
    container.replaceChildren(output);
    activePaper = {container, style, fontCSS, documentCSS, count: doc.pages.length,
                   size: sizes.size === 1 ? sizes.values().next().value : null};
    if (imageNotice) { imageNotice.remove(); imageNotice = undefined; }
    const drawing = activePaper;
    document.documentElement.dataset.barenStatus = imageLoads.length ? "loading" : "ready";
    // Validate the whole drawing before starting asynchronous decodes.
    if (imageLoads.length) Promise.all(imageLoads.map(async href => {
      const bitmap = new Image();
      // Decode the same bytes under a URL of their own. WebKit keeps the fragment of a data URL in
      // its cache key. Printing with the bitmap decoded here can add a soft mask to the PDF even
      // when every pixel of an RGBA PNG is opaque.
      bitmap.src = href + "#check";
      await bitmap.decode();
    })).then(() => {
      if (drawing === activePaper) document.documentElement.dataset.barenStatus = "ready";
    }, () => {
      if (drawing !== activePaper) return;
      document.documentElement.dataset.barenStatus = "error";
      imageNotice = document.createElement("p");
      imageNotice.id = "notice";
      imageNotice.textContent = "Could not load an embedded PNG";
      document.body.append(imageNotice);
    });
  }
  window.BarenRenderer = {draw, prepareForHostPrint, restoreDocumentPaper};
  const embedded = document.getElementById("baren-document");
  if (embedded) {
    try {
      const pages = document.getElementById("pages");
      draw(JSON.parse(embedded.textContent), pages,
           {bitmapOrigin: embedded.dataset.bitmapOrigin ?? "metafont",
            glyphMetadata: pages.dataset.barenGlyphMetadata !== "off"});
      // WKWebView preparation scripts can run in an isolated content world.
      // Only exchange data through the shared DOM. The host must check the
      // synchronous reply before using this layout for a print job.
      pages.addEventListener("baren-host-print", () => {
        const request = pages.dataset.barenHostPrint;
        delete pages.dataset.barenHostPrint;
        pages.dataset.barenPrintResult = "error";
        if (activePaper?.container !== pages) return;
        if (request === "restore") {
          restoreDocumentPaper();
          pages.dataset.barenPrintResult = "restored";
        } else {
          try {
            const count = prepareForHostPrint(JSON.parse(request));
            pages.dataset.barenPrintResult = String(count);
          } catch { /* Leave the last valid paper intact and report failure. */ }
        }
      });
    }
    catch (err) {
      document.documentElement.dataset.barenStatus = "error";
      const msg = document.createElement("p"); msg.id = "notice"; msg.textContent = String(err);
      document.body.append(msg);
    }
  }
})();
