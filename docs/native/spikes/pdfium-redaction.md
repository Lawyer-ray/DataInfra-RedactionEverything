# SPIKE 4 — PDFium content-level redaction from Swift C interop

- **Date:** 2026-12-16
- **Host:** Apple M1 Pro, 16 GB, macOS 26.7.3 (25G342), arm64
- **Toolchain:** Swift 6.4.2 (`swiftlang-6.4.2.1.9`), PyMuPDF 1.27.2.2
- **PDFium:** `chromium/8206` (`MAJOR=161 MINOR=0 BUILD=8206 PATCH=0`) from
  `bblanchon/pdfium-binaries` (`pdfium-mac-arm64.tgz`)

## Verdict

**GO** for content-level redaction via PDFium's C API. On a 2-page Chinese contract
fixture with 9 PII targets, PDFium found the text objects, replaced inline matches with
`FPDFText_SetText`, removed whole-object standalone matches with
`FPDFPage_RemoveObject`, regenerated content, and saved with
`FPDF_SaveAsCopy(FPDF_NO_INCREMENTAL)`. PyMuPDF verification passed every check: no
target in text extraction, `search_for`, ToUnicode-decoded page content streams, raw
file bytes, xref objects, or xref streams; metadata unchanged and leak-free; all
non-target text intact; pages render non-blank and visibly masked.

