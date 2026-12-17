// CNER — C shim over llama.cpp for in-process HaS NER (no HTTP, no ports).
// See docs/native/spikes/llm-inprocess.md (SPIKE 3) for the validated design.
//
// Pool: one shared llama_model + ONE context with n_seq_max=n_parallel. A worker
// thread continuous-batches queued prompts (distinct seq ids) and reuses KV prompt
// prefixes per slot (mirrors llama-server -np N).
#ifndef CNER_SHIM_H
#define CNER_SHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ner_pool ner_pool;

// Load a GGUF model and create a pool of `n_parallel` contexts (each n_ctx, n_threads).
// Returns NULL on failure; err buffer (optional, >=256 bytes) receives a message.
ner_pool * ner_pool_create(const char * model_path, int n_ctx, int n_threads, int n_parallel,
                           char * err, int err_len);

void ner_pool_destroy(ner_pool * pool);

// Apply the model's chat template + the `--reasoning off` suffix, tokenize, greedy-decode
// on a free context from the pool (blocks until one is free). Returns malloc'd UTF-8
// output (caller frees with ner_free_string), or NULL on failure.
char * ner_pool_generate(ner_pool * pool, const char * prompt, int max_tokens,
                         char * err, int err_len,
                         double * prefill_ms, double * decode_ms,
                         int32_t * prompt_tokens, int32_t * gen_tokens);

// Apply the chat template exactly as the server does (for prompt parity checks).
// Returns malloc'd UTF-8 string (caller frees with ner_free_string).
char * ner_pool_apply_chat_template(ner_pool * pool, const char * user_prompt, char * err, int err_len);

void ner_free_string(char * s);

#ifdef __cplusplus
}
#endif

#endif
