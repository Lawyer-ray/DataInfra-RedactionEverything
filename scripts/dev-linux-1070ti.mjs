#!/usr/bin/env node
/**
 * Ubuntu Linux + NVIDIA GTX 1070 Ti (8GB Pascal, sm_61) native launcher.
 * Invoked automatically by `scripts/dev.mjs` when `process.platform === 'linux'`.
 *
 * Services:
 *  - 8080: llama-server (CUDA, all layers offloaded) serving the HaS_4.0_0.6B GGUF
 *  - 8082: PaddleOCR PP-StructureV3 (.venv-ocr, CUDA via the cu126 wheel index)
 *  - 8090: LocateAnything-3B visual features (.venv-vision, HF backend + bnb 4bit)
 *  - 8000: FastAPI Backend (.venv)
 *  - 3000: Vite Frontend
 *
 * Setup guide: docs/LINUX_1070TI.md; profile template: .env.1070ti.example.
 */
import { spawn, spawnSync } from 'node:child_process';
import { createWriteStream, existsSync, mkdirSync, readFileSync } from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const USAGE = `用法: node scripts/dev-linux-1070ti.mjs [选项]

Ubuntu + NVIDIA GTX 1070 Ti (8GB) 原生五服务启动器（platform === 'linux' 时由 scripts/dev.mjs 自动分派）:
  8080  llama-server（HaS Text NER，CUDA 全层 offload）
  8082  OCR 服务（.venv-ocr，PaddleOCR PP-StructureV3）
  8090  LocateAnything 视觉特征（.venv-vision，HF + bnb 4bit）
  8000  FastAPI 后端（.venv）
  3000  Vite 前端

选项:
  --skip-vision   不启动 8090 视觉服务（等价于 LOCATE_ANYTHING_ENABLED=0）
  --no-frontend   不启动 3000 前端
  -h, --help      打印本用法并退出

配置: 读取 <repo>/.env（优先）与 <repo>/backend/.env，模板见 .env.1070ti.example。
日志: logs/<service>.log；停止: npm run stop:1070ti。`;

const KNOWN_FLAGS = new Set(['--skip-vision', '--no-frontend', '-h', '--help']);
const argv = process.argv.slice(2);
if (argv.includes('-h') || argv.includes('--help')) {
  console.log(USAGE);
  process.exit(0);
}
const unknownFlags = argv.filter((arg) => !KNOWN_FLAGS.has(arg));
if (unknownFlags.length > 0) {
  console.error(`[dev-linux-1070ti] unknown argument(s): ${unknownFlags.join(' ')}\n`);
  console.error(USAGE);
  process.exit(2);
}
if (process.platform !== 'linux') {
  console.error(`[dev-linux-1070ti] this profile only runs on Linux (current platform: ${process.platform})`);
  process.exit(1);
}

const skipVision = argv.includes('--skip-vision');
const noFrontend = argv.includes('--no-frontend');

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const backendDir = path.join(repoRoot, 'backend');
const frontendDir = path.join(repoRoot, 'frontend');
const logsDir = path.join(repoRoot, 'logs');
mkdirSync(logsDir, { recursive: true });

function parseEnv(filePath) {
  if (!existsSync(filePath)) return {};
  const values = {};
  for (const raw of readFileSync(filePath, 'utf8').split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const match = line.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/);
    if (!match) continue;
    let value = match[2].trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    values[match[1]] = value;
  }
  return values;
}

const fileEnv = {
  ...parseEnv(path.join(backendDir, '.env')),
  ...parseEnv(path.join(repoRoot, '.env')),
};

