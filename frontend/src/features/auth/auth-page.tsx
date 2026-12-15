// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useMemo, useState, type FormEvent } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { Eye, EyeOff, Globe, Loader2, Moon, Sun } from 'lucide-react';
import { brandName, brandTagline } from '@/config/brand';
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert';
import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { useTheme } from '@/hooks/use-theme';
import { useI18n, useT } from '@/i18n';
import { readLastUsername, readRememberPreference, saveRememberPreference } from '@/lib/auth-token';
import { cn } from '@/lib/utils';
import { resolveAuthMode, resolveAuthNext, type AuthMode } from './auth-routing';
import { useAuth } from './auth-context';

function BrandMark({
  inverted = false,
  size = 'md',
}: {
  inverted?: boolean;
  size?: 'md' | 'lg';
}) {
  return (
    <span
      className={cn(
        'grid shrink-0 place-items-center',
        size === 'lg' ? 'size-10 rounded-xl' : 'size-8 rounded-lg',
        inverted
          ? 'bg-zinc-100 text-zinc-950 shadow-[0_1px_0_rgba(255,255,255,0.25)_inset,0_2px_10px_rgba(0,0,0,0.45)]'
          : 'text-primary-foreground shadow-[var(--primary-shadow)] [background:var(--primary-bg)]',
      )}
      aria-hidden="true"
    >
      <svg
        width={size === 'lg' ? '16' : '14'}
        height={size === 'lg' ? '16' : '14'}
        viewBox="0 0 16 16"
        fill="none"
      >
        <rect x="2" y="3" width="12" height="2" rx="0.5" fill="currentColor" opacity="0.4" />
        <rect x="2" y="7" width="9" height="2.2" rx="0.5" fill="currentColor" />
        <rect x="2" y="11" width="6" height="2" rx="0.5" fill="currentColor" opacity="0.4" />
      </svg>
    </span>
  );
}

interface RedactionSpanProps {
  text: string;
  tag: string;
  redacted: boolean;
}

function RedactionSpan({ text, tag, redacted }: RedactionSpanProps) {
  return (
    <span
      className={cn(
        'relative mx-0.5 inline-flex items-baseline rounded-[4px] px-1.5 py-0.5 align-baseline font-mono text-[12px] transition-all duration-300',
        redacted
          ? 'bg-zinc-100 text-zinc-950 shadow-[0_1px_2px_rgba(0,0,0,0.35)]'
          : 'border-b border-zinc-400/70 bg-white/[0.08] text-zinc-100',
      )}
    >
      {redacted ? (
        <span className="inline-flex items-center gap-1 tracking-tight">
          <span className="size-1 rounded-full bg-zinc-950/60" aria-hidden="true" />
          <span className="text-[10.5px] font-semibold tracking-wider">{tag}</span>
        </span>
      ) : (
        <span>{text}</span>
      )}
    </span>
  );
}

