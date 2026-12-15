// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import { Link } from 'react-router-dom';
import {
  ArrowRight,
  Check,
  ChevronRight,
  Eye,
  PackageCheck,
  Save,
  ShieldCheck,
  TableProperties,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { cn } from '@/lib/utils';
import { useT } from '@/i18n';
import type { StructuredDataset, StructuredPreview, StructuredProfile } from '@/services/structuredApi';
import { deliveryUrlForDataset } from '../lib/dataset-utils';
import type { FieldReviewProgress } from '../lib/policy-utils';

export function PolicyCanvas({
  dataset,
  profile,
  fieldReview,
  policyConfirmed,
  policySaved,
  preview,
  nextDatasetToReview,
  remainingDatasetReviewCount,
  busy,
  onConfirmChange,
  onAdvanceFieldReview,
  onProfile,
  onSave,
  onPreview,
  onNextDataset,
  returnDeliveryUrl,
}: {
  dataset: StructuredDataset | null;
  profile: StructuredProfile | null;
  fieldReview: FieldReviewProgress;
  policyConfirmed: boolean;
  policySaved: boolean;
  preview: StructuredPreview | null;
  nextDatasetToReview: StructuredDataset | null;
  remainingDatasetReviewCount: number;
  busy: string;
  onConfirmChange: (checked: boolean) => void;
  onAdvanceFieldReview: () => void;
  onProfile: () => void;
  onSave: () => void;
  onPreview: () => void;
  onNextDataset: () => void;
  returnDeliveryUrl: string;
}) {
  const t = useT();
  const canConfirmPolicy = Boolean(profile && fieldReview.allReviewed);
  const nextReviewLabel = dataset?.connection_id
    ? t('structured.canvas.nextTable')
    : t('structured.canvas.nextDataset');
  const reviewScopeNoun = dataset?.connection_id
    ? t('structured.canvas.scopeConnectionNoun')
    : t('structured.canvas.scopeSourceNoun');

  const nodes = [
    {
      key: 'dataset',
      title: t('structured.canvas.step.dataset'),
      done: Boolean(dataset),
      active: !dataset,
    },
    {
      key: 'profile',
      title: t('structured.canvas.step.profile'),
      done: Boolean(profile),
      active: Boolean(dataset && !profile),
    },
    {
      key: 'confirm',
      title: t('structured.canvas.step.confirm'),
      badge:
        profile && !policyConfirmed && fieldReview.totalPages > 1
          ? `${fieldReview.reviewedPages}/${fieldReview.totalPages}`
          : '',
      done: policyConfirmed,
      active: Boolean(profile && !policyConfirmed),
      confirmable: true,
    },
    {
      key: 'save',
      title: t('structured.canvas.step.save'),
      done: policySaved,
      active: Boolean(policyConfirmed && !policySaved),
    },
    {
      key: 'preview',
      title: t('structured.canvas.step.preview'),
      done: Boolean(preview || (returnDeliveryUrl && policySaved)),
      active: Boolean(policySaved && !preview && !returnDeliveryUrl),
    },
  ];

  const currentAction = !dataset
    ? {
        label: t('structured.canvas.action.selectDataset'),
        detail: t('structured.canvas.action.selectDatasetDetail'),
        Icon: TableProperties,
        disabled: true,
      }
    : !profile
      ? {
          label: t('structured.canvas.action.generateProfile'),
          detail: t('structured.canvas.action.generateProfileDetail'),
          Icon: ShieldCheck,
          onClick: onProfile,
        }
      : !fieldReview.allReviewed
        ? {
            label: fieldReview.currentPageReviewed
              ? t('structured.canvas.action.continueReview')
              : t('structured.canvas.action.confirmPage')
                  .replace('{page}', String(fieldReview.currentPage))
                  .replace('{total}', String(fieldReview.totalPages)),
            detail: fieldReview.currentPageReviewed
              ? t('structured.canvas.action.continueReviewDetail')
                  .replace('{reviewed}', String(fieldReview.reviewedPages))
                  .replace('{total}', String(fieldReview.totalPages))
              : t('structured.canvas.action.confirmPageDetail'),
            Icon: fieldReview.currentPageReviewed ? Eye : Check,
            onClick: onAdvanceFieldReview,
          }
        : !policyConfirmed
          ? {
              label: t('structured.canvas.action.confirmPolicy'),
              detail: t('structured.canvas.action.confirmPolicyDetail'),
              Icon: Check,
              onClick: () => onConfirmChange(true),
            }
          : !policySaved
            ? {
                label: t('structured.canvas.action.saveAndPreview'),
                detail: t('structured.canvas.action.saveAndPreviewDetail'),
                Icon: Save,
                onClick: onSave,
              }
            : returnDeliveryUrl
              ? {
                  label: t('structured.canvas.action.returnDelivery'),
                  detail: t('structured.canvas.action.returnDeliveryDetail'),
                  Icon: PackageCheck,
                  to: returnDeliveryUrl,
                }
              : !preview
                ? {
                    label: t('structured.canvas.action.generatePreview'),
                    detail: t('structured.canvas.action.generatePreviewDetail'),
                    Icon: Eye,
                    onClick: onPreview,
                  }
                : nextDatasetToReview
                  ? {
                      label: nextReviewLabel,
                      detail: t('structured.canvas.action.nextDatasetDetail')
                        .replace('{count}', String(remainingDatasetReviewCount))
                        .replace('{scope}', reviewScopeNoun),
                      Icon: ArrowRight,
                      onClick: onNextDataset,
                    }
                  : {
                      label: t('structured.canvas.action.enterDelivery'),
                      detail: t('structured.canvas.action.enterDeliveryDetail'),
                      Icon: PackageCheck,
                      to: deliveryUrlForDataset(dataset),
                    };

  const CurrentIcon = currentAction.Icon;
  const currentActionTo = 'to' in currentAction ? currentAction.to : null;

  return (
    <div
      className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-border bg-card px-4 py-2"
      data-testid="structured-policy-canvas"
    >
      {/* Slim horizontal 5-step progress rail */}
      <ol className="flex flex-wrap items-center gap-1 sm:gap-1.5">
        {nodes.map((node, index) => (
          <li key={node.key} className="flex items-center gap-1 sm:gap-1.5">
            <div
              data-testid={`policy-step-${node.key}`}
              className={cn(
                'inline-flex items-center gap-1.5 rounded-md px-1.5 py-1 text-xs transition-colors',
                node.active
                  ? 'font-medium text-foreground'
                  : node.done
                    ? 'text-foreground/75'
                    : 'text-muted-foreground/70',
              )}
            >
              {node.confirmable ? (
                <Checkbox
                  data-testid="policy-confirm-checkbox"
                  checked={policyConfirmed}
                  disabled={!canConfirmPolicy || Boolean(busy)}
                  onCheckedChange={(checked) => onConfirmChange(checked === true)}
                  className="size-3.5"
                />
              ) : (
                <span
                  className={cn(
                    'grid size-4 shrink-0 place-items-center rounded-full text-[10px] font-medium tabular-nums',
                    node.done
                      ? 'text-[var(--sig-ok)]'
                      : node.active
                        ? 'text-foreground'
                        : 'text-muted-foreground/70',
                  )}
                >
                  {node.done ? <Check className="size-3 stroke-[2.5]" /> : index + 1}
                </span>
              )}
              <span className="whitespace-nowrap">{node.title}</span>
              {node.badge ? (
                <span className="font-mono text-[10.5px] tabular-nums text-muted-foreground">
                  {node.badge}
                </span>
              ) : null}
            </div>
            {index < nodes.length - 1 ? (
              <ChevronRight className="size-3 shrink-0 text-muted-foreground/30" aria-hidden="true" />
            ) : null}
          </li>
        ))}
      </ol>

      {/* Single calm primary CTA */}
      <div className="flex shrink-0 items-center gap-2">
        {currentActionTo ? (
          <Button asChild size="sm" className="gap-1.5">
            <Link
              to={currentActionTo}
              data-testid="policy-current-action"
              title={currentAction.detail}
            >
              <CurrentIcon className="size-3.5" />
              <span>{currentAction.label}</span>
              <ArrowRight className="size-3.5" />
            </Link>
          </Button>
        ) : (
          <Button
            type="button"
            size="sm"
            className="gap-1.5"
            data-testid="policy-current-action"
            title={currentAction.detail}
            onClick={'onClick' in currentAction ? currentAction.onClick : undefined}
            disabled={('disabled' in currentAction && currentAction.disabled) || Boolean(busy)}
          >
            <CurrentIcon className="size-3.5" />
            <span>{currentAction.label}</span>
          </Button>
        )}
      </div>
    </div>
  );
}
