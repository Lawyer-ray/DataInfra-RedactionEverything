// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { Link } from 'react-router-dom';
import { ArrowRight, CheckCircle2, Database, Trash2 } from 'lucide-react';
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
  StructuredConnection,
  StructuredConnectionPayload,
  StructuredDataset,
} from '@/services/structuredApi';
import { DATABASE_DISCOVERY_PAGE_SIZE } from '../lib/constants';
import {
  connectionTargetLabel,
  datasetKey,
  datasetSchemaLabel,
  datasetTypeLabel,
} from '../lib/dataset-utils';
import { EmptyState, Field, ListPager } from './shared';

export function DatabaseConnectionCard({
  payload,
  connections,
  activeConnectionId,
  busy,
  onPayloadChange,
  onSelectConnection,
  onTest,
  onSave,
  onDeleteConnection,
}: {
  payload: StructuredConnectionPayload;
  connections: StructuredConnection[];
  activeConnectionId: string;
  busy: string;
  onPayloadChange: (payload: StructuredConnectionPayload) => void;
  onSelectConnection: (id: string) => void;
  onTest: () => void;
  onSave: () => void;
  onDeleteConnection: (id: string) => void;
}) {
  const t = useT();
  const isSqlite = payload.engine === 'sqlite';

  const [touched, setTouched] = React.useState<Record<string, boolean>>({});
  const [portText, setPortText] = React.useState(payload.port == null ? '' : String(payload.port));
  React.useEffect(() => {
    setPortText(payload.port == null ? '' : String(payload.port));
  }, [payload.port]);
  const markTouched = (field: string) => setTouched((current) => ({ ...current, [field]: true }));

  const hostMissing = !isSqlite && !(payload.host ?? '').trim();
  const databaseMissing = !isSqlite && !(payload.database ?? '').trim();
  const usernameMissing = !isSqlite && !(payload.username ?? '').trim();
  const trimmedPort = portText.trim();
  const portInvalid =
    !isSqlite &&
    trimmedPort !== '' &&
    (!/^\d+$/.test(trimmedPort) || Number(trimmedPort) < 1 || Number(trimmedPort) > 65535);
  const formInvalid = hostMissing || databaseMissing || usernameMissing || portInvalid;

  return (
    <section className="min-w-0 overflow-hidden rounded-xl border border-border bg-card">
      <header className="flex items-center justify-between gap-2 border-b border-border px-4 py-3">
        <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
          {t('structured.database.savedConnections')}
        </h2>
        <span className="font-mono text-[11px] tabular-nums text-muted-foreground">
          {connections.length}
        </span>
      </header>
      {connections.length === 0 ? (
        <p className="px-4 py-3 text-xs text-muted-foreground">
          {t('structured.database.noConnections')}
        </p>
      ) : (
        <div className="divide-y divide-border/60">
          {connections.map((connection) => {
            const active = connection.id === activeConnectionId;
            const target = connectionTargetLabel(connection);
            return (
              <div
                key={connection.id}
                data-testid={active ? 'db-active-connection-card' : undefined}
                className={cn(
                  'flex items-center gap-2 px-4 py-2.5 transition-colors',
                  active && 'bg-muted/30',
                )}
              >
                <button
                  type="button"
                  className="min-w-0 flex-1 text-left"
                  onClick={() => onSelectConnection(connection.id)}
                >
                  <span className="flex items-center gap-2">
                    <span
                      className={cn(
                        'size-1.5 shrink-0 rounded-full',
                        active ? 'bg-foreground' : 'bg-border-strong',
                      )}
                    />
                    <span
                      className={cn(
                        'truncate text-[13px]',
                        active ? 'font-medium text-foreground' : 'text-foreground/85',
                      )}
                      title={connection.display_name}
                    >
                      {connection.display_name}
                    </span>
                    <span className="shrink-0 font-mono text-[10.5px] uppercase text-muted-foreground">
                      {connection.engine}
                    </span>
                  </span>
                  <span
                    className="mt-0.5 block truncate pl-3.5 text-[11px] text-muted-foreground"
                    title={target}
                  >
                    {target || connection.engine.toUpperCase()}
                  </span>
                </button>
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  className="size-7 shrink-0 text-muted-foreground hover:text-destructive"
                  title={t('structured.database.removeConnection')}
                  aria-label={t('structured.database.removeCurrentConnection')}
                  data-testid={active ? 'db-delete-active-connection' : undefined}
                  disabled={Boolean(busy)}
                  onClick={() => onDeleteConnection(connection.id)}
                >
                  <Trash2 className="size-3.5" />
                </Button>
              </div>
            );
          })}
        </div>
      )}

      <div className="border-t border-border px-4 py-3">
        <h3 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
          {t('structured.database.form.title')}
        </h3>
        <p className="mt-1 text-xs text-muted-foreground">
          {t('structured.database.form.description')}
        </p>
        <form
          className="mt-3 grid gap-2.5"
          onSubmit={(event) => {
            event.preventDefault();
            if (Boolean(busy) || formInvalid) return;
            onSave();
          }}
        >
          <div className="grid grid-cols-2 gap-2">
            <Field label={t('structured.database.form.engine')}>
              <Select
                value={payload.engine}
                onValueChange={(engine) =>
                  onPayloadChange({
                    ...payload,
                    engine: engine as StructuredConnectionPayload['engine'],
                    port:
                      engine === 'postgres' ? 5432 : engine === 'mysql' ? 3306 : payload.port,
                  })
                }
              >
                <SelectTrigger className="h-8 rounded-md px-2.5 text-sm">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="sqlite">SQLite</SelectItem>
                  <SelectItem value="mysql">MySQL</SelectItem>
                  <SelectItem value="postgres">PostgreSQL</SelectItem>
                </SelectContent>
              </Select>
            </Field>
            <Field label={t('structured.database.form.name')}>
              <Input
                value={payload.display_name ?? ''}
                onChange={(event) =>
                  onPayloadChange({ ...payload, display_name: event.target.value })
                }
                placeholder={t('structured.database.form.namePlaceholder')}
              />
            </Field>
          </div>
          {isSqlite ? (
            <Field label={t('structured.database.form.sqlitePath')}>
              <Input
                value={payload.sqlite_path ?? ''}
                onChange={(event) =>
                  onPayloadChange({ ...payload, sqlite_path: event.target.value })
                }
                placeholder="D:\data\source.sqlite"
              />
            </Field>
          ) : (
            <>
              <div className="grid grid-cols-[minmax(0,1fr)_5.5rem] gap-2">
                <Field label={t('structured.database.form.host')}>
                  <Input
                    value={payload.host ?? ''}
                    className={cn(touched.host && hostMissing && 'border-destructive')}
                    onBlur={() => markTouched('host')}
                    onChange={(event) => onPayloadChange({ ...payload, host: event.target.value })}
                  />
                  {touched.host && hostMissing ? (
                    <p className="text-[11px] text-destructive">
                      {t('structured.database.form.required')}
                    </p>
                  ) : null}
                </Field>
                <Field label={t('structured.database.form.port')}>
                  <Input
                    value={portText}
                    inputMode="numeric"
                    className={cn(portInvalid && 'border-destructive')}
                    onChange={(event) => {
                      const text = event.target.value;
                      setPortText(text);
                      const trimmed = text.trim();
                      if (!trimmed) {
                        onPayloadChange({ ...payload, port: undefined });
                        return;
                      }
                      const parsed = Number(trimmed);
                      if (/^\d+$/.test(trimmed) && parsed >= 1 && parsed <= 65535) {
                        onPayloadChange({ ...payload, port: parsed });
                      }
                    }}
                  />
                  {portInvalid ? (
                    <p className="text-[11px] text-destructive">
                      {t('structured.database.form.portRange')}
                    </p>
                  ) : null}
                </Field>
              </div>
              <div className="grid grid-cols-2 gap-2">
                <Field label={t('structured.database.form.database')}>
                  <Input
                    value={payload.database ?? ''}
                    className={cn(touched.database && databaseMissing && 'border-destructive')}
                    onBlur={() => markTouched('database')}
                    onChange={(event) =>
                      onPayloadChange({ ...payload, database: event.target.value })
                    }
                  />
                  {touched.database && databaseMissing ? (
                    <p className="text-[11px] text-destructive">
                      {t('structured.database.form.required')}
                    </p>
                  ) : null}
                </Field>
                <Field label={t('structured.database.form.username')}>
                  <Input
                    value={payload.username ?? ''}
                    className={cn(touched.username && usernameMissing && 'border-destructive')}
                    onBlur={() => markTouched('username')}
                    onChange={(event) =>
                      onPayloadChange({ ...payload, username: event.target.value })
                    }
                  />
                  {touched.username && usernameMissing ? (
                    <p className="text-[11px] text-destructive">
                      {t('structured.database.form.required')}
                    </p>
                  ) : null}
                </Field>
              </div>
              <Field label={t('structured.database.form.password')}>
                <Input
                  type="password"
                  value={payload.password ?? ''}
                  onChange={(event) =>
                    onPayloadChange({ ...payload, password: event.target.value })
                  }
                />
              </Field>
            </>
          )}
          <div className="flex flex-wrap gap-2 pt-0.5">
            <Button
              type="button"
              variant="outline"
              size="sm"
              onClick={onTest}
              disabled={Boolean(busy) || formInvalid}
            >
              {busy === 'testConnection' ? t('common.testing') : t('structured.database.form.test')}
            </Button>
            <Button type="submit" size="sm" disabled={Boolean(busy) || formInvalid}>
              {busy === 'saveConnection' ? t('common.saving') : t('structured.database.form.save')}
            </Button>
          </div>
        </form>
      </div>
    </section>
  );
}

