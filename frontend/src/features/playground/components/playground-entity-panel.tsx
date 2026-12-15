// Copyright 2026 DataInfra-RedactionEverything Contributors

import {
  type FC,
  type KeyboardEvent as ReactKeyboardEvent,
  type MouseEvent as ReactMouseEvent,
  useCallback,
  useMemo,
  memo,
} from 'react';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { ScrollArea } from '@/components/ui/scroll-area';
import { Switch } from '@/components/ui/switch';
import { Textarea } from '@/components/ui/textarea';
import { useT } from '@/i18n';
import { cn } from '@/lib/utils';
import {
  ENTITY_GROUPS,
  getEntityGroupLabel,
  getEntityTypeName,
} from '@/config/entityTypes';
import { getModePreview } from '../utils';
import type { BoundingBox, Entity } from '../types';

export interface PlaygroundEntityPanelProps {
  isImageMode: boolean;
  isLoading: boolean;
  recognitionIssue?: string | null;
  entities: Entity[];
  entityTypes?: Array<{ id: string; name: string }>;
  visionTypes?: Array<{ id: string; name: string }>;
  corefLabels?: Map<string, string>;
  visibleBoxes: BoundingBox[];
  selectedCount: number;
  displaySelectedCount?: number;
  displayTotalCount?: number;
  displayStats?: Record<string, { total: number; selected: number }>;
  replacementMode: 'structured' | 'smart' | 'mask';
  setReplacementMode: (mode: 'structured' | 'smart' | 'mask') => void;
  imageRedactionMethod: 'blackout' | 'mosaic' | 'blur';
  setImageRedactionMethod: (mode: 'blackout' | 'mosaic' | 'blur') => void;
  corefEnabled: boolean;
  onCorefEnabledChange: (checked: boolean) => void;
  bidMode: boolean;
  onBidModeChange: (checked: boolean) => void;
  bidLawFirmNamesText: string;
  onBidLawFirmNamesChange: (value: string) => void;
  watermarkText: string;
  setWatermarkText: (text: string) => void;
  clearPlaygroundTextPresetTracking: () => void;
  onRerunNer: () => void;
  onRedact: () => void;
  onSelectAll: () => void;
  onDeselectAll: () => void;
  onToggleBox: (id: string) => void;
  onEntityClick: (entity: Entity, event: ReactMouseEvent) => void;
  onRemoveEntity: (id: string) => void;
}

