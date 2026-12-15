// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { Link } from 'react-router-dom';
import { TableProperties } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type { StructuredConnection, StructuredDataset } from '@/services/structuredApi';
import {
  buildDatasetIdentityContexts,
  compareStructuredDatasetsForReview,
  datasetIdentityContextText,
  isDatasetDeliveryReady,
  matchesDeliveryDatasetQuery,
  policyReviewUrlForDataset,
} from '../lib/dataset-utils';
import { DatasetIdentity, EmptyState, ListPager } from './shared';

export function DeliveryDatasetCard({
  datasets,
  connections,
  selectedIds,
  onToggle,
  onSelectAll,
  onClear,
}: {
  datasets: StructuredDataset[];
  connections: StructuredConnection[];
  selectedIds: Set<string>;
  onToggle: (datasetId: string) => void;
  onSelectAll: (datasetIds?: string[]) => void;
  onClear: () => void;
}) {
  const t = useT();
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const pageSize = 5;
  const deliverableDatasets = React.useMemo(() => datasets.filter(isDatasetDeliveryReady), [datasets]);
  const deliverableIds = React.useMemo(() => new Set(deliverableDatasets.map((dataset) => dataset.id)), [deliverableDatasets]);
  const deliverableCount = deliverableDatasets.length;
  const effectiveSelectedCount = Array.from(selectedIds).filter((datasetId) => deliverableIds.has(datasetId)).length;
  const datasetListSignature = React.useMemo(
    () => datasets.map((dataset) => `${dataset.id}:${isDatasetDeliveryReady(dataset) ? 'ready' : 'pending'}`).join('|'),
    [datasets],
  );
  const orderedDatasets = React.useMemo(
    () =>
      datasets.filter((dataset) => matchesDeliveryDatasetQuery(dataset, query, connections)).sort((left, right) => {
        const leftReviewed = isDatasetDeliveryReady(left);
        const rightReviewed = isDatasetDeliveryReady(right);
        if (leftReviewed !== rightReviewed) return leftReviewed ? -1 : 1;
        return compareStructuredDatasetsForReview(left, right);
      }),
    [connections, datasets, query],
  );
  const filteredDeliverableIds = React.useMemo(
    () => orderedDatasets.filter(isDatasetDeliveryReady).map((dataset) => dataset.id),
    [orderedDatasets],
  );
  const normalizedQuery = query.trim();
  const identityContextById = React.useMemo(
    () => buildDatasetIdentityContexts(orderedDatasets, connections),
    [connections, orderedDatasets],
  );
  const pageCount = Math.max(1, Math.ceil(orderedDatasets.length / pageSize));
  const safePage = Math.min(page, pageCount - 1);
  const visibleDatasets = orderedDatasets.slice(safePage * pageSize, safePage * pageSize + pageSize);

  React.useEffect(() => {
    setPage(0);
  }, [datasetListSignature, normalizedQuery]);

  return (
    <section className="min-w-0 overflow-hidden rounded-xl border border-border bg-card">
      <header className="flex flex-wrap items-start justify-between gap-3 border-b border-border px-4 py-3">
        <div className="min-w-0">
          <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
            {t('structured.delivery.list.title')}
          </h2>
          <p className="mt-1 text-xs text-muted-foreground">
            {t('structured.delivery.list.description')}
          </p>
        </div>
        <span className="shrink-0 font-mono text-[11px] tabular-nums text-muted-foreground">
          {t('structured.delivery.list.counts')
            .replace('{deliverable}', String(deliverableCount))
            .replace('{total}', String(datasets.length))
            .replace('{selected}', String(effectiveSelectedCount))}
        </span>
      </header>
      <div className="flex flex-wrap items-center gap-2 border-b border-border px-4 py-2.5">
        <Input
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder={t('structured.delivery.list.searchPlaceholder')}
          className="h-7 min-w-44 flex-1 text-xs"
          data-testid="delivery-dataset-search"
        />
        <Button
          variant="outline"
          size="sm"
          className="h-7 px-2 text-xs"
          onClick={() => onSelectAll(normalizedQuery ? filteredDeliverableIds : undefined)}
          disabled={(normalizedQuery ? filteredDeliverableIds.length : deliverableCount) === 0}
        >
          {normalizedQuery
            ? t('structured.delivery.list.selectFiltered')
            : t('structured.delivery.list.selectDeliverable')}
        </Button>
        <Button
          variant="ghost"
          size="sm"
          className="h-7 px-2 text-xs"
          onClick={onClear}
          disabled={selectedIds.size === 0}
        >
          {t('structured.common.clear')}
        </Button>
      </div>
      {datasets.length === 0 ? (
        <EmptyState icon={TableProperties} text={t('structured.delivery.list.emptyNone')} />
      ) : orderedDatasets.length === 0 ? (
        <EmptyState icon={TableProperties} text={t('structured.delivery.list.emptyFiltered')} />
      ) : (
        <div className="divide-y divide-border/60">
          {visibleDatasets.map((dataset) => {
            const reviewed = isDatasetDeliveryReady(dataset);
            const selected = reviewed && selectedIds.has(dataset.id);
            return (
              <div
                key={dataset.id}
                data-testid="delivery-dataset-row"
                data-delivery-ready={reviewed ? 'true' : 'false'}
                data-dataset-name={dataset.table_name ?? dataset.name}
                data-dataset-context={datasetIdentityContextText(dataset, identityContextById.get(dataset.id))}
                className={cn(
                  'flex min-h-14 items-center gap-3 px-4 py-2.5 transition-colors hover:bg-muted/20',
                  selected && 'bg-muted/35',
                  !reviewed && 'text-muted-foreground',
                )}
              >
                <Checkbox
                  aria-label={t('structured.delivery.list.selectAria').replace('{name}', dataset.name)}
                  checked={selected}
                  disabled={!reviewed}
                  onCheckedChange={() => onToggle(dataset.id)}
                />
                <DatasetIdentity dataset={dataset} identityContext={identityContextById.get(dataset.id)} />
                <span className="ml-auto flex shrink-0 items-center gap-2">
                  {!reviewed ? (
                    <>
                      <span className="text-[11px] text-[var(--warning-foreground)]">
                        {t('structured.common.pendingReview')}
                      </span>
                      <Button asChild variant="ghost" size="sm" className="h-7 px-2 text-xs">
                        <Link to={policyReviewUrlForDataset(dataset, { returnToDelivery: true })}>
                          {t('structured.common.goReview')}
                        </Link>
                      </Button>
                    </>
                  ) : null}
                </span>
              </div>
            );
          })}
        </div>
      )}
      {orderedDatasets.length > pageSize ? (
        <ListPager
          label={t('structured.common.datasetsLabel')}
          page={safePage}
          pageCount={pageCount}
          total={orderedDatasets.length}
          pageSize={pageSize}
          visibleCount={visibleDatasets.length}
          onPageChange={setPage}
        />
      ) : null}
    </section>
  );
}
