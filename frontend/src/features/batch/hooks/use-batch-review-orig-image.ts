// Copyright 2026 DataInfra-RedactionEverything Contributors

import { ORIGINAL_PAGE_BODY, usePageImage } from '@/hooks/usePageImage';
import type { ReviewDataDeps } from './use-batch-review-data';

type ReviewOrigImageDeps = Pick<
  ReviewDataDeps,
  | 'step'
  | 'isPreviewMode'
  | 'reviewLoading'
  | 'reviewFile'
  | 'reviewCurrentPage'
  | 'reviewTotalPages'
>;

export function useReviewOrigImage(deps: ReviewOrigImageDeps) {
  const { step, isPreviewMode, reviewLoading, reviewFile, reviewCurrentPage, reviewTotalPages } =
    deps;
  const file =
    step === 4 && !isPreviewMode && !reviewLoading && reviewFile?.isImageMode ? reviewFile : null;
  const needsRender =
    file &&
    (file.file_type === 'pdf_scanned' ||
      file.file_type === 'pdf' ||
      /\.(?:tif|tiff)$/i.test(file.original_filename));
  return usePageImage({
    fileId: file?.file_id,
    page: reviewCurrentPage,
    totalPages: reviewTotalPages,
    previewBody: needsRender ? ORIGINAL_PAGE_BODY : undefined,
  });
}
