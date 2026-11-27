# ScriptMark

Flutter Android app for teachers: set up a marking scheme, scan or upload student scripts, and mark them against the scheme.

## Install
Copy `ScriptMark-1.5-arm64.apk` (most phones from 2017 on; use `ScriptMark-1.5-universal.apk` if it will not install) to the phone and open it (allow "Install unknown apps" for your file manager or browser). Android 7.0+.

## How marking works
- **Rule marking (no AI, offline).** Each question has a type:
  - *Multiple choice*: reads the letter the student wrote (A–H). Several accepted letters allowed.
  - *True/False*: accepts T/F, True/False, Yes/No, and small misspellings.
  - *Exact*: answer text with `|`-separated alternatives; tolerant of small spelling/scan slips if enabled.
  - *Numeric*: compares the final number (after the last `=`), with a ± tolerance in units or %.
  - *Keywords / points*: each marking point found in the answer earns its marks, capped at the question total.
  - *Manual*: essays and open answers, marked by the teacher (or by Claude).
- Low-confidence marks are flagged **Check**. Every mark can be overridden, and every extracted answer edited.
- **Optional Claude marking.** Add your own Anthropic API key in Settings (stored in Android's encrypted keystore). Claude reads the page images and the scheme and returns a mark and reason per question. Default model: Claude Opus 5.5; Sonnet 5.5 and Haiku 5.5 are cheaper options.

## Assessment objectives (K, App, An, Ev)
- In a question, open **Assessment objectives** and split its marks into AO1 Knowledge, AO2 Application, AO3 Analysis and AO4 Evaluation (they must add up to the question's marks).
- On the review screen each AO gets its own stepper, and the script shows AO totals. Claude marking also returns an AO split and quotes the words that earned each AO.
- On the marked copy, each question's AO marks are written down the margin under its mark, and the AO totals sit under the circled total.
- Turn on **AO** on the marked copy and draw a line under the words that earned a mark, then pick K, App, An or Ev. Tap a line to remove it. Claude's quotes are underlined automatically where the text was read on the page.
- The class CSV and PDF report include AO totals.

## Getting scripts in
- **Scan**: Google ML Kit document scanner (edge detection, auto-crop, perspective fix, multiple pages). Needs Google Play services.
- **Photos** from the gallery, **PDF** files, or **typed** answers.
- Text is read on the phone with ML Kit text recognition. Answers are split by question number ("1.", "2)", "Q3", "4(a)", "(b)").

## Marked copy (red ink)
Every script has a **marked copy** that looks hand-marked: red ticks and crosses beside each answer (placed using where the text was found on the page), a half-tick for part marks, small ticks over keyword points found, marks in the margin, short comments ("Ans: D", "Missing: carbon dioxide", or Claude's reason), and a circled total with a remark and your initials on page 1. Typed scripts are written onto a lined answer sheet first.
On printed question papers the app tells the printed text (question wording, bullet lists, instructions, "Reason 1:" and "Explanation:" labels, page footers) from the student's writing, and only ever marks the writing. Each answer's marks go beside the answer on its own page, even when a question label could not be read, and every answer page gets red ink: an answer that runs onto the next page gets a tick there too. When marking by AO, each credited phrase is underlined along the slope of the writing, with a small tick and its K, App, An or Ev label.
Turn on **Adjust** to drag any question's marks or tap to edit/hide its comment. Share one script as a PDF, or export the whole class from the scheme menu.
**Exporting scripts:** open a script and tap the share icon, or use **Export scripts** in a scheme's menu to pick one, several or all students. Choose the red-ink marked copy, the original scans, or both. One file is shared as a PDF; more are bundled into a ZIP (folders *Marked* and *Original scans*, plus `results.csv`) and sent through Android's share sheet (WhatsApp, Gmail, Drive, Files).

## Marking scheme import
Scan/photo/PDF/paste a scheme with one numbered answer per line, e.g.
```
1. B
2. True
3. 9.8 [2]
4. chlorophyll; sunlight; carbon dioxide
```
The app guesses each question's type and marks; check them before use.

**Cambridge mark schemes** (tables with Question / Answer / Marks columns, e.g. 7115 Paper 1 and Paper 2) are recognised automatically. The app rebuilds the table rows, skips the Generic Marking Principles pages, turns pages printed sideways the right way up, and creates one question per part (1(a), 1(b)…) with its marks, the scheme text as guidance and a suggested AO split. Level-based questions are set to teacher marking with the level descriptors kept as guidance. Check the AO splits and any keyword lists before marking.

**Ready-made schemes:** in Import scheme, tap *Ready-made* to add Business Studies 7115/11 Paper 1 (June 2024) or 7115/02 Paper 2 (Specimen), each with 80 marks and AO splits, without scanning anything.

## Google Drive backup (one-time setup)
Backups go to the app's private Drive folder (`appDataFolder`). Google requires the app to be registered:
1. In Google Cloud Console, create a project and enable **Google Drive API**.
2. Configure the **OAuth consent screen** (External; add your Google account as a test user).
3. Create an **OAuth client ID → Android** with
   - package name `com.preps233.scriptmark`
   - SHA-1 `31:59:36:3C:6B:DE:74:89:A0:BE:7C:F5:0E:46:02:29:04:0C:94:25`

No rebuild needed. Until then, backup shows a clear setup message and everything else works.

## Build
```
flutter pub get
flutter test
flutter build apk --release
```
Release signing reads `android/key.properties` (not in git):
```
storeFile=scriptmark-release.jks
storePassword=...
keyAlias=scriptmark
keyPassword=...
```
with the keystore at `android/app/scriptmark-release.jks` (also not in git; John has the file and password). **Keep this file**: future updates must be signed with the same key, and the Drive SHA-1 above belongs to it. Change the password before publishing on the Play Store.

## Limits
- Handwriting OCR is good on neat, printed-style writing and poor on joined or messy writing; edit answers or use Claude for those.
- Rule marking can't judge meaning: essays and explanations need manual or Claude marking.
- Claude marking costs API credit per script and needs internet.
