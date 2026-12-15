// Copyright 2026 DataInfra-RedactionEverything Contributors

import { Link, NavLink, useLocation } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { Database, FileSpreadsheet, PackageCheck, Server, TableProperties } from 'lucide-react';
import { useI18n, useT } from '@/i18n';
import { brandName } from '@/config/brand';
import { cn } from '@/lib/utils';
import { useAuth } from '@/features/auth/auth-context';
import {
  useServiceHealth,
  type ServiceInfo,
  type ServicesHealth,
} from '@/hooks/use-service-health';
import { fileApi } from '@/services/api';
import {
  HomeIcon,
  PlayIcon,
  BatchIcon,
  HistoryIcon,
  JobsCenterIcon,
  ModelIcon,
  RulesIcon,
} from '@/components/shared/nav-icons';
import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
} from '@/components/ui/sidebar';

interface NavItem {
  path: string;
  label: string;
  sublabel?: string;
  icon: React.FC<{ className?: string }>;
  end?: boolean;
  children?: NavItem[];
}

export function AppSidebar() {
  const t = useT();
  const locale = useI18n((s) => s.locale);
  const location = useLocation();
  const activeFileId = new URLSearchParams(location.search).get('fileId')?.trim() || '';
  const { status } = useAuth();
  const { health, checking } = useServiceHealth();
  const isAdmin = Boolean(status?.is_super_admin);

  const { data: recentFiles } = useQuery({
    queryKey: ['sidebar-recent-history'],
    queryFn: async () => {
      const res = await fileApi.list(1, 3);
      return (res.files ?? []).slice(0, 3);
    },
    staleTime: 30_000,
    retry: false,
  });

  const workflowNavItems: NavItem[] = [
    { path: '/', label: t('nav.start'), sublabel: t('nav.start.sub'), icon: HomeIcon, end: true },
    {
      path: '/single',
      label: t('nav.playground'),
      sublabel: t('nav.playground.sub'),
      icon: PlayIcon,
      end: true,
    },
    { path: '/batch', label: t('nav.batch'), sublabel: t('nav.batch.sub'), icon: BatchIcon },
    {
      path: '/structured',
      label: t('nav.structured'),
      sublabel: t('nav.structured.sub'),
      icon: Database,
      children: [
        {
          path: '/structured/files',
          label: t('nav.structured.files'),
          sublabel: t('nav.structured.files.sub'),
          icon: FileSpreadsheet,
        },
        {
          path: '/structured/database',
          label: t('nav.structured.database'),
          sublabel: t('nav.structured.database.sub'),
          icon: Server,
        },
        {
          path: '/structured/datasets',
          label: t('nav.structured.datasets'),
          sublabel: t('nav.structured.datasets.sub'),
          icon: TableProperties,
        },
        {
          path: '/structured/delivery',
          label: t('nav.structured.delivery'),
          sublabel: t('nav.structured.delivery.sub'),
          icon: PackageCheck,
        },
      ],
    },
    { path: '/jobs', label: t('nav.jobs'), sublabel: t('nav.jobs.sub'), icon: JobsCenterIcon },
    {
      path: '/history',
      label: t('nav.history'),
      sublabel: t('nav.history.sub'),
      icon: HistoryIcon,
    },
  ];

  const configNavItems: NavItem[] = [
    {
      path: '/settings',
      label: t('nav.recognitionSettings'),
      sublabel: t('nav.recognitionSettings.sub'),
      icon: RulesIcon,
      end: true,
    },
    {
      path: '/settings/redaction',
      label: t('nav.redactionList'),
      sublabel: t('nav.redactionList.sub'),
      icon: RulesIcon,
    },
    ...(isAdmin
      ? [
          {
            path: '/settings/system',
            label: t('nav.systemSettings'),
            sublabel: t('nav.systemSettings.sub'),
            icon: ModelIcon,
          },
        ]
      : []),
  ];

  return (
    <Sidebar collapsible="offcanvas" variant="inset">
      {/* Optically aligned 48px Linear-style Brand Header */}
      <SidebarHeader className="px-3 pb-1 pt-2">
        <div className="flex h-10 items-center px-1">
          <Link to="/" className="min-w-0 flex-1">
            <span className="block truncate text-[13.5px] font-semibold tracking-[-0.02em] text-[var(--sidebar-foreground-strong)]">
              {brandName(t)}
            </span>
          </Link>
        </div>
      </SidebarHeader>

      <SidebarContent className="gap-3 px-2 py-2">
        <nav aria-label={t('layout.navLabel')} className="space-y-4">
          <SidebarGroup className="px-1 py-0">
            <SidebarGroupLabel className="h-6 px-2 text-[11px] font-medium text-muted-foreground/75">
              {t('nav.group.workflow')}
            </SidebarGroupLabel>
            <SidebarGroupContent>
              <SidebarMenu className="gap-0.5">
                {workflowNavItems.map((item) => (
                  <SidebarNavItem key={item.path} item={item} pathname={location.pathname} />
                ))}
              </SidebarMenu>
            </SidebarGroupContent>
          </SidebarGroup>

          {recentFiles && recentFiles.length > 0 && (
            <SidebarGroup className="px-1 py-0">
              <SidebarGroupLabel className="h-6 px-2 text-[11px] font-medium text-muted-foreground/75">
                {locale === 'zh' ? '最近文稿' : 'Recent files'}
              </SidebarGroupLabel>
              <SidebarGroupContent>
                <div className="flex flex-col gap-0.5">
                  {recentFiles.map((file) => {
                    const isDone = Boolean(file.has_output);
                    const isCurrent =
                      (location.pathname === '/single' || location.pathname === '/playground') &&
                      activeFileId === file.file_id;
                    return (
                      <Link
                        key={file.file_id}
                        to={`/single?fileId=${encodeURIComponent(file.file_id)}`}
                        title={file.original_filename}
                        className={cn(
                          'flex h-7 items-center gap-2 rounded-md px-2 text-xs text-muted-foreground transition-colors hover:bg-sidebar-accent hover:text-[var(--sidebar-foreground-strong)]',
                          isCurrent &&
                            'bg-sidebar-primary font-medium text-[var(--sidebar-foreground-strong)]',
                        )}
                      >
                        <span
                          className={cn(
                            'size-1.5 shrink-0 rounded-full',
                            isDone ? 'bg-[var(--sig-ok)]' : 'bg-[var(--sig-warn)]',
                          )}
                        />
                        <span className="truncate">{file.original_filename}</span>
                      </Link>
                    );
                  })}
                </div>
              </SidebarGroupContent>
            </SidebarGroup>
          )}

          <SidebarGroup className="px-1 py-0">
            <SidebarGroupLabel className="h-6 px-2 text-[11px] font-medium text-muted-foreground/75">
              {t('nav.group.config')}
            </SidebarGroupLabel>
            <SidebarGroupContent>
              <SidebarMenu className="gap-0.5">
                {configNavItems.map((item) => (
                  <SidebarNavItem key={item.path} item={item} pathname={location.pathname} />
                ))}
              </SidebarMenu>
            </SidebarGroupContent>
          </SidebarGroup>
        </nav>
      </SidebarContent>

      {/* Flat Hairline Footer — zero clunky pasted-on card */}
      <SidebarFooter className="shrink-0 border-t border-sidebar-border px-2.5 py-2">
        <SidebarServiceStatus health={health} checking={checking} />
      </SidebarFooter>
    </Sidebar>
  );
}

