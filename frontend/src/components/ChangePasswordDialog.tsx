// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useState } from 'react';
import { useT } from '@/i18n';
import { Button } from '@/components/ui/button';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { authFetch } from '@/services/api-client';
import {
  clearStoredToken,
  readRememberPreference,
  saveStoredToken,
} from '@/lib/auth-token';
import { localizeErrorMessage } from '@/utils/localizeError';

interface Props {
  open: boolean;
  onClose: () => void;
}

export function ChangePasswordDialog({ open, onClose }: Props) {
  const t = useT();
  const [oldPassword, setOldPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  const reset = () => {
    setOldPassword('');
    setNewPassword('');
    setConfirmPassword('');
    setError(null);
    setDone(false);
  };

  const close = () => {
    reset();
    onClose();
  };

  async function submit() {
    if (newPassword !== confirmPassword) {
      setError(t('auth.changePassword.mismatch'));
      return;
    }
    setSaving(true);
    setError(null);
    try {
      const remember = readRememberPreference();
      const res = await authFetch('/api/v1/auth/change-password', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          old_password: oldPassword,
          new_password: newPassword,
          remember,
        }),
      });
      if (!res.ok) {
        let detail = `HTTP ${res.status}`;
        try {
          const body = (await res.json()) as { detail?: string };
          if (body?.detail) detail = body.detail;
        } catch {
          /* keep status text */
        }
        throw new Error(detail);
      }
      // Backend rotates the session cookie in the response - no re-login needed.
      // 「记住我」下本地 token 副本也要换成新 token：旧 token 已被 auth_version 递增作废。
      const body = (await res.json()) as { access_token?: string; expires_in?: number } | null;
      if (remember && body?.access_token && body.expires_in) {
        saveStoredToken(body.access_token, body.expires_in);
      } else {
        clearStoredToken();
      }
      setDone(true);
    } catch (err) {
      setError(localizeErrorMessage(err, 'auth.changePassword.failed'));
    } finally {
      setSaving(false);
    }
  }

  return (
    <Dialog open={open} onOpenChange={(next) => !next && close()}>
      <DialogContent className="max-w-md p-6" data-testid="change-password-dialog">
        <DialogHeader className="text-left">
          <DialogTitle className="text-base font-semibold">
            {t('auth.changePassword')}
          </DialogTitle>
          <DialogDescription className="text-sm text-muted-foreground">
            {done ? t('auth.changePassword.success') : t('auth.changePassword.desc')}
          </DialogDescription>
        </DialogHeader>

        <form
          className="grid gap-5"
          onSubmit={(event) => {
            event.preventDefault();
            if (done || saving || !oldPassword || !newPassword || !confirmPassword) return;
            void submit();
          }}
        >
        {!done && (
          <div className="space-y-3">
            <div className="space-y-1.5">
              <Label htmlFor="cp-old">{t('auth.changePassword.old')}</Label>
              <Input
                id="cp-old"
                type="password"
                autoComplete="current-password"
                value={oldPassword}
                onChange={(e) => setOldPassword(e.target.value)}
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="cp-new">{t('auth.changePassword.new')}</Label>
              <Input
                id="cp-new"
                type="password"
                autoComplete="new-password"
                value={newPassword}
                onChange={(e) => setNewPassword(e.target.value)}
              />
              <p className="text-xs text-muted-foreground">{t('auth.changePassword.policy')}</p>
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="cp-confirm">{t('auth.confirmPassword')}</Label>
              <Input
                id="cp-confirm"
                type="password"
                autoComplete="new-password"
                value={confirmPassword}
                onChange={(e) => setConfirmPassword(e.target.value)}
              />
            </div>
            {error && (
              <p className="text-sm text-destructive" role="alert">
                {error}
              </p>
            )}
          </div>
        )}

        <DialogFooter className="gap-2 pt-2 sm:justify-end">
          {done ? (
            <Button type="button" onClick={close} data-testid="change-password-done">
              {t('common.confirm')}
            </Button>
          ) : (
            <>
              <Button type="button" variant="outline" onClick={close}>
                {t('common.cancel')}
              </Button>
              <Button
                type="submit"
                disabled={saving || !oldPassword || !newPassword || !confirmPassword}
                data-testid="change-password-submit"
              >
                {saving ? t('auth.changePassword.saving') : t('auth.changePassword')}
              </Button>
            </>
          )}
        </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
