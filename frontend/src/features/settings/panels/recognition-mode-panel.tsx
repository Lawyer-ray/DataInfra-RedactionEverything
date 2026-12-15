// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useState } from 'react';
import { Alert, AlertDescription } from '@/components/ui/alert';
import { cn } from '@/lib/utils';
import { authFetch } from '@/services/api-client';
import { localizeErrorMessage } from '@/utils/localizeError';
import { PanelHeading, parseJson } from './shared';

type RecognitionMode = 'fast' | 'balanced' | 'accurate';

interface RecognitionSettings {
  mode: RecognitionMode;
  configured: boolean;
  updated_at: string | null;
  available_modes: RecognitionMode[];
  effective_flags: Record<string, unknown>;
}

const MODE_OPTIONS: Array<{ id: RecognitionMode; label: string; description: string }> = [
  {
    id: 'fast',
    label: '快速',
    description:
      '默认。只保留原有 YOLOWorld/OpenCV 检测链路，关闭新增模型与扩展；最快（对齐 main 版本）。',
  },
  {
    id: 'balanced',
    label: '均衡',
    description: '在快速基础上启用印章版面模型、签名专用模型、方向纠偏与 Apple Vision 检测。',
  },
  {
    id: 'accurate',
    label: '精准',
    description: '在均衡基础上开启边缘印章细化与印章瓦片补检，召回更高、耗时更长。',
  },
];

export function RecognitionModePanel() {
  const [settings, setSettings] = useState<RecognitionSettings | null>(null);
  const [applying, setApplying] = useState<RecognitionMode | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const res = await authFetch('/api/v1/runtime-settings/recognition');
        const body = await parseJson<RecognitionSettings & { detail?: string }>(res);
        if (!res.ok || !body) throw new Error(body?.detail || `HTTP ${res.status}`);
        if (!cancelled) {
          setSettings(body);
          setError(null);
        }
      } catch (err) {
        if (!cancelled) setError(localizeErrorMessage(err, '识别模式加载失败'));
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  async function applyMode(mode: RecognitionMode) {
    if (!settings || settings.mode === mode || applying) return;
    const previous = settings;
    setApplying(mode);
    setSettings({ ...settings, mode });
    setError(null);
    try {
      const res = await authFetch('/api/v1/runtime-settings/recognition', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ mode }),
      });
      const body = await parseJson<RecognitionSettings & { detail?: string }>(res);
      if (!res.ok || !body) throw new Error(body?.detail || `HTTP ${res.status}`);
      setSettings(body);
    } catch (err) {
      setSettings(previous);
      setError(localizeErrorMessage(err, '识别模式保存失败'));
    } finally {
      setApplying(null);
    }
  }

  return (
    <section
      className="surface-subtle max-w-2xl space-y-4 p-4"
      data-testid="admin-recognition-mode-panel"
    >
      <PanelHeading
        title="识别模式"
        description="按需在速度和召回之间切换；保存后立即生效，无需重启服务。"
      />
      {error && (
        <Alert variant="destructive">
          <AlertDescription>{error}</AlertDescription>
        </Alert>
      )}
      <div className="grid gap-2 sm:grid-cols-3">
        {MODE_OPTIONS.map((option) => {
          const selected = settings?.mode === option.id;
          return (
            <button
              key={option.id}
              type="button"
              disabled={!settings || applying !== null}
              aria-pressed={selected}
              onClick={() => void applyMode(option.id)}
              className={cn(
                'rounded-lg border p-3 text-left transition-colors disabled:opacity-60',
                selected
                  ? 'border-primary bg-background shadow-sm'
                  : 'border-border bg-background hover:border-primary/50',
              )}
            >
              <div className="flex items-center justify-between gap-2">
                <span className="text-sm font-semibold text-foreground">{option.label}</span>
                {selected && <span className="text-[11px] text-primary">当前</span>}
              </div>
              <p className="mt-1 text-xs leading-5 text-muted-foreground">{option.description}</p>
            </button>
          );
        })}
      </div>
      <p className="text-xs text-muted-foreground">
        只调整辅助检测与补检环节，不改变你在识别清单里勾选的实体类型；对运行中任务的下一页也生效。
      </p>
    </section>
  );
}