// Defaults are the 8GB single-GPU profile from .env.1070ti.example. Every
// value here is overridable from .env; launcher-only keys (BACKEND_VENV,
// OCR_VENV, VISION_VENV, LLAMA_SERVER_BIN, HAS_LLAMA_*) are never read by the
// backend app.
const env = {
  ...process.env,
  ...fileEnv,
  PYTHONUNBUFFERED: '1',
  NO_PROXY: fileEnv.NO_PROXY || '127.0.0.1,localhost',
  no_proxy: fileEnv.NO_PROXY || '127.0.0.1,localhost',
  // HaS Text NER (8080)
  HAS_TEXT_RUNTIME: fileEnv.HAS_TEXT_RUNTIME || 'llamacpp',
  HAS_LLAMACPP_BASE_URL: fileEnv.HAS_LLAMACPP_BASE_URL || 'http://127.0.0.1:8080/v1',
  HAS_TEXT_VLLM_BASE_URL: fileEnv.HAS_TEXT_VLLM_BASE_URL || 'http://127.0.0.1:8080/v1',
  HAS_TEXT_MODEL_NAME: fileEnv.HAS_TEXT_MODEL_NAME || 'HaS_Text_0209_0.6B',
  HAS_MODEL_PATH: fileEnv.HAS_MODEL_PATH || './models/has/has_4.0_0.6B.gguf',
  HAS_TEXT_DEVICE: fileEnv.HAS_TEXT_DEVICE || 'cuda',
  HAS_TEXT_GPU_PROVIDER: fileEnv.HAS_TEXT_GPU_PROVIDER || 'cuda',
  HAS_TEXT_N_GPU_LAYERS: fileEnv.HAS_TEXT_N_GPU_LAYERS || '-1',
  HAS_LLAMA_CTX_SIZE: fileEnv.HAS_LLAMA_CTX_SIZE || '8192',
  HAS_LLAMA_PARALLEL_SLOTS: fileEnv.HAS_LLAMA_PARALLEL_SLOTS || '2',
  HAS_LLAMA_KV_CACHE_TYPE: fileEnv.HAS_LLAMA_KV_CACHE_TYPE || 'q8_0',
  HAS_LLAMA_THREADS: fileEnv.HAS_LLAMA_THREADS || '',
  // OCR service (8082)
  OCR_PORT: fileEnv.OCR_PORT || '8082',
  OCR_BASE_URL: fileEnv.OCR_BASE_URL || 'http://127.0.0.1:8082',
  PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK: fileEnv.PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK || 'True',
  OCR_ALLOW_CPU: fileEnv.OCR_ALLOW_CPU || '0',
  OCR_REQUIRE_GPU: fileEnv.OCR_REQUIRE_GPU || 'true',
  OCR_VL_ENABLED: fileEnv.OCR_VL_ENABLED || '0',
  OCR_STRUCTURE_ENABLED: fileEnv.OCR_STRUCTURE_ENABLED || '1',
  OCR_STRUCTURE_PRIMARY: fileEnv.OCR_STRUCTURE_PRIMARY || '1',
  OCR_STRUCTURE_WARMUP: fileEnv.OCR_STRUCTURE_WARMUP || '1',
  OCR_MAX_IMAGE_SIDE: fileEnv.OCR_MAX_IMAGE_SIDE || '2048',
  // Visual features (8090)
  LOCATE_ANYTHING_ENABLED: fileEnv.LOCATE_ANYTHING_ENABLED || '1',
  LOCATE_ANYTHING_PORT: fileEnv.LOCATE_ANYTHING_PORT || '8090',
  LOCATE_ANYTHING_MODEL: fileEnv.LOCATE_ANYTHING_MODEL || './models/locateanything/LocateAnything-3B-HF',
  LOCATE_ANYTHING_BACKEND: fileEnv.LOCATE_ANYTHING_BACKEND || 'hf',
  LOCATE_ANYTHING_DEVICE: fileEnv.LOCATE_ANYTHING_DEVICE || 'cuda',
  LOCATE_ANYTHING_DTYPE: fileEnv.LOCATE_ANYTHING_DTYPE || 'float16',
  LOCATE_ANYTHING_LOAD_IN_4BIT: fileEnv.LOCATE_ANYTHING_LOAD_IN_4BIT || '1',
  LOCATE_ANYTHING_4BIT_QUANT_TYPE: fileEnv.LOCATE_ANYTHING_4BIT_QUANT_TYPE || 'nf4',
  LOCATE_ANYTHING_MAX_IMAGE_SIDE: fileEnv.LOCATE_ANYTHING_MAX_IMAGE_SIDE || '1024',
  LOCATE_ANYTHING_MAX_NEW_TOKENS: fileEnv.LOCATE_ANYTHING_MAX_NEW_TOKENS || '2048',
  LOCATE_ANYTHING_GENERATION_MODE: fileEnv.LOCATE_ANYTHING_GENERATION_MODE || 'hybrid',
  LOCATE_ANYTHING_FAST_FIRST: fileEnv.LOCATE_ANYTHING_FAST_FIRST || '1',
  VISUAL_FEATURES_BASE_URL: fileEnv.VISUAL_FEATURES_BASE_URL || 'http://127.0.0.1:8090',
  VISUAL_FEATURES_MODEL_NAME: fileEnv.VISUAL_FEATURES_MODEL_NAME || 'LocateAnything-3B',
  VISUAL_FEATURES_SIGNATURE_MAX_IMAGE_SIDE: fileEnv.VISUAL_FEATURES_SIGNATURE_MAX_IMAGE_SIDE || '1024',
  // 8GB single-GPU concurrency: one request at a time, serialized model use.
  JOB_CONCURRENCY: fileEnv.JOB_CONCURRENCY || '1',
  BATCH_RECOGNITION_PAGE_CONCURRENCY: fileEnv.BATCH_RECOGNITION_PAGE_CONCURRENCY || '1',
  BATCH_VISUAL_MERGE_PAGE_CONCURRENCY: fileEnv.BATCH_VISUAL_MERGE_PAGE_CONCURRENCY || '1',
  HAS_NER_MAX_PARALLEL_REQUESTS: fileEnv.HAS_NER_MAX_PARALLEL_REQUESTS || '1',
  HAS_NER_GLOBAL_MAX_INFLIGHT: fileEnv.HAS_NER_GLOBAL_MAX_INFLIGHT || '1',
  VISUAL_FEATURES_CONCURRENCY: fileEnv.VISUAL_FEATURES_CONCURRENCY || '1',
  VISION_DUAL_PIPELINE_PARALLEL: fileEnv.VISION_DUAL_PIPELINE_PARALLEL || 'false',
  SERIALIZE_SHARED_GPU_MODELS: fileEnv.SERIALIZE_SHARED_GPU_MODELS || 'true',
  // CORS
  CORS_ORIGINS: fileEnv.CORS_ORIGINS || '["http://localhost:3000","http://127.0.0.1:3000"]',
};

