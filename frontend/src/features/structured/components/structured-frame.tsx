// Copyright 2026 DataInfra-RedactionEverything Contributors
// SPDX-License-Identifier: Apache-2.0

import React from 'react';
import { Alert, AlertDescription } from '@/components/ui/alert';
import { cn } from '@/lib/utils';
import type { NoticeState } from '../hooks/use-notice';

export function StructuredFrame({
  title,
  description,
  actions,
  notices,
  fit,
  children,
}: {
  title: string;
  description: string;
  actions?: React.ReactNode;
  notices?: NoticeState;
  fit?: boolean;
  children: React.ReactNode;
}) {
  return (
    <div className="saas-page flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden bg-background">
      <div className="page-shell !max-w-[min(100%,1920px)] !px-4 !py-4 sm:!px-6 sm:!py-5">
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-hidden">
          <header className="flex flex-none flex-wrap items-end justify-between gap-3">
            <div className="min-w-0">
              <h1 className="truncate text-[21px] font-semibold leading-tight tracking-[-0.03em] text-foreground">
                {title}
              </h1>
              {description ? (
                <p className="mt-1 max-w-3xl text-[13px] text-muted-foreground">{description}</p>
              ) : null}
            </div>
            {actions ? (
              <div className="flex shrink-0 items-center gap-2">{actions}</div>
            ) : null}
          </header>
          <NoticeStack notices={notices} />
          <main className={cn('min-h-0 flex-1', fit ? 'overflow-hidden' : 'overflow-auto')}>
            <div className={cn('grid gap-4', fit ? 'h-full min-h-0' : 'pb-4')}>{children}</div>
          </main>
        </div>
      </div>
    </div>
  );
}

function NoticeStack({ notices }: { notices?: NoticeState }) {
  if (!notices) return null;
  return (
    <>
      {notices.error ? (
        <Alert variant="destructive" className="flex-none py-2">
          <AlertDescription className="text-xs">{notices.error}</AlertDescription>
        </Alert>
      ) : null}
      {notices.message ? (
        <Alert className="flex-none py-2">
          <AlertDescription className="text-xs">{notices.message}</AlertDescription>
        </Alert>
      ) : null}
    </>
  );
}
