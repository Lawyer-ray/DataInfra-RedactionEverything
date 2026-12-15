// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useMemo, useState } from 'react';
import { Pencil, Plus, Search, Trash2, X } from 'lucide-react';
import { useT } from '@/i18n';
import { cn } from '@/lib/utils';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Switch } from '@/components/ui/switch';
import { getSelectionToneClasses, type SelectionTone } from '@/ui/selectionPalette';
import { getEntityTypeName } from '@/config/entityTypes';
import type { EntityTypeConfig } from '../hooks/use-entity-types';

type SourceFilter = 'all' | 'system' | 'custom';

interface EntityTypeListProps {
  types: EntityTypeConfig[];
  onEdit: (type: EntityTypeConfig) => void;
  onDelete: (id: string) => void;
  onToggleCoref: (id: string, enabled: boolean) => void;
  onAdd: () => void;
  onReset: () => void;
  variant: 'regex' | 'llm';
  compact?: boolean;
}

export function EntityTypeList({
  types,
  onEdit,
  onDelete,
  onToggleCoref,
  onAdd,
  onReset,
  variant,
  compact = false,
}: EntityTypeListProps) {
  const t = useT();
  const isRegex = variant === 'regex';
  const tone: SelectionTone = isRegex ? 'regex' : 'semantic';
  const toneClasses = getSelectionToneClasses(tone);
  const panelTitle = isRegex ? t('settings.customFallbackRules') : t('settings.hasTextRules');
  const addLabel = t('settings.addNew');

  const [query, setQuery] = useState('');
  const [sourceFilter, setSourceFilter] = useState<SourceFilter>('all');

  const { systemCount, customCount } = useMemo(() => {
    let sys = 0;
    let custom = 0;
    for (const item of types) {
      if (item.id.startsWith('custom_')) custom += 1;
      else sys += 1;
    }
    return { systemCount: sys, customCount: custom };
  }, [types]);

  const effectiveSourceFilter: SourceFilter =
    customCount > 0 && systemCount > 0 ? sourceFilter : 'all';

  const filteredTypes = useMemo(() => {
    const q = query.trim().toLowerCase();
    return types.filter((type) => {
      const systemManaged = !type.id.startsWith('custom_');
      if (effectiveSourceFilter === 'system' && !systemManaged) return false;
      if (effectiveSourceFilter === 'custom' && systemManaged) return false;
      if (!q) return true;
      const displayName = (systemManaged ? getEntityTypeName(type.id) : type.name).toLowerCase();
      return (
        displayName.includes(q) ||
        type.id.toLowerCase().includes(q) ||
        (type.description ?? '').toLowerCase().includes(q) ||
        (type.regex_pattern ?? '').toLowerCase().includes(q)
      );
    });
  }, [effectiveSourceFilter, query, types]);

  const hasFilter = query.trim().length > 0 || effectiveSourceFilter !== 'all';

  return (
    <div
      className={cn(
        'flex min-h-0 w-full flex-col overflow-hidden',
        compact ? 'shrink-0' : 'flex-1',
      )}
      data-testid={`entity-type-list-${variant}`}
    >
      <div className="flex max-h-full min-h-0 w-full flex-col overflow-hidden rounded-xl border border-border bg-card">
        {/* Toolbar */}
        <div className="flex shrink-0 flex-wrap items-center justify-between gap-2.5 border-b border-border/80 px-4 py-2.5">
          <div className="flex min-w-0 items-center gap-2">
            <span className={cn('size-1.5 shrink-0 rounded-full', toneClasses.dot)} />
            <span className="truncate text-[13.5px] font-semibold tracking-tight text-foreground">
              {panelTitle}
            </span>
            <span className="inline-flex items-center rounded-md border border-border/70 bg-muted/50 px-1.5 py-0.5 font-mono text-[11px] font-medium tabular-nums text-muted-foreground">
              {hasFilter ? `${filteredTypes.length} / ${types.length}` : types.length}
            </span>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {types.length > 0 && (
              <div className="relative">
                <Search className="pointer-events-none absolute left-2.5 top-1/2 size-3.5 -translate-y-1/2 text-muted-foreground" />
                <Input
                  value={query}
                  onChange={(event) => setQuery(event.target.value)}
                  placeholder={t('settings.entityList.searchPlaceholder')}
                  className="h-8 w-44 pl-8 pr-7 text-xs sm:w-56"
                />
                {query && (
                  <button
                    type="button"
                    onClick={() => setQuery('')}
                    aria-label={t('settings.entityList.clearFilter')}
                    className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-0.5 text-muted-foreground transition-colors hover:text-foreground"
                  >
                    <X className="size-3" />
                  </button>
                )}
              </div>
            )}

            {customCount > 0 && systemCount > 0 && (
              <div className="inline-flex h-8 items-center rounded-lg border border-border/80 bg-muted/40 p-0.5 text-xs">
                {(
                  [
                    ['all', t('settings.entityList.filterAll')],
                    ['system', t('settings.entityList.systemManaged')],
                    ['custom', t('settings.entityList.custom')],
                  ] as const
                ).map(([value, label]) => (
                  <button
                    key={value}
                    type="button"
                    onClick={() => setSourceFilter(value)}
                    className={cn(
                      'rounded-md px-2 py-1 text-[11.5px] font-medium transition-colors',
                      effectiveSourceFilter === value
                        ? 'bg-background text-foreground shadow-[var(--shadow-sm)]'
                        : 'text-muted-foreground hover:text-foreground',
                    )}
                  >
                    {label}
                  </button>
                ))}
              </div>
            )}

            <Button
              size="sm"
              variant="outline"
              className="h-8 whitespace-nowrap text-xs"
              onClick={onReset}
              data-testid={`reset-${variant}-types`}
            >
              {t('settings.resetTextRules')}
            </Button>
            <Button
              size="sm"
              className="h-8 gap-1 whitespace-nowrap text-xs"
              onClick={onAdd}
              data-testid={`add-${variant}-type`}
            >
              <Plus className="size-3.5" />
              {addLabel}
            </Button>
          </div>
        </div>

        {/* Table body */}
        {types.length === 0 ? (
          <div className="flex min-h-[160px] items-center justify-center px-6 py-10 text-center">
            <p className="text-sm text-muted-foreground">
              {isRegex ? t('settings.redaction.regexEmptyInline') : t('settings.noTypeConfig')}
            </p>
          </div>
        ) : filteredTypes.length === 0 ? (
          <div className="flex min-h-[160px] flex-col items-center justify-center gap-2 px-6 py-10 text-center">
            <p className="text-sm text-muted-foreground">
              {t('settings.entityList.emptyFiltered')}
            </p>
            <Button
              size="sm"
              variant="outline"
              className="h-7 text-xs"
              onClick={() => {
                setQuery('');
                setSourceFilter('all');
              }}
            >
              {t('settings.entityList.clearFilter')}
            </Button>
          </div>
        ) : (
          <div className="min-h-0 flex-1 overflow-auto">
            <table className="w-full border-collapse text-left">
              <thead className="sticky top-0 z-10 border-b border-border/80 bg-muted/45 backdrop-blur-sm">
                <tr className="text-[11px] font-medium uppercase tracking-[0.04em] text-muted-foreground">
                  <th className="w-[210px] px-4 py-2 font-medium sm:w-[250px]">
                    {t('settings.entityList.colName')}
                  </th>
                  <th className="hidden w-[112px] px-3 py-2 font-medium sm:table-cell">
                    {t('settings.entityList.colSource')}
                  </th>
                  <th className="px-3 py-2 font-medium">
                    {isRegex ? t('settings.matchExpression') : t('settings.entityList.colRule')}
                  </th>
                  <th className="w-[104px] px-3 py-2 font-medium">
                    {t('settings.entityList.colCoref')}
                  </th>
                  <th className="w-[88px] px-4 py-2 text-right font-medium">
                    {t('settings.entityList.colActions')}
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border/60">
                {filteredTypes.map((type) => {
                  const systemManaged = !type.id.startsWith('custom_');
                  const displayName = systemManaged ? getEntityTypeName(type.id) : type.name;
                  return (
                    <tr
                      key={type.id}
                      className="group transition-colors hover:bg-muted/35"
                    >
                      <td className="px-4 py-2.5 align-middle">
                        <div className="flex min-w-0 flex-col gap-0.5">
                          <span className="truncate text-[13px] font-medium leading-5 text-foreground">
                            {displayName}
                          </span>
                          <span className="truncate font-mono text-[11px] leading-4 text-muted-foreground/75">
                            {type.id}
                          </span>
                        </div>
                      </td>

                      <td className="hidden px-3 py-2.5 align-middle sm:table-cell">
                        <span
                          className={cn(
                            'inline-flex items-center rounded-md border px-1.5 py-0.5 text-[11px] font-medium',
                            systemManaged
                              ? 'border-border/70 bg-muted/45 text-muted-foreground'
                              : 'border-foreground/20 bg-foreground/[0.06] text-foreground',
                          )}
                        >
                          {systemManaged
                            ? t('settings.entityList.systemManaged')
                            : t('settings.entityList.custom')}
                        </span>
                      </td>

                      <td className="px-3 py-2.5 align-middle">
                        {isRegex ? (
                          <code className="inline-block max-w-full break-all rounded-md border border-border/60 bg-muted/45 px-2 py-0.5 font-mono text-[12px] leading-5 text-foreground">
                            {type.regex_pattern || '—'}
                          </code>
                        ) : (
                          <div className="flex flex-col gap-1">
                            {type.description ? (
                              <p className="text-[13px] leading-5 text-muted-foreground">
                                {type.description}
                              </p>
                            ) : (
                              <span className="text-xs text-muted-foreground/45">—</span>
                            )}
                            {type.regex_pattern && (
                              <code className="w-fit max-w-full break-all rounded border border-border/60 bg-muted/45 px-1.5 py-0.5 font-mono text-[11px] text-foreground/85">
                                {type.regex_pattern}
                              </code>
                            )}
                          </div>
                        )}
                      </td>

                      <td className="px-3 py-2.5 align-middle">
                        <Switch
                          checked={type.coref_enabled !== false}
                          onCheckedChange={(checked) => onToggleCoref(type.id, checked)}
                          aria-label={t('settings.entityList.colCoref')}
                          data-testid={`coref-toggle-${type.id}`}
                        />
                      </td>

                      <td className="px-4 py-2.5 text-right align-middle">
                        <div
                          className="inline-flex items-center justify-end gap-0.5"
                          title={
                            systemManaged ? t('settings.entityList.systemReadonlyHint') : undefined
                          }
                        >
                          <Button
                            size="icon"
                            variant="ghost"
                            className={cn(
                              'size-7',
                              systemManaged
                                ? 'opacity-30'
                                : 'text-muted-foreground hover:text-foreground',
                            )}
                            disabled={systemManaged}
                            onClick={() => onEdit(type)}
                            aria-label={t('common.edit')}
                            data-testid={`edit-type-${type.id}`}
                          >
                            <Pencil className="size-3.5" />
                          </Button>
                          <Button
                            size="icon"
                            variant="ghost"
                            className={cn(
                              'size-7',
                              systemManaged
                                ? 'opacity-30'
                                : 'text-muted-foreground hover:text-destructive',
                            )}
                            disabled={systemManaged}
                            onClick={() => onDelete(type.id)}
                            aria-label={t('common.delete')}
                            data-testid={`delete-type-${type.id}`}
                          >
                            <Trash2 className="size-3.5" />
                          </Button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}

        {/* Slim footer */}
        {types.length > 0 && (
          <div className="flex shrink-0 items-center justify-between gap-3 border-t border-border/70 bg-muted/20 px-4 py-2 text-[11.5px] text-muted-foreground">
            <span className="tabular-nums">
              {hasFilter
                ? t('settings.entityList.summaryFiltered')
                    .replace('{visible}', String(filteredTypes.length))
                    .replace('{total}', String(types.length))
                : t('settings.entityList.summary').replace('{count}', String(types.length))}
            </span>
            <span className="hidden tabular-nums sm:inline">
              {t('settings.entityList.systemManaged')} {systemCount} ·{' '}
              {t('settings.entityList.custom')} {customCount}
            </span>
          </div>
        )}
      </div>
    </div>
  );
}
