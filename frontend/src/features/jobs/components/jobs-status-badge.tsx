// Copyright 2026 DataInfra-RedactionEverything Contributors

import { Badge } from '@/components/ui/badge';
import { cn } from '@/lib/utils';
import {
  formatAggregateJobStatus,
  getAggregateJobStatusMeta,
  type JobStatusTone,
} from '@/utils/jobStatusLabels';
import type { JobTypeApi } from '@/services/jobsApi';
import { useT } from '@/i18n';
import {
  getRedactionStateLabel,
  REDACTION_STATE_CLASS,
  type RedactionState,
} from '@/utils/redactionState';
import { toneBadgeClass } from '@/utils/toneClasses';

export function toneClass(tone: JobStatusTone): string {
  return toneBadgeClass[tone] ?? toneBadgeClass.neutral;
}

export function statusToneClass(status: string): string {
  return toneClass(getAggregateJobStatusMeta(status).tone);
}

const DOT_CLASS_BY_TONE: Record<JobStatusTone, string> = {
  success: 'bg-[var(--sig-ok)]',
  warning: 'bg-[var(--sig-warn)]',
  danger: 'bg-[var(--sig-err)]',
  brand: 'bg-foreground',
  review: 'bg-[var(--sig-warn)]',
  neutral: 'bg-[var(--sig-idle)]',
  muted: 'bg-[var(--sig-idle)]',
};

export function JobStatusBadge({ status }: { status: string }) {
  const meta = getAggregateJobStatusMeta(status);
  const dotClass = DOT_CLASS_BY_TONE[meta.tone] ?? 'bg-[var(--sig-idle)]';
  return (
    <Badge
      variant="outline"
      className="shrink-0 gap-1.5 whitespace-nowrap text-[11px] font-medium text-foreground"
      title={meta.description}
      data-testid="job-status-badge"
    >
      <span className={cn('size-1.5 rounded-full', dotClass)} aria-hidden="true" />
      {formatAggregateJobStatus(status)}
    </Badge>
  );
}

export function JobTypeBadge({ jobType }: { jobType: JobTypeApi }) {
  const t = useT();
  return (
    <Badge
      variant="secondary"
      className="shrink-0 whitespace-nowrap text-2xs font-semibold"
      data-testid="job-type-badge"
    >
      {jobType === 'structured_batch' ? t('jobs.structuredTask') : t('jobs.batchTask')}
    </Badge>
  );
}

export function RedactionStateBadge({ state }: { state: RedactionState }) {
  const dotClass =
    state === 'redacted'
      ? 'bg-[var(--sig-ok)]'
      : state === 'awaiting_review'
        ? 'bg-[var(--sig-warn)]'
        : 'bg-[var(--sig-idle)]';
  return (
    <Badge
      variant="outline"
      className={cn(
        'shrink-0 gap-1.5 whitespace-nowrap text-[11px] font-medium text-foreground',
        !REDACTION_STATE_CLASS[state] && 'text-muted-foreground',
      )}
      data-testid="redaction-state-badge"
    >
      <span className={cn('size-1.5 rounded-full', dotClass)} aria-hidden="true" />
      {getRedactionStateLabel(state)}
    </Badge>
  );
}
