# ReadRoot

A PDF reader for Android tablets whose main feature is writing, highlighting and
drawing on PDF pages with the Samsung S Pen. Primary target: **Galaxy Tab S8+**.
Works fully offline. Arabic (RTL) UI by default, English available in Settings.

**The original PDF is never modified.** Ink lives in a separate database layer,
normalised to each page. "Export annotated copy" writes a *new* file that you
save through the system "Save as" dialog.

---

## Setup

Requirements: Flutter stable **3.44.1** (Dart 3.12.1), Android SDK 36, JDK 17+.

```sh
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # Drift code (already committed)
flutter analyze
flutter test
flutter build apk --release                     # universal APK
flutter build apk --release --split-per-abi     # per-ABI; Tab S8+ uses arm64-v8a
```

Outputs: `build/app/outputs/flutter-apk/`:

| File | For |
| --- | --- |
| `app-release.apk` | any device (all ABIs) |
| `app-arm64-v8a-release.apk` (~72 MB) | **Galaxy Tab S8+** and other 64-bit ARM devices |
| `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk` | older ARM / emulators |

> The first build downloads the PDFium binary (`pdfium_dart` build hook,
> `bblanchon/pdfium-binaries`, chromium/7811), so it needs network access once.
> It also downloads Tesseract4Android from JitPack.

**Signing:** release builds need your own key and stop with an error without it;
debug builds do not. Put `android/key.properties` (git-ignored, never commit it) in place:

```properties
storeFile=C:/path/outside/the/project/release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

Keep the key and its passwords backed up: an APK signed with another key cannot
update the installed app.

Install on the tablet: `adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.

## Packages and licences

