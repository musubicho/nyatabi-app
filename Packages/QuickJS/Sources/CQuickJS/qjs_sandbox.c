#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "quickjs.h"
#include "qjs_sandbox.h"

typedef struct {
    double deadline;
    int timed_out;
    const volatile int *cancelled;
    long calls;
    long max_calls;
    qjs_host_fn host;
    void *context;
} sandbox_state;

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static int on_interrupt(JSContext *ctx, void *opaque) {
    sandbox_state *state = opaque;
    if (now_ms() > state->deadline) state->timed_out = 1;
    return state->timed_out || (state->cancelled && *state->cancelled);
}

static JSValue js_host(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    sandbox_state *state = JS_GetContextOpaque(ctx);
    if (argc < 2) return JS_ThrowTypeError(ctx, "host(name, arguments)");
    // A closed or cancelled session makes no more calls, even before the interrupt handler next runs.
    if (state->cancelled && *state->cancelled) return JS_ThrowInternalError(ctx, "The script was stopped.");
    if (++state->calls > state->max_calls) return JS_ThrowRangeError(ctx, "too many host calls");
    const char *name = JS_ToCString(ctx, argv[0]);
    const char *arguments = JS_ToCString(ctx, argv[1]);
    double started = now_ms();
    char *out = (name && arguments && state->host) ? state->host(state->context, name, arguments) : NULL;
    // Waiting for the host is not script time.
    state->deadline += now_ms() - started;
    if (name) JS_FreeCString(ctx, name);
    if (arguments) JS_FreeCString(ctx, arguments);
    if (!out) return JS_ThrowInternalError(ctx, "host call failed");
    JSValue value = JS_NewString(ctx, out);
    free(out);
    return value;
}

static char *copy_string(JSContext *ctx, JSValueConst value) {
    const char *text = JS_ToCString(ctx, value);
    char *copy = strdup(text ? text : "");
    if (text) JS_FreeCString(ctx, text);
    return copy;
}

static int failure_status(sandbox_state *state) {
    if (state->timed_out) return 2;
    if (state->cancelled && *state->cancelled) return 3;
    return 1;
}

qjs_result qjs_sandbox_run(const char *program, double cpu_ms, size_t memory_limit, long max_host_calls,
                           const volatile int *cancelled, qjs_host_fn host, void *context) {
    qjs_result result = {0, 0, 0, NULL};
    double start = now_ms();
    sandbox_state state = {start + cpu_ms, 0, cancelled, 0, max_host_calls, host, context};
    JSRuntime *rt = JS_NewRuntime();
    JS_SetMemoryLimit(rt, memory_limit);
    JS_SetMaxStackSize(rt, 512 * 1024);
    JS_SetInterruptHandler(rt, on_interrupt, &state);
    JSContext *ctx = JS_NewContext(rt);
    JS_SetContextOpaque(ctx, &state);
    JSValue global = JS_GetGlobalObject(ctx);
    JS_SetPropertyStr(ctx, global, "host", JS_NewCFunction(ctx, js_host, "host", 2));

    JSValue value = JS_Eval(ctx, program, strlen(program), "<code>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(value)) {
        JSValue error = JS_GetException(ctx);
        result.status = failure_status(&state);
        result.output = copy_string(ctx, error);
        JS_FreeValue(ctx, error);
    } else {
        for (;;) {
            JSContext *job_ctx = NULL;
            int ran = JS_ExecutePendingJob(rt, &job_ctx);
            if (ran == 0) break;
            if (ran < 0) {
                JSValue error = JS_GetException(job_ctx ? job_ctx : ctx);
                result.status = failure_status(&state);
                result.output = copy_string(ctx, error);
                JS_FreeValue(ctx, error);
                break;
            }
        }
        if (!result.output) {
            JSValue output = JS_GetPropertyStr(ctx, global, "__output");
            result.output = copy_string(ctx, JS_IsString(output) ? output : value);
            JS_FreeValue(ctx, output);
            if (state.timed_out || (cancelled && *cancelled)) result.status = failure_status(&state);
        }
    }
    JS_FreeValue(ctx, value);
    JS_FreeValue(ctx, global);
    result.host_calls = state.calls;
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    result.elapsed_ms = now_ms() - start;
    return result;
}

