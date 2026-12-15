// Copyright 2026 DataInfra-RedactionEverything Contributors

import { beforeEach, describe, expect, it } from 'vitest';
import { STORAGE_KEYS } from '@/constants/storage-keys';
import {
  clearStoredToken,
  readLastUsername,
  readRememberPreference,
  readStoredToken,
  saveLastUsername,
  saveRememberPreference,
  saveStoredToken,
} from './auth-token';

class MemoryStorage {
  private store = new Map<string, string>();

  getItem(key: string): string | null {
    return this.store.get(key) ?? null;
  }

  setItem(key: string, value: string): void {
    this.store.set(key, value);
  }

  removeItem(key: string): void {
    this.store.delete(key);
  }

  clear(): void {
    this.store.clear();
  }
}

let storage: MemoryStorage;

beforeEach(() => {
  storage = new MemoryStorage();
  (globalThis as { localStorage?: MemoryStorage }).localStorage = storage;
  storage.clear();
});

describe('stored auth token', () => {
  it('round-trips a valid token with its expiry', () => {
    saveStoredToken('token-abc', 3600);
    expect(readStoredToken()).toBe('token-abc');
    expect(JSON.parse(storage.getItem(STORAGE_KEYS.AUTH_TOKEN) ?? '{}')).toMatchObject({
      token: 'token-abc',
    });
  });

  it('drops an expired token and returns null', () => {
    storage.setItem(
      STORAGE_KEYS.AUTH_TOKEN,
      JSON.stringify({ token: 'stale', expiresAt: Date.now() - 1000 }),
    );
    expect(readStoredToken()).toBeNull();
    expect(storage.getItem(STORAGE_KEYS.AUTH_TOKEN)).toBeNull();
  });

  it('accepts a legacy plain-token value', () => {
    storage.setItem(STORAGE_KEYS.AUTH_TOKEN, 'legacy-token');
    expect(readStoredToken()).toBe('legacy-token');
  });

  it('returns null for an empty token and for missing storage', () => {
    saveStoredToken('   ', 3600);
    expect(readStoredToken()).toBeNull();

    clearStoredToken();
    delete (globalThis as { localStorage?: MemoryStorage }).localStorage;
    expect(readStoredToken()).toBeNull();
  });
});

describe('remember-me preferences', () => {
  it('defaults to remember when nothing is stored', () => {
    expect(readRememberPreference()).toBe(true);
  });

  it('persists an explicit opt-out', () => {
    saveRememberPreference(false);
    expect(readRememberPreference()).toBe(false);
    saveRememberPreference(true);
    expect(readRememberPreference()).toBe(true);
  });

  it('round-trips the last username and ignores blanks', () => {
    saveLastUsername('  admin  ');
    expect(readLastUsername()).toBe('admin');
    saveLastUsername('   ');
    expect(readLastUsername()).toBe('admin');
  });
});
