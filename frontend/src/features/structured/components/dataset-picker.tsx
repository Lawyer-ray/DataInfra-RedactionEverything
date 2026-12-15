// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { Search, TableProperties, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type { StructuredConnection, StructuredDataset } from '@/services/structuredApi';
import {
  buildDatasetIdentityContexts,
  buildDatasetScopeSummary,
  compareStructuredDatasetsForReview,
  datasetIdentityContextText,
} from '../lib/dataset-utils';
import { EmptyState } from './shared';

export function DatasetPickerCard({
  datasets,
  connections,
  selectedDatasetId,
  reviewedDatasetIds,
  dirtyDatasetId,
  onSelect,
  compact,
}: {
  datasets: StructuredDataset[];
  connections?: StructuredConnection[];
  selectedDatasetId: string;
  reviewedDatasetIds?: Set<string>;
  dirtyDatasetId?: string;
  onSelect: (datasetId: string) => void;
  compact?: boolean;
}) {
  const t = useT();
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const normalizedQuery = query.trim().toLowerCase();

  const filteredDatasets = React.useMemo(
    () =>
      normalizedQuery
        ? datasets.filter((dataset) =>
            [dataset.name, dataset.source_kind, dataset.schema_name, dataset.table_name]
              .filter(Boolean)
              .some((value) => String(value).toLowerCase().includes(normalizedQuery)),
          )
        : datasets,
    [datasets, normalizedQuery],
  );
  const orderedDatasets = React.useMemo(
    () => [...filteredDatasets].sort(compareStructuredDatasetsForReview),
    [filteredDatasets],
  );
  const identityContextById = React.useMemo(
    () => buildDatasetIdentityContexts(orderedDatasets, connections ?? []),
    [connections, orderedDatasets],
  );

  // Show up to 20 datasets smoothly inside the scrollable rail before paginating
  const pageSize = compact ? 20 : 24;
  const orderedDatasetIds = React.useMemo(
    () => orderedDatasets.map((dataset) => dataset.id).join('|'),
    [orderedDatasets],
  );
  const pageCount = Math.max(1, Math.ceil(orderedDatasets.length / pageSize));
  const safePage = Math.min(page, pageCount - 1);
  const visibleDatasets = orderedDatasets.slice(safePage * pageSize, safePage * pageSize + pageSize);
  const selectedDataset = datasets.find((dataset) => dataset.id === selectedDatasetId) ?? null;

  const scopeSummary = React.useMemo(
    () => buildDatasetScopeSummary(selectedDataset, datasets, connections ?? []),
    // `t` keeps the memoized labels in sync with the active locale.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [connections, datasets, selectedDataset, t],
  );

  const reviewedCount = reviewedDatasetIds
    ? datasets.filter((dataset) => reviewedDatasetIds.has(dataset.id)).length
    : 0;

  React.useEffect(() => {
    setPage(0);
  }, [orderedDatasetIds]);

  React.useEffect(() => {
    if (!selectedDatasetId) return;
    const selectedIndex = orderedDatasets.findIndex((dataset) => dataset.id === selectedDatasetId);
    if (selectedIndex < 0) return;
    const selectedPage = Math.floor(selectedIndex / pageSize);
    setPage((current) => (current === selectedPage ? current : selectedPage));
  }, [orderedDatasetIds, orderedDatasets, pageSize, selectedDatasetId]);

  return (
    <aside className="flex min-h-0 flex-col border-b border-border bg-muted/15 lg:border-b-0 lg:border-r">
      {/* Slim header */}
      <div className="flex shrink-0 items-center justify-between gap-2 border-b border-border/80 px-3.5 py-2.5">
        <span className="text-[13px] font-semibold tracking-tight text-foreground">
          {t('structured.common.datasetsLabel')}
        </span>
        <span className="font-mono text-[11px] tabular-nums text-muted-foreground">
          {reviewedCount}/{datasets.length}
        </span>
      </div>

      {/* Quiet scope caption when grouping multi-table connection */}
      {scopeSummary ? (
        <div
          className="flex shrink-0 items-center justify-between gap-2 border-b border-border/60 px-3.5 py-1.5 text-[11px] text-muted-foreground"
          data-testid="dataset-scope-summary"
          title={scopeSummary.detail}
        >
          <span className="truncate font-medium text-foreground/80">{scopeSummary.title}</span>
          <span className="shrink-0 font-mono text-[10.5px] text-muted-foreground">
            {scopeSummary.badge}
          </span>
        </div>
      ) : null}

      {/* Compact search */}
      {datasets.length > 0 ? (
        <div className="shrink-0 border-b border-border/60 px-2.5 py-2">
          <div className="relative">
            <Search className="pointer-events-none absolute left-2.5 top-1/2 size-3.5 -translate-y-1/2 text-muted-foreground" />
            <Input
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder={t('structured.picker.searchPlaceholder')}
              className="h-8 bg-background pl-8 pr-7 text-xs"
            />
            {query ? (
              <button
                type="button"
                onClick={() => setQuery('')}
                className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-0.5 text-muted-foreground hover:text-foreground"
                aria-label={t('structured.common.clear')}
              >
                <X className="size-3" />
              </button>
            ) : null}
          </div>
        </div>
      ) : null}

      {/* Flat scrollable dataset rows */}
      <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
        {filteredDatasets.length === 0 ? (
          <EmptyState icon={TableProperties} text={t('structured.common.noDatasets')} />
        ) : (
          <div className="space-y-0.5">
            {visibleDatasets.map((dataset) => {
              const selected = selectedDatasetId === dataset.id;
              const dirty = dirtyDatasetId === dataset.id;
              const reviewed = reviewedDatasetIds?.has(dataset.id) ?? false;
              const isDb = Boolean(dataset.connection_id);
              const displayName = isDb ? dataset.table_name || dataset.name : dataset.name;
              const metaParts = [
                dataset.source_kind.toUpperCase(),
                t('structured.common.columnCount').replace('{count}', String(dataset.column_count)),
                dataset.row_count_estimate != null
                  ? t('structured.common.rowCount').replace('{count}', String(dataset.row_count_estimate))
                  : '',
              ].filter(Boolean);

              return (
                <button
                  key={dataset.id}
                  type="button"
                  onClick={() => onSelect(dataset.id)}
                  data-testid="dataset-picker-item"
                  data-dataset-name={dataset.table_name ?? dataset.name}
                  data-dataset-context={datasetIdentityContextText(
                    dataset,
                    identityContextById.get(dataset.id),
                  )}
                  className={cn(
                    'flex w-full items-start justify-between gap-2 rounded-lg px-2.5 py-2 text-left transition-colors',
                    selected
                      ? 'bg-accent text-foreground'
                      : 'text-foreground/85 hover:bg-muted/60',
                  )}
                >
                  <span className="min-w-0 flex-1">
                    <span
                      className={cn(
                        'block truncate text-[12.5px] leading-5',
                        selected ? 'font-semibold text-foreground' : 'font-medium',
                      )}
                      title={dataset.name}
                    >
                      {displayName}
                    </span>
                    <span className="block truncate font-mono text-[10.5px] leading-4 text-muted-foreground">
                      {metaParts.join(' · ')}
                    </span>
                  </span>

                  <span className="mt-1.5 flex shrink-0 items-center">
                    <span
                      className={cn(
                        'size-1.5 rounded-full',
                        dirty
                          ? 'bg-[var(--sig-warn)]'
                          : reviewed
                            ? 'bg-[var(--sig-ok)]'
                            : 'bg-border',
                      )}
                      title={
                        dirty
                          ? t('structured.picker.dirtyBadge')
                          : reviewed
                            ? t('structured.picker.savedBadge')
                            : t('structured.common.pendingReview')
                      }
                    />
                  </span>
                </button>
              );
            })}
          </div>
        )}
      </div>

      {/* Pagination only when needed */}
      {pageCount > 1 ? (
        <div className="flex shrink-0 items-center justify-between border-t border-border/70 px-3 py-1.5 text-[11px] text-muted-foreground">
          <span className="font-mono tabular-nums">
            {safePage + 1} / {pageCount}
          </span>
          <div className="flex items-center gap-1">
            <Button
              variant="ghost"
              size="sm"
              className="h-6 px-2 text-[11px]"
              disabled={safePage <= 0}
              onClick={() => setPage(safePage - 1)}
            >
              {t('structured.common.prevGroup')}
            </Button>
            <Button
              variant="ghost"
              size="sm"
              className="h-6 px-2 text-[11px]"
              disabled={safePage >= pageCount - 1}
              onClick={() => setPage(safePage + 1)}
            >
              {t('structured.common.nextGroup')}
            </Button>
          </div>
        </div>
      ) : null}
    </aside>
  );
}
