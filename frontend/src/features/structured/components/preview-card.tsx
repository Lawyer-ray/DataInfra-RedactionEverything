// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { Eye } from 'lucide-react';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type {
  StructuredColumnProfile,
  StructuredPreview,
  StructuredProfile,
} from '@/services/structuredApi';
import { displayValue } from '../lib/dataset-utils';
import { EmptyState } from './shared';

export function PreviewCard({
  preview,
  profile,
  loading = false,
}: {
  preview: StructuredPreview | null;
  profile: StructuredProfile | null;
  loading?: boolean;
}) {
  const t = useT();
  const columns = React.useMemo(() => {
    if (!preview) return [];
    const profileByColumn = new Map(
      (profile?.columns ?? []).map((column, index) => [column.name, { column, index }]),
    );
    const previewOrder = new Map(preview.columns.map((column, index) => [column, index]));
    const riskWeight: Record<StructuredColumnProfile['risk_level'], number> = {
      critical: 4,
      high: 3,
      medium: 2,
      low: 1,
    };
    const redactedColumns = preview.policy
      .filter(
        (item) => item.enabled && item.action !== 'keep' && preview.columns.includes(item.column),
      )
      .map((item) => item.column)
      .sort((left, right) => {
        const leftProfile = profileByColumn.get(left);
        const rightProfile = profileByColumn.get(right);
        const leftRisk = leftProfile ? riskWeight[leftProfile.column.risk_level] : 0;
        const rightRisk = rightProfile ? riskWeight[rightProfile.column.risk_level] : 0;
        if (leftRisk !== rightRisk) return rightRisk - leftRisk;
        return (previewOrder.get(left) ?? 0) - (previewOrder.get(right) ?? 0);
      });
    const fallbackColumns = preview.columns.filter((column) => !redactedColumns.includes(column));
    return [...redactedColumns, ...fallbackColumns].slice(0, 6);
  }, [preview, profile]);

  const redactedColumnCount =
    preview?.policy.filter(
      (item) => item.enabled && item.action !== 'keep' && preview.columns.includes(item.column),
    ).length ?? 0;

  const redactedColumnSet = React.useMemo(
    () =>
      new Set(
        preview?.policy
          .filter(
            (item) =>
              item.enabled && item.action !== 'keep' && preview.columns.includes(item.column),
          )
          .map((item) => item.column) ?? [],
      ),
    [preview],
  );

  const previewStats = React.useMemo(() => {
    const changedColumns = new Set<string>();
    let changedCellCount = 0;
    let changedRedactedCellCount = 0;
    if (!preview) {
      return {
        displayedRedactedColumnCount: 0,
        changedColumns,
        changedRedactedColumnCount: 0,
        changedCellCount,
        changedRedactedCellCount,
      };
    }
    const rowCount = Math.min(preview.original_rows.length, preview.redacted_rows.length, 5);
    for (const column of preview.columns) {
      for (let rowIndex = 0; rowIndex < rowCount; rowIndex += 1) {
        const originalValue = displayValue(preview.original_rows[rowIndex]?.[column]);
        const redactedValue = displayValue(preview.redacted_rows[rowIndex]?.[column]);
        if (originalValue !== redactedValue) {
          changedColumns.add(column);
          changedCellCount += 1;
          if (redactedColumnSet.has(column)) changedRedactedCellCount += 1;
        }
      }
    }
    const displayedRedactedColumnCount = columns.filter((column) =>
      redactedColumnSet.has(column),
    ).length;
    const changedRedactedColumnCount = Array.from(changedColumns).filter((column) =>
      redactedColumnSet.has(column),
    ).length;
    return {
      displayedRedactedColumnCount,
      changedColumns,
      changedRedactedColumnCount,
      changedCellCount,
      changedRedactedCellCount,
    };
  }, [columns, preview, redactedColumnSet]);

  const previewWarning = Boolean(
    preview && redactedColumnCount > 0 && previewStats.changedRedactedColumnCount === 0,
  );

  if (!preview) {
    return (
      <div className="flex min-h-[220px] flex-1 items-center justify-center p-6">
        <EmptyState
          icon={Eye}
          text={loading ? t('structured.preview.emptyLoading') : t('structured.preview.emptyIdle')}
        />
      </div>
    );
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-hidden">
      {/* Slim 1-line validation strip */}
      <div
        className={cn(
          'flex shrink-0 flex-wrap items-center justify-between gap-2 border-b border-border/70 px-4 py-2 text-xs',
          previewWarning
            ? 'bg-[var(--warning-surface)] text-[var(--warning-foreground)]'
            : 'bg-muted/15 text-muted-foreground',
        )}
        data-testid="preview-validation"
        data-preview-changed-columns={previewStats.changedColumns.size}
        data-preview-changed-redacted-columns={previewStats.changedRedactedColumnCount}
        data-preview-changed-cells={previewStats.changedCellCount}
        data-preview-changed-redacted-cells={previewStats.changedRedactedCellCount}
      >
        <span className="inline-flex items-center gap-1.5 font-medium text-foreground">
          <span
            className={cn(
              'size-1.5 rounded-full',
              previewWarning ? 'bg-[var(--sig-warn)]' : 'bg-[var(--sig-ok)]',
            )}
          />
          <span>
            {previewWarning ? t('structured.preview.checkNeeded') : t('structured.preview.validated')}
          </span>
        </span>
        <span className="font-mono text-[11px] tabular-nums">
          {t('structured.preview.changedColumns').replace(
            '{count}',
            String(previewStats.changedColumns.size),
          )}{' '}
          ·{' '}
          {t('structured.preview.changedCells').replace(
            '{count}',
            String(previewStats.changedCellCount),
          )}
        </span>
      </div>

      {/* Spacious stacked Original vs Redacted preview */}
      <div className="grid min-h-0 flex-1 gap-3 overflow-auto p-4">
        <PreviewTable
          title={t('structured.preview.redacted')}
          columns={columns}
          rows={preview.redacted_rows}
          compareRows={preview.original_rows}
          changedColumns={previewStats.changedColumns}
          highlightChanges
        />
        <PreviewTable
          title={t('structured.preview.original')}
          columns={columns}
          rows={preview.original_rows}
        />
      </div>
    </div>
  );
}

