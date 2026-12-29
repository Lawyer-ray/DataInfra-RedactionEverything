// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useMemo, useState } from 'react';
import { ReplacementMode } from '@/types';
import { batchPreviewImage } from '@/services/batchPipeline';
import { bidPreviewPayload, fetchCachedBatchPreviewMap } from './use-batch-wizard-utils';
import { normalizePage } from './use-batch-review-normalize';
import type { ReviewDataDeps } from './use-batch-review-data';

type ReviewTextPreviewMapDeps = Pick<
  ReviewDataDeps,
  | 'step'
  | 'reviewFile'
  | 'isPreviewMode'
  | 'cfg'
  | 'reviewEntities'
  | 'reviewTextContent'
  | 'reviewLoading'
  | 'previewEntityMap'
  | 'setPreviewEntityMap'
>;

export function useReviewTextPreviewMap(deps: ReviewTextPreviewMapDeps): void {
  const {
    step,
    reviewFile,
    isPreviewMode,
    cfg,
    reviewEntities,
    reviewTextContent,
    reviewLoading,
    previewEntityMap,
    setPreviewEntityMap,
  } = deps;

  useEffect(() => {
    if (isPreviewMode) return;
    if (step !== 4 || !reviewFile || reviewLoading || reviewFile.isImageMode) return;
    if (!reviewTextContent) {
      if (Object.keys(previewEntityMap).length) setPreviewEntityMap({});
      return;
    }
    if (reviewEntities.length === 0) return;
    if (reviewFile.has_output === true && Object.keys(previewEntityMap).length > 0) return;
    const controller = new AbortController();
    const timer = window.setTimeout(async () => {
      try {
        const map = await fetchCachedBatchPreviewMap(reviewEntities, cfg.replacementMode, {
          bidMode: cfg.bidMode,
          bidKeepNamesText: cfg.bidKeepNamesText,
        });
        if (!controller.signal.aborted) setPreviewEntityMap(map);
      } catch {
        /* ignore aborted */
      }
    }, 300);
    return () => {
      controller.abort();
      window.clearTimeout(timer);
    };
  }, [
    step,
    reviewFile,
    reviewEntities,
    reviewTextContent,
    reviewLoading,
    cfg.replacementMode,
    cfg.bidMode,
    cfg.bidKeepNamesText,
    previewEntityMap,
    isPreviewMode,
    setPreviewEntityMap,
  ]);
}

type ReviewImagePreviewDeps = Pick<
  ReviewDataDeps,
  | 'step'
  | 'reviewFile'
  | 'isPreviewMode'
  | 'cfg'
  | 'visibleReviewBoxes'
  | 'reviewCurrentPage'
  | 'reviewLoading'
>;

export function useReviewImagePreview(deps: ReviewImagePreviewDeps) {
  const {
    step,
    reviewFile,
    isPreviewMode,
    cfg,
    visibleReviewBoxes,
    reviewCurrentPage,
    reviewLoading,
  } = deps;

  // Content signature for the preview request. Step 4 polls row data every
  // 1.5s while files are unsettled, which rebuilds reviewFile/visibleReviewBoxes
  // with fresh identities; depending on objects would abort the in-flight
  // preview on every poll tick and starve it forever. Depending on this JSON
  // only re-fires (and cancels) when the actual request inputs change.
  const reviewImagePreviewFileId = reviewFile?.isImageMode ? reviewFile.file_id : null;
  const reviewImagePreviewBoxesJson = useMemo(
    () =>
      JSON.stringify(
        visibleReviewBoxes
          .filter((box) => box.selected !== false)
          .map((box) => ({
            id: box.id,
            x: box.x,
            y: box.y,
            width: box.width,
            height: box.height,
            page: normalizePage(box.page, reviewCurrentPage),
            type: box.type,
            text: box.text,
            selected: box.selected,
            source: box.source,
            confidence: box.confidence,
            evidence_source: box.evidence_source,
            source_detail: box.source_detail,
            warnings: box.warnings,
          })),
      ),
    [visibleReviewBoxes, reviewCurrentPage],
  );

  const active = step === 4 && !isPreviewMode && !reviewLoading;
  const { imageRedactionMethod, imageRedactionStrength, bidMode, bidKeepNamesText } = cfg;
  const request = useMemo(
    () =>
      active && reviewImagePreviewFileId
        ? {
            file_id: reviewImagePreviewFileId,
            page: reviewCurrentPage,
            boxesJson: reviewImagePreviewBoxesJson,
            config: {
              replacement_mode: ReplacementMode.STRUCTURED,
              entity_types: [],
              custom_replacements: {},
              image_redaction_method: imageRedactionMethod ?? 'blackout',
              image_redaction_strength: imageRedactionStrength ?? 75,
              ...bidPreviewPayload({ bidMode, bidKeepNamesText }),
            },
          }
        : null,
    [
      active,
      reviewImagePreviewFileId,
      reviewCurrentPage,
      reviewImagePreviewBoxesJson,
      imageRedactionMethod,
      imageRedactionStrength,
      bidMode,
      bidKeepNamesText,
    ],
  );
  const [result, setResult] = useState<{ request: typeof request; image: string }>();

  if (!request && result) setResult(undefined);

  useEffect(() => {
    if (!request) return;
    const controller = new AbortController();
    const timer = window.setTimeout(async () => {
      const { boxesJson, ...body } = request;
      const image = await batchPreviewImage(
        { ...body, bounding_boxes: JSON.parse(boxesJson) },
        controller.signal,
      ).catch(() => '');
      if (!controller.signal.aborted) setResult({ request, image });
    }, 250);
    return () => {
      controller.abort();
      window.clearTimeout(timer);
    };
  }, [request]);

  return {
    reviewImagePreviewLoading: !!request && result?.request !== request,
    reviewMaskedImage: result?.request === request ? result.image : '',
  };
}
