// Copyright 2026 DataInfra-RedactionEverything Contributors

import { describe, expect, it } from 'vitest';
import {
  extractStoredBoundingBoxes,
  extractStoredEntities,
  hasStoredTextRecognition,
  hasStoredVisionRecognition,
} from './resume-utils';

describe('playground resume utils', () => {
  it('sorts page-keyed bounding boxes numerically and preserves page numbers', () => {
    const boxes = extractStoredBoundingBoxes({
      '10': [{ x: 0.1, y: 0.2, width: 0.3, height: 0.1, type: 'PERSON' }],
      '2': [{ id: 'b2', x: 0.2, y: 0.3, width: 0.2, height: 0.05, type: 'official_seal', selected: false }],
      '1': [{ x: 0.05, y: 0.1, width: 0.15, height: 0.04, type: 'PHONE' }],
    });

    expect(boxes.map((b) => b.page)).toEqual([1, 2, 10]);
    expect(boxes[0].id).toBe('bbox_p1_0');
    expect(boxes[0].selected).toBe(true);
    expect(boxes[1].id).toBe('b2');
    expect(boxes[1].selected).toBe(false);
    expect(boxes[2].page).toBe(10);
  });

  it('normalizes stored entities with default selected and source', () => {
    const entities = extractStoredEntities([
      { text: 'Alice', type: 'PERSON', start: 0, end: 5 },
      { id: 'e2', text: '13800138000', type: 'PHONE', start: 6, end: 17, selected: false, source: 'regex' },
    ]);

    expect(entities).toHaveLength(2);
    expect(entities[0]).toMatchObject({ id: 'entity_0', selected: true, source: 'llm' });
    expect(entities[1]).toMatchObject({ id: 'e2', selected: false, source: 'regex' });
  });

  it('detects whether stored vision or text recognition already ran', () => {
    expect(hasStoredVisionRecognition({}, [])).toBe(false);
    expect(hasStoredVisionRecognition({ vision_quality: { '1': { boxes: 0 } } }, [])).toBe(true);
    expect(hasStoredVisionRecognition({ output_path: '/tmp/out.pdf' }, [])).toBe(true);
    expect(hasStoredTextRecognition({}, [])).toBe(false);
    expect(hasStoredTextRecognition({ output_path: '/tmp/out.docx' }, [])).toBe(true);
  });
});
