// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import { Link } from 'react-router-dom';
import { ArrowRight } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type { StructuredDataset } from '@/services/structuredApi';
import { deliveryUrlForDataset } from '../lib/dataset-utils';

export function StructuredMetricStrip({
  items,
}: {
  items: Array<{ label: string; value: string; helper?: string }>;
}) {
  return (
    <section className="kpi-strip" aria-label="Structured overview metrics">
      {items.map((item) => (
        <div key={item.label} className="kpi-cell" data-testid="structured-metric-card">
          <span className="truncate text-xs text-muted-foreground">{item.label}</span>
          <span className="font-mono text-[26px] font-semibold leading-none tracking-[-0.03em] text-foreground">
            {item.value}
          </span>
          {item.helper ? (
            <span className="truncate text-[11px] text-muted-foreground/80">{item.helper}</span>
          ) : null}
        </div>
      ))}
    </section>
  );
}

export function StructuredWorkflowPanel({
  dataset,
  deliveryDataset,
  datasetCount,
  deliverableCount,
  pendingReviewCount,
}: {
  dataset: StructuredDataset | null;
  deliveryDataset: StructuredDataset | null;
  datasetCount: number;
  deliverableCount: number;
  pendingReviewCount: number;
}) {
  const t = useT();
  const hasDataset = Boolean(dataset);
  const hasPendingReview = pendingReviewCount > 0;

  const steps = [
    {
      title: t('structured.overview.path.step1.title'),
      desc:
        datasetCount > 0
          ? t('structured.overview.path.step1.descDone')
          : t('structured.overview.path.step1.descTodo'),
      done: datasetCount > 0,
      active: datasetCount === 0,
      status:
        datasetCount > 0
          ? t('structured.overview.path.step1.statusCount').replace('{count}', String(datasetCount))
          : t('structured.overview.path.step1.statusTodo'),
    },
    {
      title: t('structured.overview.path.step2.title'),
      desc:
        datasetCount === 0
          ? t('structured.overview.path.step2.descTodo')
          : pendingReviewCount > 0
            ? t('structured.overview.path.step2.descPending').replace('{count}', String(pendingReviewCount))
            : t('structured.overview.path.step2.descDone'),
      done: datasetCount > 0 && pendingReviewCount === 0,
      active: datasetCount > 0 && pendingReviewCount > 0,
      status:
        datasetCount > 0
          ? `${deliverableCount}/${datasetCount}`
          : t('structured.overview.path.step2.statusTodo'),
    },
    {
      title: t('structured.overview.path.step3.title'),
      desc:
        deliverableCount > 0
          ? t('structured.overview.path.step3.descDone')
          : t('structured.overview.path.step3.descTodo'),
      done: deliverableCount > 0,
      active: deliverableCount > 0,
      status:
        deliverableCount > 0
          ? t('structured.overview.path.step3.statusReady')
          : t('structured.common.pendingReview'),
    },
  ];

  const primaryTarget = dataset
    ? `/structured/datasets?datasetId=${encodeURIComponent(dataset.id)}`
    : '/structured/files';
  const primaryLabel = !hasDataset
    ? t('structured.overview.next.primaryImport')
    : hasPendingReview
      ? t('structured.overview.next.primaryReview')
      : t('structured.overview.next.primaryView');
  const secondaryTarget =
    deliverableCount > 0
      ? '/structured/delivery'
      : deliveryDataset
        ? deliveryUrlForDataset(deliveryDataset)
        : '/structured/database';
  const secondaryLabel =
    deliverableCount > 0
      ? t('structured.overview.next.secondaryDeliver')
      : deliveryDataset
        ? t('structured.overview.next.secondaryPrepare')
        : t('structured.overview.next.secondaryConnect');
  const nextDescription =
    datasetCount === 0
      ? t('structured.overview.next.descEmpty')
      : hasPendingReview
        ? t('structured.overview.next.descPending').replace('{count}', String(pendingReviewCount))
        : t('structured.overview.next.descDone');

  return (
    <section className="grid overflow-hidden rounded-xl border border-border bg-card lg:grid-cols-[minmax(0,1.35fr)_minmax(18rem,0.85fr)]">
      <div className="min-w-0 border-b border-border p-4 sm:p-5 lg:border-b-0 lg:border-r">
        <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
          {t('structured.overview.path.title')}
        </h2>
        <p className="mt-1 text-xs text-muted-foreground">
          {t('structured.overview.path.description')}
        </p>
        <ol className="mt-3 border-t border-border/70">
          {steps.map((step) => (
            <li
              key={step.title}
              data-testid="structured-path-step"
              data-path-title={step.title}
              className="flex items-center gap-3 border-b border-border/70 py-3 last:border-b-0"
            >
              <span
                className={cn(
                  'size-1.5 shrink-0 rounded-full',
                  step.done
                    ? 'bg-[var(--sig-ok)]'
                    : step.active
                      ? 'bg-foreground'
                      : 'bg-border-strong',
                )}
              />
              <span className="min-w-0 flex-1">
                <span
                  className={cn(
                    'block truncate text-[13px] font-medium',
                    step.done || step.active ? 'text-foreground' : 'text-muted-foreground',
                  )}
                >
                  {step.title}
                </span>
                <span className="mt-0.5 block truncate text-xs text-muted-foreground">
                  {step.desc}
                </span>
              </span>
              <span className="shrink-0 font-mono text-[11px] tabular-nums text-muted-foreground">
                {step.status}
              </span>
            </li>
          ))}
        </ol>
      </div>

      <div className="flex min-w-0 flex-col p-4 sm:p-5">
        <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
          {t('structured.overview.next.title')}
        </h2>
        <p className="mt-1 text-xs text-muted-foreground">{nextDescription}</p>
        <div className="mt-3 min-w-0">
          <span className="block text-[11px] text-muted-foreground">
            {hasPendingReview
              ? t('structured.overview.next.pendingTarget')
              : t('structured.overview.next.currentTarget')}
          </span>
          <span
            className="mt-1 block truncate text-[13px] font-medium text-foreground"
            title={dataset?.name}
          >
            {dataset?.name ?? t('structured.common.noDatasets')}
          </span>
          <span className="mt-0.5 block truncate font-mono text-[11px] text-muted-foreground">
            {dataset
              ? t('structured.common.datasetMeta')
                  .replace('{kind}', dataset.source_kind.toUpperCase())
                  .replace('{columns}', String(dataset.column_count))
                  .replace('{rows}', String(dataset.row_count_estimate ?? 0))
              : t('structured.overview.next.autoHint')}
          </span>
        </div>
        <div className="mt-auto grid gap-2 pt-4">
          <Button asChild size="sm" className="w-full justify-between">
            <Link to={primaryTarget}>
              {primaryLabel}
              <ArrowRight className="size-3.5" />
            </Link>
          </Button>
          <Button asChild variant="outline" size="sm" className="w-full justify-between">
            <Link to={secondaryTarget}>
              {secondaryLabel}
              <ArrowRight className="size-3.5" />
            </Link>
          </Button>
        </div>
      </div>
    </section>
  );
}
