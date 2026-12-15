// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  Database,
  FileText,
  History,
  Home,
  Layers,
  ListChecks,
  Moon,
  Search,
  Settings,
  Sliders,
  Sun,
} from 'lucide-react';
import { Dialog, DialogContent, DialogDescription, DialogTitle } from '@/components/ui/dialog';
import { Badge } from '@/components/ui/badge';
import { useT } from '@/i18n';
import { useTheme } from '@/hooks/use-theme';

interface CommandItem {
  id: string;
  label: string;
  group: string;
  keywords: string;
  icon: React.FC<{ className?: string }>;
  run: () => void;
}

export function CommandPaletteDialog({
  open,
  onOpenChange,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
}) {
  const t = useT();
  const navigate = useNavigate();
  const { theme, toggleTheme } = useTheme();
  const [query, setQuery] = useState('');

  const handleOpenChange = (nextOpen: boolean) => {
    if (!nextOpen) setQuery('');
    onOpenChange(nextOpen);
  };

  const items = useMemo<CommandItem[]>(() => {
    const go = (path: string) => () => {
      onOpenChange(false);
      navigate(path);
    };
    return [
      {
        id: 'start',
        label: t('nav.start'),
        group: t('nav.group.workflow'),
        keywords: 'home start overview 总览 开始',
        icon: Home,
        run: go('/'),
      },
      {
        id: 'single',
        label: t('nav.playground'),
        group: t('nav.group.workflow'),
        keywords: 'single playground workbench 单文件 工作台 脱敏',
        icon: FileText,
        run: go('/single'),
      },
      {
        id: 'batch',
        label: t('nav.batch'),
        group: t('nav.group.workflow'),
        keywords: 'batch wizard 批量 向导 队列',
        icon: Layers,
        run: go('/batch'),
      },
      {
        id: 'structured',
        label: t('nav.structured'),
        group: t('nav.group.workflow'),
        keywords: 'structured database table csv 库表 数据库 字段策略',
        icon: Database,
        run: go('/structured'),
      },
      {
        id: 'jobs',
        label: t('nav.jobs'),
        group: t('nav.group.workflow'),
        keywords: 'jobs tasks 任务中心 进度',
        icon: ListChecks,
        run: go('/jobs'),
      },
      {
        id: 'history',
        label: t('nav.history'),
        group: t('nav.group.workflow'),
        keywords: 'history compare delivery 记录 对比 下载',
        icon: History,
        run: go('/history'),
      },
      {
        id: 'settings',
        label: t('nav.recognitionSettings'),
        group: t('nav.group.config'),
        keywords: 'settings rules ner ocr vision 识别项 设置',
        icon: Settings,
        run: go('/settings'),
      },
      {
        id: 'redaction-list',
        label: t('nav.redactionList'),
        group: t('nav.group.config'),
        keywords: 'presets list schema 清单 预设',
        icon: Sliders,
        run: go('/settings/redaction'),
      },
      {
        id: 'theme',
        label: theme === 'dark' ? '切换浅色模式 / Light Mode' : '切换深色模式 / Dark Mode',
        group: '外观',
        keywords: 'theme dark light 深色 浅色 主题',
        icon: theme === 'dark' ? Sun : Moon,
        run: () => {
          toggleTheme();
          onOpenChange(false);
        },
      },
    ];
  }, [navigate, onOpenChange, t, theme, toggleTheme]);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return items;
    return items.filter(
      (item) =>
        item.label.toLowerCase().includes(q) ||
        item.group.toLowerCase().includes(q) ||
        item.keywords.toLowerCase().includes(q),
    );
  }, [items, query]);

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent className="gap-0 overflow-hidden p-0 sm:max-w-[500px] [&>button:last-child]:hidden">
        <DialogTitle className="sr-only">Command Palette</DialogTitle>
        <DialogDescription className="sr-only">Quick navigation and actions</DialogDescription>
        <div className="flex items-center gap-2.5 border-b border-border px-3.5 py-2.5">
          <Search className="size-4 shrink-0 text-muted-foreground" />
          <input
            type="search"
            autoFocus
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === 'Enter' && filtered[0]) {
                event.preventDefault();
                filtered[0].run();
              }
            }}
            placeholder={`${t('nav.playground')} / ${t('nav.batch')} / ${t('nav.structured')}…`}
            className="h-7 flex-1 bg-transparent text-sm text-foreground outline-none placeholder:text-muted-foreground"
          />
          <kbd className="inline-flex h-5 items-center rounded border border-border bg-muted px-1.5 font-mono text-[10px] text-muted-foreground">
            ESC
          </kbd>
        </div>
        <div className="max-h-[340px] overflow-y-auto p-1.5">
          {filtered.length === 0 ? (
            <div className="py-8 text-center text-xs text-muted-foreground">无匹配指令</div>
          ) : (
            filtered.map((item) => {
              const Icon = item.icon;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={item.run}
                  className="flex w-full items-center justify-between gap-3 rounded-md px-2.5 py-2 text-left text-xs text-foreground transition-colors hover:bg-accent"
                >
                  <span className="flex min-w-0 items-center gap-2.5">
                    <Icon className="size-3.5 shrink-0 text-muted-foreground" />
                    <span className="truncate font-medium">{item.label}</span>
                  </span>
                  <Badge variant="secondary" className="h-5 px-1.5 text-[10px]">
                    {item.group}
                  </Badge>
                </button>
              );
            })
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
}
