// Copyright 2026 DataInfra-RedactionEverything Contributors

import { afterEach, describe, expect, it, vi } from 'vitest';
import { PageImageCache } from './pageImageCache';

describe('PageImageCache', () => {
  it('shares an in-flight neighbour with the active view and polling renders', async () => {
    const cache = new PageImageCache();
    const fetch = vi.fn(async () => 'preview');
    const requests = Array.from({ length: 5 }, () => cache.load(2, '', fetch));
    expect(new Set(requests).size).toBe(1);
    await Promise.all(requests);
    expect(await cache.load(2, '', fetch)).toBe('preview');
    expect(fetch).toHaveBeenCalledTimes(1);
  });

  it('keeps recent pages within both the URL character budget and count limit', async () => {
    const cache = new PageImageCache(9);
    const fetch = vi.fn(async (page: number) => String(page).repeat(4));
    for (const page of [1, 2, 1, 3, 1, 2]) await cache.load(page, '', fetch);
    expect(fetch.mock.calls.map(([page]) => page)).toEqual([1, 2, 3, 2]);

    const large = vi.fn(async () => 'x'.repeat(10));
    expect(await cache.load(8, '', large)).toHaveLength(10);
    await cache.load(8, '', large);
    expect(large).toHaveBeenCalledTimes(2);

    const small = vi.fn(async () => 'x');
    for (const page of [1, 2, 3, 4, 5, 6, 7, 1]) await cache.load(page, 'small', small);
    expect(small).toHaveBeenCalledTimes(8);
  });

  it('aborts stale pages, retains neighbours, and ignores late completions after clear', async () => {
    const cache = new PageImageCache();
    const fetch = vi.fn(async (page: number, _signal: AbortSignal) => String(page));
    const pages = [1, 4, 5, 6].map((page) => cache.load(page, '', fetch));
    cache.cancelDistant(5, 1);
    expect(fetch.mock.calls.map(([, signal]) => signal.aborted)).toEqual([
      true,
      false,
      false,
      false,
    ]);
    cache.clear();
    expect(fetch.mock.calls.every(([, signal]) => signal.aborted)).toBe(true);
    const next = cache.load(5, '', async () => 'another-document');
    await Promise.all([...pages, next]);
    expect(await cache.load(5, '', fetch)).toBe('another-document');
  });

  it('does not reuse a stale mask or cache failures', async () => {
    const cache = new PageImageCache();
    const fetch = vi.fn(async (_page: number, _signal: AbortSignal) => 'old');
    const old = cache.load(1, 'old-mask', fetch);
    const updated = cache.load(1, 'new-mask', async () => 'updated');
    expect(fetch.mock.calls[0][1].aborted).toBe(true);
    await Promise.all([old, updated]);
    expect(await cache.load(1, 'new-mask', fetch)).toBe('updated');
    await expect(
      cache.load(2, '', async () => {
        throw new Error('offline');
      }),
    ).rejects.toThrow('offline');
    expect(await cache.load(2, '', async () => 'retry')).toBe('retry');
  });
});

describe('active image decoding', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('evicts a malformed successful response, then accepts a fresh retry', async () => {
    vi.stubGlobal(
      'Image',
      class {
        src = '';
        naturalWidth = 32;
        naturalHeight = 32;
        async decode() {
          if (this.src === 'broken') throw new Error('Invalid image');
        }
      },
    );
    const cache = new PageImageCache();
    const signal = new AbortController().signal;
    await cache.load(1, '', async () => 'broken');
    await expect(cache.decode(1, 'broken', signal)).rejects.toThrow('Invalid image');
    const retry = await cache.load(1, '', async () => 'fresh');
    expect(retry).toBe('fresh');
    await expect(cache.decode(1, retry, signal)).resolves.toBeUndefined();
  });

  it('cancels decoding without dropping a replacement entry', async () => {
    let cancel: () => void = () => {};
    vi.stubGlobal(
      'Image',
      class {
        decode() {
          return new Promise((_, reject) => {
            cancel = () => reject(new Error('cancelled'));
          });
        }
        removeAttribute() {
          cancel();
        }
      },
    );
    const cache = new PageImageCache();
    const controller = new AbortController();
    await cache.load(1, '', async () => 'old');
    const pending = cache.decode(1, 'old', controller.signal);
    cache.clear();
    await cache.load(1, '', async () => 'new');
    controller.abort();
    await expect(pending).rejects.toThrow('cancelled');
    expect(await cache.load(1, '', async () => 'unexpected')).toBe('new');
  });
});