function PreviewTable({
  title,
  columns,
  rows,
  compareRows,
  changedColumns,
  highlightChanges,
}: {
  title: string;
  columns: string[];
  rows: Array<Record<string, unknown>>;
  compareRows?: Array<Record<string, unknown>>;
  changedColumns?: Set<string>;
  highlightChanges?: boolean;
}) {
  return (
    <div className="overflow-hidden rounded-lg border border-border bg-background">
      <div className="border-b border-border/80 bg-muted/30 px-3.5 py-2 text-xs font-medium text-foreground">
        {title}
      </div>
      <div className="overflow-x-auto">
        <table className="w-full border-collapse text-left text-xs">
          <thead className="border-b border-border/70 bg-muted/20 text-[11px] text-muted-foreground">
            <tr>
              {columns.map((column) => (
                <th key={column} className="whitespace-nowrap px-3.5 py-2 font-medium">
                  {column}
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-border/50">
            {rows.slice(0, 5).map((row, index) => (
              <tr key={index} className="hover:bg-muted/20">
                {columns.map((column) => {
                  const value = displayValue(row[column]);
                  const changed =
                    Boolean(highlightChanges && compareRows && changedColumns?.has(column)) &&
                    displayValue(compareRows?.[index]?.[column]) !== value;
                  return (
                    <td
                      key={column}
                      className={cn(
                        'max-w-[220px] truncate px-3.5 py-2 font-mono text-[11.5px]',
                        changed
                          ? 'bg-[var(--span-bg)] font-medium text-foreground'
                          : 'text-muted-foreground',
                      )}
                      data-preview-changed={changed ? 'true' : undefined}
                      title={value}
                    >
                      {value}
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
