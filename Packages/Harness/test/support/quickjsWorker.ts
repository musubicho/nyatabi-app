import { parentPort, workerData } from 'node:worker_threads';
import variant from '@jitl/quickjs-ng-wasmfile-release-sync';
import { newQuickJSWASMModuleFromVariant, type QuickJSContext, type QuickJSRuntime, type QuickJSSyncVariant } from 'quickjs-emscripten-core';

import type { CodeOutcome, CodeRequest } from '../../src/modes/code/repl.ts';

const { control: controlBuffer, data: dataBuffer } = workerData as { control: SharedArrayBuffer; data: SharedArrayBuffer };
const control = new Int32Array(controlBuffer);
const data = new Uint8Array(dataBuffer);
const module = await newQuickJSWASMModuleFromVariant(variant as unknown as QuickJSSyncVariant);
const GLOBAL_ASYNC = 1 << 7; // JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_ASYNC

let runtime: QuickJSRuntime | undefined;
let context: QuickJSContext | undefined;
let started = 0, hostMs = 0, cpuMs = 0, timedOut = false;

const message = (error: unknown) => {
  const value = error as { name?: string; message?: string } | string;
  return typeof value === 'string' ? value : `${value?.name ?? 'Error'}: ${value?.message ?? String(value)}`;
};

function open(request: CodeRequest): QuickJSContext {
  runtime = module.newRuntime();
  runtime.setMemoryLimit(request.limits.memoryBytes);
  runtime.setMaxStackSize(512 * 1024);
  runtime.setInterruptHandler(() => {
    if (performance.now() - started - hostMs > cpuMs) timedOut = true;
    return timedOut;
  });
  const ctx = runtime.newContext();
  const host = ctx.newFunction('host', (name, args) => {
    const begin = performance.now();
    Atomics.store(control, 0, 0);
    parentPort!.postMessage({ type: 'call', name: ctx.getString(name), args: ctx.getString(args) });
    Atomics.wait(control, 0, 0);
    const reply = new TextDecoder().decode(data.slice(0, Atomics.load(control, 1)));
    hostMs += performance.now() - begin;
    return ctx.newString(reply);
  });
  ctx.setProp(ctx.global, 'host', host);
  host.dispose();
  const installed = ctx.evalCode(request.setup, 'setup.js');
  if (installed.error) { installed.error.dispose(); throw new Error('setup failed'); }
  installed.value.dispose();
  return ctx;
}

function run(request: CodeRequest): CodeOutcome {
  started = performance.now(); hostMs = 0; cpuMs = request.limits.cpuMs; timedOut = false;
  const ctx = context ??= open(request);
  const failed = (error: unknown): CodeOutcome => ({ status: timedOut ? 'timeout' : 'error', output: message(error) });
  const evaluated = ctx.evalCode(request.source, 'repl.js', GLOBAL_ASYNC);
  if (evaluated.error) {
    const outcome = failed(ctx.dump(evaluated.error));
    evaluated.error.dispose();
    return outcome;
  }
  ctx.setProp(ctx.global, '__pending', evaluated.value);
  evaluated.value.dispose();
  const settled = ctx.evalCode('__settle()', 'settle.js');
  if (settled.error) { const outcome = failed(ctx.dump(settled.error)); settled.error.dispose(); return outcome; }
  settled.value.dispose();
  for (;;) {
    const jobs = runtime!.executePendingJobs();
    if (jobs.error) { const outcome = failed(ctx.dump(jobs.error)); jobs.error.dispose(); return outcome; }
    if (jobs.value === 0) break;
  }
  if (timedOut) return { status: 'timeout', output: '' };
  const output = ctx.getProp(ctx.global, '__output');
  const text = ctx.typeof(output) === 'string' ? ctx.getString(output) : null;
  output.dispose();
  return text ? { status: 'ok', output: text } : { status: 'error', output: 'The script did not finish.' };
}

parentPort!.on('message', ({ request }: { type: 'run'; request: CodeRequest }) => {
  parentPort!.postMessage({ type: 'done', outcome: run(request) });
});