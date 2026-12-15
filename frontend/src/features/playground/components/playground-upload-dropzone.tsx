// Copyright 2026 DataInfra-RedactionEverything Contributors

import type { FC } from 'react';
import type { KeyboardEvent, MouseEvent } from 'react';
import { Button } from '@/components/ui/button';
import { useT } from '@/i18n';
import { cn } from '@/lib/utils';
import type { usePlayground } from '../hooks/use-playground';

type PlaygroundCtx = ReturnType<typeof usePlayground>;

interface PlaygroundUploadDropzoneProps {
  dropzone: PlaygroundCtx['dropzone'];
  disabled?: boolean;
  disabledReason?: string;
  uploadIssue?: string | null;
}

// 上传区只留三件事：拖放提示、支持格式、一个明确的按钮。
// 页面标题与“先确认清单再识别”的流程说明归页面头，这里不再叠 kicker / 二级标题 / 品类清单。
export const PlaygroundUploadDropzone: FC<PlaygroundUploadDropzoneProps> = ({
  dropzone,
  disabled = false,
  disabledReason,
  uploadIssue,
}) => {
  const t = useT();
  const { getRootProps, getInputProps, isDragActive, open } = dropzone;
  const handleOpenClick = (e: MouseEvent) => {
    e.stopPropagation();
    if (disabled) {
      e.preventDefault();
      return;
    }
    open();
  };
  const handleRootKeyDown = (e: KeyboardEvent) => {
    if (!disabled) return;
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      e.stopPropagation();
    }
  };

  return (
    <div
      {...getRootProps({
        onClick: handleOpenClick,
        onKeyDown: handleRootKeyDown,
        tabIndex: disabled ? -1 : 0,
      })}
      aria-label={disabledReason || t('playground.dropHere')}
      aria-disabled={disabled}
      className={cn(
        'group relative flex min-h-[18rem] min-w-0 flex-1 cursor-pointer flex-col items-center justify-center rounded-xl border border-dashed bg-secondary/35 p-8 text-center transition-colors duration-150 lg:min-h-[20rem]',
        isDragActive
          ? 'border-foreground bg-accent'
          : 'border-[var(--border-strong)] hover:border-foreground/50 hover:bg-secondary/60',
        disabled && 'cursor-not-allowed opacity-60 hover:border-[var(--border-strong)]',
      )}
      data-testid="playground-dropzone"
    >
      <input {...getInputProps({ 'aria-label': t('playground.clickToUpload'), disabled })} />
      <div
        className={cn(
          'mx-auto mb-3.5 flex size-11 items-center justify-center rounded-lg border border-border bg-background text-foreground shadow-[var(--shadow-xs)] transition-transform duration-150 group-hover:scale-[1.03]',
          isDragActive && 'scale-105',
        )}
      >
        <svg className="size-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path
            strokeLinecap="round"
            strokeLinejoin="round"
            strokeWidth={1.6}
            d="M7 16a4 4 0 01-.88-7.903A5 5 0 1115.9 6L16 6a5 5 0 011 9.9M15 13l-3-3m0 0l-3 3m3-3v12"
          />
        </svg>
      </div>
      <p className="mb-1 text-sm font-semibold tracking-[-0.015em] text-foreground">
        {t('playground.dropHere')}
      </p>
      <p className="mb-5 text-xs text-muted-foreground">{t('playground.supportedFormats')}</p>
      {uploadIssue && (
        <div
          className="mb-4 max-w-md rounded-lg border border-destructive/30 bg-destructive/10 px-3 py-2 text-xs font-medium text-destructive"
          role="alert"
          data-testid="playground-upload-issue"
        >
          {uploadIssue}
        </div>
      )}
      <Button type="button" variant="outline" size="sm" onClick={handleOpenClick} disabled={disabled}>
        <svg className="size-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M12 4v16m8-8H4" />
        </svg>
        {t('playground.clickToUpload')}
      </Button>
    </div>
  );
};
