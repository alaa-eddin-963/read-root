# Manual test checklist: Galaxy Tab S8+ with S Pen

Install `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Tick each
item only after doing it **on the tablet**. Note the One UI / Android version
and app version at the top of the run.

Device: Galaxy Tab S8+ · One UI ____ · Android ____ · App 1.0.0 · Date ____

Prepare: a normal PDF (100+ pages), an Arabic PDF, a scanned PDF (no text),
a password-protected PDF, a PDF with mixed portrait/landscape pages, a large
PDF (> 200 MB), and a non-PDF renamed to `.pdf`.

## 1. Library and import

- [ ] Import opens the system file picker; no storage permission is requested.
- [ ] Import several files at once; each gets a thumbnail.
- [ ] Re-import the same PDF (renamed or from another folder): no duplicate,
      and the existing ink opens.
- [ ] Delete the original from Downloads; the book still opens in the app.
- [ ] Password PDF: wrong password gives "wrong password"; the right one imports.
      Cancelling imports nothing. Reopening asks again (not stored).
- [ ] Corrupt / non-PDF file: a clear error, nothing added.
- [ ] Large file: a confirmation, then an import progress message.
- [ ] "Open with" ReadRoot from Files, WhatsApp, Gmail and Drive: the PDF is
      imported and opens, both with ReadRoot closed and already running. The
      same PDF again opens with its ink.
- [ ] Sharing several PDFs to ReadRoot adds them all to the library.
- [ ] After that, reopening ReadRoot from the recent apps imports nothing.
- [ ] Open a PDF from another app while a note is being written: the note is
      still there after going back.
- [ ] Import PDF, "Save as" and Google Translate still return to the app.
- [ ] Sort (recent, title, progress), search by title, rename, finish-by date
      and delete (with confirmation) all work.

- [ ] The filter row scrolls sideways and starts at the correct side in Arabic.
- [ ] New collection; add a book to two collections from its options menu;
      each shows it. Rename and delete a collection: its books stay.
- [ ] "Mark as finished" moves the book to Finished and shows it on its card.
- [ ] Collections and finished books survive a backup and restore.

## 1b. Search everything

- [ ] First search with a large library: progress is shown, results appear as
      books are read, and typing stays smooth. Leaving and coming back carries on.
- [ ] The next search is fast (under a second).
- [ ] An Arabic word is found with and without diacritics, in a real Arabic
      book; the marked part of the result is the right word.
- [ ] Tapping a result opens the page with the text marked; the arrows go
      through the other matches; closing the search stays on the page.
- [ ] Notes and saved words are found; a word without a book opens its card.
- [ ] A password-protected book is counted as not searched.

## 1c. Text in scanned pages

- [ ] Open a real scanned Arabic book: a few seconds after a page opens, the
      word tool picks the right word, and turning pages stays smooth meanwhile.
- [ ] The same with an English book and one that mixes both.
- [ ] Note tool and highlighter follow the lines of the scan.
- [ ] Search in it: the app offers "Read text"; progress is shown, results
      appear as pages are read, and the marks sit on the words.
- [ ] Close the book halfway and open it again: it carries on. The menu can
      stop it. Note how long 100 pages take and how warm the tablet gets.
- [ ] Search everything finds words of the book that was read.
- [ ] A password-protected scan: words work while it is open; Search everything
      never shows its text.
- [ ] All of this in a release build, and in airplane mode.

## 2. Reading

- [ ] Page mode: swipe turns pages in both directions; "book" and "slide"
      effects look right; no blank page while turning quickly.
- [ ] RTL book: swiping left-to-right goes forward; the arrows follow.
- [ ] Continuous mode: smooth scroll and fling; the page indicator updates.
- [ ] Pinch zoom is responsive with the first two fingers (no "stuck" swipe).
- [ ] Double-tap zooms in and out. Text turns sharp shortly after zooming.
- [ ] On a zoomed page, dragging on past the edge turns the page; a vertical
      pan with some wobble does not.
- [ ] Fit page / fit width; full screen; tap toggles the bars.
- [ ] Mixed-size PDF: every page has its own shape, in both modes.
- [ ] Contents (outline), bookmarks, page strip, go to page.
- [ ] Search finds words and steps through hits; a scanned PDF offers
      to read its text (section 1c).
- [ ] Rotate the tablet in both modes: layout follows, ink stays aligned.
- [ ] Close and reopen the book: it returns to the last page.
- [ ] Turn 50 pages quickly: no stutter, memory stays stable.

## 3. S Pen (most important)

- [ ] Pen writes immediately, the line follows the tip with no visible lag, and
      curves are smooth.
- [ ] Pressure: light vs heavy strokes visibly change width. With pressure off
      in Settings, the width is even.
- [ ] The pen never turns the page or scrolls, even with long horizontal strokes.
- [ ] Highlighter is translucent; crossing itself does not darken.
- [ ] Hover shows a ring for the eraser and highlighter.
- [ ] Side button held while writing erases. Releasing returns to the pen.
- [ ] Eraser: partial mode cuts strokes, whole mode removes them; size slider
      works; undo restores.
- [ ] Temporary marker: stays about 5 s (or the configured time) then fades;
      never comes back after reopening; undo does not affect it.
- [ ] Lasso: select, move, resize with the corner handle, delete; undo each.
- [ ] Undo / redo / clear page (with confirmation; undoable) / hide ink.
- [ ] Ink at zoom 3×–6× lands exactly under the tip.
- [ ] Palm: rest the palm while writing; no page turn, no stray marks, no zoom.
      Lift the pen and swipe with a finger within about 1 s: ignored; after
      that, finger swipes work again.
- [ ] Finger drawing ON: one finger draws, two fingers still zoom; adding a
      second finger cancels the stroke.

## 4. Persistence (acceptance criterion)

- [ ] Write on several pages, then swipe the app away from Recents. Reopen:
      every stroke is exactly where it was written.
- [ ] Write a stroke and press Home immediately; force-stop the app in
      Settings; reopen: the stroke is there.
- [ ] Compare the original PDF in Downloads before and after (size and
      checksum, e.g. with a file manager): byte-for-byte identical.

## 5. Export and backup

- [ ] Export annotated copy: "Save as" opens and the new file opens in Samsung
      Notes / another viewer with the ink in the right places, including on
      landscape and rotated pages; the text is still selectable.
- [ ] Back up ink (JSON), delete the book, re-import it, and restore the backup:
      the ink is back. Restoring twice creates no duplicates.
- [ ] Restore a cloud backup on a clean device and open a book: "Find the
      PDF" accepts the same PDF (any name) and the ink is there; another PDF
      is refused.
- [ ] Two devices on one account: back up on A, restore on B, change and back
      up on B, then change something on A and leave the app. On return A says
      cloud backup is paused; B's backup is still in the cloud. Both choices
      (restore, use this device's data) work and backups resume.

## 6. Reading goals

- [ ] Stay 20 s on a page: today's count goes up by 1. Flicking past pages
      quickly does not count. The same page again on the same day does not
      count twice.
- [ ] App in the background or the screen off: no time is counted.
- [ ] Reaching the goal shows one quiet message.
- [ ] Dashboard, calendar, reports (day/week/month, chart and table) and history
      show sensible numbers. Changing the goal does not change past days.

## 6b. Daily reminder

- [ ] Settings → Daily reminder: Android asks for permission. Refuse: a line
      says notifications are off, and tapping it opens Android's settings;
      after allowing there, the line goes away.
- [ ] Set a time a few minutes ahead and leave the app: the notification comes
      (it may be some minutes late, up to an hour if the tablet slept), says what is left, and opens the app.
- [ ] It also comes after swiping the app away and after restarting the tablet.
      On Samsung, check that ReadRoot is not under "Sleeping apps" (Battery).
- [ ] Goal reached and nothing due: no notification that day.
- [ ] While reading at that time: no notification.
- [ ] Turned off: none comes any more.

## 7. Saved words

- [ ] "Save a word" tool: tapping a word with the S Pen picks the right word
      (English and Arabic), highlights it and shows its sentence.
- [ ] A finger tap also picks a word; finger swipes still turn pages; the
      bars do not toggle.
- [ ] First word: the card offers the Arabic pack (~30 MB); after the
      download, words translate instantly, also in airplane mode.
- [ ] The card shows English definitions, examples and synonyms offline;
      "running", "went", "studies" show run / go / study.
- [ ] 🔊 speaks the word (English voice; Arabic voice for Arabic words).
- [ ] ☆ Save keeps translation + definition; flashcards show both.
- [ ] "Google" on the card opens Google Translate's popup.
- [ ] Saved words are underlined in the book (and not after turning the
      option off in Settings).
- [ ] Saving the same word again (other case/diacritics) edits it, no duplicate.
- [ ] My words: search, Due filter, open the page, edit, delete, export CSV
      (opens correctly in Excel/Sheets with Arabic).
- [ ] Review: show meaning, Again / Knew it / Easy; "Again" cards come back in
      the same session; done screen.
- [ ] Rainbow temporary marker: colours flow along the line, then it fades.

## 7b. Notes on a sentence or word

- [ ] Note tool: run the S Pen over a sentence; the picked words are tinted
      while dragging and snap to whole words; the card shows the sentence.
- [ ] A pen tap on one word picks just that word.
- [ ] In the card, the S Pen writes (it never scrolls the writing area);
      a finger scrolls it; the area grows as you write near its end.
- [ ] Eraser end of the S Pen and the side button erase in the card.
- [ ] "Convert to text" adds the recognised text to the typed note.
- [ ] After Done: dotted underline under the sentence and a note icon in the
      nearer margin; the icon stays the same size when zooming; tapping it
      opens the note and does not toggle the bars.
- [ ] Writing with the pen right next to the icon still writes on the page.
- [ ] A new note closed without writing anything is not kept.
- [ ] Scanned page (no text): dragging draws a box; the note is kept on it.
- [ ] Contents → Notes lists every note (quote, text, handwriting preview);
      tapping one goes to its page.
- [ ] Export annotated copy, open it in another reader (Adobe Acrobat,
      Xodo, Samsung Notes): each noted sentence is underlined in the note's
      colour and has a sticky note beside it with the sentence and the typed
      text; Arabic text in sticky notes reads correctly.
- [ ] The copy ends with "Notes" pages: every note with its page, sentence,
      typed text and handwriting; Arabic is joined and right-to-left; a
      handwritten note's sticky note says which page to look at.
- [ ] Notes survive closing and reopening the app; deleting the book deletes
      its notes; the account backup/restore keeps them.

## 7c. Study

- [ ] Highlight a few sentences (snapped and freehand; English and Arabic),
      then More → Study this book: each sentence appears once, complete and in
      the right order.
- [ ] Make a card with a question, and one with Hide words (Arabic words are
      in the right order and easy to tap).
- [ ] The keyboard does not cover the question or the Save button.
- [ ] A note's card button makes a card from its sentence.
- [ ] Tapping a page number returns the reader to that page.
- [ ] Read a short book to its last page: the review is offered once; it is not
      offered after only jumping to the end.
- [ ] The summary is still there after closing the app right after typing.
- [ ] Library → Study: the badge matches the due cards; review, edit, delete.
- [ ] The next day, cards marked "Knew it" are due again.
- [ ] Deleting the book keeps its cards; the backup/restore keeps cards and
      summary.
- [ ] A password-protected book asks for its password to show highlights.

## 7d. Friends' nudge notifications

Two devices (or the tablet and a phone) signed in to two accounts that are
friends. The `pushNudge` function and the rules are deployed.

- [ ] Opening Friends for the first time asks to allow notifications
      (Android 13+); the app never asks at start-up.
- [ ] App closed on device B: a nudge from A shows a notification within a
      few seconds, with A's name, in B's app language; the icon in the
      status bar is the white book, not a square.
- [ ] Tapping it opens the app on the Friends screen with the nudge listed.
- [ ] App in the background: same, and the tap brings it to Friends.
- [ ] App open on B: only the in-app message appears, no notification.
- [ ] A cheer says "Well done!" / "أحسنت!"; a second nudge from the same
      friend (after 6 hours) replaces the first notification.
- [ ] Android Settings → Apps → ReadRoot → Notifications lists
      "Friends' reminders" / "تذكيرات الأصدقاء".
- [ ] Friends → Privacy → Notifications off → Save: nudges no longer
      notify (on any of B's devices); turning it back on works again.
- [ ] Sign out on B: nudges to B's account stop notifying this device.
- [ ] Changing the app language changes the language of the next
      notification.

## 7e. Crash reports (release build)

- [ ] The switch is in Settings → About, on by default, and its text reads
      well in Arabic and English.
- [ ] A crash shows up in the Firebase console under Crashlytics after the app
      is opened again, with the device model and a readable place in the code.
- [ ] With the switch off, a crash sends nothing; turning it on later does not
      send the old one.

## 8. UI

- [ ] Language: "Device" follows the tablet's language; Arabic and English
      can be chosen manually.

- [ ] Arabic and English; light and dark; text is readable everywhere.
- [ ] "5 من 7" style counters read correctly in RTL.
- [ ] All buttons are comfortable to hit with a finger; the toolbar can be hidden.
