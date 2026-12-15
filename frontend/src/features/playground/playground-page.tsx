// Copyright 2026 DataInfra-RedactionEverything Contributors

import { type FC, type ReactNode, useEffect, useMemo, useState } from 'react';
import { useI18n, useT } from '@/i18n';
import { cn } from '@/lib/utils';
import { getEntityTypeName } from '@/config/entityTypes';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import ImageBBoxEditor from '@/components/ImageBBoxEditor';
import { PaginationRail } from '@/components/PaginationRail';
import { PlaygroundUpload } from './components/playground-upload';
import { PlaygroundToolbar } from './components/playground-toolbar';
import { PlaygroundEntityPanel } from './components/playground-entity-panel';
import { PlaygroundResult } from './components/playground-result';
import { PlaygroundLoading } from './components/playground-loading';
import { PlaygroundTextSelectionPopover } from './components/playground-text-selection-popover';
import { PlaygroundEntityPopover } from './components/playground-entity-popover';
import {
  PlaygroundProvider,
  usePlaygroundContext,
  usePlaygroundUIContext,
} from './playground-context';
import { previewEntityHoverRingClass, previewEntityMarkStyle } from './utils';
import { buildEntityCoverageMap, buildTextSegments } from '@/utils/textRedactionSegments';

/** Inner component that consumes the playground context. */
const PlaygroundInner: FC = () => {
  const t = useT();
  const locale = useI18n((s) => s.locale);
  const ctx = usePlaygroundContext();
  const ui = usePlaygroundUIContext();
  const [previewMode, setPreviewMode] = useState<'markup' | 'blackout' | 'replace'>('markup');

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (ctx.stage !== 'preview' || ctx.isImageMode) return;
      const tag = (document.activeElement?.tagName ?? '').toUpperCase();
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      if (event.key.toLowerCase() === 'b' && !event.metaKey && !event.ctrlKey && !event.altKey) {
        event.preventDefault();
        setPreviewMode((prev) => (prev === 'blackout' ? 'markup' : 'blackout'));
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [ctx.isImageMode, ctx.stage]);

  const {
    stage,
    setStage,
    fileInfo,
    content,
    isImageMode,
    entities,
    setBoundingBoxes,
    boundingBoxes,
    visibleBoxes,
    isLoading,
    loadingMessage,
    recognitionIssue,
    entityMap,
    redactedCount,
    bidDeletedPages,
    bidOutputPageCount,
    redactionReport,
    reportOpen,
    setReportOpen,
    resetConfirmOpen,
    versionHistory,
    versionHistoryOpen,
    setVersionHistoryOpen,
    selectedCount,
    canUndo,
    canRedo,
    handleUndo,
    handleRedo,
    selectAll,
    deselectAll,
    toggleBox,
    removeEntity,
    handleRerunNer,
    handleRedact,
    cancelProcessing,
    handleReset,
    confirmReset,
    cancelReset,
    handleDownload,
    imageUrl,
    redactedImageUrl,
    redactedImageError,
    imagePreviewMode,
    setImagePreviewMode,
    currentPage,
    setCurrentPage,
    totalPages,
    mergeVisibleBoxes,
    openPopout,
    recognition,
    imageHistory,
  } = ctx;

  const corefGroupLabels = useMemo(() => {
    const counts = new Map<string, number>();
    const order: string[] = [];
    const visit = (corefId?: string | null) => {
      if (!corefId) return;
      if (!counts.has(corefId)) order.push(corefId);
      counts.set(corefId, (counts.get(corefId) ?? 0) + 1);
    };
    const orderedBoxes = [...boundingBoxes].sort(
      (a, b) =>
        Number(a.page || 1) - Number(b.page || 1) || a.y - b.y || a.x - b.x,
    );
    orderedBoxes.forEach((box) => visit(box.coref_id));
    entities.forEach((entity) => visit(entity.coref_id));
    const labels = new Map<string, string>();
    let index = 0;
    for (const corefId of order) {
      if ((counts.get(corefId) ?? 0) < 2) continue;
      index += 1;
      labels.set(corefId, t('playground.corefGroup').replace('{n}', String(index)));
    }
    return labels;
  }, [boundingBoxes, entities, t]);

  const { entityTypes } = recognition;
  const visionTypes = useMemo(
    () =>
      (recognition.pipelines ?? []).flatMap((pipeline) =>
        (pipeline.types ?? []).map((type) => ({ id: type.id, name: type.name })),
      ),
    [recognition.pipelines],
  );

  const pagesArr = fileInfo?.pages;
  const hasTextPagination =
    !isImageMode && totalPages > 1 && Array.isArray(pagesArr) && pagesArr.length === totalPages;
  const pageStartOffset = hasTextPagination
    ? pagesArr!.slice(0, currentPage - 1).reduce((sum, page) => sum + (page?.length || 0) + 2, 0)
    : 0;
  const previewContent = hasTextPagination ? (pagesArr![currentPage - 1] ?? '') : content;
  const pageFilteredEntities = hasTextPagination
    ? entities.filter((entity) => Number(entity.page || 1) === currentPage)
    : entities;
  const previewEntities = hasTextPagination
    ? pageFilteredEntities.map((entity) => ({
        ...entity,
        start: entity.start - pageStartOffset,
        end: entity.end - pageStartOffset,
      }))
    : entities;
  const entityByText = useMemo(() => {
    return buildEntityCoverageMap(entities);
  }, [entities]);
  const previewCoverageMap = useMemo(() => {
    const map: Record<string, string> = {};
    for (const text of entityByText.keys()) {
      map[text] = text;
    }
    return map;
  }, [entityByText]);
  const previewCoverageSegments = useMemo(
    () => buildTextSegments(previewContent, previewCoverageMap),
    [previewContent, previewCoverageMap],
  );
  const previewCoverageStats = useMemo(() => {
    const stats: Record<string, { total: number; selected: number }> = {};
    for (const segment of previewCoverageSegments) {
      if (!segment.isMatch) continue;
      const entity = entities.find((candidate) => candidate.text === segment.origKey);
      if (!entity) continue;
      if (!stats[entity.type]) stats[entity.type] = { total: 0, selected: 0 };
      stats[entity.type].total += 1;
      if (entities.some((candidate) => candidate.text === segment.origKey && candidate.selected)) {
        stats[entity.type].selected += 1;
      }
    }
    return stats;
  }, [entities, previewCoverageSegments]);
  const previewCoverageTotalCount = useMemo(
    () => Object.values(previewCoverageStats).reduce((sum, item) => sum + item.total, 0),
    [previewCoverageStats],
  );
  const previewCoverageSelectedCount = useMemo(
    () => Object.values(previewCoverageStats).reduce((sum, item) => sum + item.selected, 0),
    [previewCoverageStats],
  );

  const renderMarkedContent = () => {
    if (!previewContent) {
      return <p className="text-muted-foreground">{t('playground.noContent')}</p>;
    }

    const hasCoverageMarks = previewCoverageSegments.some((segment) => segment.isMatch);
    if (hasCoverageMarks) {
      return previewCoverageSegments.map((segment, index) => {
        if (!segment.isMatch) return <span key={`coverage-text-${index}`}>{segment.text}</span>;
        const entity = entityByText.get(segment.origKey);
        if (!entity) return <span key={`coverage-text-${index}`}>{segment.text}</span>;
        const typeName = getEntityTypeName(entity.type);
        const sourceLabel =
          entity.source === 'regex'
            ? t('playground.sourceRegex')
            : entity.source === 'manual'
              ? t('playground.sourceManual')
              : t('playground.sourceAi');
        const isBlackout = previewMode === 'blackout' && entity.selected;
        const isReplace = previewMode === 'replace' && entity.selected;
        const displayText = isReplace
          ? recognition.replacementMode === 'mask'
            ? `${segment.text.slice(0, 1)}${'*'.repeat(Math.max(segment.text.length - 1, 2))}`
            : recognition.replacementMode === 'structured'
              ? `<${typeName}>`
              : `[${typeName}]`
          : segment.text;
        return (
          <mark
            key={`coverage-${segment.safeKey}-${segment.matchIdx}-${index}`}
            data-entity-id={entity.id}
            data-entity-occurrence-id={`occ-${segment.safeKey}-${segment.matchIdx}`}
            onClick={(event) => ui.handleEntityClick(entity, event)}
            style={isBlackout || isReplace ? undefined : previewEntityMarkStyle(entity)}
            className={cn(
              'inline cursor-pointer rounded-[3px] px-1 py-[1px] transition-colors',
              isBlackout
                ? 'select-none bg-[var(--redacted-ink)] text-transparent'
                : isReplace
                  ? 'border border-border bg-secondary font-mono text-[12.5px] text-foreground'
                  : `hover:ring-1 hover:ring-foreground/30 ${previewEntityHoverRingClass(entity.source)}`,
              !entity.selected && 'line-through opacity-45',
            )}
            title={`${typeName} [${sourceLabel}]`}
          >
            {displayText}
          </mark>
        );
      });
    }

    const sortedEntities = [...previewEntities].sort((left, right) => left.start - right.start);
    const segments: ReactNode[] = [];
    let lastEnd = 0;

    sortedEntities.forEach((entity) => {
      if (entity.start < 0 || entity.end > previewContent.length) return;
      if (entity.start < lastEnd) return;

      if (entity.start > lastEnd) {
        segments.push(
          <span key={`text-${lastEnd}`}>{previewContent.slice(lastEnd, entity.start)}</span>,
        );
      }

      const typeName = getEntityTypeName(entity.type);
      const sourceLabel =
        entity.source === 'regex'
          ? t('playground.sourceRegex')
          : entity.source === 'manual'
            ? t('playground.sourceManual')
            : t('playground.sourceAi');

      const isBlackout = previewMode === 'blackout' && entity.selected;
      const isReplace = previewMode === 'replace' && entity.selected;
      const rawSlice = previewContent.slice(entity.start, entity.end);
      const displayText = isReplace
        ? recognition.replacementMode === 'mask'
          ? `${rawSlice.slice(0, 1)}${'*'.repeat(Math.max(rawSlice.length - 1, 2))}`
          : recognition.replacementMode === 'structured'
            ? `<${typeName}>`
            : `[${typeName}]`
        : rawSlice;

      segments.push(
        <mark
          key={entity.id}
          data-entity-id={entity.id}
          onClick={(event) => ui.handleEntityClick(entity, event)}
          style={isBlackout || isReplace ? undefined : previewEntityMarkStyle(entity)}
          className={cn(
            'inline cursor-pointer rounded-[3px] px-1 py-[1px] transition-colors',
            isBlackout
              ? 'select-none bg-[var(--redacted-ink)] text-transparent'
              : isReplace
                ? 'border border-border bg-secondary font-mono text-[12.5px] text-foreground'
                : `hover:ring-1 hover:ring-foreground/30 ${previewEntityHoverRingClass(entity.source)}`,
            !entity.selected && 'line-through opacity-45',
          )}
          title={`${typeName} [${sourceLabel}]`}
        >
          {displayText}
        </mark>,
      );

      lastEnd = entity.end;
    });

    if (lastEnd < previewContent.length) {
      segments.push(<span key="content-end">{previewContent.slice(lastEnd)}</span>);
    }

    return segments;
  };

  return (
    <div
      className="playground-root saas-page flex h-full min-h-0 min-w-0 flex-col overflow-hidden bg-background"
      data-testid="playground"
    >
      {stage === 'upload' && (
        <div className="page-shell !max-w-[min(100%,2048px)] !px-3 !py-3 sm:!px-5 sm:!py-4 2xl:!px-8">
          <div className="page-stack gap-3 overflow-hidden">
            <section className="flex flex-none flex-wrap items-end justify-between gap-3">
              <div className="min-w-0 space-y-0.5">
                <h1 className="text-[21px] font-semibold leading-tight tracking-[-0.03em] text-foreground">
                  {t('playground.title')}
                </h1>
                <p className="max-w-3xl text-[13px] text-muted-foreground">
                  {t('page.playground.sub')}
                </p>
              </div>
            </section>
            <PlaygroundUpload ctx={ctx} />
          </div>
        </div>
      )}

      {stage === 'preview' && (
        <div className="flex min-h-0 flex-1 flex-col overflow-hidden">
          <div className="grid min-h-0 flex-1 overflow-hidden lg:grid-cols-[minmax(0,1fr)_21.5rem]">
            <div className="flex min-w-0 flex-1 flex-col overflow-hidden bg-background">
              <PlaygroundToolbar
                filename={fileInfo?.filename}
                isImageMode={isImageMode}
                canUndo={canUndo}
                canRedo={canRedo}
                onUndo={handleUndo}
                onRedo={handleRedo}
                onReset={handleReset}
                hintText={
                  isImageMode ? t('playground.previewHint.image') : t('playground.previewHint.text')
                }
                onPopout={isImageMode ? openPopout : undefined}
              />

              <div
                ref={ui.contentRef}
                onMouseUp={ui.handleTextSelect}
                onKeyUp={ui.handleTextSelect}
                className="relative flex min-h-0 flex-1 flex-col overflow-hidden select-text"
              >
                {isImageMode ? (
                  <div className="studio-canvas relative min-h-0 flex-1">
                    {fileInfo &&
                      (imagePreviewMode === 'masked' ? (
                        <ImageBBoxEditor
                          readOnly
                          imageSrc={redactedImageUrl || imageUrl}
                          boxes={[]}
                          onBoxesChange={() => {}}
                          getTypeConfig={recognition.getVisionTypeConfig}
                          viewportTopSlot={
                            totalPages > 1 ? (
                              <div className="w-full min-w-[320px]">
                                <PaginationRail
                                  page={currentPage}
                                  pageSize={1}
                                  totalItems={totalPages}
                                  totalPages={totalPages}
                                  compact
                                  onPageChange={(nextPage) => setCurrentPage(nextPage)}
                                />
                              </div>
                            ) : null
                          }
                        />
                      ) : (
                        <ImageBBoxEditor
                          imageSrc={imageUrl}
                          boxes={visibleBoxes}
                          onBoxesChange={(nextBoxes) =>
                            setBoundingBoxes(mergeVisibleBoxes(nextBoxes))
                          }
                          onBoxesCommit={(previousBoxes, nextBoxes) => {
                            imageHistory.save(mergeVisibleBoxes(previousBoxes, nextBoxes));
                            setBoundingBoxes(mergeVisibleBoxes(nextBoxes, previousBoxes));
                          }}
                          getTypeConfig={recognition.getVisionTypeConfig}
                          viewportTopSlot={
                            totalPages > 1 ? (
                              <div className="w-full min-w-[320px]">
                                <PaginationRail
                                  page={currentPage}
                                  pageSize={1}
                                  totalItems={totalPages}
                                  totalPages={totalPages}
                                  compact
                                  onPageChange={(nextPage) => setCurrentPage(nextPage)}
                                />
                              </div>
                            ) : null
                          }
                        />
                      ))}
                    {imagePreviewMode === 'masked' && !redactedImageUrl && (
                      <div className="pointer-events-none absolute inset-x-0 top-4 z-30 flex justify-center px-4">
                        <span
                          className={cn(
                            'rounded-full border bg-background px-3 py-1 text-xs shadow-[var(--shadow-xs)]',
                            redactedImageError
                              ? 'border-destructive/40 text-destructive'
                              : 'border-border text-muted-foreground',
                          )}
                        >
                          {redactedImageError ||
                            (locale === 'zh' ? '正在生成打码预览…' : 'Rendering redacted preview…')}
                        </span>
                      </div>
                    )}
                    <div className="pointer-events-none absolute inset-x-0 bottom-4 z-20 flex justify-center px-4">
                      <div
                        className="floating-dock pointer-events-auto inline-flex items-center gap-1.5 rounded-[11px] p-1"
                        role="toolbar"
                        aria-label={locale === 'zh' ? '图片预览方式' : 'Image preview mode'}
                      >
                        {(
                          [
                            ['edit', locale === 'zh' ? '标注编辑' : 'Edit regions'],
                            ['masked', locale === 'zh' ? '打码预览' : 'Redacted preview'],
                          ] as const
                        ).map(([modeKey, label]) => (
                          <button
                            key={modeKey}
                            type="button"
                            onClick={() => setImagePreviewMode(modeKey)}
                            aria-pressed={imagePreviewMode === modeKey}
                            data-testid={`playground-image-preview-${modeKey}`}
                            className={cn(
                              'h-7 rounded-md px-2.5 text-xs font-medium transition-colors',
                              imagePreviewMode === modeKey
                                ? 'bg-primary text-primary-foreground shadow-[var(--shadow-xs)]'
                                : 'text-muted-foreground hover:bg-accent hover:text-foreground',
                            )}
                          >
                            {label}
                          </button>
                        ))}
                      </div>
                    </div>
                  </div>
                ) : (
                  <div className="studio-canvas relative flex min-h-0 flex-1 flex-col">
                    {hasTextPagination && (
                      <div className="flex-shrink-0 px-4 pt-3">
                        <PaginationRail
                          page={currentPage}
                          pageSize={1}
                          totalItems={totalPages}
                          totalPages={totalPages}
                          compact
                          onPageChange={(nextPage) => setCurrentPage(nextPage)}
                        />
                      </div>
                    )}
                    <div ref={ui.textScrollRef} className="flex min-h-0 flex-1 overflow-auto px-5 pb-24 pt-6 sm:px-8">
                      <article className="mx-auto h-fit w-full max-w-[740px] rounded-lg border border-border bg-card px-8 py-9 shadow-[var(--shadow-sm)] sm:px-11">
                        <div className="mb-6 flex items-center justify-between border-b border-border pb-3 font-mono text-[10.5px] text-muted-foreground">
                          <span>
                            {hasTextPagination
                              ? `PAGE ${String(currentPage).padStart(2, '0')} / ${String(totalPages).padStart(2, '0')}`
                              : 'DOCUMENT SHEET'}
                          </span>
                          <span>
                            {previewMode === 'blackout'
                              ? 'BLACKOUT PREVIEW'
                              : previewMode === 'replace'
                                ? 'REPLACEMENT PREVIEW'
                                : `${previewCoverageTotalCount || entities.length} HITS`}
                          </span>
                        </div>
                        <div className="whitespace-pre-wrap text-[14px] leading-[2.05] text-foreground">
                          {renderMarkedContent()}
                        </div>
                      </article>
                    </div>

                    {/* Floating Frosted-Glass Bottom Canvas Dock */}
                    <div className="pointer-events-none absolute inset-x-0 bottom-4 z-20 flex justify-center px-4">
                      <div
                        className="floating-dock pointer-events-auto inline-flex items-center gap-1.5 rounded-[11px] p-1"
                        role="toolbar"
                        aria-label="Preview mode"
                      >
                        {(
                          [
                            ['markup', locale === 'zh' ? '标注审阅' : 'Markup'],
                            ['blackout', locale === 'zh' ? '涂黑预览' : 'Blackout'],
                            ['replace', locale === 'zh' ? '替换预览' : 'Replace'],
                          ] as const
                        ).map(([modeKey, label]) => (
                          <button
                            key={modeKey}
                            type="button"
                            onClick={() => setPreviewMode(modeKey)}
                            aria-pressed={previewMode === modeKey}
                            className={cn(
                              'h-7 rounded-md px-2.5 text-xs font-medium transition-colors',
                              previewMode === modeKey
                                ? 'bg-primary text-primary-foreground shadow-[var(--shadow-xs)]'
                                : 'text-muted-foreground hover:bg-accent hover:text-foreground',
                            )}
                          >
                            {label}
                          </button>
                        ))}
                        <span className="mx-1 hidden h-4 w-px bg-border sm:block" aria-hidden="true" />
                        <span className="hidden px-1.5 font-mono text-[10.5px] text-muted-foreground sm:inline">
                          B {locale === 'zh' ? '切涂黑' : 'Blackout'}
                        </span>
                      </div>
                    </div>
                  </div>
                )}

                {!isImageMode && <PlaygroundTextSelectionPopover entityTypes={entityTypes} />}
                {!isImageMode && <PlaygroundEntityPopover />}
              </div>
            </div>

            <PlaygroundEntityPanel
              isImageMode={isImageMode}
              isLoading={isLoading}
              recognitionIssue={recognitionIssue}
              entities={pageFilteredEntities}
              entityTypes={entityTypes}
              visionTypes={visionTypes}
              corefLabels={corefGroupLabels}
              visibleBoxes={visibleBoxes}
              selectedCount={selectedCount}
              displaySelectedCount={isImageMode ? undefined : previewCoverageSelectedCount}
              displayTotalCount={isImageMode ? undefined : previewCoverageTotalCount}
              displayStats={
                Object.keys(previewCoverageStats).length > 0 ? previewCoverageStats : undefined
              }
              replacementMode={recognition.replacementMode}
              setReplacementMode={recognition.setReplacementMode}
              imageRedactionMethod={recognition.imageRedactionMethod}
              setImageRedactionMethod={(method) => {
                recognition.setImageRedactionMethod(method);
                setImagePreviewMode('masked');
              }}
              corefEnabled={recognition.corefEnabled}
              onCorefEnabledChange={recognition.setCorefEnabled}
              bidMode={recognition.bidMode}
              onBidModeChange={(checked) => {
                recognition.setBidMode(checked);
                if (checked) recognition.applyBidRecognitionDefaults();
              }}
              bidLawFirmNamesText={recognition.bidLawFirmNamesText}
              onBidLawFirmNamesChange={recognition.setBidLawFirmNamesText}
              watermarkText={recognition.watermarkText}
              setWatermarkText={recognition.setWatermarkText}
              clearPlaygroundTextPresetTracking={recognition.clearPlaygroundTextPresetTracking}
              onRerunNer={handleRerunNer}
              onRedact={handleRedact}
              onSelectAll={selectAll}
              onDeselectAll={deselectAll}
              onToggleBox={toggleBox}
              onEntityClick={ui.handleEntityClick}
              onRemoveEntity={removeEntity}
            />
          </div>
        </div>
      )}

      {stage === 'result' && (
        <div className="page-shell !max-w-[min(100%,2048px)] !px-3 !py-3 sm:!px-4 sm:!py-4 2xl:!px-6">
          <PlaygroundResult
            fileInfo={fileInfo}
            content={content}
            entities={entities}
            entityMap={entityMap}
            redactedCount={redactedCount}
            bidDeletedPages={bidDeletedPages}
            bidOutputPageCount={bidOutputPageCount}
            redactionReport={redactionReport}
            reportOpen={reportOpen}
            setReportOpen={setReportOpen}
            versionHistory={versionHistory}
            versionHistoryOpen={versionHistoryOpen}
            setVersionHistoryOpen={setVersionHistoryOpen}
            isImageMode={isImageMode}
            imageUrl={imageUrl}
            redactedImageUrl={redactedImageUrl}
            redactedImageError={redactedImageError}
            currentPage={currentPage}
            totalPages={totalPages}
            onPageChange={setCurrentPage}
            visibleBoxes={visibleBoxes}
            visionTypes={recognition.visionTypes}
            getVisionTypeConfig={recognition.getVisionTypeConfig}
            onBackToEdit={() => setStage('preview')}
            onReset={handleReset}
            onDownload={handleDownload}
          />
        </div>
      )}

      {isLoading && (
        <PlaygroundLoading
          loadingMessage={loadingMessage}
          isImageMode={isImageMode}
          onCancel={cancelProcessing}
        />
      )}

      <ConfirmDialog
        open={resetConfirmOpen}
        title={t('playground.resetConfirmTitle')}
        message={t('playground.resetConfirmMessage')}
        confirmText={t('playground.resetConfirmCta')}
        danger
        onConfirm={confirmReset}
        onCancel={cancelReset}
      />
    </div>
  );
};

/**
 * Playground page — wrapped in PlaygroundProvider so child components
 * can access the playground context directly without prop drilling.
 */
export const Playground: FC = () => (
  <PlaygroundProvider>
    <PlaygroundInner />
  </PlaygroundProvider>
);
