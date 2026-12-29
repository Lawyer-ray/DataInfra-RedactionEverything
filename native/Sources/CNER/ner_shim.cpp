// CNER — llama.cpp in-process HaS NER (port of native/spikes/llm/has_ner.cpp).
// Mirrors backend/app/services/has_client.py HaSClient.ner() prompt byte-for-byte
// and the `--reasoning off` generation prompt suffix (`<think>\n\n</think>\n\n`).
//
// Continuous batching: one shared llama_model + ONE context with n_seq_max =
// n_parallel (mirrors llama-server `-np N`). A single worker thread pre-fills
// queued prompts together (distinct seq ids) and then decodes one token per
// active sequence per step, giving true batch parallelism without N×KV memory.
#include "ner_shim.h"

#include "llama.h"

#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct ner_request {
    std::string prompt_text;       // chat-formatted prompt (already templated)
    std::vector<llama_token> toks;
    int max_tokens = 512;
    std::string output;
    int n_decoded = 0;
    int n_prefilled = 0;           // how many prompt tokens have been decoded
    bool done = false;
    bool failed = false;
    std::string error;
    double prefill_ms = 0.0;
    double decode_ms = 0.0;
    int32_t n_prompt = 0;
    int seq = -1;                  // assigned slot 0..n_parallel-1 when admitted
    std::mutex mu;
    std::condition_variable cv;
};

struct ner_pool {
    llama_model * model = nullptr;
    llama_vocab * vocab = nullptr;
    llama_context * ctx = nullptr;
    int n_parallel = 4;
    int n_ctx = 4096;
    int n_threads = 6;
    int n_batch = 2048;

    std::mutex mu;
    std::condition_variable work_cv;
    std::deque<std::shared_ptr<ner_request>> queue;
    std::vector<std::shared_ptr<ner_request>> active;   // seq-indexed (size n_parallel)
    bool stop = false;
    std::thread worker;
};

static bool g_backend_inited = false;
static std::mutex g_backend_mu;

static void set_err(char * err, int err_len, const std::string & msg) {
    if (err && err_len > 0) std::snprintf(err, (size_t)err_len, "%s", msg.c_str());
}

static std::string apply_template(ner_pool * p, const char * user_prompt) {
    const char * tmpl = llama_model_chat_template(p->model, nullptr);
    llama_chat_message msg{"user", user_prompt};
    int32_t cap = (int32_t)(std::strlen(user_prompt) * 2 + 1024);
    std::vector<char> raw((size_t)cap + 1, 0);
    int32_t n = llama_chat_apply_template(tmpl, &msg, (size_t)1, true, raw.data(), cap);
    if (n < 0) return "";
    std::string buf(raw.data(), (size_t)n);
    buf += "<think>\n\n</think>\n\n";
    return buf;
}

static bool any_active(ner_pool * p) {
    for (auto & a : p->active) if (a) return true;
    return false;
}

static void finish_request(const std::shared_ptr<ner_request> & r, bool failed, const std::string & err) {
    {
        std::lock_guard<std::mutex> lk(r->mu);
        r->failed = failed;
        if (failed) r->error = err;
        r->done = true;
    }
    r->cv.notify_all();
}

struct pending_state {
    llama_token tok = 0;
    bool has = false;
    // Tokens whose KV cache is currently resident for this seq id (prompt prefix
    // reuse — mirrors llama-server's prompt cache). Cleared when the slot is reused
    // or the seq memory is wiped.
    std::vector<llama_token> cached_prefix;
};