const backendPython = path.resolve(repoRoot, env.BACKEND_VENV || '.venv', 'bin', 'python');
const ocrPython = path.resolve(repoRoot, env.OCR_VENV || '.venv-ocr', 'bin', 'python');
const visionPython = path.resolve(repoRoot, env.VISION_VENV || '.venv-vision', 'bin', 'python');
const locatePort = Number(env.LOCATE_ANYTHING_PORT || '8090');
const visionEnabled = !skipVision && env.LOCATE_ANYTHING_ENABLED !== '0';

const LLAMA_READY_TIMEOUT_MS = 10 * 60 * 1000;
// First OCR run downloads / loads PP-StructureV3 weights.
const OCR_READY_TIMEOUT_MS = 15 * 60 * 1000;
// 3B model load (HF + bnb 4bit quantization) on Pascal is slow but one-shot.
const VISION_READY_TIMEOUT_MS = 30 * 60 * 1000;
const BACKEND_READY_TIMEOUT_MS = 5 * 60 * 1000;
const FRONTEND_READY_TIMEOUT_MS = 2 * 60 * 1000;

function resolveBackendPath(rawPath, fallbackRelative) {
  const value = (rawPath || fallbackRelative).trim();
  if (path.isAbsolute(value)) return value;
  const fromBackend = path.resolve(backendDir, value);
  if (existsSync(fromBackend)) return fromBackend;
  return path.resolve(repoRoot, value);
}

function whichBinary(binaryName) {
  const which = spawnSync('which', [binaryName], { encoding: 'utf8' });
  return (which.stdout || '').trim();
}

function findLlamaServer() {
  const configured = (env.LLAMA_SERVER_BIN || '').trim();
  const candidates = [
    configured,
    path.join(os.homedir(), '.cache', 'datainfra-redaction', 'llama.cpp', 'llama-server'),
    path.join(os.homedir(), '.cache', 'datainfra-redaction', 'llama.cpp', 'bin', 'llama-server'),
    path.join(repoRoot, 'tools', 'llama.cpp', 'llama-server'),
    path.join(repoRoot, 'tools', 'llama.cpp', 'bin', 'llama-server'),
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (path.isAbsolute(candidate) && existsSync(candidate)) return candidate;
  }
  for (const name of [configured, 'llama-server']) {
    if (!name || path.isAbsolute(name)) continue;
    const resolved = whichBinary(name);
    if (resolved) return resolved;
  }
  throw new Error(
    'llama-server not found. Build llama.cpp into ~/.cache/datainfra-redaction/llama.cpp/ ' +
      '(see docs/LINUX_1070TI.md) or set LLAMA_SERVER_BIN in .env.',
  );
}