**Production isolation:** use an **XPC helper** for PDFium in the shipped app (see
[In-process vs XPC helper](#in-process-vs-xpc-helper)). The spike executable links
`libpdfium.dylib` in-process from SwiftPM for speed of iteration; the API surface in
`PDFium.swift` / `Redactor.swift` takes `Data` in and returns `Data` out, so it can move
behind an `NSXPCConnection` without changing redaction logic.

**Not yet general-purpose redaction:** see [Limitations / follow-ups](#limitations--follow-ups).
This proves the PDFium C API path, not a complete redaction policy.

## Files

All code is under `native/spikes/pdfium/`:

- `fetch_pdfium.sh` — re-downloads pinned `chromium/8206` into `vendor/` (sha256 verified)
- `Package.swift` — SwiftPM package with system library `CPDFium` + executable `pdfium-spike`
- `Sources/CPDFium/module.modulemap`, `Sources/CPDFium/shim.h` — C module map and
  `CPDFIUMWriteContext` C-layout wrapper for the `FPDF_FILEWRITE` callback
- `Sources/pdfium-spike/PDFium.swift` — library init, memory loading, text/wide-string
  helpers, `FPDF_FILEWRITE` sink, `extract-text`
- `Sources/pdfium-spike/Redactor.swift` — per-page object iteration and redaction
- `Sources/pdfium-spike/RenderBench.swift` — `FPDF_RenderPageBitmap` benchmark
- `Sources/pdfium-spike/main.swift` — CLI dispatch (`redact`, `extract-text`, `render-bench`)
- `make_fixture.py` — 2-page Chinese contract fixture generator
- `verify_redaction.py` — PyMuPDF verification + content-stream decoder
- `bench_render_pymupdf.py` — PyMuPDF comparison benchmarks
- `vendor/` — **local-only**, not committed (~8.4 MB; `libpdfium.dylib` is 8,094,448 bytes;
  per spike instructions `.gitignore` was not edited, so do not stage `vendor/`)
- `tmp/` — gitignored fixtures, outputs, reports, render PNGs

## Pinned PDFium and SwiftPM integration

`fetch_pdfium.sh` downloads and hash-verifies:

```
URL:    https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8206/pdfium-mac-arm64.tgz
SHA256: ff8b91a67548f723170700a4b6ca68d4facf40c12996b503f33b7a8b440fbc45
```

It is idempotent (skips if `vendor/` is present; `--force` re-downloads), runs from any
cwd, and preserves `LICENSE` + `licenses/` in `vendor/`.

Integration notes:

- `Sources/CPDFium/shim.h` includes `../../vendor/include/{fpdfview,fpdf_edit,fpdf_text,fpdf_save,fpdf_transformpage}.h`
  and declares `CPDFIUMWriteContext { FPDF_FILEWRITE file_write; void* user_data; }`.
  `file_write` is the first C struct member so the Swift `WriteBlock` callback can
  recover the Swift sink from the `FPDF_FILEWRITE*` pointer.
- `module.modulemap` is `[system]`, `header "shim.h"`, `link "pdfium"`.
- `Package.swift` adds `-L<package>/vendor/lib` and three `LC_RPATH`s:
  `@loader_path/../../../../vendor/lib` (SwiftPM 6.4 puts products under
  `.build/out/Products/Debug/`), `@loader_path/../../../vendor/lib` (classic
  `.build/<triple>/<config>/` fallback), and the absolute package `vendor/lib` path for
  local convenience. `otool -L` confirms `@rpath/libpdfium.dylib`.
- A shipped app should embed `libpdfium.dylib` in `Contents/Frameworks` (and sign/
  notarize it), use a single `@rpath` that matches that location, and not rely on the
  spike's absolute rpath.

CLI surface:

```
pdfium-spike redact <input.pdf> <output.pdf> <target1,target2,...>
pdfium-spike extract-text <input.pdf>
pdfium-spike render-bench <input.pdf> [--max-side 1500] [--iterations 3] [--warmup 1] [--flags 1]
```

## Workflow / API notes

1. **Init:** `FPDF_LIBRARY_CONFIG` with `version = 2`, passed to
   `FPDF_InitLibraryWithConfig`; `FPDF_DestroyLibrary` in `deinit` (kept alive with
   `withExtendedLifetime`). `FPDF_InitLibrary()` is documented as deprecated.
2. **Load from memory:** read `Data`, keep it pinned inside `withUnsafeBytes` for the
   document lifetime (header requirement), call `FPDF_LoadMemDocument64(base, count, nil)`.
   Errors are reported via `FPDF_GetLastError()`.
3. **Iterate page objects:** for each page, `FPDF_LoadPage` →
   `FPDFPage_CountObjects(page)` / `FPDFPage_GetObject(page, index)` →
   `FPDFPageObj_GetType(obj) == FPDF_PAGEOBJ_TEXT`.
4. **Read object text:** one `FPDFText_LoadPage(page)` per page; for each text object call
   `FPDFTextObj_GetText(obj, textPage, nil, 0)` to get byte length (includes trailing
   UTF-16 NUL), then call again with an `FPDF_WCHAR` buffer. PDFium guarantees UTF-16LE
   bytes; on little-endian arm64 the `UInt16` word array is directly decoded as UTF-16.
5. **Match/replace:** search each object's own string for each target. Non-empty target
   matches are replaced by `*` repeated per Unicode scalar; if the trimmed object string
   equals a target, the whole object is scheduled for removal instead:
   - `FPDFText_SetText(obj, wideText)` (`FPDF_WIDESTRING`, UTF-16LE + NUL terminator)
   - `FPDFPage_RemoveObject(page, obj)` then `FPDFPageObj_Destroy(obj)` (ownership is
     transferred to the caller on removal).
6. **Ordering rule:** close the page's `FPDF_TEXTPAGE` (`FPDFText_ClosePage`) **before**
   applying mutations, because the header states removing a text object invalidates all
   `FPDF_TEXTPAGE` handles for that page.
7. **Regenerate:** call `FPDFPage_GenerateContent(page)` after mutations; otherwise
   changes are lost on save/reload. `FPDF_ClosePage` after generation.
8. **Save:** custom `FPDF_FILEWRITE` (`version = 1`, `WriteBlock` appends to a Swift
   `Data` sink) passed to `FPDF_SaveAsCopy(document, &file_write, FPDF_NO_INCREMENTAL)`
   (`FPDF_NO_INCREMENTAL = 1 << 1` from `fpdf_save.h`; written as explicit constant to
   avoid macro import uncertainty). Write the accumulated `Data` atomically.
9. **Observed serialization:** PDFium rewrites each modified text object into its own
   content stream (fixture page 0: 1 content stream → 19 streams; page 1: 1 → 3 streams
   after 2 removals), aliases the same font xref as `/FXF1` in a new page resource dict,
   adds an ExtGState `/FXE1`, and frees removed objects' xrefs (32/33 become sparse xref
   gaps). Output grew 186 bytes (10,199,613 → 10,199,799). The sparse xref is valid;
   PyMuPDF prints a `cannot find object in xref (32 0 R)` warning when walking deleted
   entries (verification suppresses MuPDF's display callback with
   `fitz.TOOLS.mupdf_display_errors(False)` and counts caught misses).
10. **Render benchmark:** `FPDF_LoadPage` → `FPDF_GetPageWidthF/HeightF` → scale so the
    longest side equals `--max-side` → `FPDFBitmap_Create(w, h, 0)` (BGRx) →
    `FPDFBitmap_FillRect(..., 0xFFFFFFFF)` → `FPDF_RenderPageBitmap(bitmap, page, 0, 0,
    w, h, 0, flags)` with `flags = 1` (`FPDF_ANNOT`). Sampling a ~64×64 pixel grid of the
    buffer proves the bitmap is not blank; the full 1500px buffer is not copied.

## Fixture

`make_fixture.py` builds a deterministic 2-page PDF using
`/System/Library/Fonts/Hiragino Sans GB.ttc` via PyMuPDF
`page.insert_font(fontname="F0", fontfile=...)` + `page.insert_text(...)`:

- Page 1 renders every non-empty line of `native/corpus/text_contract.txt` (each
  `insert_text` call is a separate PDF text object).
- Page 2 has two standalone text objects (`张建国`, `13811112222`) plus non-PII lines, so
  the whole-object removal path is exercised.
- Metadata is set to non-PII values (`title=技术服务合同（脱敏测试夹具）`,
  `author=法务测试`, `subject=PDFium content-level redaction spike`, `creator=pdfium-spike/make_fixture.py`).
- Font is embedded once and shared across both pages; the full Hiragino font stream is
  11.6 MB, making the fixture 10,199,613 bytes. Its ToUnicode CMap has 28,951 entries,
  including `*` (code `000B`), so the mask glyph is available for `FPDFText_SetText`.

Targets (9 distinct PII strings):

`张建国`, `王丽娜`, `13811112222`, `wanglina@shulian.com`, `李文博`, `陈晓东`,
`13922223333`, `310101198803124567`, `6222021001112223334`

Redaction result: page 0 had 19 text objects, 6 matched and were replaced inline; page 1
had 5 text objects, 2 matched and were removed whole. Total 8 matched objects.

## Commands run

From `native/spikes/pdfium/` (all exited 0):

```bash
timeout 120 ./fetch_pdfium.sh --force
timeout 120 swift build
timeout 120 ../../../.venv/bin/python make_fixture.py --output tmp/fixture_contract.pdf
timeout 120 .build/debug/pdfium-spike redact tmp/fixture_contract.pdf tmp/redacted_contract.pdf \
  "张建国,王丽娜,13811112222,wanglina@shulian.com,李文博,陈晓东,13922223333,310101198803124567,6222021001112223334"
timeout 120 .build/debug/pdfium-spike extract-text tmp/redacted_contract.pdf
timeout 120 ../../../.venv/bin/python verify_redaction.py \
  --fixture tmp/fixture_contract.pdf --redacted tmp/redacted_contract.pdf --render-dir tmp \
  > tmp/verify_report.json
timeout 120 .build/debug/pdfium-spike render-bench ../../../native/corpus/scanned_10p.pdf \
  --max-side 1500 --iterations 3 --warmup 1 > tmp/bench_pdfium_1500.json
timeout 120 .build/debug/pdfium-spike render-bench ../../../native/corpus/scanned_10p.pdf \
  --max-side 1755 --iterations 3 --warmup 1 > tmp/bench_pdfium_1755.json
timeout 120 .build/debug/pdfium-spike render-bench tmp/redacted_contract.pdf \
  --max-side 1500 --iterations 1 --warmup 0 > tmp/bench_pdfium_redacted.json
timeout 120 ../../../.venv/bin/python bench_render_pymupdf.py --max-side 1500 --iterations 3 --warmup 1 \
  > tmp/bench_pymupdf_1500.json
timeout 120 ../../../.venv/bin/python bench_render_pymupdf.py --max-side 1755 --iterations 3 --warmup 1 \
  > tmp/bench_pymupdf_1755.json
timeout 120 ../../../.venv/bin/python bench_render_pymupdf.py --dpi 150 --iterations 2 --warmup 1 \
  > tmp/bench_pymupdf_150dpi.json
timeout 120 ../../../.venv/bin/python bench_render_pymupdf.py --oracle-style --dpi 150 \
  --iterations 2 --warmup 1 > tmp/bench_pymupdf_oracle_seq.json
timeout 120 ../../../.venv/bin/python bench_render_pymupdf.py --oracle-style --dpi 150 \
  --iterations 2 --warmup 1 --concurrency 6 > tmp/bench_pymupdf_oracle_c6.json
```

(`--oracle-style` mirrors `FileParser.get_pdf_page_image`: `fitz.open` per page,
`get_pixmap` at 150 dpi, `tobytes("png")`.)

## Verification evidence

`tmp/verify_report.json` reports `"all_passed": true` with all 12 checks true:

| Check | Evidence |
|---|---|
| Page count preserved | 2 → 2 |
| Fixture contains all targets | 9/9 targets present in fixture extraction + `search_for` |
| Redacted extraction free of targets | 0 hits for all 9 targets (fixture hits: 张建国 2, 王丽娜 1, 13811112222 2, email 1, 李文博 1, 陈晓东 1, 13922223333 1, 身份证 1, 银行卡 1) |
| Redacted `page.search_for` free of targets | 0 rects for all 9 targets (fixture had matching rects) |
| Content-stream decoded text contains targets in fixture | ToUnicode CMap + `TJ`/`Tj` hex decoder: fixture counts match extraction hits for all 9 targets (CMap entries 28,951) |
| Content-stream decoded text free of targets in redacted | 0 hits for all 9 targets |
| Raw file + xref objects + all xref streams free of target encodings | scanned 10,199,799 raw bytes, 37 xref objects, 24 decompressed xref streams; searched UTF-8, UTF-16LE/BE, and UTF-16 hex code-unit patterns; 0 hits |
| Metadata unchanged | fixture metadata == redacted metadata (title, author, subject, keywords, creator, producer all preserved; format PDF 1.7) |
| Metadata leak-free | 0 target hits in metadata JSON / XMP (XMP length 0) |
| Other text intact + exact masking | expected per-page line list (targets replaced by same-length `*`, standalone target lines removed) == actual redacted line list; masked marker count 91 |
| Redacted pages render non-blank | PyMuPDF 144 dpi: 1190×1684 both pages; non-white sampled values 109/5002 (page 1) and 15/5002 (page 2); PNGs in `tmp/redacted_page1.png`, `tmp/redacted_page2.png` |
| Render differs from fixture | 32/10004 sampled channel values differ (text regions changed) |

Additional PDFium-side checks:

- `extract-text` on the saved PDF returns masked page 1 text (excerpt):
  `法定代表人：***`, `联系人：***，联系电话：***********，电子邮箱：********************`,
  `身份证号：******************`, `银行账号：*******************`; page 2 contains only
  `补充页（整对象删除测试）`, `以上为补充信息，合同正文以第一页为准。`, `日期：2026年1月10日`
  (both standalone PII objects are gone).
- `render-bench` on `tmp/redacted_contract.pdf` loads and renders both pages via PDFium:
  non-white sampled pixels 141/4422 (page 0) and 29/4422 (page 1); cold run page 0
  65.93 ms (one-time font/glyph initialization), page 1 1.45 ms.
- Visual inspection of `tmp/redacted_page1.png` confirms `***` is rendered with a valid
  glyph (not blank/notdef), original layout/positions are preserved, and all other lines
  are unchanged.
- Note on PDF internals: the output uses the same embedded font object (xref 5) via a new
  resource alias `/FXF1`; its ToUnicode CMap still maps every glyph of the full embedded
  font (including redacted characters individually). No contiguous target sequence
  remains in content streams/extraction; see font-subsetting caveat below.

## Rendering latency (scanned_10p.pdf, 10 pages)

`FPDF_RenderPageBitmap` with `flags = 1` (`FPDF_ANNOT`), warmup 1 pass + 3 measured
passes (30 page renders), sequential on M1 Pro. PyMuPDF pure benchmark is warm-document
`page.get_pixmap(alpha=False)` without PNG encoding, same iteration/warmup policy.

| Renderer / mode | Pixel size | Mean ms/page | Median | Min | Max | Notes |
|---|---|---:|---:|---:|---:|---|
| **PDFium** `FPDF_RenderPageBitmap` @ 1500 px max side | 1060×1500 | **25.49** | 25.53 | 24.37 | 27.23 | 10-page pass 254.87 ms; doc load from memory 0.86 ms |
| **PDFium** @ 1755 px (≈150 dpi) | 1240×1755 | **22.61** | 22.46 | 21.87 | 23.76 | 10-page pass 226.14 ms; doc load 0.99 ms |
| PyMuPDF `get_pixmap` @ 1500 px max side | 1060×1500 | 20.44 | 19.86 | 18.58 | 29.03 | pure raster, warm doc, no PNG |
| PyMuPDF `get_pixmap` @ 1755 px | 1241×1755 | 13.10 | 12.99 | 12.55 | 14.51 | pure raster, warm doc, no PNG |
| PyMuPDF oracle-style sequential @ 150 dpi | 1240×1755 | 116.80 | 115.92 | 113.53 | 122.46 | open per page + `get_pixmap` + `tobytes("png")` (PNG ≈701 KB) |
| PyMuPDF oracle-style, concurrency 6, per-request wall | 1240×1755 | 473.60 | 450.47 | 156.02 | 944.01 | batch wall 1190.08 ms for 10 pages |
| Oracle `baseline_result.json` `pdf_render_ms` | (server 150 dpi) | 268.6 | — | — | 477 | server measurement, concurrency 6, includes open/render/PNG/scheduling |

Observations:

- Pure PDFium rasterization is **~22–26 ms/page** for the 10 scanned pages at 1500–1755 px.
  A single warmup pass removes PDFium's first-use font/cache cost (cold text-page render
  was 65.9 ms; scanned images show ~1–3 ms jitter across runs).
- Rendering at the scan's native 1755 px is faster than downscaling to 1500 px for both
  engines (image resampling path), which is why the 1755 px rows are lower than the
  1500 px rows.
- The oracle's ~268.6 ms/page is **not** pure rasterization: it includes opening the
  document per request, rendering, PNG encoding (output is PNG bytes for the OCR sidecar),
  and wall-clock contention from six concurrent vision requests. Our oracle-style
  sequential reproduction is 116.8 ms/page; at concurrency 6 individual request wall times
  inflate to ~474 ms/page because of threads/CPU contention. Pure PDFium rendering is
  therefore roughly 5–10× faster than the oracle-reported number, while pure PyMuPDF is
  still faster than PDFium at identical pixels (~20.4 vs 25.5 ms at 1500 px; ~13.1 vs
  22.6 ms at 1755 px).
- Ordinary PDFium C API returns raw BGRx pixels only; it has no PNG/JPEG encoder.
  Swift production code must convert with CoreGraphics/ImageIO, which adds encode time
  not included in the PDFium numbers above. If the pipeline consumes raw bitmaps (e.g.
  Vision/CoreML), avoid encode entirely.
- Peak RSS for a single-pass 10-page PDFium render process was 39,256,064 bytes (~39 MB)
  vs 139,591,680 bytes (~140 MB) for the Python+PyMuPDF benchmark process (includes
  Python interpreter and PyMuPDF baseline; indicative only).

## In-process vs XPC helper

**Recommendation: run PDFium in an XPC helper service for the production app; keep
in-process linking only for the CLI/spike/MVP.**

Arguments for an XPC helper:

- **C/C++ parser isolation:** PDFium is a large C++ PDF parser/rendering stack
  (`libpdfium.dylib` 8.1 MB) bundling FreeType, HarfBuzz, ICU, libjpeg-turbo, OpenJPEG,
  libpng, LCMS, AGG, etc. Any memory-safety bug triggered by a malicious or corrupted
  PDF can crash the process; in-process it kills the user's app and exposes the app's
  memory and entitlements. In a helper, the blast radius is one sandboxed process that
  can be killed/restarted by XPC, with no network/file entitlements beyond the data
  passed in.
- **Global state / hangs:** PDFium library init, font/glyph caches, and experimental
  APIs are easier to reason about in a dedicated serialized process; a hung parse or
  pathological PDF can be timed out and killed without freezing the UI.
- **Overhead is small relative to the pipeline:** PDFium document load is <1 ms; 10-page
  render is ~255 ms; XPC transfer of PDF bytes/bitmap (few MB) costs single-digit ms and
  is negligible next to OCR (~500 ms/page) and visual grounding (~1.7 s/page in the
  oracle). For very large documents, pass a security-scoped file URL or file descriptor
  rather than copying all bytes.
- **API shape is already transport-neutral:** the spike's redaction function consumes a
  file path/bytes and returns saved bytes; production can expose
  `redactPDF(Data, targets) -> Data` and `renderPage(Data, page, maxSide) -> Bitmap/Data`
  over `NSXPCConnection`, with the main app never linking `libpdfium.dylib`.

When in-process is acceptable: internal CLI tools, tests, or an MVP processing only
trusted PDFs where a crash is tolerated. Even then, keep PDFium calls off the main
thread and validate/fail closed on save failures.

## License note

- `vendor/LICENSE` (from the `pdfium-binaries` package) is an MIT license text
  (`Copyright 2014-2025 Benoit Blanchon`).
- Upstream PDFium is BSD-3-Clause style (`Copyright 2014 The PDFium Authors`; see
  `vendor/licenses/pdfium.txt`, which contains the BSD-3-style notice followed by an
  Apache License 2.0 text in this bundle).
- `vendor/licenses/` ships 17 third-party license files that must be included in any
  shipped app's acknowledgements/legal notices: Apache-2.0 (abseil, highway,
  llvm-libc with LLVM exception, dragonbox Apache/LLVM), Boost (dragonbox), MIT/Old MIT
  (fast_float, harfbuzz, simdutf), FreeType Project License, Unicode License v3 (icu),
  LCMS, libjpeg-turbo (BSD/IJG), OpenJPEG (BSD-2-Clause), libpng (PNG Reference Library
  v2), zlib, AGG (agg23).
