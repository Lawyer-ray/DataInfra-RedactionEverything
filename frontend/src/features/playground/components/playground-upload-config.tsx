// Copyright 2026 DataInfra-RedactionEverything Contributors

import { type FC, useMemo } from 'react';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Skeleton } from '@/components/ui/skeleton';
import { getEntityTypeName } from '@/config/entityTypes';
import { useT } from '@/i18n';
import { cn } from '@/lib/utils';
import { getSelectionToneClasses, type SelectionTone } from '@/ui/selectionPalette';
import { localizeRecognitionTypeName } from '@/features/settings/lib/redaction-display';
import type { usePlayground } from '../hooks/use-playground';
import type { PipelineConfig, VisionTypeConfig } from '../types';

type RecognitionCtx = ReturnType<typeof usePlayground>['recognition'];
const CONFIG_TILE_PAGE_SIZE = 12;
// 平铺勾选列表：每个识别项就是一行复选框，不再套一层圆角边框，避免“卡片里再放一堆卡片”。
const CONFIG_TILE_GRID_CLASS = 'grid content-start grid-cols-3 gap-x-1 gap-y-0.5 p-1.5';
const CONFIG_BUBBLE_CLASS =
  'flex h-7 min-w-0 cursor-pointer items-center gap-1.5 overflow-hidden rounded-md px-1.5 text-[12px] leading-4 text-foreground/85 transition-colors hover:bg-secondary/70';
const CONFIG_BUBBLE_SELECTED_CLASS = 'bg-secondary font-medium text-foreground hover:bg-secondary';
// 长列表滚到底部时仍能看见分组名和“全选”，不必往回滚。
const GROUP_HEADER_CLASS =
  'sticky top-0 z-10 flex shrink-0 items-center justify-between gap-2 border-b border-border/60 bg-card px-2.5 py-1';
const GROUP_TITLE_CLASS = 'truncate text-[11.5px] font-semibold tracking-[0.01em] text-foreground';

// Drop repeated chips: same id, or same display name (e.g. a type surfaced twice
// across domains). Keeps the first occurrence so the playground never shows a label twice.
function dedupeTypesByIdName<T extends { id?: string; name?: string }>(types: readonly T[]): T[] {
  const seenId = new Set<string>();
  const seenName = new Set<string>();
  const out: T[] = [];
  for (const ty of types) {
    const id = String(ty.id ?? '');
    const name = String(ty.name ?? '');
    if ((id && seenId.has(id)) || (name && seenName.has(name))) continue;
    if (id) seenId.add(id);
    if (name) seenName.add(name);
    out.push(ty);
  }
  return out;
}

export function resolveTextTypeName(
  typeId: string,
  fallbackName: string | undefined,
  t: (key: string) => string,
) {
  return localizeRecognitionTypeName({ id: typeId, name: fallbackName }, t) || getEntityTypeName(typeId);
}

export function ConfigEmptyState({ title, description }: { title: string; description: string }) {
  return (
    <div
      className="rounded-[20px] border border-dashed border-border/70 bg-muted/20 px-5 py-8 text-center"
      data-testid="playground-config-empty"
    >
      <p className="text-sm font-semibold tracking-[-0.02em] text-foreground">{title}</p>
      <p className="mt-2 text-xs leading-6 text-muted-foreground">{description}</p>
    </div>
  );
}

function ConfigLoadingState({
  title,
  itemCount = CONFIG_TILE_PAGE_SIZE,
}: {
  title: string;
  itemCount?: number;
}) {
  const items = Array.from({ length: itemCount }, (_, idx) => idx + 1);

  return (
    <section className="flex min-h-0 flex-1 basis-0 flex-col overflow-hidden rounded-[20px] border border-border/70 bg-[var(--surface-control)] shadow-[var(--shadow-sm)]">
      <div className="flex shrink-0 items-center justify-between border-b px-3 py-1.5">
        <div className="flex min-w-0 items-center gap-2">
          <Skeleton className="size-2.5 rounded-full" />
          <span className="sr-only">{title}</span>
          <Skeleton className="h-4 w-36 rounded-md" />
        </div>
        <Skeleton className="h-6 w-16 rounded-full" />
      </div>
      <div className={CONFIG_TILE_GRID_CLASS}>
        {items.map((item) => (
          <div
            key={item}
            className="flex min-w-0 items-center gap-1.5 rounded-xl border border-border/70 px-2.5 py-1.5"
          >
            <Skeleton className="size-3.5 rounded-sm" />
            <Skeleton className="h-4 grow rounded-md" />
          </div>
        ))}
      </div>
    </section>
  );
}