// A locally built llama-server keeps libggml/libllama next to the binary or in a
// sibling lib directory depending on the CMake layout; prepend every existing
// one so the launcher does not need a system-wide install (LD_LIBRARY_PATH,
// not DYLD_LIBRARY_PATH, is the Linux loader variable).
function llamaServerEnv(binPath) {
  const binDir = path.dirname(binPath);
  const extraDirs = [binDir];
  for (const relative of ['lib', 'cudart/lib', 'build/lib', path.join('..', 'lib'), path.join('..', 'cudart', 'lib')]) {
    const dir = path.join(binDir, relative);
    if (existsSync(dir)) extraDirs.push(dir);
  }
  const existing = (env.LD_LIBRARY_PATH || '').split(path.delimiter).filter(Boolean);
  return {
    ...env,
    LD_LIBRARY_PATH: [...extraDirs, ...existing].join(path.delimiter),
  };
}

function defaultLlamaThreads() {
  const cpus = typeof os.availableParallelism === 'function' ? os.availableParallelism() : os.cpus().length;
  return Math.max(1, Math.floor(cpus / 2));
}

const children = [];

function pipe(name, stream, out) {
  let buffer = '';
  stream.on('data', (chunk) => {
    buffer += chunk.toString();
    const lines = buffer.split(/\r?\n/);
    buffer = lines.pop() || '';
    for (const line of lines) {
      const text = `[${name}] ${line}\n`;
      process.stdout.write(text);
      out.write(text);
    }
  });
}

function spawnLogged(name, command, args, options = {}) {
  const out = createWriteStream(path.join(logsDir, `${name}.log`), { flags: 'a' });
  out.write(`\n\n===== ${new Date().toISOString()} ${command} ${args.join(' ')} =====\n`);
  const child = spawn(command, args, {
    cwd: options.cwd || repoRoot,
    env: options.env || env,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  children.push(child);
  // Resolves on exit so waitJson/waitPort fail fast on early crashes instead of
  // polling a dead service until its (multi-minute) timeout.
  child.exited = new Promise((resolve) => {
    child.on('exit', (code, signal) => resolve({ code, signal }));
    child.on('error', () => resolve({ code: null, signal: null }));
  });
  pipe(name, child.stdout, out);
  pipe(name, child.stderr, out);
  child.on('exit', (code, signal) => {
    const message = `[dev-linux-1070ti] ${name} exited code=${code ?? ''} signal=${signal ?? ''}\n`;
    process.stdout.write(message);
    out.write(message);
  });
  child.on('error', (err) => {
    const message = `[dev-linux-1070ti] ${name} failed to start: ${err?.message || err}\n`;
    process.stdout.write(message);
    out.write(message);
  });
  console.log(`[dev-linux-1070ti] started ${name} pid=${child.pid}`);
  return child;
}

function probePort(host, port) {
  return new Promise((resolve) => {
    const socket = net.createConnection({ host, port, timeout: 1000 });
    socket.on('connect', () => {
      socket.destroy();
      resolve(true);
    });
    socket.on('timeout', () => {
      socket.destroy();
      resolve(false);
    });
    socket.on('error', () => resolve(false));
  });
}

async function ensurePortFree(port, label) {
  if (await probePort('127.0.0.1', port)) {
    throw new Error(`Port ${port} (${label}) is already in use. Run "npm run stop:1070ti" first.`);
  }
}

function withLogName(error, logName) {
  error.logName = logName;
  return error;
}

async function waitPort(port, label, timeoutMs = 120000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await probePort('127.0.0.1', port)) return;
    await new Promise((r) => setTimeout(r, 1000));
  }
  throw withLogName(new Error(`${label} did not open port ${port} before timeout`), label);
}

async function waitJson(url, predicate, label, timeoutMs = 240000, child = null) {
  let last = '';
  const poll = async () => {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      try {
        const resp = await fetch(url, { signal: AbortSignal.timeout(5000) });
        if (resp.ok) {
          const body = await resp.json();
          if (!predicate || predicate(body)) return body;
          last = JSON.stringify(body).slice(0, 240);
        } else {
          last = `${resp.status} ${resp.statusText}`;
        }
      } catch (e) {
        last = e?.message || 'request failed';
      }
      await new Promise((r) => setTimeout(r, 1500));
    }
    throw withLogName(new Error(`${label} not ready before timeout; last response: ${last || 'none'}`), label);
  };
  if (!child?.exited) return poll();
  const crashed = child.exited.then(({ code, signal }) => {
    throw withLogName(
      new Error(`${label} exited (code=${code ?? ''} signal=${signal ?? ''}); inspect logs/${label}.log`),
      label,
    );
  });
  crashed.catch(() => {});
  return Promise.race([poll(), crashed]);
}

