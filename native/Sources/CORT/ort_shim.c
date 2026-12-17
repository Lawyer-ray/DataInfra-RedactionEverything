// CORT — ONNX Runtime C API shim implementation (single translation unit, C only).
#include "ort_shim.h"

#include <onnxruntime_c_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const OrtApi * g_ort = NULL;

static void set_err(char * err, int err_len, const char * msg) {
    if (err && err_len > 0) {
        snprintf(err, (size_t)err_len, "%s", msg ? msg : "unknown error");
    }
}

struct ort_session {
    OrtEnv * env;
    OrtSession * session;
    OrtMemoryInfo * mem_info;
    OrtAllocator * allocator;
};

ort_session * ort_session_create(const char * model_path, int intra_threads, int graph_opt,
                                 char * err, int err_len) {
    g_ort = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!g_ort) { set_err(err, err_len, "OrtGetApiBase failed"); return NULL; }

    OrtEnv * env = NULL;
    OrtStatus * st = g_ort->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "redaction-native", &env);
    if (st) { set_err(err, err_len, g_ort->GetErrorMessage(st)); g_ort->ReleaseStatus(st); return NULL; }

    OrtSessionOptions * opts = NULL;
    g_ort->CreateSessionOptions(&opts);
    g_ort->SetIntraOpNumThreads(opts, intra_threads > 0 ? intra_threads : 2);
    g_ort->SetInterOpNumThreads(opts, 1);
    g_ort->SetSessionGraphOptimizationLevel(opts, graph_opt >= 2 ? ORT_ENABLE_ALL : ORT_DISABLE_ALL);

    OrtSession * session = NULL;
    st = g_ort->CreateSession(env, model_path, opts, &session);
    g_ort->ReleaseSessionOptions(opts);
    if (st) { set_err(err, err_len, g_ort->GetErrorMessage(st)); g_ort->ReleaseStatus(st); g_ort->ReleaseEnv(env); return NULL; }

    OrtMemoryInfo * mem_info = NULL;
    g_ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem_info);
    OrtAllocator * allocator = NULL;
    g_ort->GetAllocatorWithDefaultOptions(&allocator);

    ort_session * s = (ort_session *)calloc(1, sizeof(ort_session));
    s->env = env; s->session = session; s->mem_info = mem_info; s->allocator = allocator;
    return s;
}

void ort_session_destroy(ort_session * s) {
    if (!s) return;
    if (s->session) g_ort->ReleaseSession(s->session);
    if (s->mem_info) g_ort->ReleaseMemoryInfo(s->mem_info);
    if (s->env) g_ort->ReleaseEnv(s->env);
    free(s);
}

int ort_session_run2_f32(ort_session * s,
                         const char * input_name, const int64_t * shape, int rank,
                         const float * input, size_t input_len,
                         const char * out_name0, float * out0, size_t cap0, size_t * len0,
                         const char * out_name1, float * out1, size_t cap1, size_t * len1,
                         char * err, int err_len) {
    if (!s) { set_err(err, err_len, "null session"); return 1; }
    if (!g_ort) g_ort = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!g_ort) { set_err(err, err_len, "OrtGetApiBase failed"); return 1; }
    OrtValue * input_tensor = NULL;
    OrtStatus * st = g_ort->CreateTensorWithDataAsOrtValue(
        s->mem_info, (void *)input, input_len * sizeof(float),
        shape, (size_t)rank, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input_tensor);
    if (st) { set_err(err, err_len, g_ort->GetErrorMessage(st)); g_ort->ReleaseStatus(st); return 1; }

    const char * in_names[1] = { input_name };
    const OrtValue * in_values[1] = { input_tensor };
    const char * out_names[2] = { out_name0, out_name1 };
    OrtValue * out_values[2] = { NULL, NULL };
    st = g_ort->Run(s->session, NULL, in_names, in_values, 1, out_names, 2, out_values);
    if (st) {
        set_err(err, err_len, g_ort->GetErrorMessage(st));
        g_ort->ReleaseStatus(st);
        g_ort->ReleaseValue(input_tensor);
        return 1;
    }
    float * ptrs[2] = { out0, out1 };
    size_t caps[2] = { cap0, cap1 };
    size_t * lens[2] = { len0, len1 };
    for (int i = 0; i < 2; ++i) {
        float * data = NULL;
        st = g_ort->GetTensorMutableData(out_values[i], (void **)&data);
        if (st) {
            set_err(err, err_len, g_ort->GetErrorMessage(st));
            g_ort->ReleaseStatus(st);
            for (int j = i; j < 2; ++j) if (out_values[j]) g_ort->ReleaseValue(out_values[j]);
            g_ort->ReleaseValue(input_tensor);
            return 1;
        }
        OrtTensorTypeAndShapeInfo * info = NULL;
        g_ort->GetTensorTypeAndShape(out_values[i], &info);
        size_t count = 0;
        g_ort->GetTensorShapeElementCount(info, &count);
        g_ort->ReleaseTensorTypeAndShapeInfo(info);
        if (lens[i]) *lens[i] = count;
        if (count > caps[i]) {
            set_err(err, err_len, "output buffer too small");
            g_ort->ReleaseValue(out_values[i]);
            for (int j = i + 1; j < 2; ++j) if (out_values[j]) g_ort->ReleaseValue(out_values[j]);
            g_ort->ReleaseValue(input_tensor);
            return 1;
        }
        memcpy(ptrs[i], data, count * sizeof(float));
        g_ort->ReleaseValue(out_values[i]);
    }
    g_ort->ReleaseValue(input_tensor);
    return 0;
}
