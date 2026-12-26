# QuickJS

[quickjs-ng](https://github.com/quickjs-ng/quickjs) v0.19.0 (MIT, see `LICENSE`), the engine sources copied unmodified from the release tarball: `quickjs.c`, `libregexp.c`, `libunicode.c`, `dtoa.c` and the headers they include. `quickjs-libc` (file, OS and timer access) is left out on purpose: sandboxed code gets no I/O.

`qjs_sandbox.c` / `include/qjs_sandbox.h` are ours: run one program, then its pending jobs, under a script-time limit (host waits excluded), a memory cap and a cancel flag, with a single blocking `host(name, arguments)` function. `AgentClient.CodeSandbox` wraps it for run_code.

To update: download the new release tarball, copy the same files over, rebuild, and rerun the sandbox spike in Developer › Debug Tools › Spikes.