export const PlaygroundEntityPanel: FC<PlaygroundEntityPanelProps> = memo(
  ({
    isImageMode,
    isLoading,
    recognitionIssue,
    entities,
    entityTypes = [],
    visionTypes = [],
    corefLabels = new Map<string, string>(),
    visibleBoxes,
    selectedCount,
    displaySelectedCount,
    displayTotalCount,
    replacementMode,
    setReplacementMode,
    imageRedactionMethod,
    setImageRedactionMethod,
    corefEnabled,
    onCorefEnabledChange,
    bidMode,
    onBidModeChange,
    bidLawFirmNamesText,
    onBidLawFirmNamesChange,
    watermarkText,
    setWatermarkText,
    clearPlaygroundTextPresetTracking,
    onRerunNer,
    onRedact,
    onSelectAll,
    onDeselectAll,
    onToggleBox,
    onEntityClick,
    onRemoveEntity,
  }) => {
    const t = useT();
    const shownSelectedCount = isImageMode ? selectedCount : (displaySelectedCount ?? selectedCount);
    const totalCount = isImageMode ? visibleBoxes.length : (displayTotalCount ?? entities.length);
    const listTitle = isImageMode ? t('playground.regionList') : t('playground.results');
    const typeNameById = useMemo(() => {
      // 文本目录 + 图像管线目录都进映射：图像区域的 box.type 可能是
      // custom_ocr_has_* 这类只存在于管线目录里的自定义项 id。
      const map = new Map<string, string>();
      for (const type of entityTypes) map.set(type.id, type.name);
      for (const type of visionTypes) {
        if (!map.has(type.id)) map.set(type.id, type.name);
      }
      return map;
    }, [entityTypes, visionTypes]);
    const disabledReason =
      recognitionIssue && totalCount === 0
        ? recognitionIssue
        : totalCount === 0
          ? t('playground.redactDisabledNoResults')
          : shownSelectedCount === 0
            ? t('playground.redactDisabledNoSelection')
            : '';

    return (
      <aside
        className="flex min-h-0 w-full flex-shrink-0 flex-col self-stretch overflow-hidden border-l border-border bg-background"
        data-testid="playground-entity-panel"
      >
        {/* Top Inspector Controls */}
        <div className="shrink-0 space-y-3 border-b border-border px-3.5 py-3">
          <div className="flex items-center justify-between gap-2">
            <div className="min-w-0">
              <div className="flex items-center gap-2">
                <span className="truncate text-[13px] font-semibold text-foreground">
                  {listTitle}
                </span>
                <span className="font-mono text-xs text-muted-foreground">
                  {shownSelectedCount}/{totalCount}
                </span>
              </div>
              <p className="mt-0.5 truncate text-[11px] text-muted-foreground">
                {t('playground.clickToEdit')}
              </p>
            </div>
            <Button
              variant="outline"
              size="sm"
              onClick={onRerunNer}
              disabled={isLoading}
              className="h-7 shrink-0 px-2.5 text-xs"
              data-testid="playground-rerun-btn"
            >
              {isLoading ? t('playground.recognizing') : t('playground.reRecognize')}
            </Button>
          </div>

          <div className="flex gap-1.5">
            <Button
              variant="secondary"
              size="sm"
              className="h-7 min-w-0 flex-1 whitespace-nowrap px-2 text-xs"
              onClick={onSelectAll}
              disabled={totalCount === 0}
              data-testid="playground-select-all"
            >
              {t('playground.selectAll')}
            </Button>
            <Button
              variant="outline"
              size="sm"
              className="h-7 min-w-0 flex-1 whitespace-nowrap px-2 text-xs"
              onClick={onDeselectAll}
              disabled={totalCount === 0}
              data-testid="playground-deselect-all"
            >
              {t('playground.deselectAll')}
            </Button>
          </div>

          {isImageMode ? (
            <ImageRedactionModeSelector
              mode={imageRedactionMethod}
              onModeChange={setImageRedactionMethod}
            />
          ) : (
            <ReplacementModeSelector
              entities={entities}
              mode={replacementMode}
              onModeChange={(mode) => {
                clearPlaygroundTextPresetTracking();
                setReplacementMode(mode);
              }}
            />
          )}

          <div className="flex items-start justify-between gap-2 rounded-lg border border-border/70 px-2.5 py-2">
            <div className="min-w-0">
              <p className="text-xs font-semibold text-foreground">
                {t('playground.corefEnabled')}
              </p>
              <p className="text-[11px] leading-4 text-muted-foreground">
                {t('playground.corefEnabledDesc')}
              </p>
            </div>
            <Switch
              checked={corefEnabled}
              onCheckedChange={onCorefEnabledChange}
              data-testid="playground-coref-toggle-preview"
            />
          </div>

          <div className="space-y-1.5 rounded-lg border border-border/70 px-2.5 py-2">
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0">
                <p className="text-xs font-semibold text-foreground">{t('playground.bidMode')}</p>
                <p className="text-[11px] leading-4 text-muted-foreground">
                  {t('playground.bidModeDesc')}
                </p>
              </div>
              <Switch
                checked={bidMode}
                onCheckedChange={onBidModeChange}
                data-testid="playground-bid-mode-toggle-preview"
              />
            </div>
            {bidMode && (
              <div className="space-y-1">
                <Textarea
                  rows={2}
                  value={bidLawFirmNamesText}
                  onChange={(event) => onBidLawFirmNamesChange(event.target.value)}
                  placeholder={t('playground.bidLawFirmPlaceholder')}
                  className="min-h-[3rem] text-xs"
                  data-testid="playground-bid-law-firm-names-preview"
                />
                <p className="text-[11px] leading-4 text-muted-foreground">
                  {t('playground.bidModeHint')}
                </p>
              </div>
            )}
          </div>

          <div className="space-y-1">
            <Label
              htmlFor="playground-watermark"
              className="text-[11px] font-medium text-muted-foreground"
            >
              {t('playground.watermarkLabel')}
            </Label>
            <Input
              id="playground-watermark"
              value={watermarkText}
              maxLength={64}
              onChange={(event) => setWatermarkText(event.target.value)}
              placeholder={t('playground.watermarkPlaceholder')}
              className="h-7 text-xs"
              data-testid="playground-watermark-input"
            />
          </div>
        </div>

        {/* Grouped Entity / Box List */}
        <ScrollArea className="min-h-0 flex-1">
          {isImageMode ? (
            <BoxList
              boxes={visibleBoxes}
              onToggle={onToggleBox}
              typeNameById={typeNameById}
              corefLabels={corefLabels}
            />
          ) : (
            <EntityList
              entities={entities}
              typeNameById={typeNameById}
              corefLabels={corefLabels}
              onClick={onEntityClick}
              onRemove={onRemoveEntity}
            />
          )}
        </ScrollArea>

        {/* Bottom Action Bar */}
        <div className="shrink-0 space-y-2 border-t border-border bg-secondary/35 p-3">
          {disabledReason && !isLoading && (
            <RedactionBlockedNotice
              totalCount={totalCount}
              reason={disabledReason}
              onRerunNer={onRerunNer}
              onSelectAll={onSelectAll}
            />
          )}
          <Button
            onClick={onRedact}
            disabled={shownSelectedCount === 0 || isLoading}
            aria-describedby={disabledReason ? 'playground-redact-disabled-reason' : undefined}
            className={cn(
              'h-9 w-full text-[13px] font-medium',
              shownSelectedCount === 0 && 'opacity-45',
            )}
            data-testid="playground-redact-btn"
          >
            {isLoading
              ? t('playground.processing')
              : `${t('playground.startRedact')} (${shownSelectedCount})`}
          </Button>
        </div>
      </aside>
    );
  },
);