void qjs_result_free(qjs_result *result) {
    free(result->output);
    result->output = NULL;
}

struct qjs_session {
    JSRuntime *rt;
    JSContext *ctx;
    sandbox_state state;
    int installed;
};

qjs_session *qjs_session_new(size_t memory_limit) {
    qjs_session *session = calloc(1, sizeof(qjs_session));
    if (!session) return NULL;
    session->rt = JS_NewRuntime();
    JS_SetMemoryLimit(session->rt, memory_limit);
    JS_SetMaxStackSize(session->rt, 512 * 1024);
    JS_SetInterruptHandler(session->rt, on_interrupt, &session->state);
    session->ctx = JS_NewContext(session->rt);
    JS_SetContextOpaque(session->ctx, &session->state);
    return session;
}

static char *exception_text(qjs_session *session) {
    JSValue error = JS_GetException(session->ctx);
    char *text = copy_string(session->ctx, error);
    JS_FreeValue(session->ctx, error);
    return text;
}

qjs_result qjs_session_run(qjs_session *session, const char *setup, const char *source, double cpu_ms, long max_host_calls,
                           const volatile int *cancelled, qjs_host_fn host, void *context) {
    qjs_result result = {0, 0, 0, NULL};
    JSContext *ctx = session->ctx;
    double start = now_ms();
    session->state = (sandbox_state){start + cpu_ms, 0, cancelled, 0, max_host_calls, host, context};
    // Runs may come on different threads; the stack limit is measured from this one.
    JS_UpdateStackTop(session->rt);
    JSValue global = JS_GetGlobalObject(ctx);
    if (!session->installed) {
        JS_SetPropertyStr(ctx, global, "host", JS_NewCFunction(ctx, js_host, "host", 2));
        JSValue installed = JS_Eval(ctx, setup, strlen(setup), "<setup>", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(installed)) {
            result.status = failure_status(&session->state);
            result.output = exception_text(session);
        }
        JS_FreeValue(ctx, installed);
        session->installed = 1;
    }
    if (!result.output) {
        JSValue pending = JS_Eval(ctx, source, strlen(source), "<repl>", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_ASYNC);
        if (JS_IsException(pending)) {
            result.status = failure_status(&session->state);
            result.output = exception_text(session);
        } else {
            JS_SetPropertyStr(ctx, global, "__pending", pending);
            const char *settle = "__settle()";
            JSValue settled = JS_Eval(ctx, settle, strlen(settle), "<settle>", JS_EVAL_TYPE_GLOBAL);
            if (JS_IsException(settled)) {
                result.status = failure_status(&session->state);
                result.output = exception_text(session);
            }
            JS_FreeValue(ctx, settled);
        }
    }
    while (!result.output) {
        JSContext *job_ctx = NULL;
        int ran = JS_ExecutePendingJob(session->rt, &job_ctx);
        if (ran == 0) break;
        if (ran < 0) {
            result.status = failure_status(&session->state);
            result.output = exception_text(session);
        }
    }
    if (!result.output) {
        JSValue output = JS_GetPropertyStr(ctx, global, "__output");
        if (session->state.timed_out || (cancelled && *cancelled)) {
            result.status = failure_status(&session->state);
            result.output = strdup("");
        } else if (JS_IsString(output)) {
            result.output = copy_string(ctx, output);
        } else {
            result.status = 1;
            result.output = strdup("The script did not finish.");
        }
        JS_FreeValue(ctx, output);
    }
    JS_FreeValue(ctx, global);
    result.host_calls = session->state.calls;
    result.elapsed_ms = now_ms() - start;
    return result;
}

void qjs_session_free(qjs_session *session) {
    if (!session) return;
    JS_FreeContext(session->ctx);
    JS_FreeRuntime(session->rt);
    free(session);
}
