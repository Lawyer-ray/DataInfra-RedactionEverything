// Copyright 2026 DataInfra-RedactionEverything Contributors

import { RefreshCw, Trash2 } from 'lucide-react';
import { useT } from '@/i18n';
import { Button } from '@/components/ui/button';

type PageMetrics = {
  totalJobs: number;
  activeJobs: number;
  awaitingReviewItems: number;
  completedItems: number;
  riskItems: number;
};

type JobsFiltersProps = {
  onRefresh: () => void;
  onCleanup: () => void;
  refreshing: boolean;
  tableBusy: boolean;
  metrics: PageMetrics;
};

export function JobsFilters({
  onRefresh,
  onCleanup,
  refreshing,
  tableBusy,
  metrics,
}: JobsFiltersProps) {
  const t = useT();

  return (
    <section className="mb-3 grid shrink-0 gap-3 rounded-xl border border-border bg-card px-4 py-3 xl:grid-cols-[minmax(240px,0.7fr)_minmax(480px,1fr)_auto] xl:items-center">
      <div className="flex min-w-0 flex-col gap-0.5">
        <h2 className="truncate text-[15px] font-semibold tracking-[-0.02em] text-foreground">
          {t('jobs.filters.title')}
        </h2>
        <p className="truncate text-xs text-muted-foreground">{t('jobs.filters.desc')}</p>
      </div>

      <div className="grid min-w-0 grid-cols-2 gap-1.5 sm:grid-cols-3 xl:grid-cols-5">
        <MetricPill label={t('jobs.metric.totalJobs')} value={metrics.totalJobs} />
        <MetricPill label={t('jobs.metric.activeJobs')} value={metrics.activeJobs} />
        <MetricPill
          label={t('jobs.metric.awaitingReviewFiles')}
          value={metrics.awaitingReviewItems}
        />
        <MetricPill label={t('jobs.metric.completedFiles')} value={metrics.completedItems} />
        <MetricPill label={t('jobs.metric.riskFiles')} value={metrics.riskItems} tone="alert" />
      </div>

      <div className="control-cluster min-w-0 !flex-nowrap justify-start overflow-x-auto pb-1 xl:justify-end xl:pb-0">
        <Button
          variant="outline"
          size="sm"
          onClick={onRefresh}
          disabled={tableBusy}
          data-testid="jobs-refresh-btn"
          title={t('jobs.refreshTitle')}
          className="h-8 min-w-[5.5rem] shrink-0 justify-center rounded-lg px-2.5 text-xs whitespace-nowrap"
        >
          <RefreshCw data-icon="inline-start" className={refreshing ? 'animate-spin' : ''} />
          {refreshing ? t('jobs.refreshing') : t('jobs.clickRefresh')}
        </Button>

        <Button
          variant="outline"
          size="sm"
          className="h-8 shrink-0 rounded-lg border-destructive/25 px-2.5 text-xs whitespace-nowrap text-destructive hover:bg-destructive/10"
          onClick={onCleanup}
          data-testid="jobs-cleanup-btn"
        >
          <Trash2 data-icon="inline-start" />
          {t('jobs.cleanupButton')}
        </Button>
      </div>
    </section>
  );
}

function MetricPill({
  label,
  value,
  tone = 'default',
}: {
  label: string;
  value: number;
  tone?: 'default' | 'alert';
}) {
  return (
    <div className="min-w-0 rounded-lg border border-border bg-secondary/40 px-2.5 py-1.5">
      <div className="flex items-center justify-between gap-1 text-[10.5px] text-muted-foreground">
        <span className="truncate">{label}</span>
        {tone === 'alert' && value > 0 && (
          <span className="size-1.5 shrink-0 rounded-full bg-[var(--sig-err)]" />
        )}
      </div>
      <div className="mt-0.5 truncate font-mono text-sm font-semibold leading-4 text-foreground">
        {value}
      </div>
    </div>
  );
}