function AuthShowcasePanel({ locale }: { locale: 'zh' | 'en' }) {
  const t = useT();
  const [redacted, setRedacted] = useState(true);
  const isZh = locale === 'zh';

  return (
    <aside className="relative hidden flex-col justify-between overflow-hidden border-r border-border bg-[#09090B] p-10 text-zinc-100 lg:flex xl:p-12">
      {/* Subtle architectural dot matrix & studio top rim */}
      <div
        className="pointer-events-none absolute inset-0 opacity-70"
        style={{
          backgroundImage: 'radial-gradient(rgba(255,255,255,0.08) 1px, transparent 1px)',
          backgroundSize: '22px 22px',
          maskImage: 'radial-gradient(ellipse 80% 75% at 45% 42%, black 25%, transparent 100%)',
          WebkitMaskImage:
            'radial-gradient(ellipse 80% 75% at 45% 42%, black 25%, transparent 100%)',
        }}
        aria-hidden="true"
      />
      <div
        className="pointer-events-none absolute inset-0"
        style={{
          background:
            'radial-gradient(640px circle at 12% 8%, rgba(255,255,255,0.06), transparent 62%)',
        }}
        aria-hidden="true"
      />

      {/* Top brand lockup */}
      <div className="relative z-10 flex items-center justify-between gap-4">
        <div className="flex min-w-0 items-center gap-3">
          <BrandMark inverted />
          <div className="min-w-0">
            <div className="truncate text-[14px] font-semibold tracking-tight text-zinc-100">
              {brandName(t)}
            </div>
            <div className="truncate text-xs text-zinc-400">{brandTagline(t)}</div>
          </div>
        </div>
        <span className="inline-flex shrink-0 items-center gap-1.5 rounded-full border border-white/10 bg-white/[0.04] px-2.5 py-1 font-mono text-[10.5px] uppercase tracking-[0.06em] text-zinc-400">
          <span className="size-1.5 rounded-full bg-emerald-400/90" aria-hidden="true" />
          {isZh ? '本地零外传' : 'LOCAL · ZERO EGRESS'}
        </span>
      </div>

      {/* Center interactive redaction specimen */}
      <div className="relative z-10 my-auto py-10">
        <div className="max-w-[468px] space-y-6">
          <div className="space-y-2.5">
            <h2 className="text-[28px] font-semibold leading-[1.22] tracking-[-0.03em] text-zinc-50 xl:text-[32px]">
              {isZh
                ? '统一治理每一份非结构化数据'
                : 'Govern every unstructured document on your own infrastructure.'}
            </h2>
            <p className="text-[13.5px] leading-relaxed text-zinc-400">
              {isZh
                ? '覆盖合同文稿、扫描影像与结构化库表的私有化敏感识别、脱敏复核与审计交付。'
                : 'Private PII detection, visual masking, and auditable delivery across documents, scans, and tables.'}
            </p>
          </div>

          {/* Specimen document card */}
          <div className="overflow-hidden rounded-xl border border-white/10 bg-zinc-900/75 shadow-[0_24px_64px_-24px_rgba(0,0,0,0.85)] backdrop-blur-md">
            <div className="flex items-center justify-between gap-3 border-b border-white/[0.08] px-4 py-2.5">
              <div className="flex min-w-0 items-center gap-2">
                <span className="truncate font-mono text-[11.5px] text-zinc-300">
                  {isZh ? '合作协议_示例文稿.pdf' : 'sample_agreement_demo.pdf'}
                </span>
                <span className="rounded border border-white/10 bg-white/[0.05] px-1.5 py-0.5 font-mono text-[10px] tabular-nums text-zinc-400">
                  4 PII
                </span>
              </div>

              <div className="inline-flex shrink-0 items-center rounded-md border border-white/10 bg-black/35 p-0.5 text-[11px]">
                <button
                  type="button"
                  onClick={() => setRedacted(true)}
                  className={cn(
                    'rounded-[5px] px-2 py-0.5 font-medium transition-colors',
                    redacted ? 'bg-zinc-100 text-zinc-950' : 'text-zinc-400 hover:text-zinc-200',
                  )}
                >
                  {isZh ? '脱敏预览' : 'Redacted'}
                </button>
                <button
                  type="button"
                  onClick={() => setRedacted(false)}
                  className={cn(
                    'rounded-[5px] px-2 py-0.5 font-medium transition-colors',
                    !redacted ? 'bg-zinc-100 text-zinc-950' : 'text-zinc-400 hover:text-zinc-200',
                  )}
                >
                  {isZh ? '原稿对比' : 'Original'}
                </button>
              </div>
            </div>

            <div className="px-5 py-5 text-[13px] leading-[2] text-zinc-300/90">
              {isZh ? (
                <p>
                  本示例由甲方代表
                  <RedactionSpan text="张三" tag="PERSON" redacted={redacted} />
                  （证件号
                  <RedactionSpan text="11010119900101000X" tag="ID_CARD" redacted={redacted} />
                  ）与乙方
                  <RedactionSpan text="示例科技有限公司" tag="ORG" redacted={redacted} />
                  签署。结算款项汇入账户
                  <RedactionSpan text="6222 0000 0000 0000" tag="BANK_CARD" redacted={redacted} />
                  ，本段均为模拟数据。
                </p>
              ) : (
                <p>
                  Sample agreement between
                  <RedactionSpan text="Jane Doe" tag="PERSON" redacted={redacted} />
                  (ID
                  <RedactionSpan text="000-00-0000" tag="ID_CARD" redacted={redacted} />
                  ) and counterparty
                  <RedactionSpan text="Acme Demo Corp." tag="ORG" redacted={redacted} />
                  . Settlement account
                  <RedactionSpan text="4000 0000 0000 0000" tag="ACCOUNT" redacted={redacted} />
                  (synthetic preview data).
                </p>
              )}
            </div>

            <div className="flex items-center justify-between gap-2 border-t border-white/[0.08] bg-white/[0.02] px-4 py-2 font-mono text-[10.5px] text-zinc-500">
              <span>{isZh ? 'HaS 语义引擎 · 0 字节外传' : 'HaS Engine · 0 bytes uploaded'}</span>
              <span>
                {redacted
                  ? isZh
                    ? '4 / 4 已遮蔽'
                    : '4 / 4 masked'
                  : isZh
                    ? '4 处已标定'
                    : '4 detected'}
              </span>
            </div>
          </div>
        </div>
      </div>

      {/* Bottom 3-column hairline footer */}
      <div className="relative z-10 grid grid-cols-3 gap-6 border-t border-white/10 pt-5">
        <div>
          <div className="font-mono text-[10.5px] text-zinc-500">01</div>
          <div className="mt-1 text-xs font-medium text-zinc-200">
            {isZh ? '私有离线推理' : 'Private Inference'}
          </div>
          <div className="mt-0.5 text-[11.5px] text-zinc-500">
            {isZh ? '数据全程留存内网' : 'Runs locally on your host'}
          </div>
        </div>
        <div>
          <div className="font-mono text-[10.5px] text-zinc-500">02</div>
          <div className="mt-1 text-xs font-medium text-zinc-200">
            {isZh ? '全格式统一工作流' : 'Unified Formats'}
          </div>
          <div className="mt-0.5 text-[11.5px] text-zinc-500">
            {isZh ? '文档 · 扫描件 · 库表' : 'Docs · Scans · Databases'}
          </div>
        </div>
        <div>
          <div className="font-mono text-[10.5px] text-zinc-500">03</div>
          <div className="mt-1 text-xs font-medium text-zinc-200">
            {isZh ? '可追溯审计交付' : 'Auditable Output'}
          </div>
          <div className="mt-0.5 text-[11.5px] text-zinc-500">
            {isZh ? '版本留痕 · 复核可回退' : 'Versioned & reviewable'}
          </div>
        </div>
      </div>
    </aside>
  );
}

