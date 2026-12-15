// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useCallback, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { ArrowRight, RefreshCw } from 'lucide-react';
import { useI18n, useT } from '@/i18n';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils';
import { useServiceHealth, type ServicesHealth } from '@/hooks/use-service-health';
import { fileApi } from '@/services/api';
import { listJobs } from '@/services/jobsApi';
import { buildPreviewBatchRoute } from '@/features/batch/lib/batch-preview-fixtures';
import { hasAnyBatchModeReady } from '@/features/batch/lib/batch-mode-readiness';

function Sparkline({ points }: { points: number[] }) {
  const w = 60;
  const h = 20;
  const max = Math.max(...points);
  const min = Math.min(...points);
  const span = max - min || 1;
  const coords = points
    .map((v, i) => `${((i / (points.length - 1)) * w).toFixed(1)},${(h - 3 - ((v - min) / span) * (h - 6)).toFixed(1)}`)
    .join(' ');
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} fill="none" aria-hidden="true">
      <polyline
        points={coords}
        stroke="currentColor"
        strokeWidth="1.35"
        strokeLinecap="round"
        strokeLinejoin="round"
        opacity="0.4"
      />
    </svg>
  );
}

export function StartPage() {
  const t = useT();
  const locale = useI18n((s) => s.locale);
  const { health, checking, roundTripMs, refresh } = useServiceHealth();
  const liveAvailable = hasAnyBatchModeReady(health, checking);
  const liveReady = Boolean(health?.all_online && !checking);
  const backendDown = Boolean(!health && !checking);
  const degraded = Boolean(health && !health.all_online && !checking);
  const liveBlockedReason = liveAvailable
    ? null
    : backendDown
      ? t('batchHub.liveDisabledBackend')
      : degraded
        ? t('batchHub.liveDisabledModels')
        : t('start.pathDesc.checking');

  const { data: recentData } = useQuery({
    queryKey: ['start-recent-files'],
    queryFn: () => fileApi.list(1, 5),
    staleTime: 20_000,
    retry: false,
  });

  const { data: jobsData } = useQuery({
    queryKey: ['start-recent-jobs'],
    queryFn: () => listJobs({ page: 1, page_size: 4 }),
    staleTime: 20_000,
    retry: false,
  });

  const recentFiles = recentData?.files ?? [];
  const fileStats = recentData?.stats;
  const jobs = jobsData?.jobs ?? [];
  const activeJob =
    jobs.find((j) => j.status === 'processing' || j.status === 'awaiting_review' || j.status === 'queued') ??
    jobs[0] ??
    null;

  const awaitingCount = fileStats?.awaiting_review_files ?? 0;
  const redactedCount = fileStats?.redacted_files ?? 0;
  const activeJobsCount = jobs.filter(
    (j) => j.status === 'processing' || j.status === 'queued' || j.status === 'awaiting_review',
  ).length;
  const servicesList = health ? Object.entries(health.services) : [];
  const onlineServicesCount = servicesList.filter(
    ([, svc]) => svc.status === 'online' || svc.status === 'busy',
  ).length;

  const demoRoute = buildPreviewBatchRoute('smart', 1);

  return (
    <div className="saas-page flex h-full min-h-0 flex-1 flex-col overflow-y-auto bg-background">
      <div className="mx-auto w-full max-w-[1180px] px-5 py-6 sm:px-8 sm:py-7">
        {/* Page Header */}
        <section className="mb-6 flex flex-wrap items-end justify-between gap-4">
          <div className="min-w-0">
            <h1
              className="text-[21px] font-semibold leading-tight tracking-[-0.03em] text-foreground"
              data-testid="start-title"
            >
              {t('start.title')}
            </h1>
            <p className="mt-1 max-w-3xl text-[13px] text-muted-foreground">{t('start.desc')}</p>
          </div>
          <div className="flex shrink-0 items-center gap-2">
            <Button variant="ghost" size="icon" onClick={refresh} title={t('start.refreshServices')}>
              <RefreshCw className={cn('size-3.5', checking && 'animate-spin')} />
            </Button>
            <Button variant="outline" size="sm" asChild>
              <Link to="/batch">{t('nav.batch')}</Link>
            </Button>
            <Button size="sm" asChild data-testid="start-playground">
              <Link to="/single">
                {t('start.entry.playground.cta')}
                <ArrowRight className="size-3.5" />
              </Link>
            </Button>
          </div>
        </section>

        {/* Architectural Flush Hairline KPI Strip */}
        <section className="kpi-strip mb-6" aria-label="Workspace telemetry">
          <div className="kpi-cell">
            <div className="flex items-center justify-between text-xs text-muted-foreground">
              <span>{locale === 'zh' ? '待复核文档' : 'Awaiting review'}</span>
              <span className="size-1.5 rounded-full bg-[var(--sig-warn)]" />
            </div>
            <div className="flex items-end justify-between gap-2">
              <span className="font-mono text-[26px] font-semibold leading-none tracking-[-0.03em] text-foreground">
                {awaitingCount}
              </span>
              <Sparkline points={[4, 6, 5, 8, 7, Math.max(2, awaitingCount)]} />
            </div>
            <span className="text-[11px] text-muted-foreground/80">
              {locale === 'zh' ? '支持逐项复核与低置信筛选' : 'Review entity highlights'}
            </span>
          </div>

          <div className="kpi-cell">
            <div className="flex items-center justify-between text-xs text-muted-foreground">
              <span>{locale === 'zh' ? '进行中任务' : 'Active jobs'}</span>
              <span className="size-1.5 rounded-full bg-[var(--sig-idle)]" />
            </div>
            <div className="flex items-end justify-between gap-2">
              <span className="font-mono text-[26px] font-semibold leading-none tracking-[-0.03em] text-foreground">
                {activeJobsCount}
              </span>
              <Sparkline points={[1, 2, 1, 3, 2, Math.max(1, activeJobsCount)]} />
            </div>
            <span className="truncate text-[11px] text-muted-foreground/80">
              {activeJob?.title || (locale === 'zh' ? '当前队列空闲' : 'Queue idle')}
            </span>
          </div>

          <div className="kpi-cell">
            <div className="flex items-center justify-between text-xs text-muted-foreground">
              <span>{locale === 'zh' ? '已交付脱敏' : 'Redacted files'}</span>
              <span className="size-1.5 rounded-full bg-[var(--sig-ok)]" />
            </div>
            <div className="flex items-end justify-between gap-2">
              <span className="font-mono text-[26px] font-semibold leading-none tracking-[-0.03em] text-foreground">
                {redactedCount}
              </span>
              <Sparkline points={[3, 5, 7, 9, 12, Math.max(4, redactedCount)]} />
            </div>
            <span className="text-[11px] text-muted-foreground/80">
              {fileStats?.entity_sum != null
                ? locale === 'zh'
                  ? `累计处理 ${fileStats.entity_sum} 处敏感项`
                  : `${fileStats.entity_sum} entities redacted`
                : locale === 'zh'
                  ? '不可逆脱敏副本留存本机'
                  : 'Stored locally'}
            </span>
          </div>

          <div className="kpi-cell">
            <div className="flex items-center justify-between text-xs text-muted-foreground">
              <span>{t('start.services.title')}</span>
              <span
                className={cn(
                  'size-1.5 rounded-full',
                  liveReady
                    ? 'bg-[var(--sig-ok)]'
                    : backendDown
                      ? 'bg-[var(--sig-err)]'
                      : 'bg-[var(--sig-warn)]',
                )}
              />
            </div>
            <div className="flex items-end justify-between gap-2">
              <span className="font-mono text-[26px] font-semibold leading-none tracking-[-0.03em] text-foreground">
                {onlineServicesCount}/{servicesList.length || 3}
              </span>
              <Sparkline points={[3, 3, 3, 3, 3, onlineServicesCount || 3]} />
            </div>
            <span className="font-mono text-[11px] text-muted-foreground/80">
              {roundTripMs != null
                ? `${roundTripMs} ms · ${locale === 'zh' ? '本地闭环' : 'Local'}`
                : checking
                  ? t('start.state.checking')
                  : t('start.state.backendDown')}
            </span>
          </div>
        </section>

        {/* Signature Bento: Interactive Wipe Preview + Local Dual-Track Topology */}
        <section className="mb-6 grid overflow-hidden rounded-xl border border-border bg-card lg:grid-cols-[1.15fr_0.85fr]">
          <div
            className="flex flex-col justify-between gap-5 border-b border-border p-5 lg:border-b-0 lg:border-r lg:p-6"
            data-testid="start-workflow-demo"
          >
            <div>
              <div className="mb-1.5 flex items-center justify-between gap-2">
                <h2 className="text-sm font-semibold tracking-[-0.015em] text-foreground">
                  {t('start.entry.playground.title')}
                </h2>
                <span className="font-mono text-[11px] text-muted-foreground">
                  {locale === 'zh' ? '左右拖动体验实时脱敏' : 'Drag to preview redaction'}
                </span>
              </div>
              <p className="mb-4 text-xs leading-5 text-muted-foreground">
                {t('start.entry.playground.desc')}
              </p>

              <InteractiveWipePreview locale={locale} />
            </div>

            <div className="flex flex-wrap items-center gap-2">
              <Button size="sm" asChild>
                <Link to="/single">
                  {t('start.entry.playground.cta')}
                  <ArrowRight className="size-3.5" />
                </Link>
              </Button>
              <Button variant="outline" size="sm" asChild>
                <Link to="/structured">{t('nav.structured')}</Link>
              </Button>
              <Button variant="ghost" size="sm" asChild>
                <Link to="/settings">{t('nav.recognitionSettings')} →</Link>
              </Button>
            </div>
          </div>

          <ServiceReadinessPanel
            health={health}
            checking={checking}
            liveReady={liveReady}
            backendDown={backendDown}
            roundTripMs={roundTripMs}
            onRefresh={refresh}
            locale={locale}
          />
        </section>

        {/* Bottom Operational Split: Recent Files Table + Batch & Delivery Quick Actions */}
        <section className="grid items-start gap-5 lg:grid-cols-[minmax(0,1.65fr)_minmax(276px,0.85fr)]">
          {/* Recent Files Table */}
          <div className="overflow-hidden rounded-xl border border-border bg-card">
            <div className="flex items-center justify-between border-b border-border px-4 py-3">
              <span className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
                {t('start.entry.history.title')}
              </span>
              <Link
                to="/history"
                className="text-xs text-muted-foreground transition-colors hover:text-foreground"
                data-testid="start-history"
              >
                {t('start.entry.history.cta')} →
              </Link>
            </div>

            {recentFiles.length === 0 ? (
              <div className="flex flex-col items-center justify-center gap-2 px-6 py-12 text-center">
                <p className="text-xs font-medium text-foreground">
                  {locale === 'zh' ? '暂无最近脱敏记录' : 'No recent redacted files yet'}
                </p>
                <p className="text-xs text-muted-foreground">
                  {locale === 'zh'
                    ? '上传第一份文档或扫描件即可在此查看处理结果与对比。'
                    : 'Upload your first document or scan in the workbench.'}
                </p>
                <Button variant="outline" size="sm" className="mt-2" asChild>
                  <Link to="/single">{t('start.entry.playground.cta')}</Link>
                </Button>
              </div>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full border-collapse text-xs">
                  <thead>
                    <tr className="border-b border-border bg-secondary/40 text-left text-[11px] font-medium text-muted-foreground">
                      <th className="px-4 py-2.5 font-medium">
                        {locale === 'zh' ? '文件' : 'File'}
                      </th>
                      <th className="px-4 py-2.5 text-right font-medium">
                        {locale === 'zh' ? '命中数' : 'Entities'}
                      </th>
                      <th className="px-4 py-2.5 font-medium">
                        {locale === 'zh' ? '状态' : 'Status'}
                      </th>
                      <th className="px-4 py-2.5 text-right font-medium">
                        {locale === 'zh' ? '操作' : 'Action'}
                      </th>
                    </tr>
                  </thead>
                  <tbody>
                    {recentFiles.map((file) => {
                      const done = Boolean(file.has_output);
                      return (
                        <tr
                          key={file.file_id}
                          className="border-b border-border/50 transition-colors last:border-b-0 hover:bg-secondary/40"
                        >
                          <td className="max-w-[260px] px-4 py-2.5">
                            <div className="truncate font-medium text-foreground" title={file.original_filename}>
                              {file.original_filename}
                            </div>
                            <div className="mt-0.5 font-mono text-[11px] text-muted-foreground">
                              {file.file_type.toUpperCase()}
                              {file.upload_source ? ` · ${file.upload_source}` : ''}
                            </div>
                          </td>
                          <td className="px-4 py-2.5 text-right font-mono text-foreground">
                            {file.entity_count}
                          </td>
                          <td className="px-4 py-2.5">
                            <Badge variant="outline" className="h-5 gap-1.5 px-1.5 text-[11px]">
                              <span
                                className={cn(
                                  'size-1.5 rounded-full',
                                  done ? 'bg-[var(--sig-ok)]' : 'bg-[var(--sig-warn)]',
                                )}
                              />
                              {done
                                ? locale === 'zh'
                                  ? '已脱敏'
                                  : 'Redacted'
                                : locale === 'zh'
                                  ? '待处理'
                                  : 'Pending'}
                            </Badge>
                          </td>
                          <td className="px-4 py-2.5 text-right">
                            <Link
                              to={`/single?fileId=${encodeURIComponent(file.file_id)}`}
                              className="text-xs text-muted-foreground transition-colors hover:text-foreground"
                            >
                              {locale === 'zh' ? '打开复核 →' : 'Open →'}
                            </Link>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          {/* Right Action Column: Batch Queue & Tasks */}
          <aside className="flex flex-col gap-4">
            <div className="rounded-xl border border-border bg-card">
              <div className="flex items-center justify-between border-b border-border px-4 py-3">
                <span className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
                  {t('start.batchLive.title')}
                </span>
                <Link
                  to="/jobs"
                  className="text-xs text-muted-foreground transition-colors hover:text-foreground"
                  data-testid="start-jobs"
                >
                  {t('start.entry.jobs.cta')} →
                </Link>
              </div>
              <div className="space-y-3 p-4">
                <p className="text-xs leading-5 text-muted-foreground">{t('start.batchLive.desc')}</p>

                {activeJob && (
                  <div className="rounded-lg border border-border bg-secondary/40 p-3">
                    <div className="flex items-center justify-between gap-2">
                      <span className="truncate text-xs font-medium text-foreground">
                        {activeJob.title || activeJob.id}
                      </span>
                      <Badge variant="outline" className="h-5 shrink-0 px-1.5 text-[10.5px]">
                        {activeJob.status}
                      </Badge>
                    </div>
                    <div className="mt-2 h-1 w-full overflow-hidden rounded-full bg-border">
                      <div
                        className="h-full rounded-full bg-primary transition-all"
                        style={{
                          width: `${activeJob.progress.total_items ? Math.round((activeJob.progress.completed / activeJob.progress.total_items) * 100) : 0}%`,
                        }}
                      />
                    </div>
                    <div className="mt-1.5 flex items-center justify-between font-mono text-[10.5px] text-muted-foreground">
                      <span>{activeJob.id.slice(0, 8)}</span>
                      <span>
                        {activeJob.progress.completed}/{activeJob.progress.total_items}
                      </span>
                    </div>
                  </div>
                )}

                <Button
                  className="w-full justify-between"
                  size="sm"
                  disabled={!liveAvailable}
                  asChild={liveAvailable}
                  data-testid="start-live-batch"
                >
                  {liveAvailable ? (
                    <Link to="/batch">
                      {t('start.batchLive.cta')}
                      <ArrowRight className="size-3.5" />
                    </Link>
                  ) : (
                    <span>
                      {t('start.batchLive.blocked')}
                      <ArrowRight className="size-3.5" />
                    </span>
                  )}
                </Button>

                {liveBlockedReason && (
                  <p
                    className="text-[11px] leading-4 text-muted-foreground"
                    data-testid="start-live-blocked-reason"
                  >
                    {liveBlockedReason}
                  </p>
                )}

                {!liveAvailable && (
                  <Button
                    variant="outline"
                    size="sm"
                    className="w-full justify-between"
                    asChild
                    data-testid="start-demo-batch"
                  >
                    <Link to={demoRoute}>
                      {t('start.batchDemo.cta')}
                      <ArrowRight className="size-3.5" />
                    </Link>
                  </Button>
                )}
              </div>
            </div>
          </aside>
        </section>
      </div>
    </div>
  );
}

function WipeDocumentLines({
  locale,
  redacted,
}: {
  locale: 'zh' | 'en';
  redacted: boolean;
}) {
  const tokenClass = redacted
    ? 'inline-block rounded-[3px] bg-[var(--redacted-ink)] px-1.5 leading-[1.45] text-transparent'
    : 'inline-block rounded-[3px] border-b border-foreground/45 bg-[var(--span-bg)] px-1.5 leading-[1.45] text-foreground';

  if (locale === 'zh') {
    return (
      <div className="space-y-1.5 whitespace-nowrap">
        <div>
          甲方代表 <span className={tokenClass}>张三</span>，证件号{' '}
          <span className={cn(tokenClass, 'font-mono')}>11010119900101000X</span>，电话{' '}
          <span className={cn(tokenClass, 'font-mono')}>138-0000-0000</span>，邮箱{' '}
          <span className={cn(tokenClass, 'font-mono')}>demo@example.com</span>
        </div>
        <div>
          乙方主体 <span className={tokenClass}>示例科技有限公司</span>，账户{' '}
          <span className={cn(tokenClass, 'font-mono')}>6222 0000 0000 0000</span>，地址{' '}
          <span className={tokenClass}>示例市创新大道 88 号</span>
        </div>
        <div>
          本段为模拟合同摘要，仅用于演示实时遮蔽效果；文书编号{' '}
          <span className={cn(tokenClass, 'font-mono')}>DEMO-2026-0001</span>，签署地{' '}
          <span className={tokenClass}>示例区</span>。
        </div>
      </div>
    );
  }

  return (
    <div className="space-y-1.5 whitespace-nowrap">
      <div>
        Party A <span className={tokenClass}>Jane Doe</span>, ID{' '}
        <span className={cn(tokenClass, 'font-mono')}>000-00-0000</span>, Tel{' '}
        <span className={cn(tokenClass, 'font-mono')}>+1 555-0100</span>, Email{' '}
        <span className={cn(tokenClass, 'font-mono')}>demo@example.com</span>
      </div>
      <div>
        Party B <span className={tokenClass}>Acme Demo Corp.</span>, Account{' '}
        <span className={cn(tokenClass, 'font-mono')}>4000 0000 0000 0000</span>, Address{' '}
        <span className={tokenClass}>100 Demo Ave, Suite 200</span>
      </div>
      <div>
        Synthetic sample text for live redaction preview — Ref{' '}
        <span className={cn(tokenClass, 'font-mono')}>DEMO-2026-0001</span>, Location{' '}
        <span className={tokenClass}>Sample City</span>.
      </div>
    </div>
  );
}

function InteractiveWipePreview({ locale }: { locale: 'zh' | 'en' }) {
  const [wipePct, setWipePct] = useState(48);
  const draggingRef = useRef(false);
  const boxRef = useRef<HTMLDivElement | null>(null);

  const updateFromClientX = useCallback((clientX: number) => {
    const el = boxRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    const next = Math.max(8, Math.min(92, ((clientX - rect.left) / rect.width) * 100));
    setWipePct(next);
  }, []);

  return (
    <div
      ref={boxRef}
      onPointerDown={(e) => {
        draggingRef.current = true;
        e.currentTarget.setPointerCapture(e.pointerId);
        updateFromClientX(e.clientX);
      }}
      onPointerMove={(e) => {
        if (draggingRef.current) updateFromClientX(e.clientX);
      }}
      onPointerUp={() => {
        draggingRef.current = false;
      }}
      onPointerCancel={() => {
        draggingRef.current = false;
      }}
      className="relative h-[142px] cursor-ew-resize select-none overflow-hidden rounded-lg border border-border bg-background"
      title={locale === 'zh' ? '左右拖动对比脱敏效果' : 'Drag horizontally to compare'}
    >
      {/* Original Layer */}
      <div className="absolute inset-0 px-4 py-3 text-xs leading-6 text-foreground">
        <div className="mb-2 font-mono text-[10px] tracking-wider text-muted-foreground/70">
          ORIGINAL · {locale === 'zh' ? '模拟原稿' : 'SYNTHETIC SOURCE'}
        </div>
        <WipeDocumentLines locale={locale} redacted={false} />
      </div>

      {/* Redacted Layer (clipped right of handle) */}
      <div
        className="pointer-events-none absolute inset-0 bg-background px-4 py-3 text-xs leading-6 text-foreground"
        style={{ clipPath: `inset(0 0 0 ${wipePct}%)` }}
      >
        <div className="mb-2 text-right font-mono text-[10px] tracking-wider text-muted-foreground/70">
          REDACTED · {locale === 'zh' ? '不可逆涂黑' : 'SCRUBBED'}
        </div>
        <WipeDocumentLines locale={locale} redacted />
      </div>

      {/* Vertical Wipe Handle */}
      <div
        className="pointer-events-none absolute inset-y-0 w-px bg-foreground"
        style={{ left: `${wipePct}%` }}
      >
        <div className="absolute left-1/2 top-1/2 grid size-5 -translate-x-1/2 -translate-y-1/2 place-items-center rounded-full bg-primary text-[10px] text-primary-foreground shadow-sm">
          ↔
        </div>
      </div>
    </div>
  );
}

function ServiceReadinessPanel({
  health,
  checking,
  liveReady,
  backendDown,
  roundTripMs,
  onRefresh,
  locale,
}: {
  health: ServicesHealth | null;
  checking: boolean;
  liveReady: boolean;
  backendDown: boolean;
  roundTripMs: number | null;
  onRefresh: () => void;
  locale: 'zh' | 'en';
}) {
  const t = useT();
  const entries = health ? Object.entries(health.services) : [];
  const accelLabel = (health?.accelerator ?? 'gpu').toUpperCase();

  return (
    <div className="flex flex-col justify-between gap-4 bg-secondary/35 p-5 lg:p-6">
      <div className="flex items-center justify-between gap-2">
        <span className="text-[13px] font-semibold tracking-[-0.015em] text-foreground">
          {t('start.services.title')}
        </span>
        <Badge variant="outline" className="gap-1.5" data-testid="start-live-state">
          <span
            className={cn(
              'size-1.5 rounded-full',
              liveReady
                ? 'bg-[var(--sig-ok)]'
                : backendDown
                  ? 'bg-[var(--sig-err)]'
                  : 'bg-[var(--sig-warn)]',
            )}
          />
          {checking
            ? t('start.state.checking')
            : liveReady
              ? t('start.state.liveReady')
              : backendDown
                ? t('start.state.backendDown')
                : t('start.state.modelLimited')}
        </Badge>
      </div>

      <div className="rounded-lg border border-border bg-card px-3.5 py-1">
        {entries.length === 0 ? (
          <div className="py-6 text-center text-xs text-muted-foreground">
            {checking ? t('health.detecting') : t('health.backendDown')}
          </div>
        ) : (
          entries.map(([key, service]) => {
            const st = service.status === 'busy' ? 'online' : service.status;
            const mode = service.detail?.runtime_mode;
            const deviceLabel = mode === 'gpu' ? accelLabel : mode ? mode.toUpperCase() : st.toUpperCase();
            return (
              <div
                key={key}
                className="flex items-center justify-between gap-3 border-b border-border/60 py-2.5 text-xs last:border-b-0"
              >
                <div className="flex min-w-0 items-center gap-2">
                  <span
                    className={cn('size-1.5 shrink-0 rounded-full', {
                      'bg-[var(--sig-ok)]': st === 'online',
                      'bg-[var(--sig-warn)]': st === 'degraded',
                      'bg-[var(--sig-err)]': st !== 'online' && st !== 'degraded',
                    })}
                  />
                  <span className="truncate font-medium text-foreground" title={service.name}>
                    {service.name}
                  </span>
                </div>
                <Badge variant="secondary" className="h-5 shrink-0 px-1.5 font-mono text-[10px]">
                  {deviceLabel}
                </Badge>
              </div>
            );
          })
        )}
      </div>

      <div className="flex items-center justify-between text-[11.5px] text-muted-foreground">
        <span>
          {roundTripMs != null
            ? `${t('health.frontendRoundTrip')} ${roundTripMs} ms`
            : locale === 'zh'
              ? '本地离线 · 0 KB 出站'
              : 'Local · Air-gapped'}
        </span>
        <button
          type="button"
          onClick={onRefresh}
          className="inline-flex items-center gap-1 text-xs text-muted-foreground transition-colors hover:text-foreground"
        >
          <RefreshCw className={cn('size-3', checking && 'animate-spin')} />
          {t('start.refreshServices')}
        </button>
      </div>
    </div>
  );
}