static void worker_loop(ner_pool * p) {
    llama_sampler * smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    llama_batch_ext * batch = llama_batch_ext_init(p->ctx);
    std::vector<pending_state> pending((size_t)p->n_parallel);

    while (true) {
        // 1. Admit queued requests into free slots.
        {
            std::unique_lock<std::mutex> lk(p->mu);
            if (!any_active(p) && p->queue.empty() && !p->stop) {
                p->work_cv.wait(lk, [&] { return p->stop || !p->queue.empty(); });
            }
            if (p->stop && p->queue.empty() && !any_active(p)) break;
            for (int seq = 0; seq < p->n_parallel; ++seq) {
                if (p->active[(size_t)seq] == nullptr && !p->queue.empty()) {
                    auto r = p->queue.front();
                    p->queue.pop_front();
                    r->seq = seq;
                    p->active[(size_t)seq] = r;
                    auto & pend = pending[(size_t)seq];
                    // Prompt-prefix reuse: keep the longest common prefix of this request's
                    // prompt tokens with the KV cache already resident for this slot, drop the
                    // rest and start prefilling from there.
                    size_t common = 0;
                    size_t maxc = std::min(pend.cached_prefix.size(), r->toks.size());
                    while (common < maxc && pend.cached_prefix[common] == r->toks[common]) common++;
                    // Never reuse the full prompt (we need logits for the last prompt token).
                    if (common >= r->toks.size()) common = r->toks.size() - 1;
                    if (common > 0) {
                        llama_memory_seq_rm(llama_get_memory(p->ctx), (llama_seq_id)seq, (llama_pos)common, -1);
                        r->n_prefilled = (int)common;
                        pend.cached_prefix.resize(common);
                    } else {
                        llama_memory_seq_rm(llama_get_memory(p->ctx), (llama_seq_id)seq, -1, -1);
                        pend.cached_prefix.clear();
                    }
                }
            }
        }

        // 2. Build the step batch.
        struct DecodeStep { int seq; int batch_idx; bool is_prefill_last; bool is_decode; };
        std::vector<DecodeStep> samples;
        llama_batch_ext_clear(batch);
        int budget = p->n_batch;
        bool any = false;

        for (int seq = 0; seq < p->n_parallel; ++seq) {
            auto & req = p->active[(size_t)seq];
            if (!req) continue;
            auto & pend = pending[(size_t)seq];

            if (pend.has) {
                // Decode the sampled token (position = n_prefilled = prompt length + generated so far).
                int idx = llama_batch_ext_add_token(batch, (llama_seq_id)seq, pend.tok);
                if (idx < 0) break;
                // token sampled at n_decoded-1 becomes position prompt_len + (n_decoded-1)
                llama_pos pos = (llama_pos)(req->n_prefilled + req->n_decoded - 1);
                llama_batch_ext_set_pos(batch, idx, &pos);
                llama_batch_ext_set_output_logits(batch, idx, true);
                samples.push_back({seq, idx, false, true});
                pend.has = false;
                any = true;
                budget -= 1;
            } else if (req->n_prefilled < (int)req->toks.size()) {
                int remaining = (int)req->toks.size() - req->n_prefilled;
                int chunk = std::min(remaining, budget);
                if (chunk <= 0) continue;
                int lastIdx = -1;
                for (int k = 0; k < chunk; ++k) {
                    int idx = llama_batch_ext_add_token(batch, (llama_seq_id)seq,
                                                        req->toks[(size_t)(req->n_prefilled + k)]);
                    if (idx < 0) { chunk = k; break; }
                    llama_pos pos = (llama_pos)(req->n_prefilled + k);
                    llama_batch_ext_set_pos(batch, idx, &pos);
                    lastIdx = idx;
                }
                if (chunk <= 0) continue;
                req->n_prefilled += chunk;
                budget -= chunk;
                any = true;
                if (req->n_prefilled >= (int)req->toks.size()) {
                    llama_batch_ext_set_output_logits(batch, lastIdx, true);
                    samples.push_back({seq, lastIdx, true, false});
                }
            }
        }
        if (!any) {
            // No request needs a step (e.g. just finished) — yield to the scheduler.
            std::unique_lock<std::mutex> lk(p->mu);
            p->work_cv.wait_for(lk, std::chrono::milliseconds(2),
                                [&] { return p->stop || !p->queue.empty(); });
            continue;
        }

        // 3. Decode.
        auto t0 = std::chrono::steady_clock::now();
        int rc = llama_process(p->ctx, LLAMA_PROCESS_TYPE_DECODE, batch);
        auto t1 = std::chrono::steady_clock::now();
        double step_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
        if (rc != 0) {
            // Fail all active requests; clear their seq KV and pending state.
            for (int seq = 0; seq < p->n_parallel; ++seq) {
                auto & req = p->active[(size_t)seq];
                if (req) {
                    finish_request(req, true, "decode failed");
                    p->active[(size_t)seq] = nullptr;
                    pending[(size_t)seq].has = false;
                    pending[(size_t)seq].cached_prefix.clear();
                    llama_memory_seq_rm(llama_get_memory(p->ctx), (llama_seq_id)seq, -1, -1);
                }
            }
            continue;
        }

        // 4. Sample for each sequence that produced logits this step.
        for (auto & st : samples) {
            auto & req = p->active[(size_t)st.seq];
            if (!req) continue;
            if (st.is_decode) req->decode_ms += step_ms;
            else req->prefill_ms += step_ms;

            llama_token tok = llama_sampler_sample(smpl, p->ctx, st.batch_idx);
            if (llama_vocab_is_eog(p->vocab, tok)) {
                // Keep prompt KV for prefix reuse on the next request in this slot.
                pending[(size_t)st.seq].cached_prefix = req->toks;
                finish_request(req, false, "");
                p->active[(size_t)st.seq] = nullptr;
                pending[(size_t)st.seq].has = false;
                continue;
            }
            char buf[256];
            int n = llama_token_to_piece(p->vocab, tok, buf, sizeof(buf), 0, true);
            if (n > 0) req->output.append(buf, (size_t)n);
            req->n_decoded += 1;
            if (req->n_decoded >= req->max_tokens) {
                pending[(size_t)st.seq].cached_prefix = req->toks;
                finish_request(req, false, "");
                p->active[(size_t)st.seq] = nullptr;
                pending[(size_t)st.seq].has = false;
                continue;
            }
            pending[(size_t)st.seq].tok = tok;
            pending[(size_t)st.seq].has = true;
        }
    }
    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);
}

