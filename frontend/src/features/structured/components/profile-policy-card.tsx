// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { ArrowLeft, ArrowRight, RotateCcw, Search, ShieldCheck, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type {
  StructuredColumnPolicy,
  StructuredColumnProfile,
  StructuredDataset,
  StructuredPolicyAction,
  StructuredProfile,
} from '@/services/structuredApi';
import {
  EMPTY_STRUCTURED_COLUMNS,
  FIELD_POLICY_PAGE_SIZE,
  getActionOptions,
} from '../lib/constants';
import { displayValue } from '../lib/dataset-utils';
import {
  defaultEnabledPolicyAction,
  isPolicyAdjusted,
  matchesPolicyColumnQuery,
  orderColumnsForPolicyReview,
  profileToPolicy,
  updatePolicy,
} from '../lib/policy-utils';
import { EmptyState } from './shared';

export function ProfilePolicyCard({
  dataset,
  profile,
  policy,
  fieldPage,
  currentPageReviewed,
  reviewedPageCount,
  pageCount,
  onFieldPageChange,
  onPolicyChange,
}: {
  dataset: StructuredDataset | null;
  profile: StructuredProfile | null;
  policy: StructuredColumnPolicy[];
  fieldPage: number;
  currentPageReviewed: boolean;
  reviewedPageCount: number;
  pageCount: number;
  onFieldPageChange: (page: number) => void;
  onPolicyChange: (policy: StructuredColumnPolicy[]) => void;
}) {
  const t = useT();
  const actionOptions = getActionOptions();
  const [fieldQuery, setFieldQuery] = React.useState('');
  const profileColumns = profile?.columns ?? EMPTY_STRUCTURED_COLUMNS;
  const policyByColumn = new Map(policy.map((item) => [item.column, item]));
  const reviewColumns = React.useMemo(
    () => orderColumnsForPolicyReview(profileColumns),
    [profileColumns],
  );
  const normalizedFieldQuery = fieldQuery.trim().toLowerCase();
  const matchedColumnIndexes = React.useMemo(
    () =>
      normalizedFieldQuery
        ? reviewColumns
            .map((column, index) => ({ column, index }))
            .filter(({ column }) => matchesPolicyColumnQuery(column, normalizedFieldQuery))
            .map(({ index }) => index)
        : [],
    [normalizedFieldQuery, reviewColumns],
  );
  const pageSize = FIELD_POLICY_PAGE_SIZE;
  const safePage = Math.min(fieldPage, pageCount - 1);
  const visibleColumns = reviewColumns.slice(safePage * pageSize, safePage * pageSize + pageSize);
  const visiblePolicyRows = visibleColumns.map((column) => ({
    column,
    current: policyByColumn.get(column.name) ?? profileToPolicy(column),
  }));
  const visibleRangeStart = profileColumns.length === 0 ? 0 : safePage * pageSize + 1;
  const visibleRangeEnd = Math.min(
    profileColumns.length,
    safePage * pageSize + visibleColumns.length,
  );
  const matchIndexSignature = matchedColumnIndexes.join('|');
  const autoJumpSignature = `${profile?.dataset_id ?? ''}:${normalizedFieldQuery}:${matchIndexSignature}`;
  const lastAutoJumpSignatureRef = React.useRef('');

  React.useEffect(() => {
    setFieldQuery('');
    lastAutoJumpSignatureRef.current = '';
  }, [profile?.dataset_id]);

  React.useEffect(() => {
    if (!normalizedFieldQuery || matchedColumnIndexes.length === 0) {
      lastAutoJumpSignatureRef.current = '';
      return;
    }
    if (lastAutoJumpSignatureRef.current === autoJumpSignature) return;
    lastAutoJumpSignatureRef.current = autoJumpSignature;
    const targetPage = Math.floor(matchedColumnIndexes[0] / pageSize);
    if (targetPage !== safePage) onFieldPageChange(targetPage);
  }, [
    autoJumpSignature,
    matchedColumnIndexes,
    normalizedFieldQuery,
    onFieldPageChange,
    pageSize,
    safePage,
  ]);

  function goToFieldMatch(direction: -1 | 1) {
    if (matchedColumnIndexes.length === 0) return;
    const pageStart = safePage * pageSize;
    const pageEnd = pageStart + pageSize;
    const currentMatchIndex = matchedColumnIndexes.findIndex(
      (index) => index >= pageStart && index < pageEnd,
    );
    const baseIndex = currentMatchIndex >= 0 ? currentMatchIndex : direction > 0 ? -1 : 0;
    const nextMatchIndex =
      (baseIndex + direction + matchedColumnIndexes.length) % matchedColumnIndexes.length;
    onFieldPageChange(Math.floor(matchedColumnIndexes[nextMatchIndex] / pageSize));
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-hidden">
      {/* Slim metrics + inline search toolbar */}
      {profileColumns.length > 0 ? (
        <div
          className="flex shrink-0 flex-wrap items-center justify-between gap-3 border-b border-border/70 bg-muted/15 px-4 py-2"
          data-testid="policy-summary"
        >
          <PolicySummaryMetrics
            columns={profileColumns}
            policy={policy}
            semanticInfo={profile?.semantic_inference}
          />

          <div className="flex items-center gap-1.5">
            <div className="relative">
              <Search className="pointer-events-none absolute left-2.5 top-1/2 size-3.5 -translate-y-1/2 text-muted-foreground" />
              <Input
                value={fieldQuery}
                onChange={(event) => setFieldQuery(event.target.value)}
                placeholder={t('structured.policy.searchPlaceholder')}
                className="h-7 w-44 bg-background pl-8 pr-6 text-xs sm:w-52"
                data-testid="policy-field-search"
              />
              {fieldQuery ? (
                <button
                  type="button"
                  onClick={() => setFieldQuery('')}
                  className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-0.5 text-muted-foreground hover:text-foreground"
                  aria-label={t('structured.common.clear')}
                >
                  <X className="size-3" />
                </button>
              ) : null}
            </div>

            {normalizedFieldQuery ? (
              <>
                <span
                  className="font-mono text-[11px] tabular-nums text-muted-foreground"
                  data-testid="policy-field-search-count"
                >
                  {matchedColumnIndexes.length > 0
                    ? t('structured.policy.matched').replace(
                        '{count}',
                        String(matchedColumnIndexes.length),
                      )
                    : t('structured.policy.noMatch')}
                </span>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  className="size-7 shrink-0 p-0"
                  disabled={matchedColumnIndexes.length === 0}
                  onClick={() => goToFieldMatch(-1)}
                  aria-label={t('structured.policy.prevMatch')}
                >
                  <ArrowLeft className="size-3.5" />
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  className="size-7 shrink-0 p-0"
                  disabled={matchedColumnIndexes.length === 0}
                  onClick={() => goToFieldMatch(1)}
                  aria-label={t('structured.policy.nextMatch')}
                >
                  <ArrowRight className="size-3.5" />
                </Button>
              </>
            ) : null}
          </div>
        </div>
      ) : null}

      {/* Full-width hairline table */}
      <div className="min-h-0 flex-1 overflow-auto" data-testid="policy-table-frame">
        {profileColumns.length === 0 ? (
          <div className="flex h-full min-h-[220px] items-center justify-center">
            <EmptyState
              icon={ShieldCheck}
              text={
                dataset
                  ? t('structured.policy.emptyWithDataset')
                  : t('structured.policy.emptyNoDataset')
              }
            />
          </div>
        ) : (
          <table className="w-full table-fixed border-collapse text-left" data-testid="policy-table">
            <thead className="sticky top-0 z-10 border-b border-border/80 bg-muted/45 backdrop-blur-sm">
              <tr className="text-[11px] font-medium uppercase tracking-[0.04em] text-muted-foreground">
                <th className="w-[34%] px-4 py-2 font-medium">{t('structured.policy.th.field')}</th>
                <th className="w-[16%] px-3 py-2 font-medium">{t('structured.policy.th.entity')}</th>
                <th className="w-[10%] px-3 py-2 font-medium">{t('structured.policy.th.risk')}</th>
                <th className="w-[9%] px-3 py-2 font-medium">
                  {t('structured.policy.th.confidence')}
                </th>
                <th className="w-[23%] px-3 py-2 font-medium">{t('structured.policy.th.action')}</th>
                <th className="w-[8%] px-4 py-2 text-right font-medium">
                  {t('structured.policy.th.enabled')}
                </th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border/60">
              {visiblePolicyRows.map(({ column, current }) => {
                const adjusted = isPolicyAdjusted(column, current);
                const matchesSearch = Boolean(
                  normalizedFieldQuery && matchesPolicyColumnQuery(column, normalizedFieldQuery),
                );
                const sampleText = column.sample_values.map(displayValue).join(' · ');

                return (
                  <tr
                    key={column.name}
                    className={cn(
                      'transition-colors hover:bg-muted/35',
                      matchesSearch && 'bg-accent/60',
                    )}
                    data-testid="policy-row"
                    data-policy-column={column.name}
                    data-policy-adjusted={adjusted ? 'true' : 'false'}
                    data-policy-search-match={matchesSearch ? 'true' : 'false'}
                  >
                    <td className="px-4 py-2.5 align-middle">
                      <div className="flex min-w-0 items-center gap-1.5" title={column.name}>
                        <span className="truncate text-[13px] font-medium text-foreground">
                          {column.name}
                        </span>
                        {adjusted ? (
                          <span className="shrink-0 rounded border border-[var(--warning-border)] bg-[var(--warning-surface)] px-1.5 py-0.5 text-[10px] font-medium text-[var(--warning-foreground)]">
                            {t('structured.policy.adjusted')}
                          </span>
                        ) : null}
                      </div>
                      {sampleText ? (
                        <span
                          className="mt-0.5 block truncate font-mono text-[11px] text-muted-foreground/80"
                          title={sampleText}
                        >
                          {sampleText}
                        </span>
                      ) : null}
                    </td>

                    <td className="px-3 py-2.5 align-middle">
                      <span className="block truncate font-mono text-xs text-foreground/85">
                        {column.entity_type}
                      </span>
                    </td>

                    <td className="px-3 py-2.5 align-middle">
                      <RiskPill risk={column.risk_level} />
                    </td>

                    <td className="px-3 py-2.5 align-middle font-mono text-xs tabular-nums text-muted-foreground">
                      {Math.round(column.confidence * 100)}%
                    </td>

                    <td className="px-3 py-2.5 align-middle">
                      <div className="flex min-w-0 items-center gap-1.5">
                        <Select
                          value={current.action}
                          onValueChange={(action) => {
                            const nextAction = action as StructuredPolicyAction;
                            onPolicyChange(
                              updatePolicy(policy, column, {
                                action: nextAction,
                                enabled: nextAction !== 'keep',
                              }),
                            );
                          }}
                        >
                          <SelectTrigger className="h-7 min-w-[5rem] flex-1 justify-between px-2.5 text-xs">
                            <SelectValue />
                          </SelectTrigger>
                          <SelectContent>
                            {actionOptions.map((option) => (
                              <SelectItem key={option.value} value={option.value}>
                                {option.label}
                              </SelectItem>
                            ))}
                          </SelectContent>
                        </Select>
                        {adjusted ? (
                          <Button
                            type="button"
                            variant="ghost"
                            size="icon"
                            className="size-7 shrink-0 text-muted-foreground hover:text-foreground"
                            data-testid="policy-reset-recommendation"
                            title={t('structured.policy.restore')}
                            aria-label={t('structured.policy.restore')}
                            onClick={() =>
                              onPolicyChange(updatePolicy(policy, column, profileToPolicy(column)))
                            }
                          >
                            <RotateCcw className="size-3.5" />
                          </Button>
                        ) : null}
                      </div>
                    </td>

                    <td className="px-4 py-2.5 text-right align-middle">
                      <Checkbox
                        checked={current.enabled && current.action !== 'keep'}
                        onCheckedChange={(checked) => {
                          const enabled = checked === true;
                          onPolicyChange(
                            updatePolicy(policy, column, {
                              enabled,
                              action: enabled
                                ? defaultEnabledPolicyAction(column, current)
                                : 'keep',
                            }),
                          );
                        }}
                      />
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>

      {/* Slim table footer */}
      {profileColumns.length > 0 ? (
        <div className="flex shrink-0 items-center justify-between gap-3 border-t border-border/70 bg-muted/15 px-4 py-2 text-xs text-muted-foreground">
          <div className="flex min-w-0 items-center gap-2.5">
            <span className="font-mono text-[11.5px] tabular-nums">
              {visibleRangeStart}–{visibleRangeEnd} / {profileColumns.length}
            </span>
            <span className="h-3 w-px bg-border" aria-hidden="true" />
            <span
              className="inline-flex items-center gap-1.5 text-[11.5px]"
              data-testid="policy-page-summary"
            >
              <span
                className={cn(
                  'size-1.5 rounded-full',
                  currentPageReviewed ? 'bg-[var(--sig-ok)]' : 'bg-[var(--sig-warn)]',
                )}
              />
              <span>
                {currentPageReviewed
                  ? t('structured.policy.pageConfirmed')
                  : t('structured.policy.pagePending')}
              </span>
              {pageCount > 1 ? (
                <span className="font-mono text-[11px] tabular-nums text-muted-foreground/75">
                  ({reviewedPageCount}/{pageCount})
                </span>
              ) : null}
            </span>
          </div>

          {profileColumns.length > pageSize ? (
            <div className="flex shrink-0 items-center gap-1.5">
              <Button
                variant="outline"
                size="sm"
                className="h-7 px-2.5 text-xs"
                disabled={safePage <= 0}
                onClick={() => onFieldPageChange(safePage - 1)}
              >
                {t('structured.common.prevGroup')}
              </Button>
              <Button
                variant="outline"
                size="sm"
                className="h-7 px-2.5 text-xs"
                disabled={safePage >= pageCount - 1}
                onClick={() => onFieldPageChange(safePage + 1)}
              >
                {t('structured.common.nextGroup')}
              </Button>
            </div>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}

function PolicySummaryMetrics({
  columns,
  policy,
  semanticInfo,
}: {
  columns: StructuredColumnProfile[];
  policy: StructuredColumnPolicy[];
  semanticInfo?: StructuredProfile['semantic_inference'];
}) {
  const t = useT();
  const policyByColumn = new Map(policy.map((item) => [item.column, item]));
  const policyRows = columns.map((column) => ({
    column,
    current: policyByColumn.get(column.name) ?? profileToPolicy(column),
  }));
  const redacted = policyRows.filter(
    ({ current }) => current.enabled && current.action !== 'keep',
  ).length;
  const retained = columns.length - redacted;
  const highRiskRows = policyRows.filter(({ column }) =>
    ['high', 'critical'].includes(column.risk_level),
  );
  const highRiskTotal = highRiskRows.length;
  const highRiskRedacted = highRiskRows.filter(
    ({ current }) => current.enabled && current.action !== 'keep',
  ).length;
  const highRiskRetained = Math.max(highRiskTotal - highRiskRedacted, 0);
  const adjustedCount = policyRows.filter(({ column, current }) =>
    isPolicyAdjusted(column, current),
  ).length;
  const total = Math.max(columns.length, 1);
  const redactedPct = (redacted / total) * 100;

  return (
    <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5 text-xs text-muted-foreground">
      <div className="inline-flex items-center gap-2">
        <span className="text-foreground/85">
          {t('structured.policySummary.redactedEnabled')}{' '}
          <span className="font-mono font-semibold tabular-nums text-foreground">
            {redacted}/{columns.length}
          </span>
        </span>
        <div
          className="flex h-1.5 w-20 overflow-hidden rounded-full bg-border/80"
          aria-label={t('structured.policySummary.distributionAria')
            .replace('{redacted}', String(redacted))
            .replace('{retained}', String(retained))}
          data-testid="policy-distribution"
        >
          <span className="bg-foreground transition-all" style={{ width: `${redactedPct}%` }} />
        </div>
      </div>

      {highRiskTotal > 0 ? (
        <span
          className={cn(
            'inline-flex items-center gap-1',
            highRiskRetained > 0 ? 'font-medium text-[var(--warning-foreground)]' : '',
          )}
        >
          <span>{t('structured.policySummary.highRiskHandled')}</span>
          <span className="font-mono font-medium tabular-nums">
            {highRiskRedacted}/{highRiskTotal}
          </span>
        </span>
      ) : null}

      {adjustedCount > 0 ? (
        <span className="inline-flex items-center gap-1 text-[var(--warning-foreground)]">
          <span>{t('structured.policySummary.manualAdjusted')}</span>
          <span className="font-mono font-medium tabular-nums">{adjustedCount}</span>
        </span>
      ) : null}

      {semanticInfo?.status === 'used' ? (
        <span className="hidden items-center gap-1 font-mono text-[11px] text-muted-foreground/80 xl:inline-flex">
          <span>{t('structured.semantic.used.label')}</span>
          {typeof semanticInfo.duration_ms === 'number' && semanticInfo.duration_ms > 0 ? (
            <span>· {semanticInfo.duration_ms}ms</span>
          ) : null}
        </span>
      ) : null}
    </div>
  );
}

function RiskPill({ risk }: { risk: StructuredColumnProfile['risk_level'] }) {
  const t = useT();
  const meta = {
    low: {
      label: t('structured.risk.low'),
      tone: 'border-border/80 bg-transparent text-muted-foreground',
    },
    medium: {
      label: t('structured.risk.medium'),
      tone: 'border-border bg-muted/50 text-foreground/85',
    },
    high: {
      label: t('structured.risk.high'),
      tone: 'border-[var(--warning-border)] bg-[var(--warning-surface)] text-[var(--warning-foreground)]',
    },
    critical: {
      label: t('structured.risk.critical'),
      tone: 'border-[var(--error-border)] bg-[var(--error-surface)] text-[var(--error-foreground)]',
    },
  }[risk];

  return (
    <span
      className={cn(
        'inline-flex items-center rounded-md border px-1.5 py-0.5 text-[11px] font-medium leading-none',
        meta.tone,
      )}
      title={risk}
    >
      {meta.label}
    </span>
  );
}
