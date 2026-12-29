// Copyright 2026 DataInfra-RedactionEverything Contributors

import { type FC, useEffect, useEffectEvent, useRef, useState } from 'react';
import ImageBBoxEditor, { type BoundingBox } from '@/components/ImageBBoxEditor';
import { PaginationRail } from '@/components/PaginationRail';
import { useT } from '@/i18n';
import { CHANNEL_NAME, editorChannelName, matchesEditorPage } from '../image-editor-channel';

interface TypeOption {
  id: string;
  name: string;
  color: string;
}

export const PlaygroundImagePopout: FC = () => {
  const t = useT();
  const [fileId, setFileId] = useState<string>();
  const [imageUrl, setImageUrl] = useState<string>('');
  const [boxes, setBoxes] = useState<BoundingBox[]>([]);
  const [types, setTypes] = useState<TypeOption[]>([]);
  const [currentPage, setCurrentPage] = useState(1);
  const [totalPages, setTotalPages] = useState(1);
  const [ready, setReady] = useState(false);
  const channelRef = useRef<BroadcastChannel | null>(null);
  const suppressRef = useRef(false);

  const onMessage = useEffectEvent((event: MessageEvent) => {
    const d = event.data;
    if (d?.type === 'init' || d?.type === 'page-update') {
      if (d.type === 'init') {
        setTypes(d.visionTypes ?? []);
        setReady(true);
      }
      if (d.type === 'init' || 'imageUrl' in d) {
        suppressRef.current = false;
        setFileId(d.fileId);
        setImageUrl(d.rawImageUrl || d.imageUrl || '');
        setBoxes(d.boxes ?? []);
      }
      setCurrentPage(Number(d.currentPage || 1));
      setTotalPages(Math.max(1, Number(d.totalPages || 1)));
    } else if (d?.type === 'image-update' && !fileId) {
      // A legacy opener sends the bitmap separately.
      setImageUrl(d.imageUrl || '');
    } else if (d?.type === 'boxes-update' && !suppressRef.current) {
      if (fileId && !matchesEditorPage(d, fileId, currentPage)) return;
      setBoxes(d.boxes ?? []);
    }
  });

  useEffect(() => {
    const ch = new BroadcastChannel(editorChannelName(window.location.hash));
    channelRef.current = ch;
    ch.onmessage = (event) => onMessage(event);
    ch.postMessage({ type: 'popout-ready' });
    return () => ch.close();
  }, []);

  const getTypeConfig = (typeId: string) => {
    const found = types.find((item) => item.id === typeId);
    return found ? { name: found.name, color: found.color } : { name: typeId, color: '#6366F1' };
  };

  const handleBoxesChange = (next: BoundingBox[]) => {
    setBoxes(next);
    suppressRef.current = true;
    channelRef.current?.postMessage({ type: 'boxes-sync', fileId, currentPage, boxes: next });
    requestAnimationFrame(() => {
      suppressRef.current = false;
    });
  };

  const handleBoxesCommit = (prev: BoundingBox[], next: BoundingBox[]) => {
    setBoxes(next);
    suppressRef.current = true;
    channelRef.current?.postMessage({
      type: 'boxes-commit',
      fileId,
      currentPage,
      prevBoxes: prev,
      nextBoxes: next,
    });
    requestAnimationFrame(() => {
      suppressRef.current = false;
    });
  };

  const handlePageChange = (page: number) => {
    const nextPage = Math.min(Math.max(1, page), totalPages);
    channelRef.current?.postMessage({ type: 'page-change', fileId, currentPage, page: nextPage });
  };

  if (!ready) {
    return (
      <div
        className="flex h-screen w-screen items-center justify-center bg-muted text-sm text-muted-foreground"
        data-testid="playground-popout-loading"
      >
        {t('playground.waitingConnection')}
      </div>
    );
  }

  return (
    <div
      className="flex h-screen w-screen flex-col overflow-hidden bg-muted"
      data-testid="playground-popout"
    >
      <ImageBBoxEditor
        imageSrc={imageUrl}
        boxes={boxes}
        onBoxesChange={handleBoxesChange}
        onBoxesCommit={handleBoxesCommit}
        getTypeConfig={getTypeConfig}
        viewportTopSlot={
          totalPages > 1 ? (
            <div className="w-full min-w-[320px]">
              <PaginationRail
                page={currentPage}
                pageSize={1}
                totalItems={totalPages}
                totalPages={totalPages}
                compact
                onPageChange={handlePageChange}
              />
            </div>
          ) : null
        }
      />
    </div>
  );
};

export { CHANNEL_NAME };
