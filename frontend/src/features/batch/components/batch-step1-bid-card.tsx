// Copyright 2026 DataInfra-RedactionEverything Contributors

import { memo } from 'react';
import { useT } from '@/i18n';
import { Card, CardContent } from '@/components/ui/card';
import { Textarea } from '@/components/ui/textarea';
import type { BatchWizardPersistedConfig } from '@/services/batchPipeline';
import { parseBidLawFirmNames } from '@/utils/bidMode';

export interface BatchStep1BidCardProps {
  cfg: BatchWizardPersistedConfig;
  setCfg: React.Dispatch<React.SetStateAction<BatchWizardPersistedConfig>>;
  disabled?: boolean;
}

function BatchStep1BidCardInner({ cfg, setCfg, disabled = false }: BatchStep1BidCardProps) {
  const t = useT();
  const names = parseBidLawFirmNames(cfg.bidKeepNamesText || '');

  return (
    <Card
      className="shrink-0 rounded-xl border-border/70 !bg-white shadow-[var(--shadow-sm)]"
      data-testid="batch-step1-bid-card"
    >
      <CardContent className="flex flex-col gap-2 p-3">
        <div className="flex items-center gap-2">
          <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-[var(--selection-visual-accent)]" />
          <span className="truncate text-sm font-semibold">
            {t('batchWizard.step1.bidTitle')}
          </span>
        </div>
        <p className="text-xs leading-5 text-muted-foreground">
          {t('batchWizard.step1.bidDesc')}
        </p>
        <ul className="list-disc space-y-1 pl-5 text-xs leading-5 text-muted-foreground">
          <li>{t('batchWizard.step1.bidRuleCover')}</li>
          <li>{t('batchWizard.step1.bidRuleCard')}</li>
          <li>{t('batchWizard.step1.bidRuleAllTypes')}</li>
          <li>{t('batchWizard.step1.bidRuleKeepFirm')}</li>
        </ul>
        <div className="flex flex-col gap-1">
          <label className="text-xs font-medium text-foreground" htmlFor="batch-bid-firm-names">
            {t('batchWizard.step1.bidFirmNamesLabel')}
          </label>
          <Textarea
            id="batch-bid-firm-names"
            rows={3}
            disabled={disabled}
            value={cfg.bidKeepNamesText || ''}
            onChange={(event) =>
              setCfg((current) => ({ ...current, bidKeepNamesText: event.target.value }))
            }
            placeholder={t('batchWizard.step1.bidFirmNamesPlaceholder')}
            className="text-xs"
            data-testid="batch-bid-firm-names"
          />
          <p className="text-[11px] leading-4 text-muted-foreground">
            {names.length > 0
              ? t('batchWizard.step1.bidFirmNamesCount').replace('{count}', String(names.length))
              : t('batchWizard.step1.bidFirmNamesRequired')}
          </p>
        </div>
      </CardContent>
    </Card>
  );
}

export const BatchStep1BidCard = memo(BatchStep1BidCardInner);
