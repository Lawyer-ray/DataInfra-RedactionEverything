// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useCallback, useEffect, useState } from 'react';
import { showToast } from '@/components/Toast';
import { useT } from '@/i18n';
import { Button } from '@/components/ui/button';
import { Textarea } from '@/components/ui/textarea';
import { fetchBidConfig, saveBidConfig } from '@/services/bidApi';
import { formatBidLawFirmNames, parseBidLawFirmNames } from '@/utils/bidMode';

export function BidModePanel() {
  const t = useT();
  const [namesText, setNamesText] = useState('');
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    let cancelled = false;
    fetchBidConfig()
      .then((cfg) => {
        if (!cancelled) setNamesText(formatBidLawFirmNames(cfg.law_firm_names));
      })
      .catch(() => {
        /* keep empty on failure */
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const handleSave = useCallback(async () => {
    setSaving(true);
    try {
      const saved = await saveBidConfig(parseBidLawFirmNames(namesText));
      setNamesText(formatBidLawFirmNames(saved.law_firm_names));
      showToast(t('settings.bidMode.saved'), 'success');
    } catch {
      showToast(t('settings.bidMode.saveFailed'), 'error');
    } finally {
      setSaving(false);
    }
  }, [namesText, t]);

  return (
    <div
      className="page-surface rounded-[20px] border border-border/70 p-4 shadow-[var(--shadow-sm)]"
      data-testid="settings-bid-mode-panel"
    >
      <div className="flex flex-col gap-1">
        <h2 className="text-base font-semibold tracking-[-0.02em]">
          {t('settings.bidMode.title')}
        </h2>
        <p className="text-xs leading-5 text-muted-foreground">
          {t('settings.bidMode.desc')}
        </p>
      </div>
      <ul className="mt-3 list-disc space-y-1 pl-5 text-xs leading-5 text-muted-foreground">
        <li>{t('settings.bidMode.ruleCover')}</li>
        <li>{t('settings.bidMode.ruleCard')}</li>
        <li>{t('settings.bidMode.ruleFirm')}</li>
      </ul>
      <div className="mt-4 flex max-w-xl flex-col gap-1.5">
        <label className="text-xs font-medium text-foreground" htmlFor="bid-firm-names">
          {t('settings.bidMode.firmNamesLabel')}
        </label>
        <Textarea
          id="bid-firm-names"
          rows={4}
          value={namesText}
          disabled={loading || saving}
          onChange={(event) => setNamesText(event.target.value)}
          placeholder={t('settings.bidMode.firmNamesPlaceholder')}
          data-testid="bid-firm-names-input"
        />
        <p className="text-[11px] leading-4 text-muted-foreground">
          {t('settings.bidMode.firmNamesHint')}
        </p>
      </div>
      <div className="mt-3">
        <Button
          type="button"
          size="sm"
          disabled={loading || saving}
          onClick={() => void handleSave()}
          data-testid="bid-config-save"
        >
          {saving ? t('settings.saving') : t('settings.save')}
        </Button>
      </div>
    </div>
  );
}
