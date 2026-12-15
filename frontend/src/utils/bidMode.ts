// Copyright 2026 DataInfra-RedactionEverything Contributors

/** Split bid-mode law-firm names typed as one-per-line / comma separated. */
export function parseBidLawFirmNames(text: string | null | undefined): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of String(text ?? '').split(/[\n,，;；]+/)) {
    const value = raw.trim();
    if (!value) continue;
    const key = value.replace(/\s+/g, '').toLowerCase();
    if (!key || seen.has(key)) continue;
    seen.add(key);
    out.push(value);
  }
  return out;
}

export function formatBidLawFirmNames(names: string[] | null | undefined): string {
  return (names ?? []).join('\n');
}