function SidebarNavItem({ item, pathname }: { item: NavItem; pathname: string }) {
  const active = isNavActive(item, pathname);
  const showChildren = active && item.children && item.children.length > 0;

  return (
    <SidebarMenuItem>
      <SidebarMenuButton
        asChild
        isActive={active}
        tooltip={item.label}
        className={cn(
          'h-[30px] rounded-md px-2 text-[12.5px] font-normal text-sidebar-foreground transition-colors hover:bg-sidebar-accent hover:text-[var(--sidebar-foreground-strong)]',
          active &&
            'bg-sidebar-primary font-medium text-[var(--sidebar-foreground-strong)] hover:bg-sidebar-primary',
        )}
      >
        <NavLink
          to={item.path}
          end={item.end}
          aria-label={item.sublabel ? `${item.label} - ${item.sublabel}` : item.label}
          data-testid={`nav-${item.path.replace(/\//g, '-').replace(/^-/, '') || 'start'}`}
        >
          <item.icon className={cn('size-3.5 shrink-0', active ? 'opacity-100' : 'opacity-65')} />
          <span className="truncate">{item.label}</span>
        </NavLink>
      </SidebarMenuButton>
      {showChildren ? (
        <div className="mt-0.5 grid gap-0.5 pl-4">
          {item.children?.map((child) => (
            <SidebarSubNavItem key={child.path} item={child} pathname={pathname} />
          ))}
        </div>
      ) : null}
    </SidebarMenuItem>
  );
}