export function AuthPage() {
  const t = useT();
  const { locale, setLocale } = useI18n();
  const { theme, toggleTheme } = useTheme();
  const location = useLocation();
  const navigate = useNavigate();
  const { status, login, setup, register } = useAuth();
  const [mode, setMode] = useState<AuthMode>(() => resolveAuthMode(location.search));
  const [username, setUsername] = useState(() => readLastUsername());
  const [password, setPassword] = useState('');
  const [remember, setRemember] = useState(() => readRememberPreference());
  const [confirmPassword, setConfirmPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [showConfirmPassword, setShowConfirmPassword] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // License 到期/失效横幅（/license/status 是公开端点，登录前即可读）
  const [licenseNotice, setLicenseNotice] = useState<string | null>(null);

  useEffect(() => {
    fetch('/api/v1/license/status')
      .then(async (res) => {
        if (!res.ok) return;
        const s = (await res.json()) as { state?: string; days_left?: number | null };
        const key =
          s.state === 'expiring_soon'
            ? 'auth.license.expiringSoon'
            : s.state === 'grace_readonly'
              ? 'auth.license.graceReadonly'
              : s.state === 'blocked' || s.state === 'invalid'
                ? 'auth.license.blocked'
                : null;
        if (key) setLicenseNotice(t(key).replace('{days}', String(s.days_left ?? '')));
      })
      .catch(() => {
        /* 拉不到状态就不显示横幅 */
      });
  }, [t]);

  const needsSetup = status?.password_set === false;
  const isRegister = !needsSetup && mode === 'register';
  const next = useMemo(() => resolveAuthNext(location.search), [location.search]);

  function switchMode(nextMode: AuthMode) {
    setError(null);
    setConfirmPassword('');
    setMode(nextMode);
    const params = new URLSearchParams(location.search);
    if (nextMode === 'register') {
      params.set('mode', 'register');
    } else {
      params.delete('mode');
    }
    const search = params.toString();
    navigate(`${location.pathname}${search ? `?${search}` : ''}`, { replace: true });
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if ((needsSetup || isRegister) && password !== confirmPassword) {
      setError(t('auth.error.passwordMismatch'));
      return;
    }

    setSubmitting(true);
    try {
      if (needsSetup) {
        await setup(username, password, remember);
      } else if (isRegister) {
        await register(username, password, remember);
      } else {
        await login(username, password, remember);
      }
      navigate(isRegister ? '/' : next, { replace: true });
    } catch (err) {
      setError(err instanceof Error ? err.message : t('auth.error.generic'));
    } finally {
      setSubmitting(false);
    }
  }

  const isZh = locale === 'zh';

  return (
    <div className="grid min-h-dvh w-full bg-background lg:grid-cols-[minmax(0,1.08fr)_minmax(0,1fr)]">
      <AuthShowcasePanel locale={locale} />

      <main className="relative flex min-h-dvh flex-col bg-background">
        {/* Top bar — shadcn/ui authentication pattern */}
        <header className="flex shrink-0 items-center justify-between px-6 py-4 sm:px-8">
          <div className="flex items-center gap-2.5 lg:invisible">
            <BrandMark />
            <span className="text-sm font-semibold tracking-tight text-foreground">
              {brandName(t)}
            </span>
          </div>

          <div className="flex items-center gap-1">
            {!needsSetup && (
              <>
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  className="h-8 px-3 text-[13px] font-medium text-foreground/80 hover:text-foreground"
                  onClick={() => switchMode(isRegister ? 'login' : 'register')}
                >
                  {isRegister ? (isZh ? '登录' : 'Sign in') : isZh ? '注册' : 'Sign up'}
                </Button>
                <span className="mx-1 h-3.5 w-px bg-border" aria-hidden="true" />
              </>
            )}
            <Button
              type="button"
              variant="ghost"
              size="icon"
              className="size-8 text-muted-foreground hover:text-foreground"
              onClick={toggleTheme}
              aria-label={theme === 'dark' ? 'Switch to light mode' : 'Switch to dark mode'}
              title={
                theme === 'dark'
                  ? isZh
                    ? '浅色模式'
                    : 'Light mode'
                  : isZh
                    ? '深色模式'
                    : 'Dark mode'
              }
              data-testid="auth-theme-toggle"
            >
              {theme === 'dark' ? <Sun className="size-4" /> : <Moon className="size-4" />}
            </Button>
            <Button
              type="button"
              variant="ghost"
              size="sm"
              className="h-8 gap-1.5 px-2.5 text-xs text-muted-foreground hover:text-foreground"
              onClick={() => setLocale(locale === 'zh' ? 'en' : 'zh')}
              data-testid="auth-lang-toggle"
            >
              <Globe className="size-3.5" />
              <span>{locale === 'zh' ? 'EN' : '中文'}</span>
            </Button>
          </div>
        </header>

        {/* Centered clean form */}
        <div className="flex flex-1 items-center justify-center px-6 py-8 sm:px-10">
          <div className="w-full max-w-[350px] space-y-6">
            {licenseNotice && (
              <div
                className="rounded-lg border border-[var(--warning-border)] bg-[var(--warning-surface)] px-3.5 py-2.5 text-xs leading-5 text-[var(--warning-foreground)]"
                data-testid="license-banner"
              >
                {licenseNotice}
              </div>
            )}

            <div className="flex flex-col items-center space-y-2 text-center">
              <BrandMark size="lg" />
              <div className="space-y-1 pt-1">
                <h1 className="text-[22px] font-semibold tracking-[-0.025em] text-foreground">
                  {needsSetup
                    ? t('auth.setup.title')
                    : isRegister
                      ? t('auth.register.title')
                      : t('auth.login.title')}
                </h1>
                <p className="text-[13px] text-muted-foreground">
                  {needsSetup
                    ? t('auth.setup.description')
                    : isRegister
                      ? t('auth.register.description')
                      : t('auth.login.description')}
                </p>
              </div>
            </div>

            <form className="space-y-4" onSubmit={(event) => void handleSubmit(event)}>
              {error && (
                <Alert variant="destructive">
                  <AlertTitle>{t('auth.error.title')}</AlertTitle>
                  <AlertDescription>{error}</AlertDescription>
                </Alert>
              )}

              <div className="space-y-1.5">
                <Label htmlFor="auth-username" className="text-[13px] font-medium text-foreground">
                  {t('auth.username')}
                </Label>
                <Input
                  id="auth-username"
                  type="text"
                  autoComplete="username"
                  className="h-10 rounded-lg"
                  value={username}
                  onChange={(event) => setUsername(event.target.value)}
                  placeholder={t('auth.username.placeholder')}
                  required
                />
              </div>

              <div className="space-y-1.5">
                <Label htmlFor="auth-password" className="text-[13px] font-medium text-foreground">
                  {t('auth.password')}
                </Label>
                <div className="relative">
                  <Input
                    id="auth-password"
                    type={showPassword ? 'text' : 'password'}
                    autoComplete={needsSetup || isRegister ? 'new-password' : 'current-password'}
                    className="h-10 rounded-lg pr-10"
                    value={password}
                    onChange={(event) => setPassword(event.target.value)}
                    placeholder={t('auth.password.placeholder')}
                    required
                  />
                  <button
                    type="button"
                    tabIndex={-1}
                    onClick={() => setShowPassword((prev) => !prev)}
                    aria-label={
                      showPassword
                        ? isZh
                          ? '隐藏密码'
                          : 'Hide password'
                        : isZh
                          ? '显示密码'
                          : 'Show password'
                    }
                    className="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-md p-1 text-muted-foreground transition-colors hover:text-foreground"
                  >
                    {showPassword ? <EyeOff className="size-4" /> : <Eye className="size-4" />}
                  </button>
                </div>
              </div>

              {(needsSetup || isRegister) && (
                <div className="space-y-1.5">
                  <Label
                    htmlFor="auth-confirm-password"
                    className="text-[13px] font-medium text-foreground"
                  >
                    {t('auth.confirmPassword')}
                  </Label>
                  <div className="relative">
                    <Input
                      id="auth-confirm-password"
                      type={showConfirmPassword ? 'text' : 'password'}
                      autoComplete="new-password"
                      className="h-10 rounded-lg pr-10"
                      value={confirmPassword}
                      onChange={(event) => setConfirmPassword(event.target.value)}
                      placeholder={t('auth.confirmPassword.placeholder')}
                      required
                    />
                    <button
                      type="button"
                      tabIndex={-1}
                      onClick={() => setShowConfirmPassword((prev) => !prev)}
                      aria-label={
                        showConfirmPassword
                          ? isZh
                            ? '隐藏确认密码'
                            : 'Hide confirm password'
                          : isZh
                            ? '显示确认密码'
                            : 'Show confirm password'
                      }
                      className="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-md p-1 text-muted-foreground transition-colors hover:text-foreground"
                    >
                      {showConfirmPassword ? (
                        <EyeOff className="size-4" />
                      ) : (
                        <Eye className="size-4" />
                      )}
                    </button>
                  </div>
                </div>
              )}

              <div className="flex items-center justify-between pt-0.5">
                <label className="inline-flex cursor-pointer items-center gap-2 text-[13px] text-muted-foreground transition-colors hover:text-foreground">
                  <Checkbox
                    checked={remember}
                    onCheckedChange={(checked) => {
                      const nextValue = checked === true;
                      setRemember(nextValue);
                      saveRememberPreference(nextValue);
                    }}
                    data-testid="auth-remember"
                  />
                  <span>{t('auth.remember')}</span>
                </label>
              </div>

              <Button
                className="h-10 w-full rounded-lg text-[13.5px] font-medium"
                type="submit"
                disabled={submitting}
              >
                {submitting ? (
                  <>
                    <Loader2 className="mr-1.5 size-4 animate-spin" />
                    <span>{t('auth.submitting')}</span>
                  </>
                ) : needsSetup ? (
                  t('auth.setup.submit')
                ) : isRegister ? (
                  t('auth.register.submit')
                ) : (
                  t('auth.login.submit')
                )}
              </Button>
            </form>

            {needsSetup ? (
              <p className="text-center text-xs leading-5 text-muted-foreground">
                {t('auth.setup.hint')}
              </p>
            ) : (
              <p className="text-center text-[13px] text-muted-foreground">
                {isRegister
                  ? isZh
                    ? '已有账号？'
                    : 'Already have an account? '
                  : isZh
                    ? '还没有账号？'
                    : "Don't have an account? "}
                <button
                  type="button"
                  className="ml-1 font-medium text-foreground underline underline-offset-4 transition-opacity hover:opacity-80"
                  onClick={() => switchMode(isRegister ? 'login' : 'register')}
                >
                  {isRegister
                    ? t('auth.register.switchToLogin')
                    : t('auth.login.switchToRegister')}
                </button>
              </p>
            )}
          </div>
        </div>

        {/* Whisper-quiet bottom deployment note */}
        <footer className="shrink-0 px-6 pb-6 text-center text-[11.5px] text-muted-foreground/65">
          {t('auth.login.hint')}
        </footer>
      </main>
    </div>
  );
}

export default AuthPage;
