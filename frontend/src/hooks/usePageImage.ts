// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useMemo, useReducer, useState } from 'react';
import { authFetch, fetchBlob, revokeObjectUrl } from '@/services/api-client';
import { PageImageCache } from '@/utils/pageImageCache';

export const ORIGINAL_PAGE_BODY = JSON.stringify({
  bounding_boxes: [],
  config: { replacement_mode: 'structured', entity_types: [], custom_replacements: {} },
});

interface PageImageOptions {
  fileId?: string;
  page: number;
  totalPages: number;
  /** PDF and TIFF pages need a browser-safe render. Otherwise download the image. */
  previewBody?: string;
  redactedVersion?: number;
}

export function usePageImage({
  fileId,
  page,
  totalPages,
  previewBody,
  redactedVersion,
}: PageImageOptions) {
  const [attempt, retry] = useReducer((n: number) => n + 1, 0);
  // Use primitive inputs so polling and unrelated React renders don't restart I/O.
  const source = useMemo(
    () => ({ fileId, page, previewBody, redactedVersion, attempt }),
    [fileId, page, previewBody, redactedVersion, attempt],
  );
  const [result, setResult] = useState<{ source: typeof source; url: string }>();
  const [cache] = useState(() => new PageImageCache());

  useEffect(() => () => cache.clear(), [cache, fileId]);

  // Drop the last data URL when closing a document or leaving mask mode.
  if (!fileId && result) setResult(undefined);

  useEffect(() => {
    if (!source.fileId) return;
    const id = encodeURIComponent(source.fileId);
    const original = source.redactedVersion === undefined;
    const controller = new AbortController();
    const { signal } = controller;
    let objectUrl = '';
    let timer: number | undefined;

    const load = async () => {
      if (!source.previewBody) {
        const blob = await fetchBlob(`/api/v1/files/${id}/download?redacted=${!original}`, {
          signal,
        });
        if (signal.aborted) return;
        objectUrl = URL.createObjectURL(blob);
        await cache.decode(source.page, objectUrl, signal);
        if (!signal.aborted) setResult({ source, url: objectUrl });
        return;
      }

      const variant = original ? '' : `${source.redactedVersion}:${source.previewBody}`;
      const getPage = (pageNumber: number) =>
        cache.load(pageNumber, variant, async (n, signal) => {
          const response = await authFetch(`/api/v1/redaction/${id}/preview-image?page=${n}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: source.previewBody,
            signal,
          });
          if (!response.ok) throw new Error(`HTTP ${response.status}`);
          const { image_base64: image, page } = await response.json();
          if ((page != null && page !== n) || typeof image !== 'string' || !image) {
            throw new Error('Invalid preview image');
          }
          return image.startsWith('data:') ? image : `data:image/png;base64,${image}`;
        });

      cache.cancelDistant(source.page, original ? 1 : 0);
      const url = await getPage(source.page);
      await cache.decode(source.page, url, signal);
      if (signal.aborted) return;
      setResult({ source, url });
      if (!original || totalPages <= 1) return;
      // Give rapid page changes time to settle. A foreground request can reuse
      // either neighbour's pending promise, including on Safari without idle callbacks.
      timer = window.setTimeout(() => {
        for (const n of [source.page + 1, source.page - 1]) {
          if (n > 0 && n <= totalPages) void getPage(n).catch(() => {});
        }
      }, 120);
    };

    void load().catch(() => {
      if (signal.aborted) return;
      revokeObjectUrl(objectUrl);
      objectUrl = '';
      setResult({ source, url: '' });
    });

    return () => {
      controller.abort();
      window.clearTimeout(timer);
      revokeObjectUrl(objectUrl);
    };
  }, [source, totalPages, cache]);

  // Never pair a newly selected page's annotations with the previous bitmap.
  const current = result?.source === source ? result.url : undefined;
  return { url: current ?? '', failed: current === '', retry };
}
