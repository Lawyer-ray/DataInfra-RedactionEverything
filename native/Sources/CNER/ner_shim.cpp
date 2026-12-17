// CNER — llama.cpp in-process HaS NER (port of native/spikes/llm/has_ner.cpp).
// Mirrors backend/app/services/has_client.py HaSClient.ner() prompt byte-for-byte
// and the `--reasoning off` generation prompt suffix (`<think>\n\n</think>\n\n`).
#include "ner_shim.h"

#include "llama.h"

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

struct ner_context {
    llama_model * model = nullptr;
    llama_vocab * vocab = nullptr;
    llama_context * ctx = nullptr;
    int n_ctx = 8192;
};

static void set_err(char * err, int err_len, const std::string & msg) {
    if (err && err_len > 0) {
        std::snprintf(err, (size_t)err_len, "%s", msg.c_str());
    }
}

static std::string apply_template(ner_context * c, const char * user_prompt) {
    const char * tmpl = llama_model_chat_template(c->model, nullptr);
    llama_chat_message msg{"user", user_prompt};
    int32_t cap = (int32_t)(std::strlen(user_prompt) * 2 + 1024);
    std::vector<char> raw((size_t)cap + 1, 0);
    int32_t n = llama_chat_apply_template(tmpl, &msg, (size_t)1, true, raw.data(), cap);
    if (n < 0) return "";
    std::string buf(raw.data(), (size_t)n);
    // llama-server --reasoning off emits this suffix for the Qwen3 template.
    buf += "<think>\n\n</think>\n\n";
    return buf;
}

extern "C" {

static bool g_backend_inited = false;

ner_context * ner_create(const char * model_path, int n_ctx, int n_threads, char * err, int err_len) {
    if (!model_path) { set_err(err, err_len, "null model path"); return nullptr; }
    if (!g_backend_inited) { llama_backend_init(); g_backend_inited = true; }
    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 99;
    llama_model * model = llama_model_load_from_file(model_path, mparams);
    if (!model) { set_err(err, err_len, std::string("failed to load model: ") + model_path); return nullptr; }

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = n_ctx;
    cparams.n_batch = 2048;
    cparams.n_ubatch = 2048;
    cparams.n_threads = n_threads;
    cparams.n_threads_batch = n_threads;
    cparams.no_perf = false;
    cparams.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED;
    cparams.type_k = GGML_TYPE_Q8_0;
    cparams.type_v = GGML_TYPE_Q8_0;

    llama_context * ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        set_err(err, err_len, "failed to create llama context");
        return nullptr;
    }
    auto * c = new ner_context();
    c->model = model;
    c->vocab = const_cast<llama_vocab *>(llama_model_get_vocab(model));
    c->ctx = ctx;
    c->n_ctx = n_ctx;
    return c;
}

void ner_destroy(ner_context * c) {
    if (!c) return;
    if (c->ctx) llama_free(c->ctx);
    if (c->model) llama_model_free(c->model);
    delete c;
    // Note: intentionally do NOT call llama_backend_free() here — static engine
    // singletons are destroyed at process exit after ggml's own atexit teardown,
    // which double-frees the Metal device (ggml_metal_device_free abort).
    // The process exit reclaims everything.
}

char * ner_apply_chat_template(ner_context * c, const char * user_prompt, char * err, int err_len) {
    if (!c || !user_prompt) { set_err(err, err_len, "null context"); return nullptr; }
    std::string out = apply_template(c, user_prompt);
    if (out.empty()) { set_err(err, err_len, "llama_chat_apply_template failed"); return nullptr; }
    char * res = (char *)std::malloc(out.size() + 1);
    if (!res) return nullptr;
    std::memcpy(res, out.data(), out.size());
    res[out.size()] = '\0';
    return res;
}

char * ner_generate(ner_context * c, const char * prompt, int max_tokens,
                    char * err, int err_len,
                    double * prefill_ms, double * decode_ms, int32_t * prompt_tokens, int32_t * gen_tokens) {
    if (!c || !prompt) { set_err(err, err_len, "null context"); return nullptr; }
    std::string chat = apply_template(c, prompt);
    if (chat.empty()) { set_err(err, err_len, "chat template failed"); return nullptr; }

    int32_t n_prompt = -llama_tokenize(c->vocab, chat.c_str(), chat.size(), nullptr, 0, true, true);
    if (n_prompt <= 0) { set_err(err, err_len, "tokenize failed"); return nullptr; }
    std::vector<llama_token> toks(n_prompt);
    if (llama_tokenize(c->vocab, chat.c_str(), chat.size(), toks.data(), toks.size(), true, true) < 0) {
        set_err(err, err_len, "tokenize fill failed");
        return nullptr;
    }
    if (n_prompt >= c->n_ctx) {
        set_err(err, err_len, "prompt exceeds context");
        return nullptr;
    }

    llama_memory_clear(llama_get_memory(c->ctx), true);

    llama_sampler * smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());

    llama_batch_ext * batch = llama_batch_ext_init(c->ctx);
    auto set_batch = [&](const llama_token * t, int32_t n, llama_pos pos0) {
        llama_batch_ext_clear(batch);
        for (int32_t i = 0; i < n; ++i) {
            int32_t idx = llama_batch_ext_add_token(batch, 0, t[i]);
            llama_pos pos = pos0 + i;
            llama_batch_ext_set_pos(batch, idx, &pos);
        }
        llama_batch_ext_set_output_logits(batch, n - 1, true);
    };

    set_batch(toks.data(), n_prompt, 0);
    auto t0 = std::chrono::steady_clock::now();
    if (llama_process(c->ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
        set_err(err, err_len, "prompt decode failed");
        llama_batch_ext_free(batch);
        llama_sampler_free(smpl);
        return nullptr;
    }
    auto t1 = std::chrono::steady_clock::now();
    double pre_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();

    std::string output;
    int n_decoded = 0;
    bool hit_len = false;
    double dec_ms = 0.0;

    for (int n_pos = n_prompt; n_pos < c->n_ctx; ++n_pos) {
        if (n_decoded >= max_tokens) { hit_len = true; break; }
        llama_token tok = llama_sampler_sample(smpl, c->ctx, -1);
        if (llama_vocab_is_eog(c->vocab, tok)) break;
        char buf[256];
        int n = llama_token_to_piece(c->vocab, tok, buf, sizeof(buf), 0, true);
        if (n < 0) break;
        output.append(buf, (size_t)n);
        n_decoded += 1;
        if (n_decoded >= max_tokens) { hit_len = true; break; }
        if (n_pos + 1 >= c->n_ctx) break;
        set_batch(&tok, 1, n_pos);
        auto d0 = std::chrono::steady_clock::now();
        if (llama_process(c->ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) break;
        auto d1 = std::chrono::steady_clock::now();
        dec_ms += std::chrono::duration<double, std::milli>(d1 - d0).count();
    }

    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);

    if (prefill_ms) *prefill_ms = pre_ms;
    if (decode_ms) *decode_ms = dec_ms;
    if (prompt_tokens) *prompt_tokens = n_prompt;
    if (gen_tokens) *gen_tokens = n_decoded;
    (void)hit_len;

    char * res = (char *)std::malloc(output.size() + 1);
    if (!res) return nullptr;
    std::memcpy(res, output.data(), output.size());
    res[output.size()] = '\0';
    return res;
}

void ner_free_string(char * s) { std::free(s); }

}  // extern "C"