function printLogTail(name, lineCount = 30) {
  const file = path.join(logsDir, `${name}.log`);
  if (!existsSync(file)) return;
  const lines = readFileSync(file, 'utf8').split(/\r?\n/);
  if (lines[lines.length - 1] === '') lines.pop();
  const tail = lines.slice(-lineCount);
  console.error(`[dev-linux-1070ti] last ${tail.length} lines of logs/${name}.log:`);
  console.error(tail.join('\n'));
}

function checkPrereqs(hasModel, visionModel) {
  const venvs = [
    [
      'backend venv',
      backendPython,
      'uv venv --python 3.11 .venv && uv pip install --python .venv/bin/python -r backend/requirements-ci.txt',
    ],
    ['OCR venv', ocrPython, 'see docs/LINUX_1070TI.md ("一次性准备") for the PaddleCUDA cu126 install'],
  ];
  if (visionEnabled) {
    venvs.push([
      'Vision venv',
      visionPython,
      'see docs/LINUX_1070TI.md ("一次性准备") for torch cu126 + bitsandbytes',
    ]);
  }
  for (const [label, binPath, hint] of venvs) {
    if (!existsSync(binPath)) {
      throw new Error(`Missing ${label} (${binPath}). Create it with:\n  ${hint}`);
    }
  }
  if (!existsSync(hasModel)) {
    throw new Error(
      `Missing HaS GGUF model at ${hasModel}. Download xuanwulab/HaS_4.0_0.6B_GGUF (has_4.0_0.6B.gguf) into backend/models/has/.`,
    );
  }
  if (visionEnabled && !existsSync(visionModel)) {
    throw new Error(
      `Missing LocateAnything model directory at ${visionModel}. Download it per docs/LINUX_1070TI.md, or start with --skip-vision.`,
    );
  }
}

// When the visual service is skipped /health/services can never report
// all_online (it also requires visual_features), so gate on the two services
// this profile actually runs.
function backendServicesReady(body) {
  if (visionEnabled) return body?.all_online === true;
  const services = body?.services || {};
  return services.paddle_ocr?.status === 'online' && services.has_ner?.status === 'online';
}

