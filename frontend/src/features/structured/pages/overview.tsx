// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import { StructuredMetricStrip, StructuredWorkflowPanel } from '../components/overview-cards';
import { StructuredFrame } from '../components/structured-frame';
import { useT } from '@/i18n';
import { useConnections, useDatasets } from '../hooks/use-structured-data';
import {
  compareStructuredDatasetsForReview,
  isDatasetDeliveryReady,
  isFileDataset,
} from '../lib/dataset-utils';

export function Structured() {
  return <StructuredOverview />;
}

export function StructuredOverview() {
  const t = useT();
  const datasetsState = useDatasets();
  const connectionsState = useConnections();
  const fileCount = datasetsState.datasets.filter(isFileDataset).length;
  const dbCount = datasetsState.datasets.filter((dataset) => Boolean(dataset.connection_id)).length;
  const latestDataset = datasetsState.datasets[0] ?? null;
  const pendingReviewDatasets = [...datasetsState.datasets]
    .filter((dataset) => !isDatasetDeliveryReady(dataset))
    .sort(compareStructuredDatasetsForReview);
  const deliverableDatasets = [...datasetsState.datasets]
    .filter(isDatasetDeliveryReady)
    .sort(compareStructuredDatasetsForReview);
  const nextActionDataset = pendingReviewDatasets[0] ?? latestDataset;
  const nextDeliveryDataset = deliverableDatasets[0] ?? nextActionDataset;
  const pendingReviewCount = pendingReviewDatasets.length;

  return (
    <StructuredFrame
      title={t('structured.overview.title')}
      description={t('structured.overview.description')}
    >
      <StructuredMetricStrip
        items={[
          {
            label: t('structured.overview.metric.datasets'),
            value: String(datasetsState.datasets.length),
            helper: t('structured.overview.metric.datasetsHelper'),
          },
          {
            label: t('structured.overview.metric.fileDatasets'),
            value: String(fileCount),
            helper: 'CSV / Excel / JSONL / SQLite',
          },
          {
            label: t('structured.overview.metric.dbDatasets'),
            value: String(dbCount),
            helper: 'MySQL / PostgreSQL / SQLite',
          },
          {
            label: t('structured.overview.metric.connections'),
            value: String(connectionsState.connections.length),
            helper: t('structured.overview.metric.connectionsHelper'),
          },
        ]}
      />
      <StructuredWorkflowPanel
        dataset={nextActionDataset}
        deliveryDataset={nextDeliveryDataset}
        datasetCount={datasetsState.datasets.length}
        deliverableCount={deliverableDatasets.length}
        pendingReviewCount={pendingReviewCount}
      />
    </StructuredFrame>
  );
}
