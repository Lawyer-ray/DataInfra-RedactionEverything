// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useMemo, useState } from 'react';
import { Plus, Search, X } from 'lucide-react';
import { useT } from '@/i18n';
import { cn } from '@/lib/utils';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Tabs, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { getSelectionToneClasses, type SelectionTone } from '@/ui/selectionPalette';
import {
  getPipelineTone,
  getToneColor,
  type PipelineConfig,
  type PipelineTypeConfig,
  type VisualFeatureFewShotSample,
} from '../hooks/use-entity-types';
import type { PipelineMode } from '@/services/defaultRedactionPreset';
import {
  emptyForm,
  emptyPromptRow,
  negativePromptsFromType,
  positivePromptsFromType,
  samplesFromType,
  type PipelineTypeForm,
} from './pipeline-type-form';
import { PipelineTypeCard } from './pipeline-type-card';
import { PipelineTypeDialog } from './pipeline-type-dialog';

type SettingsPipelineTab = Extract<PipelineMode, 'ocr_has' | 'visual_features'>;
type DisplayPipelineType = PipelineTypeConfig & { pipelineMode: PipelineMode };
type DisplayPipeline = Omit<PipelineConfig, 'mode' | 'types'> & {
  mode: SettingsPipelineTab;
  types: DisplayPipelineType[];
};

interface PipelineConfigPanelProps {
  loading: boolean;
  pipelines: PipelineConfig[];
  onCreateType: (
    mode: PipelineMode,
    name: string,
    desc: string,
    options?: Pick<
      PipelineTypeConfig,
      | 'rules'
      | 'checklist'
      | 'negative_prompt_enabled'
      | 'negative_prompt'
      | 'few_shot_enabled'
      | 'few_shot_samples'
    >,
  ) => Promise<boolean>;
  onUpdateType: (
    mode: string,
    typeId: string,
    update: Partial<PipelineTypeConfig> & { name: string; description?: string },
  ) => Promise<boolean>;
  onDeleteType: (mode: string, typeId: string) => void;
  onReset: () => void;
}