async function main() {
  const hasModel = resolveBackendPath(env.HAS_MODEL_PATH, './models/has/has_4.0_0.6B.gguf');
  const visionModel = resolveBackendPath(env.LOCATE_ANYTHING_MODEL, './models/locateanything/LocateAnything-3B-HF');
  checkPrereqs(hasModel, visionModel);
  const llamaBin = findLlamaServer();

  // 1. HaS Text NER (8080, llama-server on CUDA with all layers offloaded)
  await ensurePortFree(8080, 'has-llama-server');
  const threads = Number.parseInt(env.HAS_LLAMA_THREADS || '', 10) || defaultLlamaThreads();
  const parallelSlots = Math.max(1, Math.min(8, Number.parseInt(env.HAS_LLAMA_PARALLEL_SLOTS || '2', 10) || 2));
  const kvType = String(env.HAS_LLAMA_KV_CACHE_TYPE || 'q8_0').trim() || 'q8_0';
  const hasChild = spawnLogged(
    'has-llama-server',
    llamaBin,
    [
      '-m',
      hasModel,
      '--host',
      '127.0.0.1',
      '--port',
      '8080',
      '-ngl',
      String(env.HAS_TEXT_N_GPU_LAYERS || '-1'),
      '-c',
      String(env.HAS_LLAMA_CTX_SIZE || '8192'),
      '-np',
      String(parallelSlots),
      '-cb',
      '-fa',
      'on',
      '-ctk',
      kvType,
      '-ctv',
      kvType,
      '-t',
      String(threads),
      '-tb',
      String(threads),
      '--alias',
      env.HAS_TEXT_MODEL_NAME || 'HaS_Text_0209_0.6B',
      '--reasoning',
      'off',
    ],
    { env: llamaServerEnv(llamaBin) },
  );
  await waitJson(
    'http://127.0.0.1:8080/v1/models',
    (body) => Array.isArray(body.data),
    'has-llama-server',
    LLAMA_READY_TIMEOUT_MS,
    hasChild,
  );

  // 2. OCR Service (8082, PaddleOCR PP-StructureV3 on CUDA)
  await ensurePortFree(8082, 'ocr-server');
  const ocrChild = spawnLogged('ocr-server', ocrPython, ['scripts/ocr_server.py'], {
    cwd: backendDir,
    env: { ...env, PYTHONPATH: backendDir },
  });
  await waitJson('http://127.0.0.1:8082/health', (body) => body.ready === true, 'ocr-server', OCR_READY_TIMEOUT_MS, ocrChild);

  // 3. Visual Features (8090, LocateAnything-3B HF backend + bnb 4bit)
  if (visionEnabled) {
    await ensurePortFree(locatePort, 'locateanything');
    const visionEnv = {
      ...env,
      PYTHONPATH: [path.join(backendDir, 'scripts'), backendDir].join(path.delimiter),
      PYTORCH_CUDA_ALLOC_CONF: env.PYTORCH_CUDA_ALLOC_CONF || 'expandable_segments:True',
    };
    const visionChild = spawnLogged(
      'locateanything',
      visionPython,
      [
        'scripts/locate_anything_server.py',
        '--model',
        visionModel,
        '--backend',
        env.LOCATE_ANYTHING_BACKEND,
        '--host',
        '127.0.0.1',
        '--port',
        String(locatePort),
        '--dtype',
        env.LOCATE_ANYTHING_DTYPE,
      ],
      { cwd: backendDir, env: visionEnv },
    );
    await waitJson(
      `http://127.0.0.1:${locatePort}/health`,
      (body) => body.ready === true,
      'locateanything',
      VISION_READY_TIMEOUT_MS,
      visionChild,
    );
  } else {
    console.log('[dev-linux-1070ti] visual service (8090) skipped (--skip-vision or LOCATE_ANYTHING_ENABLED=0)');
  }

  // 4. FastAPI Backend (8000)
  await ensurePortFree(8000, 'backend');
  const backendChild = spawnLogged(
    'backend',
    backendPython,
    ['-m', 'uvicorn', 'app.main:app', '--host', '0.0.0.0', '--port', '8000'],
    { cwd: backendDir, env: { ...env, PYTHONPATH: backendDir } },
  );
  await waitJson('http://127.0.0.1:8000/health/services', backendServicesReady, 'backend', BACKEND_READY_TIMEOUT_MS, backendChild);

  // 5. Best-effort warmup (mirrors scripts/dev-mac.mjs)
  if (env.LINUX_SKIP_WARMUP !== '1') {
    console.log('[dev-linux-1070ti] running warmup (best-effort)');
    // warmup_models.py gates on all three services, so with the visual service
    // skipped its wait can only time out; cap that wait and continue anyway.
    const warmupEnv = {
      ...env,
      PYTHONPATH: backendDir,
      ...(visionEnabled ? {} : { WARMUP_MAX_WAIT_SECONDS: '10' }),
    };
    const warmup = spawnLogged('warmup', backendPython, ['scripts/warmup_models.py'], {
      cwd: backendDir,
      env: warmupEnv,
    });
    await warmup.exited;
  }

  // 6. Vite Frontend (3000)
  if (noFrontend) {
    console.log('[dev-linux-1070ti] frontend (3000) skipped (--no-frontend)');
  } else {
    await ensurePortFree(3000, 'frontend');
    spawnLogged('frontend', 'npm', ['run', 'dev', '--', '--host', '0.0.0.0', '--port', '3000', '--strictPort'], {
      cwd: frontendDir,
      env,
    });
    await waitPort(3000, 'frontend', FRONTEND_READY_TIMEOUT_MS);
  }

  const onlineCount = 3 + (visionEnabled ? 1 : 0) + (noFrontend ? 0 : 1);
  const frontendHint = noFrontend ? 'frontend skipped' : 'http://localhost:3000';
  console.log(`[dev-linux-1070ti] all ${onlineCount} services online: ${frontendHint}`);
  await new Promise(() => {});
}

function killChildren() {
  for (const child of [...children].reverse()) {
    if (!child.pid || child.killed) continue;
    try {
      child.kill('SIGTERM');
    } catch {}
  }
}

function shutdown(code = 0) {
  killChildren();
  process.exit(code);
}

process.on('SIGINT', () => shutdown(0));
process.on('SIGTERM', () => shutdown(0));
process.on('exit', () => killChildren());

main().catch((err) => {
  const logName = err?.logName;
  if (logName) printLogTail(logName, 30);
  console.error(`[dev-linux-1070ti] startup failed: ${err?.message || err}`);
  shutdown(1);
});