const ReplacementModeSelector: FC<{
  entities: Entity[];
  mode: 'structured' | 'smart' | 'mask';
  onModeChange: (mode: 'structured' | 'smart' | 'mask') => void;
}> = ({ entities, mode, onModeChange }) => {
  const t = useT();
  const sampleEntity = entities.find((entity) => entity.text && entity.text.length > 0);
  const modes: { value: 'structured' | 'smart' | 'mask'; label: string; badge?: string }[] = [
    { value: 'structured', label: t('mode.structured'), badge: t('playground.recommended') },
    { value: 'smart', label: t('mode.smart') },
    { value: 'mask', label: t('mode.mask') },
  ];

  return (
    <div className="space-y-2">
      <label className="block text-xs font-semibold uppercase tracking-wide text-muted-foreground">
        {t('playground.redactMode')}
      </label>
      <div className="grid grid-cols-3 gap-1 rounded-lg bg-secondary p-0.5">
        {modes.map((item) => (
          <label
            key={item.value}
            className={cn(
              'flex min-w-0 cursor-pointer items-center justify-center rounded-md px-2 py-1 text-center transition-colors',
              mode === item.value
                ? 'bg-background text-foreground shadow-[var(--shadow-xs)]'
                : 'text-muted-foreground hover:text-foreground',
            )}
          >
            <input
              type="radio"
              name="replacementMode"
              value={item.value}
              checked={mode === item.value}
              onChange={() => onModeChange(item.value)}
              className="sr-only"
            />
            <span className="truncate text-[11.5px] font-medium">{item.label}</span>
          </label>
        ))}
      </div>
      <p className="truncate text-[11px] text-muted-foreground">
        {getModePreview(mode, sampleEntity)}
      </p>
    </div>
  );
};

const ImageRedactionModeSelector: FC<{
  mode: 'blackout' | 'mosaic' | 'blur';
  onModeChange: (mode: 'blackout' | 'mosaic' | 'blur') => void;
}> = ({ mode, onModeChange }) => {
  const t = useT();
  const modes: { value: 'blackout' | 'mosaic' | 'blur'; label: string }[] = [
    { value: 'blackout', label: t('batchWizard.step1.imageMethodBlackout') },
    { value: 'mosaic', label: t('batchWizard.step1.imageMethodMosaic') },
    { value: 'blur', label: t('batchWizard.step1.imageMethodBlur') },
  ];

  return (
    <div className="space-y-2">
      <label className="block text-xs font-semibold uppercase tracking-wide text-muted-foreground">
        {t('playground.imageRedactMode')}
      </label>
      <div
        className="grid grid-cols-3 gap-1 rounded-lg bg-secondary p-0.5"
        role="radiogroup"
        aria-label={t('playground.imageRedactMode')}
      >
        {modes.map((item) => (
          <button
            key={item.value}
            type="button"
            role="radio"
            aria-checked={mode === item.value}
            onClick={() => onModeChange(item.value)}
            data-testid={`playground-image-method-${item.value}`}
            className={cn(
              'flex min-w-0 cursor-pointer items-center justify-center rounded-md px-1.5 py-1 text-center transition-colors',
              mode === item.value
                ? 'bg-background text-foreground shadow-[var(--shadow-xs)]'
                : 'text-muted-foreground hover:text-foreground',
            )}
          >
            <span className="truncate text-[11.5px] font-medium">{item.label}</span>
          </button>
        ))}
      </div>
    </div>
  );
};