export const TextTypeGroups: FC<{ rec: RecognitionCtx }> = ({ rec }) => {
  const t = useT();

  if (rec.textConfigState === 'loading') {
    return (
      <div
        className="flex min-h-0 flex-1 flex-col gap-2"
        data-testid="playground-text-config-loading"
        aria-label={t('playground.loading')}
      >
        <ConfigLoadingState title={t('playground.loading')} />
      </div>
    );
  }

  if (rec.textConfigState === 'unavailable') {
    return (
      <ConfigEmptyState
        title={t('playground.textConfigUnavailableTitle')}
        description={t('playground.textConfigUnavailableDesc')}
      />
    );
  }

  if (rec.textConfigState === 'empty' || rec.playgroundTextGroups.length === 0) {
    return (
      <ConfigEmptyState
        title={t('playground.textConfigEmptyTitle')}
        description={t('playground.textConfigEmptyDesc')}
      />
    );
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      {rec.playgroundTextGroups.map((rawGroup) => {
        const group = { ...rawGroup, types: dedupeTypesByIdName(rawGroup.types) };
        const ids = group.types.map((type) => type.id);
        const allOn = ids.length > 0 && ids.every((id) => rec.selectedTypes.includes(id));
        const toneClasses = getSelectionToneClasses(group.tone);

        return (
          <section
            key={group.key}
            className="flex flex-col border-t border-border/60 first:border-t-0"
            data-testid={`playground-text-group-${group.key}`}
          >
            <div className={GROUP_HEADER_CLASS}>
              <div className="flex min-w-0 items-center gap-1.5">
                <span className={cn('size-1.5 rounded-full', toneClasses.dot)} />
                <span className={GROUP_TITLE_CLASS}>{group.label}</span>
                <span className="font-mono text-[11px] text-muted-foreground">
                  {group.types.length}
                </span>
              </div>
              <Button
                variant="ghost"
                size="sm"
                className="h-6 shrink-0 whitespace-nowrap rounded-md px-1.5 text-[11px] text-muted-foreground hover:text-foreground"
                disabled={ids.length === 0}
                onClick={() => rec.setPlaygroundTextTypeGroupSelection(ids, !allOn)}
              >
                {allOn ? t('playground.clear') : t('playground.selectAll')}
              </Button>
            </div>
            {group.types.length === 0 ? (
              <p className="px-2.5 py-1.5 text-[11px] text-muted-foreground/80">
                {t('playground.customFallbackEmpty')}
              </p>
            ) : (
              <div className={CONFIG_TILE_GRID_CLASS}>
                {group.types.map((type) => {
                  const checked = rec.selectedTypes.includes(type.id);
                  const typeName = resolveTextTypeName(type.id, type.name, t);
                  return (
                    <label
                      key={`${group.key}-${type.id}`}
                      className={cn(
                        CONFIG_BUBBLE_CLASS,
                        checked && CONFIG_BUBBLE_SELECTED_CLASS,
                      )}
                      title={type.description || typeName}
                    >
                      <Checkbox
                        checked={checked}
                        onCheckedChange={() => {
                          rec.clearPlaygroundTextPresetTracking();
                          rec.setSelectedTypes((previous: string[]) =>
                            checked
                              ? previous.filter((id) => id !== type.id)
                              : [...previous, type.id],
                          );
                        }}
                        className="size-3.5"
                      />
                      <span className="min-w-0 truncate font-medium">{typeName}</span>
                    </label>
                  );
                })}
              </div>
            )}
          </section>
        );
      })}
    </div>
  );
};