| Package | Version | Licence | Why |
|---|---| --- | --- |
| [pdfrx](https://pub.dev/packages/pdfrx) (+ pdfrx_engine) | 2.4.8 | MIT | PDF rendering, text, outline, saving (PDFium) |
| [pdfium_dart](https://pub.dev/packages/pdfium_dart) / pdfium_flutter | 0.2.5 / 0.2.3 | MIT | PDFium FFI bindings (used directly for vector export and `/Direction`) |
| PDFium (binary) | chromium/7811 | BSD-3-Clause / Apache-2.0 | the PDF engine itself |
| flutter_riverpod | 3.4.3 | MIT | state management |
| drift, drift_flutter (+ sqlite3) | 2.35.3 / 0.3.1 | MIT | SQLite persistence and migrations |
| firebase_crashlytics | 6.2.0 | BSD-3-Clause (plugin); Firebase SDK Apache-2.0 | crash reports |
| shared_preferences | 2.5.6 | BSD-3-Clause | light settings |
| file_picker | 13.3.0 | MIT | system document picker / "Save as" (Storage Access Framework) |
| crypto | 3.0.8 | BSD-3-Clause | SHA-256 document identity |
| path_provider, path | 2.1.6 / 1.9.1 | BSD-3-Clause | private storage paths |
| ffi | 2.2.0 | BSD-3-Clause | native memory for PDFium calls |
| intl, flutter_localizations | 0.20.2 / SDK | BSD-3-Clause | dates, Arabic/English |
| google_mlkit_translation (+ commons) | 0.15.1 | MIT (plugin); Google ML Kit SDK under Google's ML Kit terms | on-device English↔Arabic translation |
| sqlite3 | 3.5.2 | MIT | reads the offline dictionary |
| google_mlkit_digital_ink_recognition | 0.16.1 | MIT (plugin); Google ML Kit SDK under Google's ML Kit terms | handwriting to text |
| [Tesseract4Android](https://github.com/adaptech-cz/Tesseract4Android) (Tesseract 5.5.1, Leptonica) | 4.9.0 | Apache-2.0 / BSD-2-Clause | text in scanned pages, Arabic and English; from JitPack |
| Tesseract models `ara`, `eng` (tessdata_fast) | main | Apache-2.0 (notice bundled in the APK) | what Tesseract reads with, 5.5 MB |
| Princeton WordNet 3.0 (data) | 3.0 | WordNet licence (permissive; notice bundled in the APK) | offline English definitions, examples, synonyms |

Dev: drift_dev, build_runner, flutter_lints (MIT/BSD). The app has no in-app
licence page (removed on purpose). The notices still ship inside the APK:
Flutter's generated `assets/flutter_assets/NOTICES.Z` (every transitive
licence), `assets/dictionary/WORDNET_LICENSE.txt` and `assets/tessdata/LICENSE`.

**Why pdfrx:** actively maintained (2.4.x in 2026), supports Flutter ≥ 3.41,
MIT licensed, Android-native PDFium with rendering on a background worker,
sub-region rendering (sharp zoom), structured text with character boxes
(search), outlines, password handling, and access to the native document handle,
which makes true vector export possible. Verified by running it in host tests.

**Crash reports:** release builds send errors to Firebase Crashlytics unless
"Send crash reports" is off in Settings (it is on by default). For Dart errors only
the kind of error, its code and the stack go out, never the message, which can
quote what the user wrote (`lib/core/crash/crash_reports.dart`). Crashes in Kotlin,
Java and native code are collected by Crashlytics itself, with their message.
Crashlytics adds the device model, Android version, app version and an
installation ID. Debug and profile builds send nothing. Declare this in Google
Play's Data safety form before publishing. Release builds also upload R8's name
table to Firebase; to build without internet add
`--android-project-arg=crashMapping=false`.

**Permissions:** none for storage. `POST_NOTIFICATIONS` is asked for when the
daily reminder is turned on; `RECEIVE_BOOT_COMPLETED` sets it again after a
restart. Import uses `ACTION_OPEN_DOCUMENT`, export
uses `ACTION_CREATE_DOCUMENT`. PDFs from other apps are read through the access
those apps grant.

**Native code:** `IncomingPdfs.kt` receives PDFs from other apps (`ACTION_VIEW`,
`ACTION_SEND`, `ACTION_SEND_MULTIPLE`) over the `readroot/incoming` channel.
`DailyReminder.kt` keeps the messages the Dart side wrote for the coming days,
sets inexact alarms for the next one only and shows the notification
(`readroot/reminder`). `PageOcr.kt` reads the picture of a scanned page with
Tesseract on a background thread (`readroot/ocr`); its models are copied from
the APK to private storage on first use. `MainActivity.kt` hosts the last one (`readroot/translate`): opening Google Translate's panel (`ACTION_PROCESS_TEXT`,
which Flutter cannot send; falls back to translate.google.com) and reading back
its result when it returns one; speaking a word with Android `TextToSpeech`; and
registering the ML Kit plugins explicitly. `android/app/proguard-rules.pro`
keeps the ML Kit classes R8 would otherwise strip from release builds (the
plugin failed to load without it). Everything else is Dart.

## Architecture

```text
lib/
  core/            database (Drift schema v7 + migrations), theme, l10n, storage, zoom maths
  features/
    annotation/    domain (stroke, codec, history, eraser, lasso geometry) ← no Flutter UI
                   input (pointer policy, palm rejection), painter, data (repo, write-behind),
                   presentation (layer, toolbar, tool state)
    library/       import (SHA-256 identity), documents, thumbnails, library screen
    pdf/           engine wrapper, budgeted page render cache, page layer, password dialog
    reader/        page mode (PageView driven by raw Listener), continuous mode, search
    export/        vector PDF export, JSON backup/restore
    reading_progress/  tracker (pure, injectable clock), stats, dashboard, reports, history
    reminder/      daily reminder: what to say on the coming days, settings
    ocr/           text in scanned pages: reading them, what was read
    search/        search over titles, notes, words and book text; the text index
    study/         study cards, finished-book review, card review session
    bookmarks/, settings/
```

The annotation engine (`features/annotation/domain`, `input`, `painter`) does not
depend on the PDF viewer. It was adapted from the Quran Pen reference app; the
main change is that every page has its own size, so geometry and layout now
work from each page's own aspect ratio.

### Coordinates

Every point is stored as `(x, y)` fractions of **its own page** (rotation
included) plus pressure 0–1; stroke width is a fraction of page width. The
drawing layer sits inside the zoom transform at exactly the page box size, so
pointer positions arrive in un-zoomed page coordinates. Hit-testing for eraser and lasso uses
the metric space `(x, y·h/w)`.

### Gestures

Fingers are decided by a raw `Listener` (swipe / pan / pinch / tap). The
PageView has `NeverScrollableScrollPhysics` and is driven via
`ScrollPosition.drag()`, so it keeps native snapping and fling. The movement made before the touch slop is handed over (no
jump), zoomed pages turn when dragged on past the edge, wobbly vertical pans don't, and the transition
wrapper keeps the same widget structure in every state. Stylus and mouse never
navigate. Continuous mode uses the same approach (no `Scrollable`).

### Persistence (SQLite via Drift)

Tables: `documents` (content hash unique, title, private path, page count,
last page, reading mode, direction, finish-by date), `annotations` (document,
page, type, colour, width, seq, timestamps, `points_data` BLOB = version byte +
float32 x/y/pressure triplets), `bookmarks` (unique per document/page),
`reading_days` (per-day goal snapshot, pages, seconds), `page_reads` (key day +
document + page), `saved_words` (unique folded form, meaning, note, sentence,
book/page, review schedule, English definition; kept when a book is deleted),
`notes`, `study_cards` (question, answer, book/page, review schedule; kept when a
book is deleted), `book_reviews` (summary and finished date per book; deleted
with it), `collections` and `collection_books` (a book can be in several).
Migrations are tested from the real older schemas (v1, v2, v3) to v7.

**Dictionary data:** `tool/build_dictionary.py` builds
`assets/dictionary/wordnet.sqlite.gz` (8 MB; unpacked to app storage on first
use, ~19 MB) from the official WordNet 3.0 files; the licence ships in the APK as
`assets/dictionary/WORDNET_LICENSE.txt`.
Only finished edits are queued (write-behind: 400 ms debounce, coalesced per
stroke id, one transaction per flush). The queue is flushed on settle after a
page change, on leaving the reader, and on app pause/hide/detach. Corrupt rows
are skipped.

### Export

**Vector**: the ink is added to a separate in-memory PDFium copy as real PDF
path objects. Midpoint-quadratic curves are written as exact cubics, with round
caps and joins. Highlighters use alpha 0.38 with the Multiply blend mode, one
path per stroke (so self-overlaps don't darken). Pressure strokes are split into
runs of constant width. The page's own text stays selectable. Mapping uses
`FPDF_DeviceToPage`, so `/Rotate` and box offsets are handled. Tests render the
exported copy and check the ink pixels are where they were drawn, including on a
rotated page.

## Features

- **Library:** SAF import (one or several files), "Open with" and "Share" from
  other apps, private copy, SHA-256 identity
  (re-import reopens the existing ink), cached first-page thumbnails, title /
  page count / last opened / progress, sort (recent, title, progress), search,
  rename, delete with confirmation, finish-by date. Errors handled: not a PDF,
  corrupt file, password-protected (asked each time, never stored; wrong
  password re-prompts), files over 200 MB (asks first), over 2 GB (refused),
  zero pages.
- **Organising the library:** filter by Reading, Not started or Finished
  (marked by you), and group books in collections. A book can be in several;
  deleting a collection keeps its books.
- **Search everything:** one search over book titles, notes, saved words and the
  text of every book, with the match shown in its sentence. A result opens the
  page with the text marked. The first search reads each book once and keeps
  its text in `book_text.sqlite`, which is in no backup and can be rebuilt.
  Password-protected books are left out, because their text would be stored
  without protection. Scanned pages are found once their text was read (below);
  handwriting is not searched.
- **Text in scanned pages (OCR):** a scanned page is read when it is opened, on
  the device, in Arabic and English. After that, word tapping, translation, notes,
  highlights and search work on it as on any page. "Read text in scanned pages"
  (reader menu, or the offer when searching) reads the whole book while it is
  open and carries on the next time. What was read is kept in `ocr_text.sqlite`,
  in no backup; for password-protected books only until they are closed.
- **Reader:** page mode (LTR/RTL per document, defaulting from the PDF's
  `/Direction`) and continuous mode. Pinch and double-tap zoom, fit page / fit
  width, full screen, page indicator ("5 من 7"), go to page, contents (PDF
  outline), bookmarks, page thumbnail strip, last position remembered, keyboard
  arrows / PageUp / PageDown. "Book" or "slide" page turn. Text search with
  highlights and next/previous; a scanned book offers to read its text first.
  Pages render lazily at the size needed (bucketed), neighbours are pre-rendered,
  a sharp region render appears once zoom settles, and the bitmap cache has a hard
  192 MB budget. Mixed page sizes and orientations work.
- **S Pen:** pen (pressure, smoothing), highlighter, partial and whole-stroke
  eraser, temporary marker (تحديد حر: N s, fades, never saved, not in undo),
  lasso (move, proportional resize, delete). Undo/redo per page, clear page
  (undoable), show/hide ink, colours, thickness. The eraser end and the side
  button erase. Hover ring for the eraser/highlighter. Palm rejection: finger
  input is ignored while the pen is down or hovering, and for 700 ms after;
  `PointerCancel` discards the stroke. Finger drawing is optional and off by
  default; two fingers still zoom.
- **Reading goals:** pages/day goal (1, 2, 5, 10, 20 or custom), page counted
  after 20 s of active visibility (configurable), once per day per document,
  time capped per visit and split at midnight. Dashboard (ring, remaining,
  streak, longest, totals, month calendar), reports (day/week/month, chart or
  table), history by date with pages per book, per-book finish-by plan.
- **Daily reminder** (Settings, off by default): a notification at a time you
  choose with the pages left for the goal and the words and cards due. None on
  a day when both are done, none while the app is open, and none any more after
  14 days without opening the app. Android may show it some minutes
  late, or up to an hour when the tablet is asleep.
- **Export:** annotated PDF copy (vector), JSON backup and restore (merge by
  stroke id; warns if the backup is from another file).
- **Words: tap → translate, define, pronounce, save.** With the "Save a
  word" tool, tap any word (S Pen or finger). A card shows:
  - the **Arabic translation**, made on the device by Google ML Kit (one-time
    ~30 MB language pack, offered on first use; then offline);
  - **English definitions** from the bundled WordNet 3.0 dictionary
    (117,000 meanings, offline): grouped by part of speech, most common
    first, with examples and synonyms;
  - the **base form** ("running" → run, "went" → go, "studies" → study);
  - 🔊 **pronunciation** with the device's text-to-speech voice;
  - the **sentence from the book**, with "Translate sentence";
  - ☆ **Save**: keeps the word with its translation, definition, sentence,
    book and page.
  Saved words (and their inflected forms) are underlined in your books. "My
  words": search (words, meanings, definitions), due filter, open the page,
  edit/delete, flashcard review with spaced repetition (Again / Knew it /
  Easy; the back shows meaning and definition), CSV export (Excel/Anki).
  Google Translate remains available from the card for a second opinion.
  Where no text is found, type the word instead.
- **Study:** "Study this book" (reader menu, library menu, or the offer on
  reaching the last page of a book that was really read) shows a summary to
  write from memory and the book's highlighted sentences, notes and saved words.
  A highlight or note becomes a study card: a question you write, or the
  sentence with hidden words. Cards come back after 1 day, 3 days, about a week
  and so on; forgotten ones sooner. The library's Study button shows how many
  are due. All offline, and part of the backups. Highlights on scanned pages
  are listed once the page's text was read.
- **Rainbow temporary marker:** a rainbow swatch for تحديد حر; the colours
  flow along the stroke, which still fades away and is never saved.
- Light/dark themes, Arabic RTL and English; by default the app follows the
  device language (Arabic on an Arabic device, English otherwise), with a
  manual choice in Settings.

## Friends' nudge notifications

When a friend sends a nudge or a cheer, the recipient gets a push
notification even when the app is closed. While the app is open it shows its
own in-app message instead, so nothing appears twice.

```text
app (sender)    writes nudges/{from_to}             (rules: friends only, 6 h cooldown)
pushNudge       Cloud Function, on that write       (functions/index.js)
                reads profiles/{to}/devices/*       (token + language per device)
                sends via FCM, removes dead tokens
app (recipient) Android shows it on the "nudges" channel; a tap opens Friends
```

- **Device side:** `lib/features/friends/data/nudge_push.dart` keeps this
  device's FCM token in `profiles/{uid}/devices/{sha256(token)}` while the
  reader is signed in, has set up Friends and has notifications on (the
  switch in Friends → Privacy, stored as `notify` on the profile). The
  permission prompt (Android 13+) appears on the Friends screen, never at
  app start. Signing out removes the device and deletes its token.
- **Server side:** `functions/` (Node 22). It needs the Firebase project on
  the **Blaze** plan, which Cloud Functions require. A nudge costs one
  function call and a few reads, well within the free monthly allowance.

Deploy (rules and function together; the app's new `notify` and `devices`
writes are refused by the old rules):

```sh
cd functions && npm install && npm test && cd ..
firebase deploy --only functions,firestore:rules --project read-root
```

The function runs in `us-central1` by default. If the Firestore database is
in another location, set `region` on `onDocumentWritten` in
`functions/index.js` to match it. Logs: `npm run logs` in `functions/`.

## Tests

GitHub runs the analysis and all tests on every pull request and on `main`
(`.github/workflows/tests.yml`), and the notification function's own tests.
It does not build the Android app, so the Kotlin code is not checked there.

`flutter test` runs **347 tests**, all passing (Flutter 3.44.1, real PDFium), including:

- annotation domain: codec (incl. corrupt data), undo/redo, partial and whole
  eraser, lasso select/transform, zoom maths;
- pointer policy (stylus vs touch, palm grace, hover, pressure normalisation);
- persistence: round-trip, restart from a database file, write-behind
  coalescing and retry, corrupt rows, **v1→v2 migration**;
- library (real PDFium): SHA-256 identity, re-import, rename, delete, RTL
  metadata, corrupt / not-PDF / empty / zero-page / too large, **real
  RC4-encrypted PDFs** (wrong then right password; cancel);
- vector export rendered back with PDFium, including a rotated page;
- text in scanned pages with a stand-in for Tesseract: order, resuming, failures,
  protected books, search results as pages are read (Tesseract itself is in the
  manual checklist);
- search (Arabic folding, real-PDF hits, scanned-PDF message), JSON backup,
  render cache budget, continuous layout with mixed page sizes;
- **reader widget tests with real pointer events** on a real 3-page PDF of
  mixed sizes: stylus writes without turning, LTR and RTL swipes, palm swipe
  ignored while the pen is down, pinch-zoom-then-write, rotation, continuous
  mode (write on scrolled pages, finger scroll, stylus never scrolls), mode
  switching, write → close → reopen, lasso, eraser end and side button,
  pointer-cancel, finger-drawing mode, temporary marker timing, reading
  progress, phone width, every toolbar control;
- dictionary on the real WordNet data: lookups, base forms (regular,
  irregular, -ied/-ier), part-of-speech order, synonyms, speed;
- word card in the reader: pen and finger taps, translation, definitions,
  saving both meanings, pronunciation, first-use pack download, the edit
  sheet; v3 → v4 migration (definition column);
- saved words: word picking (English, Arabic with diacritics, joiners,
  finger slack), sentences across line breaks, whole-word underlining, spaced
  repetition, repository dedupe, CSV quoting, v2 → v3 migration, picking from
  a real PDF, and reader tests (pen tap, finger tap, save, underline); rainbow
  marker; device-language selection;
- reading progress (dwell, rapid swipes, duplicates, background, covered
  screens, midnight split, timezone change, DST, streaks, weekly/monthly
  reports, goal snapshots, per-book plan);
- daily reminder: which days get one and what it says, when it is planned again,
  the settings with and without Android's permission (the alarm itself is
  Android code, checked on an emulator);
- search everything: matching across line breaks, snippets, the text index (real
  PDFs, locked and missing files, resuming, a broken file), opening a result;
- library filters and collections: names, membership, deleting, and the screen;
- study: hidden words (English, Arabic), text under highlights, card schedule,
  what survives deleting a book, backup and restore, the finished-book screen on
  a real PDF, and the ways into it from the reader;
- every non-reader screen in Arabic and English, light and dark, tablet and
  phone width (layout overflows fail).

The manual checklist for the physical device is in
[`docs/MANUAL_TEST_CHECKLIST.md`](docs/MANUAL_TEST_CHECKLIST.md).

## Known limitations

- **Not yet tested on a physical Galaxy Tab S8+.** Pen behaviour is verified
  with synthetic pointer events in tests. The release build was also run on an
  Android 15 Pixel Tablet emulator: SAF import, PDFium rendering, ink drawn with
  injected stylus events (`adb shell input stylus`), finger page turn, then
  force-stop, relaunch, ink and last page restored, and the original file's
  SHA-256 unchanged. The emulator has no real S Pen. Pressure curves, hover, the side button and palm
  rejection must be confirmed on the device (see the checklist).
- **Palm rejection is best effort.** Android rejects most palms itself; the app
  adds a grace period around pen activity. No software can guarantee it.
- **Text search** depends on the PDF's text layer. Arabic extraction quality
  depends on the PDF's font encoding (some Arabic PDFs extract presentation
  forms or reversed text, which then won't match). Such pages are not
  read as scans, because they do have text.
- **Scanned pages:** reading makes mistakes, more on faint, tilted or decorated
  pages and with diacritics. Only the box of a whole word is known, so a mark on
  part of a word is approximate. Handwriting and languages other than Arabic and
  English are not read. A page with 20 or more letters of its own text is not
  read, even if most of it is a picture.
- **Encrypted PDFs:** the password is asked every time the file is opened and
  kept in memory only while it is open, so that export can reopen it. Exporting
  an encrypted file writes a copy without its encryption, because PDFium cannot
  re-encrypt. The thumbnail is generated the first time the file is opened.
- **Forms and PDF annotations** already in the file are displayed but not
  editable; ReadRoot's ink is a separate layer.
- Undo history is per page and lasts for the session (ink itself is saved).
- **Translation** is machine translation (ML Kit): good for single words and
  short sentences, one meaning per word; the English definitions give the
  nuances. The Arabic pack needs internet once. Pronunciation needs a
  text-to-speech voice for the language (Samsung and Google engines include
  English). The dictionary is English-only (WordNet); Arabic words get a
  translation but no definitions. Word picking needs text (scanned
  pages are read first); Arabic PDFs whose fonts extract
  as presentation forms may yield odd words (type the word instead).
- Exported highlighter colours can look slightly different in other viewers
  (blend-mode support varies).
- The top bar and toolbar float over the page (tap the page to hide them, or
  use full screen); the page is not shrunk to fit between them.
