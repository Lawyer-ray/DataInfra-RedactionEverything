// Copyright 2026 DataInfra-RedactionEverything Contributors

import { Pencil, Trash2 } from 'lucide-react';
import { useT } from '@/i18n';
import { Button } from '@/components/ui/button';
import type { PipelineTypeConfig } from '../hooks/use-entity-types';

interface PipelineTypeCardProps {
  type: PipelineTypeConfig;
  onEdit: () => void;
  onDelete: () => void;
}

export function PipelineTypeCard({ type, onEdit, onDelete }: PipelineTypeCardProps) {
  const t = useT();
  const rulesCount = (type.checklist?.length || type.rules?.length || 0);
  const samplesCount = type.few_shot_samples?.length || 0;
  const hasNegative = Boolean(type.negative_prompt_enabled && type.negative_prompt?.trim());
  const hasMeta = rulesCount > 0 || samplesCount > 0 || hasNegative;

  return (
    <tr className="group transition-colors hover:bg-muted/35">
      <td className="px-4 py-2.5 align-middle">
        <div className="flex min-w-0 flex-col gap-0.5">
          <span className="truncate text-[13px] font-medium leading-5 text-foreground">
            {type.name}
          </span>
          <span className="truncate font-mono text-[11px] leading-4 text-muted-foreground/75">
            {type.id}
          </span>
        </div>
      </td>

      <td className="hidden px-3 py-2.5 align-middle md:table-cell">
        {hasMeta ? (
          <div className="flex flex-wrap items-center gap-1">
            {rulesCount > 0 && (
              <span className="inline-flex items-center rounded-md border border-border/70 bg-muted/45 px-1.5 py-0.5 text-[11px] font-medium tabular-nums text-muted-foreground">
                {t('settings.entityList.rulesCount').replace('{count}', String(rulesCount))}
              </span>
            )}
            {samplesCount > 0 && (
              <span className="inline-flex items-center rounded-md border border-border/70 bg-muted/45 px-1.5 py-0.5 text-[11px] font-medium tabular-nums text-muted-foreground">
                {t('settings.entityList.samplesCount').replace('{count}', String(samplesCount))}
              </span>
            )}
            {hasNegative && (
              <span className="inline-flex items-center rounded-md border border-border/70 bg-muted/45 px-1.5 py-0.5 text-[11px] font-medium text-muted-foreground">
                {t('settings.entityList.hasNegative')}
              </span>
            )}
          </div>
        ) : (
          <span className="text-xs text-muted-foreground/45">—</span>
        )}
      </td>

      <td className="px-3 py-2.5 align-middle">
        {type.description ? (
          <p className="text-[13px] leading-5 text-muted-foreground">{type.description}</p>
        ) : (
          <span className="text-xs text-muted-foreground/45">—</span>
        )}
      </td>

      <td className="px-4 py-2.5 text-right align-middle">
        <div className="inline-flex items-center justify-end gap-0.5">
          <Button
            size="icon"
            variant="ghost"
            className="size-7 text-muted-foreground hover:text-foreground"
            onClick={onEdit}
            aria-label={t('common.edit')}
            data-testid={`edit-pipeline-${type.id}`}
          >
            <Pencil className="size-3.5" />
          </Button>
          <Button
            size="icon"
            variant="ghost"
            className="size-7 text-muted-foreground hover:text-destructive"
            onClick={onDelete}
            aria-label={t('common.delete')}
            data-testid={`delete-pipeline-${type.id}`}
          >
            <Trash2 className="size-3.5" />
          </Button>
        </div>
      </td>
    </tr>
  );
}