export const VisionPipelines: FC<{ rec: RecognitionCtx }> = ({ rec }) => {
  const t = useT();
  const displayPipelines = useMemo(() => {
    const ocrPipeline = rec.pipelines.find((pipeline) => pipeline.mode === 'ocr_has');
    const visualPipeline = rec.pipelines.find((pipeline) => pipeline.mode === 'visual_features');
    const visualTypes: VisionTypeConfig[] = dedupeTypesByIdName(visualPipeline?.types ?? []).map(
      (type) => ({ ...type, pipelineMode: 'visual_features' }),
    );
    const mergedPipelines: PipelineConfig[] = [];

    if (ocrPipeline) {
      mergedPipelines.push({
        ...ocrPipeline,
        types: dedupeTypesByIdName(ocrPipeline.types).map((type) => ({
          ...type,
          pipelineMode: 'ocr_has',
        })),
      });
    }

    if (visualPipeline) {
      mergedPipelines.push({
        mode: 'visual_features',
        name: t('settings.pipelineDisplayName.image'),
        description: t('settings.pipelineDescription.image'),
        enabled: visualPipeline.enabled,
        types: visualTypes,
      });
    }

    return mergedPipelines;
  }, [rec.pipelines, t]);

  if (rec.visionConfigState === 'loading') {
    return (
      <div
        className="flex min-h-0 flex-1 flex-col gap-2"
        data-testid="playground-vision-config-loading"
        aria-label={t('playground.loading')}
      >
        <ConfigLoadingState title={t('playground.loading')} />
      </div>
    );
  }

  if (rec.visionConfigState === 'unavailable') {
    return (
      <ConfigEmptyState
        title={t('playground.visionConfigUnavailableTitle')}
        description={t('playground.visionConfigUnavailableDesc')}
      />
    );
  }

  if (rec.visionConfigState === 'empty' || displayPipelines.length === 0) {
    return (
      <ConfigEmptyState
        title={t('playground.visionConfigEmptyTitle')}
        description={t('playground.visionConfigEmptyDesc')}
      />
    );
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      {displayPipelines.map((pipeline) => {
        const isVisualFeatures = pipeline.mode === 'visual_features';
        const pipelineTypes = pipeline.types;
        const selectedSet = isVisualFeatures
          ? rec.selectedVisualFeatureTypes
          : rec.selectedOcrHasTypes;
        const recommendedIds = pipelineTypes.map((type) => type.id);
        const allSelected =
          recommendedIds.length > 0 && recommendedIds.every((id) => selectedSet.includes(id));
        const tone: SelectionTone = isVisualFeatures ? 'visual' : 'semantic';
        const toneClasses = getSelectionToneClasses(tone);

        return (
          <section
            key={pipeline.mode}
            className="flex flex-col border-t border-border/60 first:border-t-0"
            data-testid={`playground-pipeline-${pipeline.mode}`}
          >
            <div className={GROUP_HEADER_CLASS}>
              <div className="flex min-w-0 items-center gap-1.5">
                <span className={cn('size-1.5 rounded-full', toneClasses.dot)} />
                <span className={GROUP_TITLE_CLASS}>
                  {isVisualFeatures
                    ? t('playground.visualRegionRange')
                    : t('playground.imageTextRange')}
                </span>
                <span className="font-mono text-[11px] text-muted-foreground">
                  {pipelineTypes.length}
                </span>
              </div>
              <Button
                variant="ghost"
                size="sm"
                className="h-6 shrink-0 whitespace-nowrap rounded-md px-1.5 text-[11px] text-muted-foreground hover:text-foreground"
                disabled={recommendedIds.length === 0}
                onClick={() => {
                  rec.clearPlaygroundVisionPresetTracking();
                  if (allSelected) {
                    if (isVisualFeatures) {
                      rec.updateVisualFeatureTypes([]);
                    } else {
                      rec.updateOcrHasTypes([]);
                    }
                  } else {
                    if (isVisualFeatures) {
                      rec.updateVisualFeatureTypes(recommendedIds);
                    } else {
                      rec.updateOcrHasTypes(recommendedIds);
                    }
                  }
                }}
              >
                {allSelected
                  ? t('playground.clear')
                  : isVisualFeatures
                    ? t('playground.selectRecommended')
                    : t('playground.selectAll')}
              </Button>
            </div>
            {pipelineTypes.length === 0 ? (
              <p className="px-2.5 py-1.5 text-[11px] text-muted-foreground/80">
                {t('playground.visionPipelineEmpty')}
              </p>
            ) : (
              <div className={CONFIG_TILE_GRID_CLASS}>
                {pipelineTypes.map((type) => {
                  const typeMode = type.pipelineMode ?? pipeline.mode;
                  const checked =
                    typeMode === 'visual_features'
                      ? rec.selectedVisualFeatureTypes.includes(type.id)
                      : rec.selectedOcrHasTypes.includes(type.id);
                  return (
                    <label
                      key={`${typeMode}-${type.id}`}
                      className={cn(
                        CONFIG_BUBBLE_CLASS,
                        checked && CONFIG_BUBBLE_SELECTED_CLASS,
                      )}
                      title={type.description || type.name}
                    >
                      <Checkbox
                        checked={checked}
                        onCheckedChange={() => rec.toggleVisionType(type.id, typeMode)}
                        aria-label={localizeRecognitionTypeName(type, t)}
                        className="size-3.5"
                      />
                      <span className="min-w-0 truncate font-medium">
                        {localizeRecognitionTypeName(type, t)}
                      </span>
                    </label>
                  );
                })}
              </div>
            )}
          </section>
        );
      })}
    </div>
  );
};
