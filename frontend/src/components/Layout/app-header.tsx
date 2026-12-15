// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useState } from 'react';
import { Globe, KeyRound, LogOut, Moon, Search, Sun } from 'lucide-react';
import { Link, useLocation } from 'react-router-dom';
import { useI18n, useT } from '@/i18n';
import { useServiceHealth } from '@/hooks/use-service-health';
import { useTheme } from '@/hooks/use-theme';
import { cn } from '@/lib/utils';
import { Button } from '@/components/ui/button';
import { SidebarTrigger } from '@/components/ui/sidebar';
import { ChangePasswordDialog } from '@/components/ChangePasswordDialog';
import { useAuth } from '@/features/auth/auth-context';

export function AppHeader({ onOpenCommand }: { onOpenCommand?: () => void }) {
  const t = useT();
  const location = useLocation();
  const { locale, setLocale } = useI18n();
  const { theme, toggleTheme } = useTheme();
  const { health, checking } = useServiceHealth();
  const { status, logout } = useAuth();
  const [changePasswordOpen, setChangePasswordOpen] = useState(false);

  const { section, sectionTo, title } = getPageHeader(location.pathname, t);
  const hasBusyService = Boolean(
    health && Object.values(health.services).some((service) => service.status === 'busy'),
  );
  const hasDegradedService = Boolean(
    health && Object.values(health.services).some((service) => service.status === 'degraded'),
  );
  const healthLabel = checking
    ? t('health.checking')
    : health?.all_online
      ? t('health.allOnline')
      : health
        ? hasBusyService
          ? t('health.someBusy')
          : hasDegradedService
            ? t('health.someDegraded')
            : t('health.someOffline')
        : t('health.backendDown');

  return (
    <header className="flex h-12 shrink-0 items-center justify-between border-b border-border bg-background/90 px-3 backdrop-blur-md sm:px-4">
      <div className="flex min-w-0 flex-1 items-center gap-2.5">
        <SidebarTrigger
          className="size-7 text-muted-foreground hover:text-foreground"
          aria-label={t('layout.toggleSidebar')}
        />
        <span className="h-3.5 w-px bg-border" aria-hidden="true" />
        <nav className="flex min-w-0 items-center gap-1.5 text-xs" aria-label="Breadcrumb">
          <Link
            to={sectionTo}
            className="hidden shrink-0 text-muted-foreground transition-colors hover:text-foreground sm:inline"
            data-testid="breadcrumb-section"
          >
            {section}
          </Link>
          <span className="hidden text-muted-foreground/50 sm:inline" aria-hidden="true">
            /
          </span>
          <span className="truncate font-medium text-foreground" aria-current="page">
            {title}
          </span>
        </nav>
      </div>

      <nav
        aria-label={t('layout.headerActions')}
        className="flex shrink-0 items-center gap-1.5"
      >
        {onOpenCommand && (
          <button
            type="button"
            onClick={onOpenCommand}
            className="hidden h-7 w-48 items-center justify-between rounded-md border border-border bg-secondary/60 px-2.5 text-xs text-muted-foreground transition-colors hover:border-border hover:bg-accent hover:text-foreground md:inline-flex"
            aria-label="Command palette"
          >
            <span className="inline-flex items-center gap-1.5 truncate">
              <Search className="size-3" />
              <span className="truncate">{locale === 'zh' ? '命令或页面…' : 'Search…'}</span>
            </span>
            <kbd className="inline-flex h-4 items-center rounded border border-border bg-background px-1 font-mono text-[10px] text-muted-foreground">
              ⌘K
            </kbd>
          </button>
        )}

        <div
          role="status"
          aria-label={healthLabel}
          title={healthLabel}
          className="grid size-7 place-items-center rounded-md"
          data-testid="health-indicator"
        >
          <span
            className={cn('size-1.5 rounded-full transition-colors', {
              'animate-pulse bg-muted-foreground/40': checking,
              'bg-[var(--sig-ok)]': !checking && health?.all_online,
              'bg-[var(--sig-warn)]': !checking && health && !health.all_online,
              'bg-[var(--sig-err)]': !checking && !health,
            })}
          />
        </div>

        <Button
          variant="ghost"
          size="icon"
          className="size-7 text-muted-foreground hover:text-foreground"
          onClick={toggleTheme}
          title={theme === 'dark' ? 'Light mode' : 'Dark mode'}
          aria-label={theme === 'dark' ? 'Switch to light mode' : 'Switch to dark mode'}
          data-testid="theme-toggle"
        >
          {theme === 'dark' ? <Sun className="size-3.5" /> : <Moon className="size-3.5" />}
        </Button>

        <Button
          variant="ghost"
          size="sm"
          className="h-7 px-2 text-xs text-muted-foreground hover:text-foreground"
          onClick={() => setLocale(locale === 'zh' ? 'en' : 'zh')}
          aria-label={t('layout.languageSwitch')}
          data-testid="lang-toggle"
        >
          <Globe className="size-3.5" />
          <span className="hidden sm:inline">
            {locale === 'zh' ? t('layout.switchToEnglish') : t('layout.switchToChinese')}
          </span>
        </Button>

        {status?.auth_enabled && status.authenticated && (
          <>
            <span className="mx-0.5 hidden h-3.5 w-px bg-border sm:block" aria-hidden="true" />
            <Button
              variant="ghost"
              size="sm"
              className="h-7 px-2 text-xs text-muted-foreground hover:text-foreground"
              onClick={() => setChangePasswordOpen(true)}
              aria-label={t('auth.changePassword')}
              data-testid="change-password-btn"
            >
              <KeyRound className="size-3.5" />
              <span className="hidden lg:inline">{t('auth.changePassword')}</span>
            </Button>
            <Button
              variant="ghost"
              size="sm"
              className="h-7 px-2 text-xs text-muted-foreground hover:text-foreground"
              onClick={() => void logout()}
              aria-label={t('auth.logout')}
            >
              <LogOut className="size-3.5" />
              <span className="hidden lg:inline">{t('auth.logout')}</span>
            </Button>
          </>
        )}
      </nav>
      <ChangePasswordDialog
        open={changePasswordOpen}
        onClose={() => setChangePasswordOpen(false)}
      />
    </header>
  );
}

