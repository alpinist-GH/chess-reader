# ChessBook Reader

An **offline, cross‑platform interactive chess book reader** built with Flutter.
Open your own PDF/EPUB chess books, click any move in the text to follow it on a
board, analyse positions with an embedded Stockfish engine, and let a **local
vision model read printed diagrams into positions** — all with no internet
connection or server.

The Flutter app lives in [`chess_reader/`](chess_reader/).

## Download

**Windows:** download the 2.2.2 installer.
[**chessbook-reader-setup-2.2.2.exe**](https://github.com/alpinist-GH/chess-reader/releases/download/chessbook-v2.2.2-build43/chessbook-reader-setup-2.2.2.exe)
([all releases](https://github.com/alpinist-GH/chess-reader/releases)).

It's a per‑user install (no administrator rights needed). The installer is
unsigned, so Windows SmartScreen may warn — choose **More info → Run anyway**.
The Stockfish engine and the diagram‑recognition model are bundled; everything
runs offline.

**macOS:** [Download ChessBook Reader 2.2.2 (build 43)](https://github.com/alpinist-GH/chess-reader/releases/download/chessbook-v2.2.2-build43/chessbook-reader-2.2.2-macos.dmg).
The DMG is Developer ID-signed and notarized. It supports Apple silicon and
Intel Macs running macOS 14 or later with a Metal-capable GPU.

Other platforms: build from source (see [Building](#building)).

**Android:** requires Android 7.0 (API 24) or newer. A device with at least
4 GB of RAM is recommended for diagram recognition, especially for long or
high-resolution PDFs. Diagram recognition runs fully on-device.

## Features

- **Clickable moves** — tap a move in the book and the side board jumps to that
  position; step through lines and explore your own variations, then snap back
  to the book.
- **Analysis while reading** — open **Moves** beside the board to play and
  browse a saved tree, shown like a standard PGN game: the main line in bold,
  variations indented below the move they replace. Tap any move to jump to it.
  Board arrows show the continuations and can be turned off in Settings.
- **Copied diagram analysis** — choose White or Black to move and undo an
  entered move. Tap and hold a move (right-click on Mac), or tap the highlighted
  move again, to delete it, delete its variation, or promote the variation to
  the main line. **Copy PGN** includes the starting position and all variations.
  **Go to start** and **Clear analysis** let you return to the diagram or start
  over.
- **3D board** *(macOS, iPhone, iPad)* — switch the side board between 2D and 3D with the
  **2D | 3D** control under it. Move pieces by tapping or dragging, turn the view
  with the move view button, zoom with the scroll wheel, and open a large board
  view (**Esc** closes it). A Pro feature, free in the direct-download DMG; not
  yet available on Android or Windows.
- **New game while reading** — start a separate analysis without closing the
  book. Your earlier games and diagram analyses stay saved locally.
- **Two reading views for PDF** — the original printed pages, or a reflowed HTML
  reading view (easier on small screens). Choose at open, switch anytime; EPUB
  is always HTML.
- **Scan a paper book** *(mobile)* — photograph the pages of a physical chess
  book with the device's document scanner (auto‑crop and de‑skew); the pages are
  combined into a PDF, text is recovered with on‑device OCR, and diagrams are
  recognised — just like opening a scanned PDF.
- **Automatic diagram recognition** — every printed diagram in the book is
  detected on open, shown with its detected FEN, and **tap to load it onto the
  board**. Results are cached to disk so reopening is instant.
- **Embedded Stockfish** — analyse any position fully offline (bundled engine on
  desktop, FFI on mobile). The engine's three best replies are drawn on the board
  as blue, green and yellow arrows (switch off in Settings).
- **Cover‑art library** — a home shelf of recent and already‑converted books
  shown as a grid of their real cover pages (extracted from the PDF/EPUB), plus
  export of a converted book to standalone HTML.
- **Open in Lichess / Chess.com** — send the current position to the web for
  further analysis (optional; the app itself stays offline).
- **Comfort** — a light / dark / system theme, resume where you left off,
  bookmarks, full‑text search (figurine‑aware), table of contents, and a
  resizable board you can place left, right, top or bottom of the text (or let
  it adapt) — handy on phones. Configurable piece set / board theme / engine depth.

## How it works

| Concern | Approach |
|---|---|
| Board & chess logic | `chessground` + `dartchess` (lichess) |
| PDF | `pdfrx` (PDFium) — text rects for tap targets, page rasters for vision |
| EPUB | zip + XHTML parsed directly, rendered via `flutter_html` |
| Engine | bundled Stockfish over UCI (desktop) / `multistockfish` FFI (mobile) |
| Vision | classical CV board locator + a small per‑square CNN exported to ONNX, run with `flutter_onnxruntime` |
| State | `flutter_riverpod` |

The vision model is a ~150k‑parameter CNN classifying each of the 64 squares
(13 classes), trained on synthetic book‑style diagrams. See
[`chess_reader/docs/`](chess_reader/docs/) for notes.

## Building

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install),
3.47.1 or later.

**iOS and macOS:** the project turns on Swift Package Manager (in
`pubspec.yaml`), which supplies ONNX Runtime 1.28.0 from the `flutter_onnxruntime`
author's GitHub releases. Plugins without Swift Package Manager support, such as
Stockfish, are still built with CocoaPods. Don't switch back to CocoaPods for
ONNX Runtime: `download.onnxruntime.ai`, which hosts its pods, stopped serving
them in November 2026.

```bash
cd chess_reader
flutter pub get
flutter test          # 47 tests
flutter run -d windows # or macos / android / ios
```

Stockfish is not committed (it is large and GPL). Fetch it before a desktop
build:

```powershell
pwsh chess_reader/tool/fetch_stockfish.ps1
```

### Windows installer

Build on Windows (Flutter, Visual Studio with Desktop C++, and Inno Setup 6):

```powershell
cd chess_reader
powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1
# → chess_reader/dist/chessbook-reader-setup-<version>.exe (per‑user, no admin needed)
```

The script reads the version from `pubspec.yaml`, fetches Stockfish if it is
missing, builds the release app and packages it with `tool/installer.iss`.

### macOS .dmg

Build and package on a Mac (Flutter + Xcode required; cannot be produced on
Windows):

```bash
cd chess_reader
tool/build_macos.sh
# → chess_reader/dist/chessbook-reader-<version>-macos.dmg
```

The `.app`/`.dmg` is unsigned (no paid Apple Developer account needed); on first
launch right‑click the app → **Open** to bypass Gatekeeper.

## Support

Need help, found a bug, or have a feature request?

- **Report an issue:** [open a GitHub issue](https://github.com/alpinist-GH/chess-reader/issues)
- **Email:** alpinist@gmail.com

### FAQ

- **What files can I open?** PDF and EPUB chess books — including scanned PDFs
  and older books that use English descriptive notation (P‑K4, Kt‑QB3, PxP,
  Castles).
- **Do I need an internet connection?** No. The app runs fully offline; your
  books stay on your device. (The optional "Open in Lichess / Chess.com" link is
  the only feature that uses the web.)
- **The board diagrams aren't recognised correctly.** Recognition runs on open
  and is cached. If a book looks wrong, reopen it; if it persists, please open an
  issue with the book and the page number.
- **Is it free?** The first few conversions are free; see the in‑app store for
  details on unlocking unlimited conversions. The app doesn't bundle any book
  content — grab a free public‑domain chess book from
  [Project Gutenberg](https://www.gutenberg.org/ebooks/search/?query=chess) to
  try it with.

## License

This program is free software, licensed under the **GNU General Public License
v3.0**. It bundles Stockfish and the lichess `chessground` / `dartchess`
libraries, which are themselves GPL/open source.

## Author

Made by **Vu‑Hung Quan**.
