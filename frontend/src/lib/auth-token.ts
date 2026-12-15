// Copyright 2026 DataInfra-RedactionEverything Contributors

import { STORAGE_KEYS } from '@/constants/storage-keys';

/**
 * 「记住我」的本地状态。
 *
 * 登录凭证（JWT）只存 token 本身，绝不存明文密码：
 * httpOnly cookie 是主通道，localStorage 里这份副本是兜底——某些浏览器
 * （HTTP + Secure cookie、Safari 隐私设置）会丢掉 cookie，此时前端用
 * `Authorization: Bearer` 把同一枚 token 带上，token 没过期就自动登录。
 */
export interface StoredAuthToken {
  token: string;
  /** 过期时刻（epoch ms）。0 表示未知（旧格式），按可用处理。 */
  expiresAt: number;
}

function readRaw(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function writeRaw(key: string, value: string): void {
  try {
    localStorage.setItem(key, value);
  } catch {
    // localStorage 不可用（隐私模式/配额满）时静默降级到 cookie 通道
  }
}

function removeRaw(key: string): void {
  try {
    localStorage.removeItem(key);
  } catch {
    // ignore
  }
}

export function saveStoredToken(token: string, expiresInSeconds: number): void {
  const trimmed = token.trim();
  if (!trimmed) return;
  const ttl = Number.isFinite(expiresInSeconds) ? Math.max(0, expiresInSeconds) : 0;
  const payload: StoredAuthToken = {
    token: trimmed,
    expiresAt: ttl > 0 ? Date.now() + ttl * 1000 : 0,
  };
  writeRaw(STORAGE_KEYS.AUTH_TOKEN, JSON.stringify(payload));
}

/** 返回仍然有效的 token；过期/损坏的副本会被顺手清掉。 */
export function readStoredToken(): string | null {
  const raw = readRaw(STORAGE_KEYS.AUTH_TOKEN);
  if (!raw) return null;

  let parsed: Partial<StoredAuthToken> | null = null;
  try {
    const value: unknown = JSON.parse(raw);
    parsed = typeof value === 'string' ? { token: value } : (value as Partial<StoredAuthToken>);
  } catch {
    // 兼容直接存裸 token 的旧格式
    parsed = { token: raw };
  }

  const token = typeof parsed?.token === 'string' ? parsed.token.trim() : '';
  if (!token) {
    clearStoredToken();
    return null;
  }
  const expiresAt = typeof parsed.expiresAt === 'number' ? parsed.expiresAt : 0;
  if (expiresAt > 0 && expiresAt <= Date.now()) {
    clearStoredToken();
    return null;
  }
  return token;
}

export function clearStoredToken(): void {
  removeRaw(STORAGE_KEYS.AUTH_TOKEN);
}

export function readRememberPreference(): boolean {
  const raw = readRaw(STORAGE_KEYS.AUTH_REMEMBER);
  if (raw === null) return true; // 默认记住：本地工具，符合「token 没过期就自动登录」
  return raw !== '0';
}

export function saveRememberPreference(remember: boolean): void {
  writeRaw(STORAGE_KEYS.AUTH_REMEMBER, remember ? '1' : '0');
}

export function readLastUsername(): string {
  return readRaw(STORAGE_KEYS.AUTH_LAST_USERNAME) ?? '';
}

export function saveLastUsername(username: string): void {
  const trimmed = username.trim();
  if (trimmed) writeRaw(STORAGE_KEYS.AUTH_LAST_USERNAME, trimmed);
}