const RedactionBlockedNotice: FC<{
  totalCount: number;
  reason: string;
  onRerunNer: () => void;
  onSelectAll: () => void;
}> = ({ totalCount, reason, onRerunNer, onSelectAll }) => {
  const t = useT();
  const isEmpty = totalCount === 0;

  return (
    <div
      id="playground-redact-disabled-reason"
      className="flex shrink-0 items-center justify-between gap-2 rounded-xl border border-border/70 bg-muted/35 px-3 py-2 text-xs leading-5 text-muted-foreground"
      data-testid="playground-redact-disabled-reason"
    >
      <p className="min-w-0 truncate">{reason}</p>
      <Button
        type="button"
        variant="outline"
        size="sm"
        className="h-8 shrink-0 whitespace-nowrap px-3 text-xs"
        onClick={isEmpty ? onRerunNer : onSelectAll}
        data-testid={isEmpty ? 'playground-disabled-rerun' : 'playground-disabled-select-all'}
      >
        {isEmpty ? t('playground.reRecognize') : t('playground.selectAll')}
      </Button>
    </div>
  );
};

const BoxList: FC<{
  boxes: BoundingBox[];
  onToggle: (id: string) => void;
  typeNameById: Map<string, string>;
  corefLabels: Map<string, string>;
}> = ({ boxes, onToggle, typeNameById, corefLabels }) => {
  const t = useT();
  // 复选框自己已经 toggle 了一次；不拦住冒泡的话整行 onClick 会再 toggle 一次，
  // 两次抵消 → 表现为「勾选/取消勾选都不生效」（键盘 Space 也同理）。
  const stopRowToggle = useCallback((event: { stopPropagation: () => void }) => {
    event.stopPropagation();
  }, []);

  if (boxes.length === 0) {
    return <EmptyDetectionState mode="image" />;
  }

  return (
    <>
      {boxes.map((box) => {
        const sourceLabel =
          box.source === 'ocr_has'
            ? t('playground.sourceOcr')
            : box.source === 'visual_features'
              ? t('playground.sourceImage')
              : t('playground.sourceManual');
        const corefLabel = box.coref_id ? corefLabels.get(box.coref_id) : undefined;

        return (
          <div
            key={box.id}
            role="button"
            tabIndex={0}
            className="flex cursor-pointer items-center gap-3 border-b border-border/50 px-3 py-3 transition-colors hover:bg-accent/40"
            onClick={() => onToggle(box.id)}
            onKeyDown={(event) => {
              if (event.key !== 'Enter' && event.key !== ' ') return;
              event.preventDefault();
              onToggle(box.id);
            }}
            data-testid={`playground-box-${box.id}`}
          >
            <Checkbox
              checked={box.selected}
              onCheckedChange={() => onToggle(box.id)}
              onClick={stopRowToggle}
              onKeyDown={stopRowToggle}
              className="size-4"
              data-testid={`playground-box-checkbox-${box.id}`}
            />
            <div className="min-w-0 flex-1">
              <div className="mb-1 flex flex-wrap items-center gap-1.5">
                <Badge variant="secondary">
                  {typeNameById.get(box.type) ?? getEntityTypeName(box.type)}
                </Badge>
                <Badge variant="outline">
                  {sourceLabel}
                </Badge>
                {corefLabel && (
                  <Badge
                    variant="outline"
                    className="border-primary/40 text-primary"
                    title={box.coref_id ?? undefined}
                    data-testid={`playground-box-coref-${box.id}`}
                  >
                    {corefLabel}
                  </Badge>
                )}
              </div>
              <p className="truncate text-sm text-foreground">
                {box.text || t('playground.imageRegion')}
              </p>
            </div>
          </div>
        );
      })}
    </>
  );
};