function SidebarSubNavItem({ item, pathname }: { item: NavItem; pathname: string }) {
  const active = isNavActive(item, pathname);
  return (
    <NavLink
      to={item.path}
      className={cn(
        'flex h-7 items-center gap-2 rounded-md px-2 text-xs text-muted-foreground transition-colors hover:bg-sidebar-accent hover:text-[var(--sidebar-foreground-strong)]',
        active && 'bg-sidebar-primary font-medium text-[var(--sidebar-foreground-strong)]',
      )}
      aria-label={item.sublabel ? `${item.label} - ${item.sublabel}` : item.label}
      data-testid={`nav-${item.path.replace(/\//g, '-').replace(/^-/, '')}`}
    >
      <item.icon className={cn('size-3 shrink-0', active ? 'opacity-100' : 'opacity-60')} />
      <span className="truncate">{item.label}</span>
    </NavLink>
  );
}

function isNavActive(item: NavItem, pathname: string): boolean {
  if (item.path === '/settings') {
    return pathname === '/settings' || pathname.startsWith('/model-settings');
  }
  if (item.end) return pathname === item.path;
  return pathname === item.path || pathname.startsWith(item.path + '/');
}

const serviceOrder: Array<keyof ServicesHealth['services']> = [
  'paddle_ocr',
  'has_ner',
  'visual_features',
];

