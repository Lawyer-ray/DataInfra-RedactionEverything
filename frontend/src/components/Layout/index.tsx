// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useState, type CSSProperties } from 'react';
import { Outlet, useLocation, useNavigate } from 'react-router-dom';

import { ToastContainer } from '@/components/Toast';
import { OfflineBanner } from '@/components/OfflineBanner';
import { OnboardingGuide } from '@/components/OnboardingGuide';
import { SidebarInset, SidebarProvider } from '@/components/ui/sidebar';
import { useTheme } from '@/hooks/use-theme';

import { AppSidebar } from './app-sidebar';
import { AppHeader } from './app-header';
import { CommandPaletteDialog } from './command-palette-dialog';

export function Layout() {
  const location = useLocation();
  const navigate = useNavigate();
  useTheme();
  const [commandOpen, setCommandOpen] = useState(false);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        setCommandOpen((prev) => !prev);
        return;
      }
      const tag = (document.activeElement?.tagName ?? '').toUpperCase();
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      if ((document.activeElement as HTMLElement | null)?.isContentEditable) return;
      if (
        event.key.toLowerCase() === 'n' &&
        !event.metaKey &&
        !event.ctrlKey &&
        !event.altKey &&
        !event.shiftKey
      ) {
        if (location.pathname !== '/single' && location.pathname !== '/playground') {
          event.preventDefault();
          navigate('/single');
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [location.pathname, navigate]);

  return (
    <SidebarProvider
      className="h-dvh min-h-0 overflow-hidden bg-[var(--shell-bg)]"
      style={{ '--sidebar-width': '15.5rem' } as CSSProperties}
    >
      <OfflineBanner />
      <AppSidebar />
      <SidebarInset className="h-dvh overflow-hidden lg:h-[calc(100dvh-1rem)]">
        <AppHeader onOpenCommand={() => setCommandOpen(true)} />
        <main
          key={location.pathname}
          className="flex min-h-0 flex-1 flex-col overflow-hidden animate-fade-in"
        >
          <Outlet />
        </main>
      </SidebarInset>

      <CommandPaletteDialog open={commandOpen} onOpenChange={setCommandOpen} />
      <ToastContainer />
      <OnboardingGuide />
    </SidebarProvider>
  );
}

export default Layout;
