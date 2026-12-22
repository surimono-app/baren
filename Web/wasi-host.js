// WASI Preview 1 command host. Each compilation has private memory and stdio.
// The Swift target receives its whole virtual project on stdin.
(() => {
  "use strict";
  const ERR = {badf:8, invalid:28, noent:44, nosys:52, notsup:58, perm:63, pipe:70, spipe:70};
  const OUTPUT_LIMIT = 48 * 1024 * 1024;
  const INPUT_LIMIT = 24 * 1024 * 1024;
  const textEncoder = new TextEncoder();
  const textDecoder = new TextDecoder("utf-8", {fatal:true});

  function createHost(input, limits = {}) {
    const bytes = textEncoder.encode(input);
    if (bytes.length > INPUT_LIMIT) throw new Error("The manuscript must not exceed 24 MiB in total.");
    const cap = limits.outputBytes ?? OUTPUT_LIMIT;
    let memory, cursor = 0, outputSize = 0;
    const pieces = [[], [], []], closed = new Set();
    const argv = textEncoder.encode("baren\0");
    const epoch = limits.sourceDateEpoch;
    const validEpoch = Number.isSafeInteger(epoch) && epoch >= -62135596800 && epoch <= 253402300799;
    // Pass an invalid marker through to the compiler. Date-independent jobs
    // still run, while a request for the creation date receives a diagnostic.
    const environment = [];
    if (epoch !== undefined) environment.push(textEncoder.encode("SOURCE_DATE_EPOCH=" + (validEpoch ? epoch : "invalid") + "\0"));
    if (limits.forceSourceDate === true) environment.push(textEncoder.encode("FORCE_SOURCE_DATE=1\0"));
    const view = () => new DataView(memory.buffer);
    const array = () => new Uint8Array(memory.buffer);
    const u32 = (p, n) => view().setUint32(p >>> 0, n, true);
    const u64 = (p, n) => view().setBigUint64(p >>> 0, BigInt(n), true);
    const readU32 = p => view().getUint32(p >>> 0, true);
    const valid = fd => fd >= 0 && fd <= 2 && !closed.has(fd);
    function access(pointer, length) {
      const offset = pointer >>> 0, size = length >>> 0;
      if (size > memory.buffer.byteLength - offset || offset > memory.buffer.byteLength) {
        throw new Error("WASM memory access is out of bounds.");
      }
      return array().subarray(offset, offset + size);
    }
    const calls = {
      args_sizes_get(n, size) { u32(n,1); u32(size,argv.length); return 0; },
      args_get(list, data) { u32(list,data); access(data,argv.length).set(argv); return 0; },
      environ_sizes_get(n, size) { u32(n, environment.length); u32(size, environment.reduce((total, item) => total + item.length, 0)); return 0; },
      environ_get(list, data) {
        for (const item of environment) {
          u32(list, data); access(data, item.length).set(item);
          list += 4; data += item.length;
        }
        return 0;
      },
      clock_res_get(id, out) { if (id > 1) return ERR.invalid; u64(out,1000000); return 0; },
      clock_time_get(id, _precision, out) {
        if (id > 1) return ERR.invalid;
        const ns = id === 0 ? BigInt(limits.realtimeMilliseconds ?? Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6));
        u64(out,ns); return 0;
      },
      random_get(ptr, length) {
        const dest = access(ptr,length);
        for (let i = 0; i < dest.length; i += 65536) crypto.getRandomValues(dest.subarray(i,i+65536));
        return 0;
      },
      fd_close(fd) { if (!valid(fd)) return ERR.badf; closed.add(fd); return 0; },
      fd_fdstat_get(fd, p) {
        if (!valid(fd)) return ERR.badf;
        const field = access(p,24);
        field.fill(0);
        field[0] = 2; // __WASI_FILETYPE_CHARACTER_DEVICE
        u64((p >>> 0)+8,fd === 0 ? 2n : 64n);
        return 0;
      },
      fd_filestat_get(fd, p) {
        if (!valid(fd)) return ERR.badf;
        const result = access(p,64); result.fill(0); result[16] = 2;
        u64((p >>> 0)+24,1); return 0;
      },
      fd_read(fd, iov, n, out) {
        if (fd !== 0 || !valid(fd)) return ERR.badf;
        let total = 0;
        for (let i = 0; i < (n >>> 0) && cursor < bytes.length; i++) {
          const base = (iov >>> 0) + 8*i;
          const count = Math.min(readU32(base+4), bytes.length-cursor);
          access(readU32(base),count).set(bytes.subarray(cursor,cursor+count));
          total += count; cursor += count;
        }
        u32(out,total); return 0;
      },
      fd_write(fd, iov, n, out) {
        if ((fd !== 1 && fd !== 2) || !valid(fd)) return ERR.badf;
        let total = 0;
        for (let i = 0; i < (n >>> 0); i++) {
          const base = (iov >>> 0) + 8*i;
          const count = readU32(base+4);
          if (count > cap - outputSize) throw new Error("WASM output exceeded its limit.");
          if (count) pieces[fd].push(access(readU32(base),count).slice());
          total += count; outputSize += count;
        }
        u32(out,total); return 0;
      },
      fd_prestat_get: () => ERR.badf,
      fd_prestat_dir_name: () => ERR.badf,
      fd_seek: fd => valid(fd) ? ERR.spipe : ERR.badf,
      fd_tell: fd => valid(fd) ? ERR.spipe : ERR.badf,
      fd_sync: fd => valid(fd) ? 0 : ERR.badf,
      fd_datasync: fd => valid(fd) ? 0 : ERR.badf,
      sched_yield: () => 0,
      proc_exit(code) { throw new WASIExit(code); }
    };
    // Deny operations outside the stdio-only capability set with WASI errno.
    for (const name of ["path_open","path_create_directory","path_filestat_get","path_filestat_set_times",
      "path_link","path_readlink","path_remove_directory","path_rename","path_symlink","path_unlink_file",
      "fd_readdir","sock_accept","sock_recv","sock_send","sock_shutdown"]) calls[name] = () => ERR.badf;
    for (const name of ["fd_advise","fd_allocate","fd_fdstat_set_flags","fd_fdstat_set_rights",
      "fd_filestat_set_size","fd_filestat_set_times","fd_pread","fd_pwrite","fd_renumber",
      "poll_oneoff","proc_raise"]) calls[name] = () => ERR.nosys;
    function readOutput(fd) {
      const parts = pieces[fd];
      const joined = new Uint8Array(parts.reduce((size, part) => size + part.length,0));
      let pos = 0;
      for (const part of parts) { joined.set(part,pos); pos += part.length; }
      return textDecoder.decode(joined);
    }
    return {calls, attach(mem) { memory = mem; }, readOutput};
  }
  class WASIExit extends Error {
    constructor(code) { super("WASI exit " + code); this.code = code; }
  }
  // Check the requested operation before a helper adds its own selector.
  // Older modules may otherwise silently return a regular compilation.
  function checkRequest(project, operation) {
    if (project?.protocolVersion !== undefined && project.protocolVersion !== 1) {
      throw new Error("Unsupported Baren request protocol version. Expected 1.");
    }
    // JSON.stringify omits an undefined property but preserves null.
    const replay = project != null && Object.hasOwn(project, "replayStop") && project.replayStop !== undefined;
    if (replay && (project.operation !== undefined || operation !== "compileProject")) {
      throw new Error("Diagnostic replay cannot specify a compilation operation.");
    }
    if (project?.operation != null && project.operation !== operation) {
      throw new Error("Unsupported Baren operation for " + operation + ".");
    }
    return replay;
  }
  async function executeRequest(module, project, options = {}) {
    const host = createHost(JSON.stringify(project), options);
    const instance = await WebAssembly.instantiate(module, {wasi_snapshot_preview1:host.calls});
    if (typeof instance.exports._start !== "function" || !(instance.exports.memory instanceof WebAssembly.Memory)) {
      throw new Error("A WASI Preview 1 command module is required (_start / memory).");
    }
    host.attach(instance.exports.memory);
    let status = 0;
    try { instance.exports._start(); }
    catch (err) {
      if (!(err instanceof WASIExit)) throw err;
      status = err.code;
    }
    let result;
    const stdout = host.readOutput(1), stderr = host.readOutput(2).slice(-800);
    try { result = JSON.parse(stdout); }
    catch { throw new Error("Could not read the WASM typesetting result (exit " + status + ")." + (stderr ? "\n"+stderr : "")); }
    if (result?.ok === false) {
      const error = new Error(String(result.error || "Typesetting failed."));
      const missing = result.missingInput;
      if (project?.includeMissingInput === true && typeof missing?.path === "string" &&
          typeof missing.projectOnly === "boolean") {
        error.missingInput = {path:missing.path, projectOnly:missing.projectOnly};
      }
      throw error;
    }
    if (status !== 0 || result?.ok !== true) throw new Error("The WASM response format is invalid.");
    return result;
  }
  async function compileProject(module, project, options) {
    const replay = checkRequest(project, "compileProject");
    const result = await executeRequest(module, project, options);
    // A stopped job only reports a diagnostic. An older module might
    // ignore the envelope and compile other fields on the same object.
    if (replay) throw new Error("Diagnostic replay cannot return a successful compilation.");
    if (!result.document) throw new Error("The WASM typesetting result does not contain page information.");
    if (result.document.version !== 1 || result.document.units !== "sp" || !Array.isArray(result.document.pages)) {
      throw new Error("Unsupported Baren page document: expected version 1 and units sp");
    }
    return result;
  }
  async function classicDVI(module, project, options) {
    checkRequest(project, "classicDVI");
    const result = await executeRequest(module, {...project, operation: "classicDVI"}, options);
    // An older module may ignore the operation and return the usual JSON.
    if (typeof result.dvi !== "string" || !result.dvi.length) {
      throw new Error("The WASM response does not contain classic DVI.");
    }
    const bytes = atob(result.dvi);
    const output = new Uint8Array(bytes.length);
    for (let i = 0; i < bytes.length; i++) output[i] = bytes.charCodeAt(i);
    return output;
  }
  async function inspectExpansion(module, project, replies = [], options) {
    checkRequest(project, "inspectExpansion");
    if (!Array.isArray(replies) || !replies.every(line => typeof line === "string")) {
      throw new Error("Diagnostic replies must be an array of strings.");
    }
    const result = await executeRequest(module, {...project, operation: "inspectExpansion", inspectionReplies: replies}, options);
    if (!result.inspection) throw new Error("The WASM response does not contain inspection results.");
    return result.inspection;
  }
  async function lookupPackage(module, query, options) {
    checkRequest(query, "lookupPackage");
    const result = await executeRequest(module, {...query, operation: "lookupPackage"}, options);
    const lookup = result.packageLookup;
    if (typeof lookup?.path !== "string" || typeof lookup.projectOnly !== "boolean" ||
        typeof lookup.ambiguous !== "boolean" || !Array.isArray(lookup.candidates)) {
      throw new Error("The WASM response does not contain a package lookup.");
    }
    return lookup;
  }
  async function listPackages(module, query = {}, options) {
    checkRequest(query, "listPackages");
    const result = await executeRequest(module, {...query, operation: "listPackages"}, options);
    const catalog = result.packageInventory;
    if (![1, 2].includes(catalog?.formatVersion) || !Array.isArray(catalog.releases)) {
      throw new Error("The WASM response does not contain a supported package inventory.");
    }
    return catalog;
  }
  async function run(module, project, options) {
    return (await compileProject(module, project, options)).document;
  }
  globalThis.BarenWASI = {run,compileProject,classicDVI,inspectExpansion,lookupPackage,listPackages,createHost};
})();
