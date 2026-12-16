// CNER — C shim over llama.cpp for in-process HaS NER (no HTTP, no ports).
// See docs/native/spikes/llm-inprocess.md (SPIKE 3) for the validated design.
#ifndef CNER_SHIM_H
#define CNER_SHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ner_context ner_context;

// Load a GGUF model and create a context (n_ctx, n_threads). Returns NULL on failure.
// err buffer (optional, >=256 bytes) receives a message on failure.
ner_context * ner_create(const char * model_path, int n_ctx, int n_threads, char * err, int err_len);

void ner_destroy(ner_context * ctx);

// Apply the model's chat template + the `--reasoning off` suffix, tokenize, greedy-decode.
// Returns malloc'd UTF-8 output (caller frees with ner_free_string), or NULL on failure.
// out_metrics (optional, JSON) receives timing/prompt-token info as a C string (also freed by caller).
char * ner_generate(ner_context * ctx, const char * prompt, int max_tokens,
                    char * err, int err_len,
                    double * prefill_ms, double * decode_ms, int32_t * prompt_tokens, int32_t * gen_tokens);

// Apply the chat template exactly as the server does (for prompt parity checks).
// Returns malloc'd UTF-8 string (caller frees with ner_free_string).
char * ner_apply_chat_template(ner_context * ctx, const char * user_prompt, char * err, int err_len);

void ner_free_string(char * s);

#ifdef __cplusplus
}
#endif

#endif
