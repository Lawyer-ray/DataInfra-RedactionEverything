// Copyright 2026 DataInfra-RedactionEverything Contributors

import type { FC } from 'react';
import { Card } from '@/components/ui/card';
import { Switch } from '@/components/ui/switch';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Textarea } from '@/components/ui/textarea';
import { useServiceHealth, type ServicesHealth } from '@/hooks/use-service-health';
import { useT } from '@/i18n';
import type { usePlayground } from '../hooks/use-playground';
import { PlaygroundUploadDropzone } from './playground-upload-dropzone';
import { TextTypeGroups, VisionPipelines } from './playground-upload-config';
import { PresetRow, PresetSaveDialog } from './playground-upload-presets';

interface PlaygroundUploadProps {
  ctx: ReturnType<typeof usePlayground>;
}

type Service = NonNullable<ServicesHealth['services'][keyof ServicesHealth['services']]>;
type ServiceStatus = Service['status'];
type Translate = (key: string) => string;

const blockedServiceStatuses = new Set<ServiceStatus>(['offline', 'degraded']);

function serviceStatusLabel(status: ServiceStatus, t: Translate) {
  return t(`health.${status}`);
}

type ServiceKey = 'paddle_ocr' | 'has_ner' | 'visual_features';

const SERVICE_KEYS: readonly ServiceKey[] = ['paddle_ocr', 'has_ner', 'visual_features'];

interface ServiceEntry {
  key: ServiceKey;
  service: Service;
}

function serviceSummary(entries: ServiceEntry[], t: Translate) {
  return entries
    .map((entry) => `${t(`health.service.${entry.key}`)}: ${serviceStatusLabel(entry.service.status, t)}`)
    .join(', ');
}