export function PipelineConfigPanel({
  loading,
  pipelines,
  onCreateType,
  onUpdateType,
  onDeleteType,
  onReset,
}: PipelineConfigPanelProps) {
  const t = useT();
  const [activeSub, setActiveSub] = useState<SettingsPipelineTab>('ocr_has');
  const [dialogMode, setDialogMode] = useState<PipelineMode | null>(null);
  const [editing, setEditing] = useState<{ mode: string; type: PipelineTypeConfig } | null>(null);
  const [form, setForm] = useState<PipelineTypeForm>(() => emptyForm());
  const [query, setQuery] = useState('');

  const ocrPipeline = pipelines.find((pipeline) => pipeline.mode === 'ocr_has');
  const visualPipeline = pipelines.find((pipeline) => pipeline.mode === 'visual_features');
  const ocrLabel = t('settings.pipelineDisplayName.ocr');
  const imageLabel = t('settings.pipelineDisplayName.image');
  const ocrDisplayPipeline = useMemo<DisplayPipeline | undefined>(() => {
    if (!ocrPipeline) return undefined;
    return {
      ...ocrPipeline,
      mode: 'ocr_has',
      types: ocrPipeline.types.map((type) => ({ ...type, pipelineMode: 'ocr_has' })),
    };
  }, [ocrPipeline]);
  const visualDisplayPipeline = useMemo<DisplayPipeline | undefined>(() => {
    if (!visualPipeline) return undefined;
    return {
      ...visualPipeline,
      mode: 'visual_features',
      name: imageLabel,
      description: visualPipeline.description ?? '',
      enabled: Boolean(visualPipeline.enabled),
      types: visualPipeline.types.map((type) => ({
        ...type,
        pipelineMode: 'visual_features' as PipelineMode,
      })),
    };
  }, [imageLabel, visualPipeline]);
  const activePipeline = activeSub === 'visual_features' ? visualDisplayPipeline : ocrDisplayPipeline;

  const openCreate = (mode: PipelineMode) => {
    setEditing(null);
    setForm(emptyForm());
    setDialogMode(mode);
  };

  const openEdit = (mode: string, type: PipelineTypeConfig) => {
    setEditing({ mode, type: { ...type } });
    setForm({
      name: type.name,
      description: type.description ?? '',
      rulesText: (type.rules ?? []).join('\n'),
      positivePrompts: positivePromptsFromType(type),
      negativePrompts: negativePromptsFromType(type),
      samples: samplesFromType(type),
    });
    setDialogMode(mode as PipelineMode);
  };

  const handleSave = async () => {
    if (!dialogMode || !form.name.trim()) return;

    const useVisualChecklist = dialogMode === 'visual_features';
    const positiveRows = useVisualChecklist
      ? form.positivePrompts
      : form.rulesText.split('\n').map((line) => emptyPromptRow(line));
    const checklist = positiveRows
      .map((item) => item.text.trim())
      .filter(Boolean)
      .map((rule) => ({
        rule,
        positive_prompt: null,
        negative_prompt: null,
      }));
    const rules = checklist.map((item) => item.rule);
    const negativePrompt = form.negativePrompts
      .map((item) => item.text.trim())
      .filter(Boolean)
      .join('\n');
    const samples: VisualFeatureFewShotSample[] = form.samples.map((sample) => ({
      type: sample.type,
      image: sample.image,
      label: sample.label.trim() || null,
      filename: sample.filename ?? null,
    }));
    let ok: boolean;
    if (editing) {
      ok = await onUpdateType(editing.mode, editing.type.id, {
        name: form.name.trim(),
        description: form.description.trim() || undefined,
        examples: editing.type.examples || [],
        color: getToneColor(getPipelineTone(editing.mode as PipelineMode)),
        enabled: editing.type.enabled,
        order: editing.type.order,
        rules,
        checklist,
        negative_prompt_enabled: negativePrompt.length > 0,
        negative_prompt: negativePrompt || null,
        few_shot_enabled: samples.length > 0,
        few_shot_samples: samples,
      });
    } else {
      ok = await onCreateType(dialogMode, form.name, form.description, {
        rules,
        checklist,
        negative_prompt_enabled: negativePrompt.length > 0,
        negative_prompt: negativePrompt || null,
        few_shot_enabled: samples.length > 0,
        few_shot_samples: samples,
      });
    }
    if (!ok) return;

    setDialogMode(null);
    setEditing(null);
    setForm(emptyForm());
  };

  const imageModeActive = activeSub === 'visual_features';
  const tone: SelectionTone = imageModeActive ? 'visual' : 'semantic';
  const toneClasses = getSelectionToneClasses(tone);
  const displayName = imageModeActive ? imageLabel : ocrLabel;
  const activeCount = activePipeline?.types.length ?? 0;

  const filteredTypes = useMemo(() => {
    if (!activePipeline) return [];
    const q = query.trim().toLowerCase();
    if (!q) return activePipeline.types;
    return activePipeline.types.filter(
      (type) =>
        type.name.toLowerCase().includes(q) ||
        type.id.toLowerCase().includes(q) ||
        (type.description ?? '').toLowerCase().includes(q),
    );
  }, [activePipeline, query]);

  const hasFilter = query.trim().length > 0;

  return (
    <div className="flex min-h-0 flex-1 flex-col gap-2.5 overflow-hidden">
      <div className="flex shrink-0 items-center gap-2">
        <Tabs
          value={activeSub}
          onValueChange={(value) => {
            setActiveSub(value as SettingsPipelineTab);
            setQuery('');
          }}
        >
          <TabsList>
            <TabsTrigger
              value="ocr_has"
              className="whitespace-nowrap"
              data-testid="pipeline-tab-ocr"
            >
              {ocrLabel}
              <span className="ml-1.5 font-mono text-[11px] tabular-nums text-muted-foreground">
                {ocrPipeline?.types.length ?? 0}
              </span>
            </TabsTrigger>
            <TabsTrigger
              value="visual_features"
              className="whitespace-nowrap"
              data-testid="pipeline-tab-image"
            >
              {imageLabel}
              <span className="ml-1.5 font-mono text-[11px] tabular-nums text-muted-foreground">
                {visualDisplayPipeline?.types.length ?? 0}
              </span>
            </TabsTrigger>
          </TabsList>
        </Tabs>
      </div>

      <div className="flex min-h-0 flex-1 flex-col overflow-hidden">
        <div
          className="flex max-h-full min-h-0 flex-col overflow-hidden rounded-xl border border-border bg-card"
          data-testid="vision-pipeline-panel"
        >
        {/* Toolbar */}
        <div className="flex shrink-0 flex-wrap items-center justify-between gap-2.5 border-b border-border/80 px-4 py-2.5">
          <div className="flex min-w-0 items-center gap-2">
            <span className={cn('size-1.5 shrink-0 rounded-full', toneClasses.dot)} />
            <span className="truncate text-[13.5px] font-semibold tracking-tight text-foreground">
              {displayName}
            </span>
            <span className="inline-flex items-center rounded-md border border-border/70 bg-muted/50 px-1.5 py-0.5 font-mono text-[11px] font-medium tabular-nums text-muted-foreground">
              {hasFilter ? `${filteredTypes.length} / ${activeCount}` : activeCount}
            </span>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {activeCount > 0 && (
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

            <Button
              size="sm"
              variant="outline"
              className="h-8 whitespace-nowrap text-xs"
              onClick={onReset}
              data-testid="reset-pipelines"
            >
              {t('settings.resetVisionRules')}
            </Button>
            <Button
              size="sm"
              className="h-8 gap-1 whitespace-nowrap text-xs"
              onClick={() => openCreate(activeSub)}
              data-testid="add-pipeline-type"
            >
              <Plus className="size-3.5" />
              {t('settings.addNew')}
            </Button>
          </div>
        </div>

        {/* Table body */}
        {loading ? (
          <div className="flex min-h-[160px] items-center justify-center px-6 py-10 text-center">
            <p className="text-sm text-muted-foreground">{t('settings.loadingPipeline')}</p>
          </div>
        ) : !activePipeline || activePipeline.types.length === 0 ? (
          <div className="flex min-h-[160px] items-center justify-center px-6 py-10 text-center">
            <p className="text-sm text-muted-foreground">{t('settings.noTypeConfig')}</p>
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
              onClick={() => setQuery('')}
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
                  <th className="hidden w-[180px] px-3 py-2 font-medium md:table-cell">
                    {t('settings.entityList.colConfig')}
                  </th>
                  <th className="px-3 py-2 font-medium">
                    {t('settings.entityList.colRule')}
                  </th>
                  <th className="w-[88px] px-4 py-2 text-right font-medium">
                    {t('settings.entityList.colActions')}
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border/60">
                {filteredTypes.map((type) => (
                  <PipelineTypeCard
                    key={`${type.pipelineMode}-${type.id}`}
                    type={type}
                    onEdit={() => openEdit(type.pipelineMode, type)}
                    onDelete={() => onDeleteType(type.pipelineMode, type.id)}
                  />
                ))}
              </tbody>
            </table>
          </div>
        )}

        {/* Slim footer */}
        {activeCount > 0 && (
          <div className="flex shrink-0 items-center justify-between gap-3 border-t border-border/70 bg-muted/20 px-4 py-2 text-[11.5px] text-muted-foreground">
            <span className="tabular-nums">
              {hasFilter
                ? t('settings.entityList.summaryFiltered')
                    .replace('{visible}', String(filteredTypes.length))
                    .replace('{total}', String(activeCount))
                : t('settings.entityList.summary').replace('{count}', String(activeCount))}
            </span>
          </div>
        )}
        </div>
      </div>

      <PipelineTypeDialog
        mode={dialogMode}
        isEditing={editing !== null}
        form={form}
        setForm={setForm}
        onClose={() => {
          setDialogMode(null);
          setEditing(null);
        }}
        onSave={handleSave}
      />
    </div>
  );
}
