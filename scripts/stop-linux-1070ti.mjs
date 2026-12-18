#!/usr/bin/env node
/**
 * Stop the services started by scripts/dev-linux-1070ti.mjs.
 * Dispatched from `scripts/stop-dev.mjs` when `process.platform === 'linux'`.
 *
 * Mirrors the Linux cleanup already in scripts/stop-dev.mjs (so vLLM / Paddle
 * / LocateAnything deployments keep working) and adds the processes and ports
 * owned by the 1070 Ti profile.
 */
import { spawnSync } from 'node:child_process';

const PORTS = [3000, 8000, 8080, 8082, 8090, 8091, 8118];

// Patterns match process features instead of absolute venv paths so they work
// on any machine. The [x] first-character bracket prevents pkill -f from
// matching this very `bash -lc` command line (a self-kill aborts the sequence
// midway). "[d]ev-linux-1070ti.mjs" also stops the launcher itself so it
// cannot respawn anything while we clean up.
const KILL_PATTERNS = [
  '[v]llm serve',
  '[s]cripts/ocr_server.py',
  '[s]cripts/mac_ocr_server.py',
  '[s]cripts/mac_visual_server.py',
  '[l]ocate_anything_server.py',
  '[l]ocate_anything_eval.py',
  '[l]ocate_anything_tile_eval.py',
  '[u]vicorn app.main:app',
  '[v]ite --host',
  '[l]lama-server',
  '[d]ev-linux-1070ti.mjs',
];

const termCommands = KILL_PATTERNS.map((pattern) => `pkill -TERM -f "${pattern}" >/dev/null 2>&1 || true`);
const killCommands = KILL_PATTERNS.map((pattern) => `pkill -KILL -f "${pattern}" >/dev/null 2>&1 || true`);
const freePortsCommands = [
  'for port in ' + PORTS.join(' ') + '; do ' +
    'if command -v fuser >/dev/null 2>&1; then ' +
    'fuser -k "${port}/tcp" >/dev/null 2>&1 || true; ' +
    'elif command -v lsof >/dev/null 2>&1; then ' +
    'pids=$(lsof -ti "tcp:${port}" 2>/dev/null); ' +
    '[ -n "$pids" ] && kill -TERM $pids >/dev/null 2>&1 || true; ' +
    'fi; ' +
    'done',
];

const sequence = [
  'set +e',
  ...termCommands,
  'sleep 2',
  ...killCommands,
  ...freePortsCommands,
].join('; ');

const result = spawnSync('bash', ['-lc', sequence], { stdio: 'inherit' });
if (result.error) {
  console.error(`[stop-1070ti] failed to run cleanup: ${result.error.message}`);
  process.exit(1);
}

console.log('[stop-1070ti] done (released ports ' + PORTS.join(' ') + ')');
