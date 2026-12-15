// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { TableProperties } from 'lucide-react';
import { useT } from '@/i18n';
import type { StructuredDataset } from '@/services/structuredApi';
import { DatasetIdentity, EmptyState, ListPager } from './shared';

export function DatasetRegistryCard({
  title,
  description,
  datasets,
  emptyText,
  primaryAction,
  secondaryAction,
}: {
  title: string;
  description: string;
  datasets: StructuredDataset[];
  emptyText: string;
  primaryAction?: (dataset: StructuredDataset) => React.ReactNode;
  secondaryAction?: (dataset: StructuredDataset) => React.ReactNode;
}) {
  const t = useT();
  const [page, setPage] = React.useState(0);
  const pageSize = 6;
  const pageCount = Math.max(1, Math.ceil(datasets.length / pageSize));
  const safePage = Math.min(page, pageCount - 1);
  const visibleDatasets = datasets.slice(safePage * pageSize, safePage * pageSize + pageSize);

  React.useEffect(() => {
    setPage(0);
  }, [datasets.length]);

  return (
    <section className="min-w-0 overflow-hidden rounded-xl border border-border bg-card">
      <header className="flex items-start justify-between gap-3 border-b border-border px-4 py-3">
        <div className="min-w-0">
          <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">{title}</h2>
          <p className="mt-1 text-xs text-muted-foreground">{description}</p>
        </div>
        <span className="shrink-0 font-mono text-[11px] tabular-nums text-muted-foreground">
          {datasets.length}
        </span>
      </header>
      {datasets.length === 0 ? (
        <EmptyState icon={TableProperties} text={emptyText} />
      ) : (
        <div className="divide-y divide-border/60">
          {visibleDatasets.map((dataset) => (
            <div
              key={dataset.id}
              className="flex min-h-14 items-center justify-between gap-3 px-4 py-2.5 transition-colors hover:bg-muted/20"
            >
              <DatasetIdentity dataset={dataset} />
              <div className="flex shrink-0 items-center gap-2">
                {primaryAction?.(dataset)}
                {secondaryAction?.(dataset)}
              </div>
            </div>
          ))}
        </div>
      )}
      {datasets.length > pageSize ? (
        <ListPager
          label={t('structured.common.datasetsLabel')}
          page={safePage}
          pageCount={pageCount}
          total={datasets.length}
          pageSize={pageSize}
          visibleCount={visibleDatasets.length}
          onPageChange={setPage}
        />
      ) : null}
    </section>
  );
}
