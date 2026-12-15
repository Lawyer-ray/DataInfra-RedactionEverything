// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { RefreshCw, Trash2, Upload } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import {
  deleteStructuredDataset,
  uploadStructuredFile,
  type StructuredDataset,
} from '@/services/structuredApi';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { localizeErrorMessage } from '@/utils/localizeError';
import { DatasetRegistryCard } from '../components/files-cards';
import { StructuredFrame } from '../components/structured-frame';
import { useNotice } from '../hooks/use-notice';
import { useDatasets } from '../hooks/use-structured-data';
import { isDatasetDeliveryReady, isFileDataset } from '../lib/dataset-utils';

export function StructuredFiles() {
  const t = useT();
  const navigate = useNavigate();
  const datasetsState = useDatasets();
  const notice = useNotice();
  const [pendingDelete, setPendingDelete] = useState<StructuredDataset | null>(null);
  const fileDatasets = datasetsState.datasets.filter(isFileDataset);

  async function handleDeleteDataset(dataset: StructuredDataset) {
    setPendingDelete(null);
    await notice.run('delete', async () => {
      await deleteStructuredDataset(dataset.id);
      await datasetsState.refresh();
      notice.setMessage(
        t('structured.files.notice.deleted').replace('{name}', dataset.name),
      );
    });
  }

  async function handleUpload(files: FileList | null) {
    const fileList = Array.from(files ?? []);
    if (!fileList.length) return;
    await notice.run('upload', async () => {
      // 部分成功语义：多文件串行上传时，一个失败不吞掉已成功的
      //（曾经一处 throw 全盘报 500，成功文件也不刷新不跳转）。
      const uploaded: StructuredDataset[] = [];
      const failures: string[] = [];
      for (const file of fileList) {
        try {
          const response = await uploadStructuredFile(file);
          uploaded.push(...response.datasets);
        } catch (err) {
          failures.push(
            `${file.name}: ${localizeErrorMessage(err, 'structured.files.notice.uploadFailed')}`,
          );
        }
      }
      if (uploaded.length) {
        await datasetsState.refresh();
      }
      if (failures.length) {
        const summary = failures.join('；');
        if (uploaded.length) {
          notice.setMessage(
            t('structured.files.notice.partial')
              .replace('{ok}', String(uploaded.length))
              .replace('{fail}', String(failures.length)) + ` ${summary}`,
          );
        } else {
          throw new Error(summary);
        }
      } else {
        notice.setMessage(
          t('structured.files.notice.imported').replace('{count}', String(uploaded.length)),
        );
      }
      if (uploaded[0]) {
        navigate(
          `/structured/datasets?datasetId=${encodeURIComponent(uploaded[0].id)}&source=file&registered=${uploaded.length}`,
        );
      }
    });
  }

  return (
    <StructuredFrame
      title={t('structured.files.title')}
      description={t('structured.files.description')}
      notices={notice}
      actions={
        <Button variant="outline" size="sm" onClick={() => void datasetsState.refresh()}>
          <RefreshCw className="size-3.5" />
          {t('structured.common.refresh')}
        </Button>
      }
    >
      <section className="grid items-start gap-4 lg:grid-cols-[minmax(260px,320px)_minmax(0,1fr)]">
        <section className="overflow-hidden rounded-xl border border-border bg-card">
          <header className="border-b border-border px-4 py-3">
            <h2 className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
              {t('structured.files.import.title')}
            </h2>
            <p className="mt-1 text-xs text-muted-foreground">
              {t('structured.files.import.description')}
            </p>
          </header>
          <div className="p-4">
            <Label
              htmlFor="structured-upload"
              className="flex min-h-36 cursor-pointer flex-col items-center justify-center rounded-lg border border-dashed border-border-strong bg-muted/20 px-4 py-5 text-center transition-colors hover:border-foreground/40 hover:bg-muted/40"
            >
              <Upload className="size-5 text-muted-foreground" />
              <span className="mt-2.5 text-[13px] font-medium">
                {t('structured.files.import.choose')}
              </span>
              <span className="mt-1 text-[11px] text-muted-foreground">
                CSV / Excel / JSONL / SQLite
              </span>
            </Label>
            <Input
              id="structured-upload"
              className="hidden"
              type="file"
              multiple
              accept=".csv,.xlsx,.jsonl,.db,.sqlite"
              onChange={(event) => {
                void handleUpload(event.currentTarget.files);
                event.currentTarget.value = '';
              }}
            />
          </div>
        </section>

        <DatasetRegistryCard
          title={t('structured.files.registry.title')}
          description={t('structured.files.registry.description')}
          datasets={fileDatasets}
          emptyText={t('structured.files.registry.empty')}
          primaryAction={(dataset) => {
            const reviewed = isDatasetDeliveryReady(dataset);
            return (
              <>
                <span className="inline-flex shrink-0 items-center gap-1.5 text-[11.5px] text-muted-foreground">
                  <span
                    className={cn(
                      'size-1.5 rounded-full',
                      reviewed ? 'bg-[var(--sig-ok)]' : 'bg-[var(--sig-warn)]',
                    )}
                  />
                  {reviewed
                    ? t('structured.common.reviewed')
                    : t('structured.common.pendingReview')}
                </span>
                <Button asChild size="sm" variant="outline">
                  <Link to={`/structured/datasets?datasetId=${encodeURIComponent(dataset.id)}`}>
                    {reviewed
                      ? t('structured.common.viewPolicy')
                      : t('structured.common.goToPolicy')}
                  </Link>
                </Button>
              </>
            );
          }}
          secondaryAction={(dataset) => (
            <Button
              size="icon"
              variant="ghost"
              className="size-7 shrink-0 text-muted-foreground hover:text-destructive"
              title={t('structured.files.deleteDataset')}
              onClick={() => setPendingDelete(dataset)}
              data-testid={`delete-dataset-${dataset.id}`}
            >
              <Trash2 className="size-3.5" />
            </Button>
          )}
        />
      </section>
      <ConfirmDialog
        open={pendingDelete !== null}
        title={t('structured.files.deleteConfirmTitle')}
        message={t('structured.files.deleteConfirmMessage').replace(
          '{name}',
          pendingDelete?.name ?? '',
        )}
        danger
        onConfirm={() => {
          if (pendingDelete) void handleDeleteDataset(pendingDelete);
        }}
        onCancel={() => setPendingDelete(null)}
      />
    </StructuredFrame>
  );
}