export function DiscoveredTablesCard({
  datasets,
  selected,
  mode,
  activeConnection,
  hasActiveConnection,
  busy,
  onToggle,
  onSelectAll,
  onSelectKeys,
  onClear,
  onRegister,
  onDiscover,
}: {
  datasets: StructuredDataset[];
  selected: Set<string>;
  mode: 'registered' | 'live';
  activeConnection: StructuredConnection | null;
  hasActiveConnection: boolean;
  busy: string;
  onToggle: (key: string) => void;
  onSelectAll: () => void;
  onSelectKeys: (keys: string[]) => void;
  onClear: () => void;
  onRegister: () => void;
  onDiscover: () => void;
}) {
  const t = useT();
  const isRegisteredMode = mode === 'registered';
  const hasDatasets = datasets.length > 0;
  const [query, setQuery] = React.useState('');
  const [schemaFilter, setSchemaFilter] = React.useState('__all__');
  const [page, setPage] = React.useState(0);
  const discoverySignature = React.useMemo(() => datasets.map(datasetKey).join('|'), [datasets]);
  const sortedDatasets = React.useMemo(
    () =>
      [...datasets].sort((left, right) => {
        const leftSchema = datasetSchemaLabel(left);
        const rightSchema = datasetSchemaLabel(right);
        if (leftSchema !== rightSchema) return leftSchema.localeCompare(rightSchema);
        return (left.table_name ?? left.name).localeCompare(right.table_name ?? right.name);
      }),
    [datasets],
  );
  const normalizedQuery = query.trim().toLowerCase();
  const schemaSummaries = React.useMemo(() => {
    const groups = new Map<
      string,
      { label: string; total: number; selected: number; tables: number; views: number }
    >();
    sortedDatasets.forEach((dataset) => {
      const label = datasetSchemaLabel(dataset);
      const current = groups.get(label) ?? { label, total: 0, selected: 0, tables: 0, views: 0 };
      current.total += 1;
      if (selected.has(datasetKey(dataset))) current.selected += 1;
      if (dataset.dataset_type === 'db_view') current.views += 1;
      else current.tables += 1;
      groups.set(label, current);
    });
    return Array.from(groups.values());
  }, [selected, sortedDatasets]);
  const tableCount = sortedDatasets.filter((dataset) => dataset.dataset_type !== 'db_view').length;
  const viewCount = sortedDatasets.length - tableCount;
  const schemaFilteredDatasets =
    schemaFilter === '__all__'
      ? sortedDatasets
      : sortedDatasets.filter((dataset) => datasetSchemaLabel(dataset) === schemaFilter);
  const filteredDatasets = normalizedQuery
    ? schemaFilteredDatasets.filter((dataset) =>
        [
          dataset.name,
          dataset.schema_name,
          dataset.table_name,
          dataset.dataset_type,
          dataset.source_kind,
          ...dataset.schema.map((column) => column.name),
        ]
          .filter(Boolean)
          .some((value) => String(value).toLowerCase().includes(normalizedQuery)),
      )
    : schemaFilteredDatasets;
  const hasFilter = Boolean(normalizedQuery) || schemaFilter !== '__all__';
  const pageSize = DATABASE_DISCOVERY_PAGE_SIZE;
  const pageCount = Math.max(1, Math.ceil(filteredDatasets.length / pageSize));
  const safePage = Math.min(page, pageCount - 1);
  const visibleDatasets = filteredDatasets.slice(safePage * pageSize, safePage * pageSize + pageSize);
  const schemaSummaryMap = React.useMemo(
    () => new Map(schemaSummaries.map((schema) => [schema.label, schema])),
    [schemaSummaries],
  );
  const visibleGroups = React.useMemo(() => {
    const groups = new Map<string, StructuredDataset[]>();
    visibleDatasets.forEach((dataset) => {
      const label = datasetSchemaLabel(dataset);
      groups.set(label, [...(groups.get(label) ?? []), dataset]);
    });
    return Array.from(groups, ([label, items]) => ({
      label,
      items,
      summary: schemaSummaryMap.get(label),
    }));
  }, [schemaSummaryMap, visibleDatasets]);
  const showSchemaGroupHeaders = schemaFilter === '__all__' && schemaSummaries.length > 1;

  React.useEffect(() => {
    setPage(0);
  }, [datasets.length, normalizedQuery, schemaFilter]);

  React.useEffect(() => {
    setQuery('');
    setSchemaFilter('__all__');
    setPage(0);
  }, [discoverySignature, mode]);

  return (
    <section
      className="min-w-0 overflow-hidden rounded-xl border border-border bg-card"
      data-testid="db-discovery-card"
    >
      <header className="flex flex-wrap items-start justify-between gap-3 border-b border-border px-4 py-3">
        <div className="min-w-0">
          <div className="flex min-w-0 items-center gap-2">
            <h2 className="shrink-0 text-[13px] font-semibold tracking-[-0.015em] text-foreground">
              {isRegisteredMode
                ? t('structured.database.registeredObjects')
                : t('structured.database.discoveryResult')}
            </h2>
            {activeConnection ? (
              <span
                className="truncate font-mono text-[11px] text-muted-foreground"
                title={connectionTargetLabel(activeConnection)}
              >
                {activeConnection.display_name}
              </span>
            ) : null}
          </div>
          <p className="mt-1 text-xs text-muted-foreground">
            {isRegisteredMode
              ? t('structured.database.registeredDescription')
              : t('structured.database.liveDescription')}
          </p>
        </div>
        <div className="flex shrink-0 items-center gap-2">
          {isRegisteredMode && activeConnection && hasDatasets ? (
            <Button asChild variant="ghost" size="sm">
              <Link
                to={`/structured/delivery?scope=connection&connectionId=${encodeURIComponent(activeConnection.id)}`}
              >
                {t('structured.database.deliverConnection')}
                <ArrowRight className="size-3.5" />
              </Link>
            </Button>
          ) : null}
          <Button
            variant="outline"
            size="sm"
            onClick={onDiscover}
            disabled={!hasActiveConnection || Boolean(busy)}
          >
            {busy === 'discover'
              ? t('structured.database.discovering')
              : t('structured.database.discover')}
          </Button>
        </div>
      </header>

      {!hasDatasets ? (
        <EmptyState
          icon={Database}
          text={
            hasActiveConnection
              ? isRegisteredMode
                ? t('structured.database.emptyRegistered')
                : t('structured.database.emptyLive')
              : t('structured.database.emptyNoConnection')
          }
        />
      ) : (
        <>
          <div
            className="grid gap-2 border-b border-border px-4 py-2.5"
            data-testid="db-discovery-summary"
          >
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-muted-foreground">
                <span className="font-medium text-foreground/80">
                  {isRegisteredMode
                    ? t('structured.database.registeredBadge').replace(
                        '{count}',
                        String(datasets.length),
                      )
                    : t('structured.database.objectCount').replace(
                        '{count}',
                        String(datasets.length),
                      )}
                </span>
                <span>
                  {schemaSummaries.length} Schema
                </span>
                <span>
                  {tableCount} {t('structured.database.metric.tables')}
                </span>
                <span>
                  {viewCount} {t('structured.database.metric.views')}
                </span>
                {!isRegisteredMode ? (
                  <span>
                    {t('structured.database.metric.selected')} {selected.size}
                  </span>
                ) : null}
                {hasFilter ? (
                  <span>
                    {isRegisteredMode
                      ? t('structured.database.filterSummary').replace(
                          '{count}',
                          String(filteredDatasets.length),
                        )
                      : t('structured.database.filterSummarySelected')
                          .replace('{count}', String(filteredDatasets.length))
                          .replace(
                            '{selected}',
                            String(
                              filteredDatasets.filter((dataset) =>
                                selected.has(datasetKey(dataset)),
                              ).length,
                            ),
                          )}
                  </span>
                ) : null}
              </div>
              <div className="flex min-w-0 flex-1 flex-wrap items-center justify-end gap-1.5">
                <Input
                  value={query}
                  onChange={(event) => setQuery(event.target.value)}
                  placeholder={t('structured.database.searchPlaceholder')}
                  className="h-7 w-44 min-w-0 text-xs sm:w-72"
                  data-testid="db-discovery-search"
                />
                {!isRegisteredMode ? (
                  <>
                    <Button
                      variant="outline"
                      size="sm"
                      className="h-7 px-2 text-xs"
                      onClick={
                        hasFilter
                          ? () => onSelectKeys(filteredDatasets.map(datasetKey))
                          : onSelectAll
                      }
                      disabled={filteredDatasets.length === 0 || Boolean(busy)}
                    >
                      {hasFilter
                        ? t('structured.database.selectFiltered').replace(
                            '{count}',
                            String(filteredDatasets.length),
                          )
                        : t('structured.database.selectAll')}
                    </Button>
                    <Button
                      variant="ghost"
                      size="sm"
                      className="h-7 px-2 text-xs"
                      onClick={onClear}
                      disabled={selected.size === 0 || Boolean(busy)}
                    >
                      {t('structured.common.clear')}
                    </Button>
                    <Button
                      size="sm"
                      className="h-7 px-2.5 text-xs"
                      onClick={onRegister}
                      disabled={selected.size === 0 || Boolean(busy)}
                    >
                      {busy === 'register'
                        ? t('structured.database.registering')
                        : t('structured.database.registerSelected').replace(
                            '{count}',
                            String(selected.size),
                          )}
                    </Button>
                  </>
                ) : null}
              </div>
            </div>
            {schemaSummaries.length > 1 ? (
              <div className="flex flex-wrap gap-1.5" data-testid="db-schema-filter">
                <button
                  type="button"
                  onClick={() => setSchemaFilter('__all__')}
                  aria-pressed={schemaFilter === '__all__'}
                  className={cn(
                    'rounded-full border px-2.5 py-0.5 text-[11px] transition-colors',
                    schemaFilter === '__all__'
                      ? 'border-foreground bg-background text-foreground'
                      : 'border-border text-muted-foreground hover:bg-background',
                  )}
                >
                  {t('structured.database.filterAll').replace('{count}', String(datasets.length))}
                </button>
                {schemaSummaries.map((schema) => (
                  <button
                    key={schema.label}
                    type="button"
                    onClick={() => setSchemaFilter(schema.label)}
                    aria-pressed={schemaFilter === schema.label}
                    className={cn(
                      'rounded-full border px-2.5 py-0.5 text-[11px] transition-colors',
                      schemaFilter === schema.label
                        ? 'border-foreground bg-background text-foreground'
                        : 'border-border text-muted-foreground hover:bg-background',
                    )}
                    title={t('structured.database.schemaTooltip')
                      .replace('{tables}', String(schema.tables))
                      .replace('{views}', String(schema.views))}
                  >
                    {schema.label} {schema.total}
                    {schema.selected ? (
                      <span className="ml-1 text-[var(--success-foreground)]">
                        {t('structured.common.selectedCount').replace(
                          '{count}',
                          String(schema.selected),
                        )}
                      </span>
                    ) : null}
                  </button>
                ))}
              </div>
            ) : null}
          </div>

          <div className="overflow-x-auto" data-testid="db-discovery-list">
            {filteredDatasets.length === 0 ? (
              <EmptyState icon={Database} text={t('structured.database.emptyFiltered')} />
            ) : (
              <table className="w-full table-fixed border-collapse text-left text-xs">
                <thead className="border-b border-border bg-muted/30 text-[11px] text-muted-foreground">
                  <tr>
                    <th className="w-20 whitespace-nowrap px-3 py-2 font-medium">
                      {isRegisteredMode
                        ? t('structured.database.th.status')
                        : t('structured.database.th.select')}
                    </th>
                    <th className="px-3 py-2 font-medium">
                      {t('structured.database.tablesViews')}
                    </th>
                    <th className="w-32 px-3 py-2 font-medium">
                      {t('structured.database.th.scale')}
                    </th>
                    {isRegisteredMode ? (
                      <th className="w-32 whitespace-nowrap px-3 py-2 text-right font-medium">
                        {t('structured.database.th.actions')}
                      </th>
                    ) : null}
                  </tr>
                </thead>
                <tbody className="divide-y divide-border/60">
                  {visibleGroups.map((group) => (
                    <React.Fragment key={group.label}>
                      {showSchemaGroupHeaders ? (
                        <tr className="bg-muted/20" data-testid="db-schema-group-header">
                          <td colSpan={isRegisteredMode ? 4 : 3} className="px-3 py-1.5">
                            <span className="flex min-w-0 items-center justify-between gap-3 text-[11px] text-muted-foreground">
                              <span
                                className="truncate font-medium text-foreground/80"
                                title={group.label}
                              >
                                {group.label}
                              </span>
                              <span className="shrink-0">
                                {t('structured.database.groupSummary')
                                  .replace('{tables}', String(group.summary?.tables ?? 0))
                                  .replace('{views}', String(group.summary?.views ?? 0))}
                                {group.summary?.selected
                                  ? ` · ${t('structured.common.selectedCount').replace(
                                      '{count}',
                                      String(group.summary.selected),
                                    )}`
                                  : ''}
                              </span>
                            </span>
                          </td>
                        </tr>
                      ) : null}
                      {group.items.map((dataset) => {
                        const key = datasetKey(dataset);
                        const rowsText =
                          dataset.row_count_estimate == null
                            ? t('structured.common.rowsPending')
                            : t('structured.common.rowCount').replace(
                                '{count}',
                                String(dataset.row_count_estimate),
                              );
                        const metaText = [
                          datasetSchemaLabel(dataset),
                          datasetTypeLabel(dataset),
                        ].join(' · ');
                        return (
                          <tr
                            key={key}
                            className="transition-colors hover:bg-muted/25"
                            data-testid="db-discovery-row"
                          >
                            <td className="px-3 py-2 align-middle">
                              {isRegisteredMode ? (
                                <CheckCircle2 className="size-3.5 text-[var(--success-foreground)]" />
                              ) : (
                                <Checkbox
                                  checked={selected.has(key)}
                                  onCheckedChange={() => onToggle(key)}
                                />
                              )}
                            </td>
                            <td className="px-3 py-2 align-middle">
                              <span
                                className="block truncate text-[13px] font-medium text-foreground"
                                title={dataset.name}
                              >
                                {dataset.table_name ?? dataset.name}
                              </span>
                              <span
                                className="mt-0.5 block truncate text-[11px] text-muted-foreground"
                                title={metaText}
                              >
                                {metaText}
                              </span>
                            </td>
                            <td className="px-3 py-2 align-middle text-muted-foreground">
                              <span className="block truncate">
                                {t('structured.common.columnCount').replace(
                                  '{count}',
                                  String(dataset.column_count),
                                )}
                              </span>
                              <span className="block truncate text-[11px]">{rowsText}</span>
                            </td>
                            {isRegisteredMode ? (
                              <td className="px-3 py-2 text-right align-middle">
                                <Button
                                  asChild
                                  variant="ghost"
                                  size="sm"
                                  className="h-7 px-2 text-xs"
                                >
                                  <Link
                                    to={`/structured/datasets?datasetId=${encodeURIComponent(dataset.id)}`}
                                  >
                                    {t('structured.common.goToPolicy')}
                                  </Link>
                                </Button>
                              </td>
                            ) : null}
                          </tr>
                        );
                      })}
                    </React.Fragment>
                  ))}
                </tbody>
              </table>
            )}
          </div>
          {filteredDatasets.length > pageSize ? (
            <ListPager
              label={t('structured.database.tablesViews')}
              page={safePage}
              pageCount={pageCount}
              total={filteredDatasets.length}
              pageSize={pageSize}
              visibleCount={visibleDatasets.length}
              onPageChange={setPage}
            />
          ) : null}
        </>
      )}
    </section>
  );
}
