// Copyright 2026 DataInfra-RedactionEverything Contributors

type Loader = (page: number, signal: AbortSignal) => Promise<string>;

interface PendingPage {
  controller: AbortController;
  request: Promise<string>;
  variant: string;
}

/** One document per cache. Count ASCII data URL characters, not decoded pixels. */
export class PageImageCache {
  private readonly cache = new Map<number, { url: string; variant: string }>();
  private readonly pending = new Map<number, PendingPage>();
  private chars = 0;

  constructor(private readonly maxChars = 12 * 1024 * 1024) {}

  private remove(page: number) {
    const entry = this.cache.get(page);
    if (entry) {
      this.chars -= entry.url.length;
      this.cache.delete(page);
    }
  }

  load(page: number, variant: string, fetchPage: Loader): Promise<string> {
    const cached = this.cache.get(page);
    if (cached?.variant === variant) {
      this.cache.delete(page);
      this.cache.set(page, cached);
      return Promise.resolve(cached.url);
    }

    const pending = this.pending.get(page);
    if (pending?.variant === variant) return pending.request;
    pending?.controller.abort();
    this.remove(page);

    const controller = new AbortController();
    const request = fetchPage(page, controller.signal)
      .then((url) => {
        // Even if cancellation raced with JSON decoding, don't refill a stale cache.
        if (controller.signal.aborted || url.length > this.maxChars) return url;
        this.cache.set(page, { url, variant });
        this.chars += url.length;
        while (this.cache.size > 6 || this.chars > this.maxChars) {
          const oldest = this.cache.keys().next().value;
          if (oldest === undefined) break;
          this.remove(oldest);
        }
        return url;
      })
      .finally(() => {
        if (this.pending.get(page)?.controller === controller) this.pending.delete(page);
      });

    this.pending.set(page, { request, variant, controller });
    return request;
  }

  /** Only decode the active page. Prefetched neighbours stay compressed. */
  async decode(page: number, url: string, signal: AbortSignal) {
    if (signal.aborted) return;
    const image = new Image();
    const cancel = () => image.removeAttribute('src');
    signal.addEventListener('abort', cancel, { once: true });
    try {
      image.src = url;
      await image.decode();
      if (!image.naturalWidth || !image.naturalHeight) throw new Error('Invalid image dimensions');
    } catch (error) {
      // A valid HTTP response can still contain a broken bitmap. Let retry
      // fetch fresh bytes without evicting a newer page after cancellation.
      if (!signal.aborted && this.cache.get(page)?.url === url) this.remove(page);
      throw error;
    } finally {
      signal.removeEventListener('abort', cancel);
    }
  }

  cancelDistant(page: number, radius: number) {
    for (const [key, pending] of this.pending) {
      if (Math.abs(key - page) <= radius) continue;
      pending.controller.abort();
      this.pending.delete(key);
    }
  }

  clear() {
    for (const { controller } of this.pending.values()) controller.abort();
    this.pending.clear();
    this.cache.clear();
    this.chars = 0;
  }
}