- Plan to ship `vendor/LICENSE` and the complete `vendor/licenses/` directory verbatim
  in the app's open-source notices; have legal review the exact bundle when the native
  app is distributed. No source changes were made to PDFium or its third-party code.

## Limitations / follow-ups

1. **Top-level page text objects only:** `FPDFPage_CountObjects/GetObject` does not
   descend into Form XObjects or annotation appearance streams; text there is untouched.
   Scanned PDFs have no text objects at all (OCR boxes are a separate overlay/export
   concern). Follow-up: recursively walk `FPDFFormObj_*` / flatten, or add an explicit
   OCR-layer redaction path.
2. **Split PII across text objects:** a target whose characters are split across two or
   more PDF text objects (common in edited PDFs) is not detected by object-local string
   matching. Follow-up: map page character ranges with `FPDFText_GetTextObject` /
   `FPDFText_GetCharBox` and redact whole objects/ranges, or rebuild the affected line.
3. **Mask glyph availability:** `FPDFText_SetText` reuses the object's font. The fixture's
   full Hiragino font maps `*` to code `000B`; a subset font may not contain `*` (or any
   chosen mask character), causing failed calls or blank/tofu output. Follow-up: choose a
   mask glyph present in the font, or replace with a new text object using a known mask
   font, and verify rendering.
