// CORT — minimal C shim over the ONNX Runtime C API (no C++ ABI, no Homebrew).
// Used by RedactionVision for PP-DocLayoutV3 (seal layout) — spike 2 fallback.
#ifndef CORT_SHIM_H
#define CORT_SHIM_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ort_session ort_session;

// Create a CPU EP session for a model path. graph_opt: 0=disable, 2=all.
// Returns NULL on failure; err receives a message.
ort_session * ort_session_create(const char * model_path, int intra_threads, int graph_opt,
                                 char * err, int err_len);

void ort_session_destroy(ort_session * s);

// Run with one float32 input, fetching up to 2 named outputs as float32 arrays.
// Caller provides buffers out0/out1 with capacities cap0/cap1; len0/len1 receive
// element counts. Returns 0 on success, nonzero on error (err filled).
int ort_session_run2_f32(ort_session * s,
                         const char * input_name, const int64_t * shape, int rank,
                         const float * input, size_t input_len,
                         const char * out_name0, float * out0, size_t cap0, size_t * len0,
                         const char * out_name1, float * out1, size_t cap1, size_t * len1,
                         char * err, int err_len);

#ifdef __cplusplus
}
#endif

#endif
