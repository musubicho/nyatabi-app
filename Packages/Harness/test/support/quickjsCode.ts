import { Worker } from 'node:worker_threads';

import type { CodeHost, CodeHostCall, CodeOutcome, CodeRequest } from '../../src/modes/code/repl.ts';

// The same engine as the app (quickjs-ng), run the same way: one context per session in its own thread, blocking on
// each host call while this thread answers it, so a script sees plain return values and a runaway loop never blocks
// the caller.
// Above the 4 MiB read_expenses cap, so a result near that cap still fits once it is wrapped in a reply.
const BUFFER_BYTES = 8 * 1024 * 1024;
const GRACE_MS = 1000;

interface Session {
  worker: Worker;
  control: Int32Array;
  data: Uint8Array;
  current?: { call: CodeHostCall; finish(outcome: CodeOutcome | Error): void; hostMs: number };
}

export function quickjsCode(timing: { waitMs?: number; pollMs?: number } = {}): CodeHost {
  const sessions = new Map<string, Session>();
  const close = (id: string) => {
    const session = sessions.get(id);
    if (!session) return;
    sessions.delete(id);
    session.current?.finish(new Error('Aborted'));
    void session.worker.terminate();
  };
  const open = (id: string) => {
    const control = new Int32Array(new SharedArrayBuffer(8));
    const data = new Uint8Array(new SharedArrayBuffer(BUFFER_BYTES));
    const worker = new Worker(new URL('./quickjsWorker.ts', import.meta.url), { workerData: { control: control.buffer, data: data.buffer } });
    const session: Session = { worker, control, data };
    worker.on('message', async (message: { type: 'call'; name: string; args: string } | { type: 'done'; outcome: CodeOutcome }) => {
      const current = session.current;
      if (!current) return;
      if (message.type === 'done') return current.finish(message.outcome);
      const begin = performance.now();
      let reply: string;
      try { reply = await current.call(message.name, message.args); } catch (error) { return current.finish(error as Error); }
      current.hostMs += performance.now() - begin;
      const bytes = new TextEncoder().encode(reply);
      if (bytes.length > BUFFER_BYTES) return current.finish(new Error('Host reply too large'));
      data.set(bytes);
      Atomics.store(control, 1, bytes.length);
      Atomics.store(control, 0, 1);
      Atomics.notify(control, 0);
    });
    worker.on('error', error => session.current?.finish(error));
    sessions.set(id, session);
    return session;
  };
  return {
    ...timing,
    close,
    run: (request: CodeRequest, call: CodeHostCall, signal: AbortSignal) => new Promise<CodeOutcome>((resolve, reject) => {
      const session = sessions.get(request.session) ?? open(request.session);
      const started = performance.now();
      let settled = false;
      const current = {
        call, hostMs: 0,
        finish: (outcome: CodeOutcome | Error) => {
          if (settled) return;
          settled = true;
          clearInterval(watchdog);
          signal.removeEventListener('abort', abort);
          if (session.current === current) session.current = undefined;
          if (outcome instanceof Error) reject(outcome); else resolve(outcome);
        },
      };
      // The engine's interrupt handler stops loops; this only catches an engine that stops answering.
      const watchdog = setInterval(() => {
        if (performance.now() - started - current.hostMs > request.limits.cpuMs + GRACE_MS) {
          current.finish({ status: 'timeout', output: 'stopped by the watchdog' });
          close(request.session);
        }
      }, 100);
      const abort = () => close(request.session);
      signal.addEventListener('abort', abort, { once: true });
      session.current = current;
      session.worker.postMessage({ type: 'run', request });
    }),
  };
}