4. **Font subsetting / glyph inventory:** PDFium does not garbage-collect or re-subset
   the embedded font. The 11.6 MB font stream and full ToUnicode CMap remain (individual
   character mappings exist for the whole font; no contiguous PII remains in content
   streams/extraction). If the threat model treats font glyph inventory as sensitive,
   run a font subset pass after redaction or use subset fonts.
5. **Metadata, attachments, annotations, forms, links:** this spike preserves metadata
   unchanged (verified no leak because fixture metadata has no PII), does not redact
   metadata that contains PII, does not scan embedded files/attachments, annotations,
   form field values, or JavaScript. Add explicit scrub steps for those in production.
6. **Encrypted PDFs:** `FPDF_LoadMemDocument64(..., nil)` fails with a password error for
   encrypted documents; no password/decryption handling is implemented.
7. **Experimental APIs:** `FPDFPage_RemoveObject` is marked experimental in `fpdf_edit.h`
   and `FPDFText_SetText` can fail on empty strings; pin the PDFium build (as
   `fetch_pdfium.sh` does) and keep regression tests/verification on every upgrade.
8. **Production verification gate:** run a post-export verifier equivalent to
   `verify_redaction.py` (text extraction + `search_for` + stream/raw byte scan +
   metadata check + render check) before returning a redacted file to a user.
9. **Sparse xref after removal:** removed objects leave free xref gaps (32/33); PDFium
   and PyMuPDF both open/render the output, but PyMuPDF logs a warning if probing the
   deleted xrefs directly. This is a PDFium serialization behavior to monitor.