export const PlaygroundUpload: FC<PlaygroundUploadProps> = ({ ctx }) => {
  const t = useT();
  const { health, checking } = useServiceHealth();
  const { dropzone, uploadIssue, recognition: rec } = ctx;
  const visualTypeCount =
    rec.pipelines.find((pipeline) => pipeline.mode === 'visual_features')?.types.length ?? 0;
  const selectedVisualTypeCount = rec.selectedVisualFeatureTypes.length;
  const ocrTotal = rec.pipelines.find((pipeline) => pipeline.mode === 'ocr_has')?.types.length ?? 0;
  const services: ServiceEntry[] = health
    ? SERVICE_KEYS.flatMap((key) => {
        const service = health.services[key];
        return service ? [{ key, service }] : [];
      })
    : [];
  const blockedServices = services.filter((entry) => blockedServiceStatuses.has(entry.service.status));
  const backendChecking = !health && checking;
  const backendUnavailable = !health && !checking;
  const modelServicesBlocked = blockedServices.length > 0;
  const serviceHintKey = backendUnavailable
    ? 'playground.upload.offlineHint'
    : backendChecking
      ? 'playground.upload.checkingHint'
      : 'playground.upload.modelOfflineHint';
  const serviceActionKey = backendUnavailable
    ? 'playground.upload.offlineAction'
    : backendChecking
      ? 'playground.upload.checkingAction'
      : 'playground.upload.modelOfflineAction';
  const attentionSummary = serviceSummary(blockedServices, t);
  const uploadBlocked = backendUnavailable;
  const disabledReason = uploadBlocked
    ? attentionSummary
      ? `${t(serviceHintKey)} ${attentionSummary}`
      : t(serviceHintKey)
    : undefined;

  return (
    <div
      className="grid h-full min-h-0 min-w-0 flex-1 grid-cols-1 gap-3 overflow-hidden lg:grid-cols-[minmax(0,1fr)_minmax(28rem,30rem)] lg:items-stretch xl:grid-cols-[minmax(0,1fr)_minmax(30rem,32rem)] 2xl:grid-cols-[minmax(0,1fr)_minmax(32rem,34rem)]"
      data-testid="playground-upload"
    >
      <PlaygroundUploadDropzone
        dropzone={dropzone}
        disabled={uploadBlocked}
        disabledReason={disabledReason}
        uploadIssue={uploadIssue}
      />

      <Card
        className="page-surface min-h-0 w-full shrink-0 overflow-hidden border-border/70 bg-card lg:h-full lg:max-h-full lg:self-stretch"
        data-testid="playground-type-panel"
      >
        <Tabs
          value={rec.typeTab}
          onValueChange={(value) => rec.setTypeTab(value as 'text' | 'vision')}
          className="flex h-full min-h-0 flex-col"
        >
          <div className="shrink-0 space-y-1.5 border-b border-border/70 px-3 py-2.5">
            <div className="flex items-center justify-between gap-2.5">
              <h3 className="shrink-0 text-sm font-semibold tracking-tight text-foreground">
                {t('playground.recognitionTypes')}
              </h3>
              <TabsList className="h-8 shrink-0">
                <TabsTrigger
                  value="text"
                  className="whitespace-nowrap px-2.5 text-xs"
                  data-testid="playground-tab-text"
                >
                  {t('playground.text')}
                  <span className="ml-1 font-mono text-[10px] text-muted-foreground">
                    {rec.entityTypes.length}
                  </span>
                </TabsTrigger>
                <TabsTrigger
                  value="vision"
                  className="whitespace-nowrap px-2.5 text-xs"
                  data-testid="playground-tab-vision"
                >
                  {t('playground.vision')}
                  <span className="ml-1 font-mono text-[10px] text-muted-foreground">
                    {rec.visionTypes.length}
                  </span>
                </TabsTrigger>
              </TabsList>
            </div>
            <div className="flex items-center justify-between gap-2 rounded-lg border border-border/70 bg-background/60 px-2.5 py-1.5">
              <div className="min-w-0">
                <p className="text-xs font-semibold text-foreground">
                  {t('playground.corefEnabled')}
                </p>
                <p className="text-[11px] leading-4 text-muted-foreground">
                  {t('playground.corefEnabledDesc')}
                </p>
              </div>
              <Switch
                checked={rec.corefEnabled}
                onCheckedChange={rec.setCorefEnabled}
                data-testid="playground-coref-toggle"
              />
            </div>
            <div className="rounded-lg border border-border/70 bg-background/60 px-2.5 py-2">
              <div className="flex items-start justify-between gap-2">
                <div className="min-w-0">
                  <p className="text-xs font-semibold text-foreground">{t('playground.bidMode')}</p>
                  <p className="text-[11px] leading-4 text-muted-foreground">
                    {t('playground.bidModeDesc')}
                  </p>
                </div>
                <Switch
                  checked={rec.bidMode}
                  onCheckedChange={(checked) => {
                    rec.setBidMode(checked);
                    if (checked) rec.applyBidRecognitionDefaults();
                  }}
                  data-testid="playground-bid-mode-toggle"
                />
              </div>
              {rec.bidMode && (
                <div className="mt-2 space-y-1">
                  <Textarea
                    rows={2}
                    value={rec.bidLawFirmNamesText}
                    onChange={(event) => rec.setBidLawFirmNamesText(event.target.value)}
                    placeholder={t('playground.bidLawFirmPlaceholder')}
                    className="min-h-[3rem] text-xs"
                    data-testid="playground-bid-law-firm-names"
                  />
                  <p className="text-[11px] leading-4 text-muted-foreground">
                    {t('playground.bidModeHint')}
                  </p>
                </div>
              )}
            </div>
            {(backendUnavailable ||
              backendChecking ||
              modelServicesBlocked) && (
              <div
                className="max-h-[4.75rem] space-y-1 overflow-hidden rounded-xl border border-[var(--warning-border)] bg-[var(--warning-surface)] px-2.5 py-1.5 text-[11px] leading-4 text-[var(--warning-foreground)]"
                data-testid="playground-offline-hint"
              >
                <p className="truncate" title={t(serviceHintKey)}>
                  {t(serviceHintKey)}
                </p>
                {attentionSummary && (
                  <p className="truncate" title={attentionSummary}>
                    <span className="font-medium">{t('playground.upload.affectedServices')}</span>{' '}
                    <span data-testid="playground-affected-services">{attentionSummary}</span>
                  </p>
                )}
                <p className="truncate" title={t(serviceActionKey)}>
                  <span className="font-medium">{t('playground.upload.nextAction')}</span>{' '}
                  {t(serviceActionKey)}
                </p>
              </div>
            )}
          </div>

          <div className="page-surface-body flex min-h-0 flex-1 flex-col overflow-hidden">
            <TabsContent
              value="text"
              className="mt-0 h-full min-h-0 flex-col data-[state=active]:flex"
            >
              <div className="flex shrink-0 items-center gap-2 border-b border-border/60 px-2.5 py-2">
                <PresetRow
                  label={t('playground.textPresetLabel')}
                  presets={rec.textPresetsPg}
                  activeId={rec.playgroundPresetTextId}
                  onSelect={rec.selectPlaygroundTextPresetById}
                  onSave={rec.openTextPresetDialog}
                  disabled={rec.textConfigState !== 'ready'}
                />
                <p className="shrink-0 whitespace-nowrap font-mono text-[11px] text-muted-foreground">
                  {rec.selectedTypes.length} / {rec.entityTypes.length} {t('playground.selected')}
                </p>
              </div>
              <TextTypeGroups rec={rec} />
            </TabsContent>
            <TabsContent
              value="vision"
              className="mt-0 h-full min-h-0 flex-col data-[state=active]:flex"
            >
              <div className="flex shrink-0 items-center gap-2 border-b border-border/60 px-2.5 py-2">
                <PresetRow
                  label={t('playground.visionPresetLabel')}
                  presets={rec.visionPresetsPg}
                  activeId={rec.playgroundPresetVisionId}
                  onSelect={rec.selectPlaygroundVisionPresetById}
                  onSave={rec.openVisionPresetDialog}
                  disabled={rec.visionConfigState !== 'ready'}
                />
                <p
                  className="min-w-0 shrink truncate text-right font-mono text-[11px] text-muted-foreground"
                  title={`${t('playground.ocrShort')} ${rec.selectedOcrHasTypes.length}/${ocrTotal} | ${t('playground.visualFeatureShort')} ${selectedVisualTypeCount}/${visualTypeCount}`}
                >
                  {rec.selectedOcrHasTypes.length}/{ocrTotal}
                  <span className="mx-1 text-border">|</span>
                  {selectedVisualTypeCount}/{visualTypeCount}
                </p>
              </div>
              <VisionPipelines rec={rec} />
            </TabsContent>
          </div>

        </Tabs>
      </Card>
      <PresetSaveDialog rec={rec} />
    </div>
  );
};