const EntityRow: FC<{
  entity: Entity;
  typeNameById: Map<string, string>;
  corefLabels: Map<string, string>;
  onClick: (entity: Entity, event: ReactMouseEvent) => void;
  onRemove: (id: string) => void;
}> = ({ entity, typeNameById, corefLabels, onClick, onRemove }) => {
  const t = useT();
  const sourceLabel =
    entity.source === 'regex'
      ? t('playground.sourceRegex')
      : entity.source === 'manual'
        ? t('playground.sourceManual')
        : t('playground.sourceAi');

  const handleKeyDown = (event: ReactKeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'Enter' && event.key !== ' ') return;
    event.preventDefault();
    // The click handler only reads SyntheticEvent members (stopPropagation),
    // so forwarding the keyboard event is safe.
    onClick(entity, event as unknown as ReactMouseEvent);
  };

  return (
    <div
      role="button"
      tabIndex={0}
      className="flex cursor-pointer items-center gap-2 border-b border-border/40 px-3 py-3 transition-colors hover:bg-accent/40"
      onClick={(event) => onClick(entity, event)}
      onKeyDown={handleKeyDown}
      data-testid={`playground-entity-${entity.id}`}
    >
      <div className="min-w-0 flex-1">
        <div className="mb-1 flex flex-wrap items-center gap-1.5">
          <Badge variant="secondary">
            {typeNameById.get(entity.type) ?? getEntityTypeName(entity.type)}
          </Badge>
          <Badge variant="outline">{sourceLabel}</Badge>
          {entity.coref_id && corefLabels.get(entity.coref_id) && (
            <Badge
              variant="outline"
              className="border-primary/40 text-primary"
              title={entity.coref_id}
              data-testid={`playground-entity-coref-${entity.id}`}
            >
              {corefLabels.get(entity.coref_id)}
            </Badge>
          )}
        </div>
        <p className="truncate text-sm text-foreground">{entity.text}</p>
      </div>

      <Button
        variant="ghost"
        size="icon"
        className="size-8 shrink-0 rounded-xl text-muted-foreground hover:text-destructive"
        onClick={(event) => {
          event.stopPropagation();
          onRemove(entity.id);
        }}
        aria-label={t('playground.removeAnnotation')}
      >
        <svg
          className="size-3.5"
          fill="none"
          stroke="currentColor"
          viewBox="0 0 24 24"
        >
          <path
            strokeLinecap="round"
            strokeLinejoin="round"
            strokeWidth={2}
            d="M6 18L18 6M6 6l12 12"
          />
        </svg>
      </Button>
    </div>
  );
};

const EntityList: FC<{
  entities: Entity[];
  typeNameById: Map<string, string>;
  corefLabels: Map<string, string>;
  onClick: (entity: Entity, event: ReactMouseEvent) => void;
  onRemove: (id: string) => void;
}> = ({ entities, typeNameById, corefLabels, onClick, onRemove }) => {
  const t = useT();

  if (entities.length === 0) {
    return <EmptyDetectionState mode="text" />;
  }

  const groupedTypeIds = new Set(ENTITY_GROUPS.flatMap((group) => group.types.map((type) => type.id)));
  const customEntities = entities.filter((entity) => !groupedTypeIds.has(entity.type));

  return (
    <>
      {ENTITY_GROUPS.map((group) => {
        const groupedEntities = entities.filter((entity) =>
          group.types.some((groupType) => groupType.id === entity.type),
        );
        if (groupedEntities.length === 0) return null;

        return (
          <div key={group.id}>
            <div className="sticky top-0 z-10 flex items-center justify-between border-b border-border/60 bg-background/95 px-3 py-2 backdrop-blur">
              <span className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                {getEntityGroupLabel(group.id)}
              </span>
              <span className="text-[11px] tabular-nums text-muted-foreground">
                {groupedEntities.length}
              </span>
            </div>

            {groupedEntities.map((entity) => (
              <EntityRow
                key={entity.id}
                entity={entity}
                typeNameById={typeNameById}
                corefLabels={corefLabels}
                onClick={onClick}
                onRemove={onRemove}
              />
            ))}
          </div>
        );
      })}
      {customEntities.length > 0 && (
        <div key="custom">
          <div className="sticky top-0 z-10 flex items-center justify-between border-b border-border/60 bg-background/95 px-3 py-2 backdrop-blur">
            <span className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
              {t('entityGroup.other')}
            </span>
            <span className="text-[11px] tabular-nums text-muted-foreground">
              {customEntities.length}
            </span>
          </div>

          {customEntities.map((entity) => (
            <EntityRow
              key={entity.id}
              entity={entity}
              typeNameById={typeNameById}
              corefLabels={corefLabels}
              onClick={onClick}
              onRemove={onRemove}
            />
          ))}
        </div>
      )}
    </>
  );
};

const EmptyDetectionState: FC<{ mode: 'text' | 'image' }> = ({ mode }) => {
  const t = useT();
  return (
    <div className="space-y-2 p-6 text-center" data-testid="playground-empty-detections">
      <p className="text-sm font-medium text-foreground">{t('playground.noResultsTitle')}</p>
      <p className="mx-auto max-w-[240px] text-xs leading-5 text-muted-foreground">
        {mode === 'image' ? t('playground.noResultsDescImage') : t('playground.noResultsDescText')}
      </p>
    </div>
  );
};
