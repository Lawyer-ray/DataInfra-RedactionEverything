// SPIKE 3: in-process HaS 4.0 0.6B NER via llama.cpp C API (static link, no HTTP).
//
// Prompt construction mirrors backend/app/services/has_client.py HaSClient.ner():
//   temperature 0.0 (greedy), top_p 0.6 (irrelevant under greedy), max_tokens 1271
//   for the 11 default types on text_contract.txt.
// Chat template: model's own GGUF template via llama_chat_apply_template (detects
// chatml) followed by the `<think>\n\n</think>\n\n` block that llama-server's
// Jinja template emits for `--reasoning off` (enable_thinking=false).

#include "llama.h"

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include <unistd.h>

static std::string read_file(const std::string & path) {
    std::ifstream f(path, std::ios::binary);
    if (!f) {
        fprintf(stderr, "error: cannot open %s\n", path.c_str());
        exit(2);
    }
    std::ostringstream ss;
    ss << f.rdbuf();
    return ss.str();
}

static std::string json_escape(const std::string & s) {
    std::string out;
    out.reserve(s.size() + 16);
    for (unsigned char c : s) {
        switch (c) {
            case '"':  out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n";  break;
            case '\r': out += "\\r";  break;
            case '\t': out += "\\t";  break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out += static_cast<char>(c);
                }
        }
    }
    return out;
}

struct Options {
    std::string model;
    std::string text_file;
    std::string types = "PERSON,ID_CARD,PASSPORT,PHONE,EMAIL,ADDRESS,BANK_CARD,AMOUNT,INSTITUTION_NAME,CREDIT_CODE,DATE";
    std::string dump_prompt;
    std::string metrics_file;
    std::string out_file;
    std::string pid_file;
    int max_tokens = 1271;
    int n_ctx = 8192;
    int n_batch = 2048;
    int n_threads = 6;
    int n_threads_batch = 6;
    int ngl = 99;
    int hold_sec = 0;
    bool kv_q8 = true;
    bool flash_attn = true;
};

static void usage(const char * argv0) {
    fprintf(stderr,
        "usage: %s --model PATH --text-file PATH [--types A,B,...] [--max-tokens N]\n"
        "          [--n-ctx N] [--n-threads N] [--ngl N] [--kv-f16] [--hold-sec N]\n"
        "          [--dump-prompt PATH] [--metrics PATH] [--out PATH] [--pid-file PATH]\n",
        argv0);
}

static bool parse_args(int argc, char ** argv, Options & o) {
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        auto need = [&](const char * name) -> const char * {
            if (i + 1 >= argc) {
                fprintf(stderr, "error: %s needs a value\n", name);
                exit(2);
            }
            return argv[++i];
        };
        if (a == "--model") o.model = need("--model");
        else if (a == "--text-file") o.text_file = need("--text-file");
        else if (a == "--types") o.types = need("--types");
        else if (a == "--max-tokens") o.max_tokens = atoi(need("--max-tokens"));
        else if (a == "--n-ctx") o.n_ctx = atoi(need("--n-ctx"));
        else if (a == "--n-batch") o.n_batch = atoi(need("--n-batch"));
        else if (a == "--n-threads") o.n_threads = atoi(need("--n-threads"));
        else if (a == "--n-threads-batch") o.n_threads_batch = atoi(need("--n-threads-batch"));
        else if (a == "--ngl") o.ngl = atoi(need("--ngl"));
        else if (a == "--hold-sec") o.hold_sec = atoi(need("--hold-sec"));
        else if (a == "--kv-f16") o.kv_q8 = false;
        else if (a == "--no-flash-attn") o.flash_attn = false;
        else if (a == "--dump-prompt") o.dump_prompt = need("--dump-prompt");
        else if (a == "--metrics") o.metrics_file = need("--metrics");
        else if (a == "--out") o.out_file = need("--out");
        else if (a == "--pid-file") o.pid_file = need("--pid-file");
        else if (a == "-h" || a == "--help") { usage(argv[0]); exit(0); }
        else {
            fprintf(stderr, "error: unknown arg %s\n", a.c_str());
            usage(argv[0]);
            return false;
        }
    }
    if (o.model.empty() || o.text_file.empty()) {
        usage(argv[0]);
        return false;
    }
    return true;
}