extern "C" {

ner_pool * ner_pool_create(const char * model_path, int n_ctx, int n_threads, int n_parallel,
                           char * err, int err_len) {
    if (!model_path) { set_err(err, err_len, "null model path"); return nullptr; }
    {
        std::lock_guard<std::mutex> lk(g_backend_mu);
        if (!g_backend_inited) { llama_backend_init(); g_backend_inited = true; }
    }
    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 99;
    llama_model * model = llama_model_load_from_file(model_path, mparams);
    if (!model) { set_err(err, err_len, std::string("failed to load model: ") + model_path); return nullptr; }
    const llama_vocab * vocab = llama_model_get_vocab(model);

    int n = n_parallel < 1 ? 1 : n_parallel;
    int ctx_size = n_ctx > 0 ? n_ctx : 4096;
    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = ctx_size;
    cparams.n_seq_max = (uint32_t)n;
    cparams.n_batch = 2048;
    // Chunk prompt prefill without reducing the per-sequence token budget.
    // A 2048-token physical batch reserves >1 GiB of Metal scratch space.
    cparams.n_ubatch = 256;
    cparams.n_threads = n_threads > 0 ? n_threads : 6;
    cparams.n_threads_batch = cparams.n_threads;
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
    auto * p = new ner_pool();
    p->model = model;
    p->vocab = const_cast<llama_vocab *>(vocab);
    p->ctx = ctx;
    p->n_parallel = n;
    p->n_ctx = ctx_size;
    p->n_threads = cparams.n_threads;
    p->active.assign((size_t)n, nullptr);
    p->worker = std::thread(worker_loop, p);
    return p;
}

void ner_pool_destroy(ner_pool * p) {
    if (!p) return;
    {
        std::lock_guard<std::mutex> lk(p->mu);
        p->stop = true;
    }
    p->work_cv.notify_all();
    if (p->worker.joinable()) p->worker.join();
    if (p->ctx) llama_free(p->ctx);
    if (p->model) llama_model_free(p->model);
    delete p;
}

char * ner_pool_apply_chat_template(ner_pool * p, const char * user_prompt, char * err, int err_len) {
    if (!p || !user_prompt) { set_err(err, err_len, "null pool"); return nullptr; }
    std::string out = apply_template(p, user_prompt);
    if (out.empty()) { set_err(err, err_len, "llama_chat_apply_template failed"); return nullptr; }
    char * res = (char *)std::malloc(out.size() + 1);
    if (!res) return nullptr;
    std::memcpy(res, out.data(), out.size());
    res[out.size()] = '\0';
    return res;
}

char * ner_pool_generate(ner_pool * p, const char * prompt, int max_tokens,
                         char * err, int err_len,
                         double * prefill_ms, double * decode_ms,
                         int32_t * prompt_tokens, int32_t * gen_tokens) {
    if (!p || !prompt) { set_err(err, err_len, "null pool"); return nullptr; }
    std::string chat = apply_template(p, prompt);
    if (chat.empty()) { set_err(err, err_len, "chat template failed"); return nullptr; }
    int32_t n_prompt = -llama_tokenize(p->vocab, chat.c_str(), chat.size(), nullptr, 0, true, true);
    if (n_prompt <= 0) { set_err(err, err_len, "tokenize failed"); return nullptr; }
    // n_ctx is the TOTAL context shared across n_seq_max sequences (llama-server -c N -np K
    // semantics: per-seq budget = N/K). Enforce the per-sequence budget here so a long page
    // cannot starve/overflow the other sequences in the same context.
    int32_t per_seq_ctx = p->n_ctx / (p->n_parallel > 0 ? p->n_parallel : 1);
    if (per_seq_ctx < 256) per_seq_ctx = p->n_ctx;
    if (n_prompt + max_tokens > per_seq_ctx) {
        set_err(err, err_len, "prompt+max_tokens exceeds per-sequence context");
        return nullptr;
    }
    auto req = std::make_shared<ner_request>();
    req->prompt_text = std::move(chat);
    req->toks.resize((size_t)n_prompt);
    if (llama_tokenize(p->vocab, req->prompt_text.c_str(), req->prompt_text.size(),
                       req->toks.data(), req->toks.size(), true, true) < 0) {
        set_err(err, err_len, "tokenize fill failed");
        return nullptr;
    }
    req->n_prompt = n_prompt;
    req->max_tokens = max_tokens;
    {
        std::lock_guard<std::mutex> lk(p->mu);
        p->queue.push_back(req);
    }
    p->work_cv.notify_all();
    {
        std::unique_lock<std::mutex> lk(req->mu);
        req->cv.wait(lk, [&] { return req->done; });
    }
    if (req->failed) {
        set_err(err, err_len, req->error);
        return nullptr;
    }
    if (prefill_ms) *prefill_ms = req->prefill_ms;
    if (decode_ms) *decode_ms = req->decode_ms;
    if (prompt_tokens) *prompt_tokens = req->n_prompt;
    if (gen_tokens) *gen_tokens = req->n_decoded;
    char * res = (char *)std::malloc(req->output.size() + 1);
    if (!res) return nullptr;
    std::memcpy(res, req->output.data(), req->output.size());
    res[req->output.size()] = '\0';
    return res;
}

void ner_free_string(char * s) { std::free(s); }

}  // extern "C"