function getPageHeader(
  pathname: string,
  t: (key: string) => string,
): { section: string; sectionTo: string; title: string } {
  const workflow = t('nav.group.workflow');
  const config = t('nav.group.config');

  if (pathname === '/') return { section: workflow, sectionTo: '/', title: t('nav.start') };
  if (pathname === '/single' || pathname === '/playground')
    return { section: workflow, sectionTo: '/', title: t('nav.playground') };
  if (pathname === '/batch' || pathname.startsWith('/batch/'))
    return { section: workflow, sectionTo: '/', title: t('nav.batch') };
  if (pathname === '/structured')
    return { section: workflow, sectionTo: '/', title: t('nav.structured') };
  if (pathname === '/structured/files')
    return { section: t('nav.structured'), sectionTo: '/structured', title: t('nav.structured.files') };
  if (pathname === '/structured/database')
    return { section: t('nav.structured'), sectionTo: '/structured', title: t('nav.structured.database') };
  if (pathname === '/structured/datasets')
    return { section: t('nav.structured'), sectionTo: '/structured', title: t('nav.structured.datasets') };
  if (pathname === '/structured/delivery')
    return { section: t('nav.structured'), sectionTo: '/structured', title: t('nav.structured.delivery') };
  if (pathname.startsWith('/jobs'))
    return { section: workflow, sectionTo: '/', title: t('nav.jobs') };
  if (pathname === '/history')
    return { section: workflow, sectionTo: '/', title: t('nav.history') };
  if (pathname.startsWith('/settings/redaction'))
    return { section: config, sectionTo: '/settings', title: t('nav.redactionList') };
  if (pathname.startsWith('/settings/system'))
    return { section: config, sectionTo: '/settings', title: t('nav.systemSettings') };
  if (pathname === '/settings')
    return { section: config, sectionTo: '/settings', title: t('nav.recognitionSettings') };
  if (pathname === '/model-settings/text')
    return { section: config, sectionTo: '/settings', title: t('page.textModel.title') };
  if (pathname === '/model-settings/vision')
    return { section: config, sectionTo: '/settings', title: t('page.visionModel.title') };

  return { section: workflow, sectionTo: '/', title: t('nav.playground') };
}
