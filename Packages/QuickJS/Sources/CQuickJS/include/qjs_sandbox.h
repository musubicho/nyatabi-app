#ifndef QJS_SANDBOX_H
#define QJS_SANDBOX_H

#include <stddef.h>

/// Returns a malloc'd string (freed by the sandbox), or NULL to throw in the script. May block: its time does not count.
typedef char *(*qjs_host_fn)(void *context, const char *name, const char *arguments);

typedef struct {
    /// 0 finished, 1 threw, 2 passed the time limit, 3 cancelled.
    int status;
    double elapsed_ms;
    long host_calls;
    /// The string in globalThis.__output, else the program's value as a string, or the error. Free with qjs_result_free.
    char *output;
} qjs_result;

/// Evaluates `program`, then runs its pending jobs. A global host(name, arguments) calls `host`.
qjs_result qjs_sandbox_run(const char *program, double cpu_ms, size_t memory_limit, long max_host_calls,
                           const volatile int *cancelled, qjs_host_fn host, void *context);
void qjs_result_free(qjs_result *result);

/// One QuickJS context kept across runs (repl): top-level declarations persist between runs.
typedef struct qjs_session qjs_session;

qjs_session *qjs_session_new(size_t memory_limit);
/// The first run installs host(name, arguments) and evaluates `setup`. Each run evaluates `source` as global code with
/// top-level await, stores its promise in globalThis.__pending, evaluates __settle(), runs pending jobs and returns
/// globalThis.__output (status 1 with "The script did not finish." when the script never settled). May run on any
/// thread, one run at a time.
qjs_result qjs_session_run(qjs_session *session, const char *setup, const char *source, double cpu_ms, long max_host_calls,
                           const volatile int *cancelled, qjs_host_fn host, void *context);
void qjs_session_free(qjs_session *session);

#endif
