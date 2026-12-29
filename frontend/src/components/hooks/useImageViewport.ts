// Copyright 2026 DataInfra-RedactionEverything Contributors

import { useState, useRef, useEffect, useLayoutEffect, useCallback, useMemo } from 'react';
import { computeFitScale, type DisplaySize } from '../bbox-utils';

const ZOOM_MIN = 0.5;
const ZOOM_MAX = 3;
export const ZOOM_STEP = 0.1;

function clampZoom(value: number) {
  return Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, value));
}

interface ZoomAnchor {
  clientX: number;
  clientY: number;
  x: number;
  y: number;
}

export function useImageViewport(readOnly: boolean) {
  const viewportRef = useRef<HTMLDivElement>(null);
  const imageRef = useRef<HTMLImageElement>(null);
  const anchor = useRef<ZoomAnchor | null>(null);
  const [naturalSize, setNaturalSize] = useState<DisplaySize>({ width: 0, height: 0 });
  const [viewportSize, setViewportSize] = useState<DisplaySize>({ width: 0, height: 0 });
  const [zoom, setZoom] = useState(1);
  const targetZoom = useRef(1);

  useEffect(() => {
    const el = viewportRef.current;
    if (!el) return;
    // The content box shrinks when WebKit shows a scrollbar. Measuring the
    // stable outer box avoids a second rescale that would move the anchor.
    const ro = new ResizeObserver(([entry]) => {
      const box = entry.borderBoxSize?.[0];
      setViewportSize({
        width: box?.inlineSize ?? el.offsetWidth,
        height: box?.blockSize ?? el.offsetHeight,
      });
    });
    ro.observe(el, { box: 'border-box' });
    return () => ro.disconnect();
  }, []);

  const fit = computeFitScale(naturalSize, viewportSize);
  const scale = readOnly ? Math.min(fit, 1) : fit * zoom;
  const displayW = naturalSize.width * scale;
  const displayH = naturalSize.height * scale;
  const displaySize = useMemo<DisplaySize>(
    () => ({ width: displayW, height: displayH }),
    [displayW, displayH],
  );

  const handleImageLoad = useCallback(() => {
    const img = imageRef.current;
    if (img) setNaturalSize({ width: img.naturalWidth, height: img.naturalHeight });
  }, []);

  // Keep the image point under the cursor fixed during pinch. Toolbar zoom
  // uses the centre of the visible area. All coordinates are in CSS pixels.
  const measureAnchor = useCallback((event?: MouseEvent): ZoomAnchor | null => {
    const viewport = viewportRef.current;
    const image = imageRef.current?.getBoundingClientRect();
    if (!viewport || !image?.width || !image.height) return null;
    const bounds = viewport.getBoundingClientRect();
    const clientX = event?.clientX ?? bounds.left + bounds.width / 2;
    const clientY = event?.clientY ?? bounds.top + bounds.height / 2;
    return {
      clientX,
      clientY,
      x: (clientX - image.left) / image.width,
      y: (clientY - image.top) / image.height,
    };
  }, []);

  const zoomTo = useCallback(
    (value: number, point = measureAnchor()) => {
      anchor.current = point;
      targetZoom.current = clampZoom(value);
      setZoom(targetZoom.current);
    },
    [measureAnchor],
  );

  useLayoutEffect(() => {
    const viewport = viewportRef.current;
    const point = anchor.current;
    if (!viewport || !point || !imageRef.current) return;
    const rect = imageRef.current.getBoundingClientRect();
    viewport.scrollLeft += rect.left + rect.width * point.x - point.clientX;
    viewport.scrollTop += rect.top + rect.height * point.y - point.clientY;
    anchor.current = null;
  }, [zoom]);

  // WebKit emits gesture events, Chromium sends Ctrl+wheel. Leave ordinary
  // trackpad scrolling and page zoom outside this viewport to the browser.
  useEffect(() => {
    const viewport = viewportRef.current;
    if (!viewport || readOnly) return;
    let frame = 0;
    let start: { zoom: number; point: ZoomAnchor | null } | null = null;
    const schedule = (value: number, event: MouseEvent) => {
      event.preventDefault();
      if (!Number.isFinite(value)) return;
      targetZoom.current = clampZoom(value);
      cancelAnimationFrame(frame);
      const point = start?.point;
      frame = requestAnimationFrame(() =>
        zoomTo(targetZoom.current, point ?? measureAnchor(event)),
      );
    };
    const wheel = (event: WheelEvent) => {
      if (event.ctrlKey && start === null)
        schedule(targetZoom.current * Math.exp(-event.deltaY / 100), event);
    };
    const begin = (event: Event) => {
      event.preventDefault();
      // One stable anchor for the whole gesture, even if the document only
      // becomes scrollable part-way through the pinch.
      start = { zoom: targetZoom.current, point: measureAnchor(event as MouseEvent) };
    };
    const change = (event: Event) => {
      const gesture = event as MouseEvent & { scale: number };
      if (start !== null) schedule(start.zoom * gesture.scale, gesture);
    };
    const end = () => {
      start = null;
    };
    viewport.addEventListener('wheel', wheel, { passive: false });
    viewport.addEventListener('gesturestart', begin);
    viewport.addEventListener('gesturechange', change);
    viewport.addEventListener('gestureend', end);
    return () => {
      cancelAnimationFrame(frame);
      viewport.removeEventListener('wheel', wheel);
      viewport.removeEventListener('gesturestart', begin);
      viewport.removeEventListener('gesturechange', change);
      viewport.removeEventListener('gestureend', end);
    };
  }, [readOnly, measureAnchor, zoomTo]);

  return {
    viewportRef,
    imageRef,
    displaySize,
    displayW,
    displayH,
    zoom,
    zoomTo,
    zoomBy: (step: number) => zoomTo(Number((targetZoom.current + step).toFixed(2))),
    handleImageLoad,
  };
}
