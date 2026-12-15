// Copyright 2026 DataInfra-RedactionEverything Contributors

import { type FC, memo } from 'react';
import { ArrowUpRight, FileText, Redo2, RotateCcw, Undo2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { useT } from '@/i18n';

export interface PlaygroundToolbarProps {
  filename?: string;
  isImageMode: boolean;
  canUndo: boolean;
  canRedo: boolean;
  onUndo: () => void;
  onRedo: () => void;
  onReset: () => void;
  onPopout?: () => void;
  hintText: string;
}

export const PlaygroundToolbar: FC<PlaygroundToolbarProps> = memo(
  ({ filename, isImageMode, canUndo, canRedo, onUndo, onRedo, onReset, onPopout, hintText }) => {
    const t = useT();

    return (
      <div
        className="flex h-11 shrink-0 items-center justify-between gap-3 border-b border-border bg-background px-4"
        data-testid="playground-toolbar"
      >
        <div className="flex min-w-0 flex-1 items-center gap-2.5">
          <FileText className="size-4 shrink-0 text-muted-foreground" />
          <div className="flex min-w-0 items-baseline gap-2.5">
            <h3 className="truncate text-[13px] font-semibold tracking-[-0.015em] text-foreground">
              {filename || t('playground.title')}
            </h3>
            <p className="hidden truncate text-[11.5px] text-muted-foreground xl:block">
              {hintText}
            </p>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-1">
          {isImageMode && onPopout && (
            <Button
              variant="outline"
              size="sm"
              onClick={onPopout}
              className="h-7 whitespace-nowrap px-2.5 text-xs"
              data-testid="playground-popout-btn"
            >
              <ArrowUpRight className="size-3.5" />
              {t('playground.popout')}
            </Button>
          )}

          <Button
            variant="ghost"
            size="sm"
            onClick={onUndo}
            disabled={!canUndo}
            title={t('playground.undo')}
            data-testid="playground-undo-btn"
            className="h-7 whitespace-nowrap px-2 text-xs"
          >
            <Undo2 className="size-3.5" />
            <span className="hidden sm:inline">{t('playground.undo')}</span>
          </Button>

          <Button
            variant="ghost"
            size="sm"
            onClick={onRedo}
            disabled={!canRedo}
            title={t('playground.redo')}
            data-testid="playground-redo-btn"
            className="h-7 whitespace-nowrap px-2 text-xs"
          >
            <Redo2 className="size-3.5" />
            <span className="hidden sm:inline">{t('playground.redo')}</span>
          </Button>

          <span className="mx-1 h-3.5 w-px bg-border" aria-hidden="true" />

          <Button
            variant="ghost"
            size="sm"
            onClick={onReset}
            className="h-7 whitespace-nowrap px-2 text-xs text-muted-foreground hover:text-foreground"
            data-testid="playground-reset-btn"
          >
            <RotateCcw className="size-3.5" />
            {t('playground.reupload')}
          </Button>
        </div>
      </div>
    );
  },
);