function SidebarServiceStatus({
  health,
  checking,
}: {
  health: ServicesHealth | null;
  checking: boolean;
}) {
  const t = useT();

  // 面板就是“本机这几个服务在不在”，逐行自说明，不再加标题行/在线数/往返耗时。
  const services = serviceOrder.map((key) => ({
    key,
    service: health?.services[key] ?? fallbackService(key, checking, t),
  }));
  const accelLabel = (health?.accelerator ?? 'gpu').toUpperCase();
  const gpuText = getGpuText(health, t);
  // 多卡时逐卡列一行（与主分支一致）；单卡走通用的加速卡行。
  const gpuCards =
    health?.gpu_memory_all && health.gpu_memory_all.length > 1 ? health.gpu_memory_all : null;
  const gpuActive = Boolean(health?.gpu_memory || gpuCards);

  return (
    <section
      className="min-w-0 space-y-1 text-sidebar-foreground"
      aria-label={t('health.sidebar.title')}
      data-testid="sidebar-service-status"
    >
      {services.map(({ key, service }) => {
        const status = displayStatus(service);
        const runtime = runtimeBadge(service, t, accelLabel);
        const serviceName = t(`health.service.${key}`);
        return (
          <div
            key={key}
            className="flex items-center justify-between gap-2 px-1.5 py-0.5 text-[11px]"
          >
            <span className="flex min-w-0 items-center gap-1.5 truncate" title={serviceName}>
              <span
                className={cn('size-1.5 shrink-0 rounded-full', {
                  'bg-[var(--sig-ok)]': status === 'online',
                  'bg-[var(--sig-warn)]': status === 'checking' || status === 'degraded',
                  'bg-[var(--sig-err)]': status === 'offline',
                })}
              />
              <span className="truncate">{serviceName}</span>
            </span>
            <span className="shrink-0 font-mono text-[10px] text-muted-foreground">
              {runtime ?? t(`health.${status}`)}
            </span>
          </div>
        );
      })}

      {gpuCards ? (
        gpuCards.map((card) => (
          <div
            key={`gpu-${card.index}`}
            className="flex items-center justify-between gap-2 px-1.5 py-0.5 text-[11px]"
          >
            <span className="flex min-w-0 items-center gap-1.5 truncate">
              <span className="size-1.5 shrink-0 rounded-full bg-[var(--sig-ok)]" />
              <span className="truncate">{`${accelLabel} ${card.index}`}</span>
            </span>
            <span className="shrink-0 font-mono text-[10px] text-muted-foreground">
              {`${(card.used_mb / 1024).toFixed(1)}/${(card.total_mb / 1024).toFixed(1)} GB`}
            </span>
          </div>
        ))
      ) : (
        <div className="flex items-center justify-between gap-2 px-1.5 py-0.5 text-[11px]">
          <span className="flex min-w-0 items-center gap-1.5 truncate">
            <span
              className={cn('size-1.5 shrink-0 rounded-full', {
                'bg-[var(--sig-ok)]': gpuActive,
                'bg-muted-foreground/40': !gpuActive,
              })}
            />
            <span className="truncate">{accelLabel}</span>
          </span>
          <span className="shrink-0 font-mono text-[10px] text-muted-foreground" title={gpuText}>
            {gpuText}
          </span>
        </div>
      )}
    </section>
  );
}

function displayStatus(service: ServiceInfo): 'online' | 'offline' | 'checking' | 'degraded' {
  return service.status === 'busy' ? 'online' : service.status;
}

function fallbackService(
  key: keyof ServicesHealth['services'],
  checking: boolean,
  t: (key: string) => string,
): ServiceInfo {
  return { name: t(`health.service.${key}`), status: checking ? 'checking' : 'offline' };
}

function getGpuText(health: ServicesHealth | null, t: (key: string) => string) {
  if (!health) return t('health.gpuNotDetected');
  if (health.gpu_memory_all && health.gpu_memory_all.length > 1) {
    const used = health.gpu_memory_all.reduce((s, c) => s + c.used_mb, 0) / 1024;
    const total = health.gpu_memory_all.reduce((s, c) => s + c.total_mb, 0) / 1024;
    return `${used.toFixed(1)}/${total.toFixed(1)} GB`;
  }
  if (health.gpu_memory) {
    const usedGb = (health.gpu_memory.used_mb / 1024).toFixed(1);
    const totalGb = (health.gpu_memory.total_mb / 1024).toFixed(1);
    return `${usedGb}/${totalGb} GB`;
  }

  const runtimeModes = serviceOrder
    .map((key) => health.services[key]?.detail?.runtime_mode)
    .filter(Boolean);
  const hasCpuFallbackRisk = serviceOrder.some(
    (key) => health.services[key]?.detail?.cpu_fallback_risk,
  );
  if (hasCpuFallbackRisk) return t('health.runtime.cpuRisk');
  if (runtimeModes.includes('gpu')) return t('health.runtime.gpu');
  if (runtimeModes.includes('cpu')) return t('health.runtime.cpu');

  return t('health.gpuNotDetected');
}

function runtimeBadge(service: ServiceInfo, t: (key: string) => string, accelLabel: string) {
  if (service.detail?.cpu_fallback_risk) return t('health.runtime.cpuRisk');
  const mode = service.detail?.runtime_mode;
  if (mode === 'gpu') return accelLabel;
  if (mode) return t(`health.runtime.${mode}`);
  return null;
}
