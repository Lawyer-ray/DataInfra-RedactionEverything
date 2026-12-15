// Copyright 2026 DataInfra-RedactionEverything Contributors

import { get, put } from './api-client';

export interface BidConfig {
  law_firm_names: string[];
  updated_at?: string | null;
}

export async function fetchBidConfig(): Promise<BidConfig> {
  const data = await get<BidConfig>('/bid-config');
  return {
    law_firm_names: Array.isArray(data?.law_firm_names) ? data.law_firm_names : [],
    updated_at: data?.updated_at ?? null,
  };
}

export async function saveBidConfig(lawFirmNames: string[]): Promise<BidConfig> {
  const data = await put<BidConfig>('/bid-config', { law_firm_names: lawFirmNames });
  return {
    law_firm_names: Array.isArray(data?.law_firm_names) ? data.law_firm_names : [],
    updated_at: data?.updated_at ?? null,
  };
}
