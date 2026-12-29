// CORT — ONNX Runtime C API shim implementation (single translation unit, C only).
#include "ort_shim.h"

#include <onnxruntime_c_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void set_err(char * err, int err_len, const char * msg) {
    if (err && err_len > 0) {
        snprintf(err, (size_t)err_len, "%s", msg ? msg : "unknown error");
    }
}

struct ort_session {
    const OrtApi * api;
    OrtEnv * env;
    OrtSession * session;
    OrtMemoryInfo * mem_info;
};

ort_session * ort_session_create(const char * model_path, int intra_threads, int graph_opt,
                                 char * err, int err_len) {
    const OrtApi * api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api) { set_err(err, err_len, "OrtGetApiBase failed"); return NULL; }
    if (!model_path) { set_err(err, err_len, "null model path"); return NULL; }
    ort_session * s = calloc(1, sizeof(*s));
    if (!s) { set_err(err, err_len, "session allocation failed"); return NULL; }
    s->api = api;

    OrtSessionOptions * opts = NULL;
    OrtStatus * st = api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "redaction-native", &s->env);
    if (!st) st = api->CreateSessionOptions(&opts);
    if (!st) st = api->SetIntraOpNumThreads(opts, intra_threads > 0 ? intra_threads : 2);
    if (!st) st = api->SetInterOpNumThreads(opts, 1);
    if (!st) st = api->SetSessionGraphOptimizationLevel(opts, graph_opt >= 2 ? ORT_ENABLE_ALL : ORT_DISABLE_ALL);
    // PP-DocLayoutV3's second run would allocate a second, contiguous memory
    // pattern (~700 MB) alongside the reusable CPU arena on Apple Silicon.
    if (!st) st = api->DisableMemPattern(opts);
    if (!st) st = api->CreateSession(s->env, model_path, opts, &s->session);
    if (opts) api->ReleaseSessionOptions(opts);
    if (!st) st = api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &s->mem_info);
    if (st) {
        set_err(err, err_len, api->GetErrorMessage(st));
        api->ReleaseStatus(st);
        ort_session_destroy(s);
        return NULL;
    }
    return s;
}

void ort_session_destroy(ort_session * s) {
    if (!s) return;
    if (s->session) s->api->ReleaseSession(s->session);
    if (s->mem_info) s->api->ReleaseMemoryInfo(s->mem_info);
    if (s->env) s->api->ReleaseEnv(s->env);
    free(s);
}

int ort_session_run2_f32(ort_session * s,
                         const char * input_name, const int64_t * shape, int rank,
                         const float * input, size_t input_len,
                         const char * out_name0, float * out0, size_t cap0, size_t * len0,
                         const char * out_name1, float * out1, size_t cap1, size_t * len1,
                         char * err, int err_len) {
    if (!s || !input_name || !shape || rank <= 0 || !input || input_len > SIZE_MAX / sizeof(float) ||
        !out_name0 || !out_name1 || !out0 || !out1) {
        set_err(err, err_len, "invalid inference arguments");
        return 1;
    }
    const OrtApi * api = s->api;
    OrtValue * input_tensor = NULL;
    OrtValue * out_values[2] = { NULL, NULL };
    int result = 1;
    OrtStatus * st = api->CreateTensorWithDataAsOrtValue(
        s->mem_info, (void *)input, input_len * sizeof(float),
        shape, (size_t)rank, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input_tensor);
    if (st) goto cleanup;

    const char * in_names[1] = { input_name };
    const OrtValue * in_values[1] = { input_tensor };
    const char * out_names[2] = { out_name0, out_name1 };
    st = api->Run(s->session, NULL, in_names, in_values, 1, out_names, 2, out_values);
    if (st) goto cleanup;
    float * ptrs[2] = { out0, out1 };
    size_t caps[2] = { cap0, cap1 };
    size_t * lens[2] = { len0, len1 };
    for (int i = 0; i < 2; ++i) {
        OrtTensorTypeAndShapeInfo * info = NULL;
        ONNXTensorElementDataType type = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
        size_t count = 0;
        st = api->GetTensorTypeAndShape(out_values[i], &info);
        if (!st) st = api->GetTensorElementType(info, &type);
        if (!st) st = api->GetTensorShapeElementCount(info, &count);
        if (info) api->ReleaseTensorTypeAndShapeInfo(info);
        if (st) goto cleanup;
        if (type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) {
            set_err(err, err_len, "expected float32 output");
            goto cleanup;
        }
        if (lens[i]) *lens[i] = count;
        if (count > caps[i] || count > SIZE_MAX / sizeof(float)) {
            set_err(err, err_len, "output buffer too small");
            goto cleanup;
        }
        void * data = NULL;
        st = api->GetTensorMutableData(out_values[i], &data);
        if (st) goto cleanup;
        if (count) memcpy(ptrs[i], data, count * sizeof(float));
    }
    result = 0;

cleanup:
    if (st) {
        set_err(err, err_len, api->GetErrorMessage(st));
        api->ReleaseStatus(st);
    }
    for (int i = 0; i < 2; ++i) if (out_values[i]) api->ReleaseValue(out_values[i]);
    if (input_tensor) api->ReleaseValue(input_tensor);
    return result;
}
