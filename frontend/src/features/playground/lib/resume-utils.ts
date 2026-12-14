// Copyright 2026 DataInfra-RedactionEverything Contributors

import type { BoundingBox, Entity } from '../types';

export interface StoredFileSnapshot {
  id?: string;
  file_id?: string;
  original_filename?: string;
  filename?: string;
  stored_filename?: string;
  file_type?: string;
  file_size?: number;
  page_count?: number;
  is_scanned?: boolean;
  content?: string | null;
  pages?: string[] | null;
  entities?: unknown;
  bounding_boxes?: unknown;
  vision_quality?: unknown;
  output_path?: string | null;
}

function normalizeBox(raw: Record<string, unknown>, fallbackId: string, fallbackPage: number): BoundingBox {
  const pageNum = Number(raw.page ?? fallbackPage);
  return {
    ...raw,
    id: typeof raw.id === 'string' && raw.id.trim() ? raw.id : fallbackId,
    x: Number(raw.x ?? 0),
    y: Number(raw.y ?? 0),
    width: Number(raw.width ?? 0),
    height: Number(raw.height ?? 0),
    page: Number.isFinite(pageNum) && pageNum > 0 ? Math.trunc(pageNum) : fallbackPage,
    type: String(raw.type ?? ''),
    selected: raw.selected !== false,
  } as BoundingBox;
}

/**
 * Normalize persisted `bounding_boxes` from `GET /api/v1/files/{file_id}`.
 * Supports both page-keyed dicts (`{ "1": [...], "2": [...] }`) and flat arrays.
 */
export function extractStoredBoundingBoxes(raw: unknown): BoundingBox[] {
  if (!raw) return [];
  if (Array.isArray(raw)) {
    return raw
      .filter((item): item is Record<string, unknown> => !!item && typeof item === 'object')
      .map((item, idx) => normalizeBox(item, `bbox_${idx}`, 1));
  }
  if (typeof raw !== 'object') return [];

  const entries = Object.entries(raw as Record<string, unknown>).sort(
    ([a], [b]) => (Number(a) || 0) - (Number(b) || 0),
  );
  const out: BoundingBox[] = [];
  for (const [pageKey, pageItems] of entries) {
    if (!Array.isArray(pageItems)) continue;
    const pageNum = Math.max(1, Number.parseInt(pageKey, 10) || 1);
    pageItems.forEach((item, idx) => {
      if (!item || typeof item !== 'object') return;
      out.push(normalizeBox(item as Record<string, unknown>, `bbox_p${pageNum}_${idx}`, pageNum));
    });
  }
  return out;
}

/**
 * Normalize persisted `entities` from `GET /api/v1/files/{file_id}`.
 */
export function extractStoredEntities(raw: unknown): Entity[] {
  if (!Array.isArray(raw)) return [];
  return raw
    .filter((item): item is Record<string, unknown> => !!item && typeof item === 'object')
    .map(
      (item, idx) =>
        ({
          ...item,
          id: typeof item.id === 'string' && item.id.trim() ? item.id : `entity_${idx}`,
          selected: item.selected !== false,
          source: (item.source as Entity['source']) || 'llm',
        }) as Entity,
    );
}

export function hasStoredVisionRecognition(
  snapshot: StoredFileSnapshot,
  boxes: BoundingBox[],
): boolean {
  if (boxes.length > 0 || Boolean(snapshot.output_path)) return true;
  if (snapshot.vision_quality && typeof snapshot.vision_quality === 'object') {
    return Object.keys(snapshot.vision_quality as Record<string, unknown>).length > 0;
  }
  return false;
}

export function hasStoredTextRecognition(
  snapshot: StoredFileSnapshot,
  entities: Entity[],
): boolean {
  return entities.length > 0 || Boolean(snapshot.output_path);
}
