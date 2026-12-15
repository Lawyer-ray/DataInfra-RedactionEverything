// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useEffect, useState, useCallback } from 'react';

export type ThemeMode = 'light' | 'dark';

const STORAGE_KEY = 'redaction_theme_v1';

function readInitialTheme(): ThemeMode {
  if (typeof window === 'undefined') return 'light';
  try {
    const saved = window.localStorage.getItem(STORAGE_KEY);
    if (saved === 'light' || saved === 'dark') return saved;
  } catch {
    // ignore storage errors in private mode
  }
  return 'light';
}

function applyTheme(mode: ThemeMode) {
  if (typeof document === 'undefined') return;
  document.documentElement.dataset.theme = mode;
  document.documentElement.classList.toggle('dark', mode === 'dark');
}

// Apply immediately on module load to avoid flash
if (typeof document !== 'undefined') {
  applyTheme(readInitialTheme());
}

const listeners = new Set<(mode: ThemeMode) => void>();
let currentTheme: ThemeMode = readInitialTheme();

export function setGlobalTheme(mode: ThemeMode) {
  currentTheme = mode;
  applyTheme(mode);
  try {
    window.localStorage.setItem(STORAGE_KEY, mode);
  } catch {
    // ignore
  }
  listeners.forEach((fn) => fn(mode));
}

export function useTheme() {
  const [theme, setThemeState] = useState<ThemeMode>(currentTheme);

  useEffect(() => {
    const listener = (next: ThemeMode) => setThemeState(next);
    listeners.add(listener);
    applyTheme(currentTheme);
    return () => {
      listeners.delete(listener);
    };
  }, []);

  const setTheme = useCallback((next: ThemeMode) => {
    setGlobalTheme(next);
  }, []);

  const toggleTheme = useCallback(() => {
    setGlobalTheme(currentTheme === 'dark' ? 'light' : 'dark');
  }, []);

  return { theme, setTheme, toggleTheme };
}
