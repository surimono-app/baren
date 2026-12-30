// Run the standalone MathClient WASI command without a document or file system.
'use strict';
const {readFile} = require('node:fs/promises');
globalThis.crypto ??= require('node:crypto').webcrypto;
require('../Web/wasi-host.js');

async function main() {
  const [file] = process.argv.slice(2);
  if (!file || process.argv.length !== 3) throw new Error('Usage: node Tools/run_math_client.cjs MathClient.wasm');
  const module = await WebAssembly.compile(await readFile(file));
  const host = BarenWASI.createHost('');
  const instance = await WebAssembly.instantiate(module, {wasi_snapshot_preview1: host.calls});
  host.attach(instance.exports.memory);
  try {
    instance.exports._start();
  } catch (error) {
    if (error.code !== 0) throw error;
  } finally {
    process.stderr.write(host.readOutput(2));
  }
  process.stdout.write(host.readOutput(1));
}

main().catch(error => {
  console.error('MathClient:', error.message);
  process.exitCode = 1;
});
