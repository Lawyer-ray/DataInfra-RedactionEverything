// Copyright 2026 DataInfra-RedactionEverything Contributors

import { describe, expect, it } from 'vitest';
import {
  CHANNEL_NAME,
  editorChannelName,
  matchesEditorPage,
  newEditorFragment,
} from './image-editor-channel';

describe('image popout sessions', () => {
  it('isolates simultaneous editors and keeps legacy URLs working', () => {
    const first = newEditorFragment();
    const second = newEditorFragment();
    const popup = new URL(`/playground/image-editor${first}`, 'https://localhost');
    expect(editorChannelName(popup.hash)).toBe(editorChannelName(first));
    expect(editorChannelName(first)).not.toBe(editorChannelName(second));
    expect(editorChannelName(first)).not.toBe(CHANNEL_NAME);
    expect(editorChannelName('')).toBe(CHANNEL_NAME);
  });

  it('rejects late edits after page changes, file switches and closing a document', () => {
    const edit = { fileId: 'one', currentPage: 2 };
    expect(matchesEditorPage(edit, 'one', 2)).toBe(true);
    expect(matchesEditorPage(edit, 'one', 3)).toBe(false);
    expect(matchesEditorPage(edit, 'two', 2)).toBe(false);
    expect(matchesEditorPage(edit, undefined, 2)).toBe(false);
    expect(matchesEditorPage({}, 'one', 2)).toBe(false);
  });
});
