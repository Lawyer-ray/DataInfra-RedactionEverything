// Copyright 2026 DataInfra-RedactionEverything Contributors

import {
  startTransition,
  useState,
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
} from 'react';
import { useUndoRedo } from '@/hooks/useUndoRedo';
import { ORIGINAL_PAGE_BODY, usePageImage } from '@/hooks/usePageImage';
import { showToast } from '@/components/Toast';
import { t } from '@/i18n';
import { localizeErrorMessage } from '@/utils/localizeError';
import { editorChannelName, matchesEditorPage, newEditorFragment } from '../image-editor-channel';
import { runVisionDetectionPages } from '../utils';
import type { FileInfo, BoundingBox, VisionTypeConfig } from '../types';

export interface UsePlaygroundImageOptions {
  fileInfo: FileInfo | null;
  redactionVersion?: number;
  showRedactedPreview?: boolean;
  /** Preview-stage live masking preview (uses the preview-image endpoint). */
  previewRedacted?: boolean;
  imageRedactionMethod?: 'mosaic' | 'blur' | 'blackout';
  bidMode?: boolean;
  bidKeepNames?: string[];
}

export function usePlaygroundImage(options: UsePlaygroundImageOptions) {
  const {
    fileInfo,
    redactionVersion = 0,
    showRedactedPreview,
    previewRedacted = false,
    imageRedactionMethod = 'blackout',
    bidMode = false,
    bidKeepNames = [],
  } = options;
  const bidKeepKey = bidKeepNames.join('\n');
  const bidKeepList = useMemo(() => bidKeepKey.split('\n').filter(Boolean), [bidKeepKey]);

  const [boundingBoxes, setBoundingBoxes] = useState<BoundingBox[]>([]);
  const [currentPage, setCurrentPage] = useState(1);
  const imageHistory = useUndoRedo<BoundingBox[]>();

  const popoutChannelRef = useRef<BroadcastChannel | null>(null);
  const popoutTimerRef = useRef<number | null>(null);
  const visionAbortRef = useRef<AbortController | null>(null);
  const currentPageRef = useRef(currentPage);
  const boundingBoxesRef = useRef<BoundingBox[]>([]);
  const totalPages = Math.max(1, Number(fileInfo?.page_count || 1));
  const isScannedPdfMode =
    !!fileInfo &&
    (fileInfo.file_type === 'pdf_scanned' ||
      (fileInfo.file_type === 'pdf' && !!fileInfo.is_scanned));
  const isTiffImageMode =
    !!fileInfo && fileInfo.file_type === 'image' && /\.(?:tif|tiff)$/i.test(fileInfo.filename);
  const needsBrowserSafeImagePreview = isScannedPdfMode || isTiffImageMode;
  const shouldLoadRedactedPreview =
    previewRedacted || (showRedactedPreview ?? redactionVersion > 0);
  const visibleBoxes = useMemo(
    () => boundingBoxes.filter((box) => Number(box.page || 1) === currentPage),
    [boundingBoxes, currentPage],
  );
  const fileId =
    isScannedPdfMode || fileInfo?.file_type === 'image' ? fileInfo?.file_id : undefined;
  const { url: imageUrl, failed: originalFailed } = usePageImage({
    fileId,
    page: currentPage,
    totalPages,
    previewBody: needsBrowserSafeImagePreview ? ORIGINAL_PAGE_BODY : undefined,
  });
  useEffect(() => {
    if (originalFailed) showToast(t('common.loadFailed'), 'error');
  }, [originalFailed]);

  const previewBody = useMemo(() => {
    if (!shouldLoadRedactedPreview || !(needsBrowserSafeImagePreview || previewRedacted)) return;
    return JSON.stringify({
      bounding_boxes: visibleBoxes
        .filter((box) => box.selected !== false)
        .map((box) => ({ ...box, page: Number(box.page || currentPage) })),
      config: {
        replacement_mode: 'structured',
        entity_types: [],
        custom_replacements: {},
        image_redaction_method: imageRedactionMethod,
        bid_mode: bidMode,
        bid_keep_names: bidKeepList,
      },
    });
  }, [
    shouldLoadRedactedPreview,
    needsBrowserSafeImagePreview,
    previewRedacted,
    visibleBoxes,
    currentPage,
    imageRedactionMethod,
    bidMode,
    bidKeepList,
  ]);
  const { url: redactedImageUrl, failed: redactedFailed } = usePageImage({
    fileId: shouldLoadRedactedPreview && (previewBody || redactionVersion > 0) ? fileId : undefined,
    page: currentPage,
    totalPages,
    previewBody,
    redactedVersion: redactionVersion,
  });
  const redactedImageError = redactedFailed ? t('playground.redactedPreviewFailed') : null;

  useEffect(() => {
    setCurrentPage(1);
  }, [fileInfo?.file_id]);

  useEffect(() => {
    setCurrentPage((prev) => Math.min(Math.max(1, prev), totalPages));
  }, [totalPages]);

  useEffect(() => {
    currentPageRef.current = currentPage;
  }, [currentPage]);

  useEffect(() => {
    boundingBoxesRef.current = boundingBoxes;
  }, [boundingBoxes]);

  // --- Cleanup on unmount ---
  useEffect(() => {
    return () => {
      if (popoutTimerRef.current !== null) clearInterval(popoutTimerRef.current);
      popoutChannelRef.current?.close();
      visionAbortRef.current?.abort();
    };
  }, []);

  // --- Box operations ---
  const toggleBox = useCallback((id: string) => {
    setBoundingBoxes((prev) =>
      prev.map((b) => (b.id === id ? { ...b, selected: !b.selected } : b)),
    );
  }, []);

  const selectAllBoxes = useCallback(
    (allSelectedVisionTypes: string[]) => {
      setBoundingBoxes((prev) =>
        prev.map((b) => ({
          ...b,
          selected:
            Number(b.page || 1) === currentPage
              ? allSelectedVisionTypes.includes(b.type)
              : b.selected,
        })),
      );
    },
    [currentPage],
  );

  const deselectAllBoxes = useCallback(() => {
    setBoundingBoxes((prev) =>
      prev.map((b) => ({
        ...b,
        selected: Number(b.page || 1) === currentPage ? false : b.selected,
      })),
    );
  }, [currentPage]);

  const mergeBoxesForPage = useCallback(
    (
      sourceBoxes: BoundingBox[],
      nextBoxes: BoundingBox[],
      prevBoxes: BoundingBox[] = [],
      page = currentPageRef.current,
    ) => {
      const normalizedNext = nextBoxes.map((box) => ({ ...box, page: Number(box.page || page) }));
      const normalizedPrev = prevBoxes.map((box) => ({ ...box, page: Number(box.page || page) }));
      const ids = new Set([...normalizedNext, ...normalizedPrev].map((b) => b.id));
      const otherBoxes = sourceBoxes.filter((b) => !ids.has(b.id));
      return [...otherBoxes, ...normalizedNext];
    },
    [],
  );

  const mergeVisibleBoxes = useCallback(
    (nextBoxes: BoundingBox[], prevBoxes: BoundingBox[] = []) =>
      mergeBoxesForPage(boundingBoxes, nextBoxes, prevBoxes, currentPage),
    [boundingBoxes, currentPage, mergeBoxesForPage],
  );

  const cancelRerunNerImage = useCallback(() => {
    visionAbortRef.current?.abort();
    visionAbortRef.current = null;
  }, []);

  // --- Re-run vision recognition ---
  const handleRerunNerImage = useCallback(
    async (
      fileId: string,
      ocrHasTypes: string[],
      visualFeatureTypes: string[],
      corefEnabled: boolean,
      setIsLoading: (v: boolean) => void,
      setLoadingMessage: (v: string) => void,
    ) => {
      if (visionAbortRef.current) return;
      const controller = new AbortController();
      visionAbortRef.current = controller;
      const previousBoxes = boundingBoxesRef.current;

      setIsLoading(true);
      setLoadingMessage(t('playground.loading.vision'));
      try {
        const pages = Math.max(1, totalPages);
        const { boxes: nextBoxes, totalBoxes } = await runVisionDetectionPages({
          fileId,
          ocrHasTypes,
          visualFeatureTypes,
          totalPages: pages,
          signal: controller.signal,
          force: true,
          corefEnabled,
          label: t('playground.loading.vision'),
          setLoadingMessage,
          onPageComplete: ({ page, pageBoxes }) => {
            startTransition(() => {
              setBoundingBoxes((prev) => [
                ...prev.filter((box) => Number(box.page || 1) !== page),
                ...pageBoxes,
              ]);
            });
          },
        });
        if (controller.signal.aborted) {
          setBoundingBoxes(previousBoxes);
          return;
        }
        setBoundingBoxes(nextBoxes);
        imageHistory.reset();
        showToast(
          t('playground.toast.detectedRegions').replace('{count}', String(totalBoxes)),
          'success',
        );
      } catch (err) {
        setBoundingBoxes(previousBoxes);
        if (controller.signal.aborted) return;
        showToast(localizeErrorMessage(err, 'playground.recognizeFailed'), 'error');
      } finally {
        if (visionAbortRef.current === controller) {
          visionAbortRef.current = null;
        }
        if (!controller.signal.aborted) {
          setIsLoading(false);
          setLoadingMessage('');
        }
      }
    },
    [imageHistory, totalPages],
  );

  // --- Popout support ---
  // The new window may finish loading after a page request. Send the current
  // snapshot on its handshake, not the values captured at the original click.
  const popoutPage = useRef({ fileId, imageUrl, boxes: visibleBoxes, currentPage, totalPages });
  useLayoutEffect(() => {
    popoutPage.current = { fileId, imageUrl, boxes: visibleBoxes, currentPage, totalPages };
  }, [fileId, imageUrl, visibleBoxes, currentPage, totalPages]);
  const openPopout = useCallback(
    (visionTypes: VisionTypeConfig[]) => {
      const fragment = newEditorFragment();
      const ch = new BroadcastChannel(editorChannelName(fragment));

      const sendInit = () => {
        ch.postMessage({
          type: 'init',
          ...popoutPage.current,
          visionTypes: visionTypes.map((vt) => ({ id: vt.id, name: vt.name, color: '#6366F1' })),
        });
      };

      ch.onmessage = (event: MessageEvent) => {
        const data = event.data;
        if (ch !== popoutChannelRef.current || !data) return;
        if (data.type === 'popout-ready') return sendInit();
        const { fileId, currentPage: activePage, totalPages, imageUrl } = popoutPage.current;
        if (!matchesEditorPage(data, fileId, activePage)) return;
        if (data.type === 'page-change') {
          const nextPage = Number(data.page);
          if (Number.isInteger(nextPage))
            setCurrentPage(Math.min(Math.max(1, nextPage), totalPages));
          return;
        }
        if (!imageUrl) return;
        if (data.type === 'boxes-sync') {
          setBoundingBoxes((prev) => {
            const visiblePrev = prev.filter((box) => Number(box.page || 1) === activePage);
            return mergeBoxesForPage(prev, data.boxes ?? [], visiblePrev, activePage);
          });
        }
        if (data.type === 'boxes-commit') {
          // Compute prev/next outside the setState updater so the updater stays
          // pure (StrictMode double-invokes updaters, which would double-push
          // onto the undo stack).
          const sourceBoxes = boundingBoxesRef.current;
          const prevAll = mergeBoxesForPage(
            sourceBoxes,
            data.prevBoxes ?? [],
            data.nextBoxes ?? [],
            activePage,
          );
          const nextAll = mergeBoxesForPage(
            sourceBoxes,
            data.nextBoxes ?? [],
            data.prevBoxes ?? [],
            activePage,
          );
          imageHistory.save(prevAll);
          setBoundingBoxes(nextAll);
        }
      };

      const popup = window.open(
        `/playground/image-editor${fragment}`,
        '_blank',
        'width=1200,height=900,scrollbars=yes,resizable=yes',
      );
      if (!popup) {
        ch.close();
        return;
      }
      popoutChannelRef.current?.close();
      popoutChannelRef.current = ch;
      if (popoutTimerRef.current !== null) clearInterval(popoutTimerRef.current);
      popoutTimerRef.current = window.setInterval(() => {
        if (popup.closed && popoutChannelRef.current === ch) {
          if (popoutTimerRef.current !== null) clearInterval(popoutTimerRef.current);
          popoutTimerRef.current = null;
          ch.close();
          popoutChannelRef.current = null;
        }
      }, 1000);
    },
    [mergeBoxesForPage, imageHistory],
  );

  useEffect(() => {
    // Replace the bitmap, page identity and annotations atomically. Never
    // broadcast a large data URL for a box-only edit.
    popoutChannelRef.current?.postMessage({ type: 'page-update', ...popoutPage.current });
  }, [fileId, currentPage, totalPages, imageUrl]);

  useEffect(() => {
    popoutChannelRef.current?.postMessage({
      type: 'boxes-update',
      fileId,
      currentPage,
      boxes: visibleBoxes,
    });
  }, [fileId, currentPage, visibleBoxes]);

  return {
    boundingBoxes,
    setBoundingBoxes,
    visibleBoxes,
    currentPage,
    setCurrentPage,
    totalPages,
    imageUrl,
    redactedImageUrl,
    redactedImageError,
    imageHistory,
    toggleBox,
    selectAllBoxes,
    deselectAllBoxes,
    mergeVisibleBoxes,
    handleRerunNerImage,
    cancelRerunNerImage,
    openPopout,
  };
}
