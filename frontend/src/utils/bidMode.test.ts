// Copyright 2026 DataInfra-RedactionEverything Contributors

import { describe, expect, it } from 'vitest';

import { formatBidLawFirmNames, parseBidLawFirmNames } from './bidMode';

describe('bidMode helpers', () => {
  it('parses newline and comma separated firm names and dedupes', () => {
    expect(
      parseBidLawFirmNames('北京某星云达（广州）律师事务所\n某星云达, 北京某星云达（广州）律师事务所'),
    ).toEqual(['北京某星云达（广州）律师事务所', '某星云达']);
    expect(parseBidLawFirmNames('  \n ,')).toEqual([]);
  });

  it('formats names one per line', () => {
    expect(formatBidLawFirmNames(['甲律所', '乙律所'])).toBe('甲律所\n乙律所');
    expect(formatBidLawFirmNames(null)).toBe('');
  });
});
