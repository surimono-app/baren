#!/usr/bin/env node
// Run the same compiler and virtual project exported by the offline editor.
'use strict';
const {readFile} = require('node:fs/promises');
const path = require('node:path');
globalThis.crypto ??= require('node:crypto').webcrypto;
require('../Web/wasi-host.js');

async function main() {
  const args = process.argv.slice(2);
  const full = args[0] === '--full';
  const diagnose = args[0] === '--diagnose';
  const dvi = args[0] === '--dvi';
  if (full || diagnose || dvi) args.shift();
  const [projectPath, wasmPath = path.join(__dirname, '..', 'baren.wasm')] = args;
  if (!projectPath || args.length > 2) {
    throw new Error('Usage: node Tools/run_wasm.cjs [--full|--diagnose|--dvi] project.json [baren.wasm]');
  }
  const [projectFile, bytes] = await Promise.all([readFile(projectPath, 'utf8'), readFile(wasmPath)]);
  const options = {};
  if (process.env.SOURCE_DATE_EPOCH !== undefined) {
    const value = process.env.SOURCE_DATE_EPOCH;
    options.sourceDateEpoch = /^[+-]?\d+$/.test(value) ? Number(value) : null;
  }
  options.forceSourceDate = process.env.FORCE_SOURCE_DATE === '1';
  if (options.forceSourceDate && /^\+?\d+$/.test(process.env.SOURCE_DATE_EPOCH ?? '')) {
    const milliseconds = Number(process.env.SOURCE_DATE_EPOCH) * 1000;
    if (Number.isSafeInteger(milliseconds) && milliseconds < 18446744073709) options.realtimeMilliseconds = milliseconds;
  }
  const module = await WebAssembly.compile(bytes);
  const project = JSON.parse(projectFile);
  if (dvi) {
    process.stdout.write(await BarenWASI.classicDVI(module, project, options));
    return;
  }
  if (diagnose) {
    const report = await BarenWASI.inspectExpansion(module, project, project.inspectionReplies ?? [], options);
    process.stdout.write(JSON.stringify(report) + '\n');
    if (report.status !== 'completed' || report.diagnostics.length) process.exitCode = 1;
    return;
  }
  const response = await BarenWASI.compileProject(module, project, options);
  process.stdout.write(JSON.stringify(full ? response : response.document) + '\n');
}
main().catch(error => {
  console.error('baren-wasm:', error.message);
  process.exitCode = 1;
});