// Mirrors HasClient.ner() prompt (no type_guidance) byte-for-byte.
static std::string build_ner_prompt(const std::string & text, const std::vector<std::string> & types) {
    std::string types_str = "[";
    for (size_t i = 0; i < types.size(); ++i) {
        if (i) types_str += ",";
        types_str += "\"" + types[i] + "\"";
    }
    types_str += "]";
    std::string p;
    p += "Recognize the following entity types in the text.\n";
    p += "Specified types:" + types_str + "\n\n";
    p += "Return strict JSON only. Include only entity types that have matches in the text.\n";
    p += "Never output empty arrays. Do not return requested types with no matches. Do not explain.\n";
    p += "If nothing matches, return {}.\n";
    p += "<text>" + text + "</text>";
    return p;
}

int main(int argc, char ** argv) {
    Options opt;
    if (!parse_args(argc, argv, opt)) return 2;

    std::vector<std::string> types;
    {
        std::stringstream ss(opt.types);
        std::string item;
        while (std::getline(ss, item, ',')) {
            if (!item.empty()) types.push_back(item);
        }
    }

    const std::string text = read_file(opt.text_file);
    const std::string user_prompt = build_ner_prompt(text, types);

    const auto t_proc_start = std::chrono::steady_clock::now();
    llama_backend_init();
    const auto t_backend1 = std::chrono::steady_clock::now();
    const double backend_init_ms = std::chrono::duration<double, std::milli>(t_backend1 - t_proc_start).count();

    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = opt.ngl;

    const auto t_load0 = std::chrono::steady_clock::now();
    llama_model * model = llama_model_load_from_file(opt.model.c_str(), mparams);
    const auto t_load1 = std::chrono::steady_clock::now();
    if (!model) {
        fprintf(stderr, "error: failed to load model %s\n", opt.model.c_str());
        return 1;
    }
    const double load_ms = std::chrono::duration<double, std::milli>(t_load1 - t_load0).count();

    const llama_vocab * vocab = llama_model_get_vocab(model);

    // Chat template: model's own template (detected as chatml by llama.cpp),
    // then the `--reasoning off` generation-prompt suffix emitted by the Jinja
    // template when enable_thinking=false.
    const char * tmpl = llama_model_chat_template(model, nullptr);
    llama_chat_message msg{"user", user_prompt.c_str()};
    std::string chat_buf;
    {
        int32_t cap = (int32_t)(user_prompt.size() * 2 + 1024);
        chat_buf.resize(cap);
        int32_t n = llama_chat_apply_template(tmpl, &msg, 1, true, chat_buf.data(), cap);
        if (n < 0) {
            fprintf(stderr, "error: llama_chat_apply_template failed: %d\n", n);
            return 1;
        }
        chat_buf.resize(n);
        chat_buf += "<think>\n\n</think>\n\n";
    }

    if (!opt.dump_prompt.empty()) {
        std::ofstream f(opt.dump_prompt, std::ios::binary);
        f << chat_buf;
    }

    // Tokenize (add_special=true to mirror server tokenization).
    int32_t n_prompt = -llama_tokenize(vocab, chat_buf.c_str(), chat_buf.size(), nullptr, 0, true, true);
    if (n_prompt <= 0) {
        fprintf(stderr, "error: tokenize failed (%d)\n", n_prompt);
        return 1;
    }
    std::vector<llama_token> prompt_tokens(n_prompt);
    if (llama_tokenize(vocab, chat_buf.c_str(), chat_buf.size(), prompt_tokens.data(), prompt_tokens.size(), true, true) < 0) {
        fprintf(stderr, "error: tokenize fill failed\n");
        return 1;
    }

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = opt.n_ctx;
    cparams.n_batch = opt.n_batch;
    cparams.n_ubatch = opt.n_batch;
    cparams.n_threads = opt.n_threads;
    cparams.n_threads_batch = opt.n_threads_batch;
    cparams.no_perf = false;
    cparams.flash_attn_type = opt.flash_attn ? LLAMA_FLASH_ATTN_TYPE_ENABLED : LLAMA_FLASH_ATTN_TYPE_DISABLED;
    if (opt.kv_q8) {
        cparams.type_k = GGML_TYPE_Q8_0;
        cparams.type_v = GGML_TYPE_Q8_0;
    }

    const auto t_ctx0 = std::chrono::steady_clock::now();
    llama_context * ctx = llama_init_from_model(model, cparams);
    const auto t_ctx1 = std::chrono::steady_clock::now();
    if (!ctx) {
        fprintf(stderr, "error: failed to create context\n");
        return 1;
    }
    const double ctx_ms = std::chrono::duration<double, std::milli>(t_ctx1 - t_ctx0).count();

    llama_sampler * smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());

    llama_batch_ext * batch = llama_batch_ext_init(ctx);
    auto set_batch = [&](const llama_token * toks, int32_t n, llama_pos pos_0) {
        llama_batch_ext_clear(batch);
        for (int32_t i = 0; i < n; ++i) {
            int32_t idx = llama_batch_ext_add_token(batch, 0, toks[i]);
            llama_pos pos = pos_0 + i;
            llama_batch_ext_set_pos(batch, idx, &pos);
        }
        llama_batch_ext_set_output_logits(batch, n - 1, true);
    };

    set_batch(prompt_tokens.data(), n_prompt, 0);

    const auto t_gen0 = std::chrono::steady_clock::now();
    if (llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
        fprintf(stderr, "error: prompt decode failed\n");
        return 1;
    }
    const auto t_gen1 = std::chrono::steady_clock::now();
    const double prefill_ms = std::chrono::duration<double, std::milli>(t_gen1 - t_gen0).count();

    std::string output;
    int n_decoded = 0;
    bool hit_eog = false;
    bool hit_length = false;
    double decode_ms = 0.0;

    for (int n_pos = n_prompt; n_pos < opt.n_ctx; ++n_pos) {
        if (n_decoded >= opt.max_tokens) {
            hit_length = true;
            break;
        }
        llama_token tok = llama_sampler_sample(smpl, ctx, -1);
        if (llama_vocab_is_eog(vocab, tok)) {
            hit_eog = true;
            break;
        }
        char buf[256];
        int n = llama_token_to_piece(vocab, tok, buf, sizeof(buf), 0, true);
        if (n < 0) {
            fprintf(stderr, "error: token_to_piece failed\n");
            break;
        }
        output.append(buf, n);
        n_decoded += 1;
        if (n_decoded >= opt.max_tokens) {
            hit_length = true;
            break;
        }
        if (n_pos + 1 >= opt.n_ctx) break;

        set_batch(&tok, 1, n_pos);
        const auto td0 = std::chrono::steady_clock::now();
        if (llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
            fprintf(stderr, "error: decode failed at %d\n", n_decoded);
            break;
        }
        const auto td1 = std::chrono::steady_clock::now();
        decode_ms += std::chrono::duration<double, std::milli>(td1 - td0).count();
    }
    const auto t_gen_end = std::chrono::steady_clock::now();
    const double gen_wall_ms = std::chrono::duration<double, std::milli>(t_gen_end - t_gen0).count();
    const double total_ms = std::chrono::duration<double, std::milli>(t_gen_end - t_proc_start).count();

    const llama_perf_context_data perf = llama_perf_context(ctx);
    const char * finish = hit_eog ? "eog" : (hit_length ? "length" : "ctx");

    if (!opt.out_file.empty()) {
        std::ofstream f(opt.out_file, std::ios::binary);
        f << output;
    }

    fprintf(stderr,
        "backend_init_ms=%.1f load_ms=%.1f ctx_ms=%.1f prompt_tokens=%d prefill_ms=%.1f decode_ms=%.1f "
        "gen_tokens=%d prefill_tps=%.1f gen_tps=%.1f gen_wall_ms=%.1f total_ms=%.1f finish=%s\n",
        backend_init_ms, load_ms, ctx_ms, n_prompt, prefill_ms, decode_ms, n_decoded,
        prefill_ms > 0 ? n_prompt / (prefill_ms / 1000.0) : 0.0,
        decode_ms > 0 ? (n_decoded - 1) / (decode_ms / 1000.0) : 0.0,
        gen_wall_ms, total_ms, finish);

    if (!opt.metrics_file.empty()) {
        std::ofstream f(opt.metrics_file);
        f << "{\n";
        f << "  \"llama_version\": \"" << json_escape(llama_version()) << "\",\n";
        f << "  \"model\": \"" << json_escape(opt.model) << "\",\n";
        f << "  \"n_ctx\": " << opt.n_ctx << ",\n";
        f << "  \"n_threads\": " << opt.n_threads << ",\n";
        f << "  \"n_threads_batch\": " << opt.n_threads_batch << ",\n";
        f << "  \"n_gpu_layers\": " << opt.ngl << ",\n";
        f << "  \"kv_type\": \"" << (opt.kv_q8 ? "q8_0" : "f16") << "\",\n";
        f << "  \"flash_attn\": " << (opt.flash_attn ? "true" : "false") << ",\n";
        f << "  \"types\": \"" << json_escape(opt.types) << "\",\n";
        f << "  \"prompt_chars\": " << chat_buf.size() << ",\n";
        f << "  \"prompt_tokens\": " << n_prompt << ",\n";
        f << "  \"max_tokens\": " << opt.max_tokens << ",\n";
        f << "  \"generated_tokens\": " << n_decoded << ",\n";
        f << "  \"finish_reason\": \"" << finish << "\",\n";
        f << "  \"backend_init_ms\": " << backend_init_ms << ",\n";
        f << "  \"load_ms\": " << load_ms << ",\n";
        f << "  \"ctx_ms\": " << ctx_ms << ",\n";
        f << "  \"prefill_ms\": " << prefill_ms << ",\n";
        f << "  \"decode_ms\": " << decode_ms << ",\n";
        f << "  \"gen_wall_ms\": " << gen_wall_ms << ",\n";
        f << "  \"total_ms\": " << total_ms << ",\n";
        f << "  \"prefill_tps\": " << (perf.t_p_eval_ms > 0 ? perf.n_p_eval / (perf.t_p_eval_ms / 1000.0) : 0.0) << ",\n";
        f << "  \"gen_tps\": " << (perf.t_eval_ms > 0 ? perf.n_eval / (perf.t_eval_ms / 1000.0) : 0.0) << ",\n";
        f << "  \"perf\": {\"n_p_eval\": " << perf.n_p_eval << ", \"n_eval\": " << perf.n_eval
          << ", \"t_p_eval_ms\": " << perf.t_p_eval_ms << ", \"t_eval_ms\": " << perf.t_eval_ms << "},\n";
        f << "  \"output\": \"" << json_escape(output) << "\"\n";
        f << "}\n";
    }

    if (!opt.pid_file.empty()) {
        std::ofstream f(opt.pid_file);
        f << getpid() << "\n";
    }
    if (opt.hold_sec > 0) {
        std::this_thread::sleep_for(std::chrono::seconds(opt.hold_sec));
    }

    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();

    // Raw output on stdout for piping.
    fwrite(output.data(), 1, output.size(), stdout);
    return 0;
}
