// Copyright 2026 DataInfra-RedactionEverything Contributors

export const CHANNEL_NAME = 'playground-image-popout';

// Keep document names and IDs out of URLs. Each opener gets an independent
// channel, including on LAN deployments where randomUUID may be unavailable.
export function newEditorFragment(): string {
  return `#${crypto.getRandomValues(new Uint32Array(4)).join('-')}`;
}

export function editorChannelName(fragment: string): string {
  // The unscoped route is retained for windows opened by an older client.
  return fragment ? `${CHANNEL_NAME}:${fragment}` : CHANNEL_NAME;
}

export function matchesEditorPage(
  message: { fileId?: string; currentPage?: number },
  fileId: string | undefined,
  page: number,
): boolean {
  return !!fileId && message.fileId === fileId && message.currentPage === page;
}
