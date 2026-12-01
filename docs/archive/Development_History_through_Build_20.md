# Development history through build 20

Archived 1 December 2026 from the former root README. The material below preserves
the development record, release notes, measurements and suggested commit messages.
It describes multiple stages of the app and includes superseded instructions.
For current behavior, start with the [README](../../README.md) or
[User Guide](../User_Guide.md). Historical model/version labels are retained as recorded.

---

# Voice Memo Archiver

A local native macOS utility for archiving original Apple Voice Memos audio.
Requires macOS 15 or later and Xcode to build. No Homebrew or external audio tools.

Shared design record: [Audio naming and retained subject proposals](../Audio_Naming_and_Retained_Subject_Proposals.md) covers initial naming, later coordinated rename and optional reuse of Qwen results. The shared record includes future retained-proposal designs. The production workflow below keeps suggestions in RAM and completed transcripts on disk; permanent Qwen-proposal storage is not implemented.

## Native Mac interface

Build the clickable app from this project folder:

```sh
./scripts/build-app.sh
open "$(cat .build/app-build-folder.txt)"
```

Drag **Voice Memo Archiver.app** from the opened folder into **Applications**,
then open it. The script also saves `.build/Voice Memo Archiver.zip`. Packaging
is done in a temporary folder because the repository file provider adds Finder
metadata that prevents strict signature verification.

The app is a universal release build for Intel and Apple Silicon. It uses an
existing signing certificate when available and is not notarized for distribution.
You can also open `Package.swift` in Xcode, select **VoiceMemoArchiver → My Mac**
and press **⌘R**. The native app is the only executable product.

1. Open Apple Voice Memos and let the library sync.
2. Give **Voice Memo Archiver** Full Disk Access in **System Settings → Privacy &
   Security → Full Disk Access → +**. In the picker use **⇧⌘G** and enter the path
   `/Applications`, then select **Voice Memo Archiver.app**.
   Quit the app completely and reopen it after granting access. Xcode launches
   may instead need Full Disk Access for Xcode. Terminal's access is separate.
3. The library loads automatically on startup; use **Refresh** to rescan. Browse **All Recordings**, **Years (UTC)**, source
   **Voice Memos Folders**, or **Recently Deleted**. Source folders with unreadable
   names are shown by their numeric ID. Browsing never moves or renames sources.
4. Search titles, check individual recordings or use **Select Visible**. Selection
   persists across sidebar filters; the count always covers the whole selection.
   Recently Deleted and unknown-status recordings cannot be selected for export.
5. **Choose Destination…** to select a folder on local storage, an external drive
   or iCloud Drive. Audio is saved directly in this selected folder; existing
   filename conflicts are excluded and existing files are preserved.
6. Selected recordings appear immediately in the matching destination table. Source checks and filename collisions are checked automatically. Review row warnings, then click **Export N Recordings** beside the destination search field. Audio saves directly into the chosen folder with no JSON sidecar.
7. Review verified/excluded/failed counts and **Show Destination in Finder**. Playback spot checks remain useful alongside byte verification.

Exports run off the UI thread and report progress. **Stop Export** requests
cancellation. Verified copies remain in the selected folder. The app shows the
report in memory and writes no JSON file; keep interrupted destinations for
inspection. Automatic resume/reconciliation is not implemented. Changing selection or destination
refreshes the automatic plan. Source checks are repeated before writing and around copying.
The user confirmed the native interface looks good after loading the library;
the direct-destination update still needs user acceptance.

## Retired command-line tool

VoiceMemoInventory has been removed from the package and source tree. Use the
native Voice Memo Archiver app. The shared InventoryCore library and its tests
remain: the app uses them to read, validate, preview and export recordings.
If the old VoiceMemoInventory entry remains in Full Disk Access, select it and
click **−**. The app cannot remove macOS permission entries itself.

## Export behavior and limits

- Original M4A bytes are streamed, including padding and embedded metadata. Titles
  and UTC recording dates come from the database. Proposed filenames are sanitized,
  length-bounded `current recording title.m4a`, saved directly in the selected folder.
  UUIDs remain internal; duplicate names are shown for review rather than silently overwritten.
- Apple databases use read-only SQLite with WAL awareness. No checkpoint, source
  database writes, metadata rewriting or sync manipulation is performed.
- The user verified all 14 populated `ZEVICTIONDATE` rows against Recently Deleted
  on the current Mac. NULL is treated as active. Missing status columns, zero or
  malformed values remain unknown. Folder membership is not deletion status.
- Flags 4 are accepted; 1540 is accepted with a recorded warning after a verified
  copy and playback comparison on one example. Its meaning is still unknown.
  Flags 1548 and other unknown values remain blocked. Share/layer fields must be
  NULL/zero. These rules support the observed library, not all Apple formats.
- Missing/invalid metadata, unsafe paths, duplicate IDs, unreadable audio and
  duration discrepancies over one second exclude a row. Checks inspect audio
  tracks and duration, not full decoding. Active status alone is not eligibility.
- Copies use temporary files, streaming SHA-256, rereading source and copy,
  source identity/timestamp checks, repeated database checks, and no-overwrite
  finalization. Existing destination folders are never reused.
- The native app keeps export results in memory and saves no JSON sidecar.
  Closing the app or preparing a new selection clears the report.
- Interrupted exports may leave partial files. Inspect the destination before
  retrying. There is no automatic resume or incremental reconciliation.
- Verification is local. iCloud upload is managed by macOS and is not confirmed.

## Validation and current acceptance

Run `swift test` for synthetic temporary SQLite and file fixtures. These tests do
not access the personal Voice Memos library. In restricted environments, redirect
Swift module caches to a writable folder and use `--disable-sandbox` for SwiftPM.

On the test Mac, 1,216 database rows reconcile with 1,202 active and 14 recently
deleted. Ashram Audio Log contains 48 ordinary folder members. The alternate DB
is empty. The all-years preview showed 1,200 candidates (2,545.67 MB), five flag
warnings, and two exclusions: incomplete row 1221 and flag 1548 on row 1261.

The user confirmed normal playback of the two verified 2024 exports and that the
184-file 2023 export looked good after requested spot checks. Native UI and
multi-year export currently have build/synthetic evidence, not user acceptance.

The investigation and architectural context are in
[Voice_Memos_Archiver.md](../Voice_Memos_Archiver.md). Earlier plan-only statements
there predate the implemented core and native interface described here.

## Direct-destination app export

The app now writes original audio directly into the folder selected by the user.
It adds no archive/year subfolders and saves no JSON report. Results, exclusions,
warnings and verification details remain available in memory until the next
selection/preview or app close.
Existing filenames are excluded in preview, and finalization still refuses to
overwrite a file that appears during copying. Old test archives are left intact.

Suggested commit summary: `Save selected audio directly into the chosen folder`.
Includes direct destination selection, no UI JSON sidecar, retained checksum and
no-overwrite checks, direct-export tests, and a visible Load Library label.

## Full Disk Access and updates

The app's **Full Disk Access…** toolbar button shows setup guidance and opens
macOS Settings. Error dialogs also offer an Open Settings action. Only the user
can grant this permission; the app cannot enable it or transfer Terminal's grant.
The retired **VoiceMemoInventory** permission entry can be removed with **−**.
Removing its permission does not remove or affect the native app.

The build now prefers a single available Developer ID Application certificate,
then a single Apple Development certificate. It refuses ambiguous certificate
choices or silent fallback to ad hoc signing. A consistent certificate and bundle
identity allow macOS to recognize updated code; switching from an older ad hoc
installation can still need an initial permission regrant. To pin an identity:

```sh
VOICE_MEMO_SIGNING_IDENTITY="Your existing code signing identity" ./scripts/build-app.sh
```

Keep the certificate identity, bundle ID and Applications install path consistent.
Changing from ad hoc to certificate signing can itself need an initial regrant.
The build script does not create certificates, modify Keychain trust or bypass
privacy controls. Permission persistence with certificate signing is not yet
tested on this Mac. Apple's background is documented in
[TN3127: Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

Suggested commit summary: `Add in-app Full Disk Access guidance and configurable signing`.
Adds a Settings shortcut, retired-tool permission cleanup instructions and optional
existing-certificate signing while retaining explicit macOS user approval.

## Cleanup commit summary

`Retire the VoiceMemoInventory command-line tool`

- Remove its executable product, target and source file.
- Keep the native app, shared core, validation tests and export protections.
- Update setup documentation and permission help for the app-only workflow.

For one commit covering all currently uncommitted work, use:
`Add native Voice Memo Archiver with verified direct-folder exports`.
This includes status validation, source browsing and selection, direct-folder
exports with checksum/overwrite protection, permissions guidance, app packaging,
tests and retirement of the earlier CLI. No commits are created automatically.

## Easier local updates

Finish any export and quit Voice Memo Archiver with **⌘Q**, then run from this
project folder:

```sh
./scripts/update-app.sh
```

It builds and verifies the app, replaces only Voice Memo Archiver in Applications,
and reopens it. It stages on the same volume and restores the previous app if
replacement/verification fails. It refuses to interrupt a running app or replace
a different app or symlink. It needs write access to Applications; no sudo or
privacy permission changes are performed. Existing audio archives are untouched.

`VOICE_MEMO_INSTALL_DIR` can select a different existing writable Applications
folder; keep the install path consistent across updates. `VOICE_MEMO_NO_OPEN=1`
is available for installer checks. A stable existing certificate can be supplied
with `VOICE_MEMO_SIGNING_IDENTITY`, just as for the build script. Explicit ad hoc builds
can still require manual Full Disk Access approval after replacement.

Commit summary: `Add a one-command local app updater with rollback protection`.

## Phase 1: startup, playback and archive naming (0.3.0)

- Library loading starts once the window opens. Refresh preserves checked
  recordings by database UUID, drops removed/deleted rows and keeps filename drafts.
  Permission failures retain actionable access guidance rather than retrying endlessly.
- Each recording has a small play button independent of export checkboxes. It opens
  one shared audio player with play/pause, seeking, elapsed/total duration and
  ten-second skip controls. Dismissing the player or refreshing stops playback.
- Click a recording (or its pencil button) to edit **Save as** below the table.
  The original title remains visible. Reset restores the current recording title as the default filename.
  Edits are keyed by recording UUID in app-local preferences and survive refresh
  and app restarts; they do not change Voice Memos or create destination sidecars.
- Custom names can include or omit `.m4a`; output is always M4A. Unsafe characters
  are sanitized, names are length-bounded and empty edits exclude that recording.
  **Will save as** shows the actual name; preview's **Filenames** section lists
  exact output names. Any edit invalidates the existing preview.
- Case/Unicode filename conflicts are checked across all selected years in the
  direct destination. Conflicting rows are excluded rather than renamed silently.
  Export rebuilds the plan with the same drafts and refuses changed filenames.

Validation: 28 synthetic tests passed, covering custom naming, cross-year
collisions, draft storage/reset, refresh identity, safe playback paths and actual
custom-name copy verification without changing source titles/bytes. Native
startup, playback, seeking and draft persistence across app restarts still need
on-device acceptance. Whisper suggestions remain a separate future phase.

Suggested GitHub commit:

```text
Add startup loading, individual playback and editable archive filenames

- Load the library automatically and preserve selections on refresh
- Add an individual audio player with seeking and playback controls
- Persist archive-only filename edits with reset and exact preview names
- Detect naming conflicts across years and retain verified no-overwrite export
- Add filename, refresh and playback-path validation tests
```

## Memora wordmark and matching work areas (0.3.1)

The header composes `Voice ` + Memora's existing Me graphic + `mo Archiver`, using
Memora's locally bundled Dancing Script font at medium weight and its blue/purple
text gradient. Source and destination use one shared title-band component labelled
**Voice Memo Source** and **Audio File Destination**. SwiftPM resources are copied
into the packaged app; Memora is not required at runtime or modified by this work.
The font's SIL Open Font License is included with the font.

Default archive names now start with the current recording title plus `.m4a`,
without an appended UUID. Explicit saved edits remain available. Duplicate titles
can now produce filename conflicts, which preview excludes for the user to rename.

GitHub commit summary:

```text
Use title-based filenames and Memora-inspired app branding

- Start archive filename edits with the current title, without UUID suffixes
- Bundle Memora's Me artwork, Dancing Script font and font license
- Compose the Voice Memo Archiver wordmark with matching script and colors
- Match source/destination styling and clarify their headings
- Preserve exact-name previews, collision checks and no-overwrite exports
```

## Wordmark baseline refinement (0.3.2)

Raise both script-text segments by 6 points to align their baseline with the
abstract E's lower bar. Graphic size and header layout stay fixed. The text-only
adjustment is documented beside `textVerticalOffset` in `Branding.swift`.

GitHub commit summary: `Align script wordmark text with the Memora graphic`.

## Universal sharing and certificate signing (0.3.3)

`./scripts/build-app.sh` now builds an optimized universal executable containing
both `arm64` and `x86_64`. Xcode can cross-compile these on an Intel Mac; actual
Apple Silicon launch, library access and playback must still be tested there.
The app requires macOS 15 or later. The resulting `.build/Voice Memo Archiver.zip`
contains the app and its resources, not personal recordings or filename drafts.

Signing uses the default certificate-based designated requirement, the existing
bundle identifier and hardened runtime. The script verifies both executable
architectures and their signatures. It does not weaken signing requirements,
change Keychain trust or grant privacy permissions. No certificate is created.
For an explicit throwaway ad hoc build only, use `VOICE_MEMO_ALLOW_ADHOC=1` together
with `VOICE_MEMO_SIGNING_IDENTITY=-`; regular builds require an accessible identity.

Apple Development signing is useful for private tests and keeping a consistent
identity on updates. It is not Developer ID distribution signing and does not
provide notarization. A recipient may need to approve the app in Privacy &
Security and must grant Full Disk Access initially. Regranting is also expected
when changing from an older ad hoc identity; persistence on later updates must
be checked on each test Mac. Permission remains a user-controlled macOS setting.

For notarized distribution, obtain a Developer ID Application certificate through
the Apple Developer Program, select it with `VOICE_MEMO_SIGNING_IDENTITY`, then
add an explicit notarization/stapling workflow. Notarization is not performed by
the current script, and the project updater is a developer tool, not an installed
auto-update service for recipients.

GitHub commit summary:

```text
Build universal Mac releases with consistent certificate signing

- Package native Apple Silicon and Intel executable slices
- Prefer an existing signing certificate and reject silent ad hoc fallback
- Enable hardened runtime and verify signatures across both architectures
- Keep app identity stable and document first-grant and sharing limitations
```

0.3.3 packaging checks passed: both universal slices and certificate signatures,
wordmark resources, ZIP extraction/signature preservation, and an unchanged
certificate-based designated requirement after signing a temporary version change.
The executable has no missing private core framework. This is packaging/signing
evidence; Apple Silicon execution and Full Disk Access persistence across actual
updates remain on-device acceptance checks.

## Visible build numbers and recipient instructions (0.3.4, Build 9)

The bottom-right footer displays the version and build, for example
`v0.3.4 · Build 9`. `Sources/VoiceMemoArchiver/Resources/BuildInfo.plist` is the
single version/build source for the UI, packaged Info.plist and ZIP filenames.
Increment its Build for each app/distribution update; the workflow is recorded
in AGENTS.md. No build number is incremented merely by rebuilding unchanged code.

The build creates a versioned ZIP such as
`.build/Voice Memo Archiver-0.3.4-build9.zip`, plus the existing latest ZIP alias.
Both contain the app and **Read Me First.txt** at the ZIP root. The instructions
include macOS requirements, Apple Silicon/Intel support, Applications install,
Open Anyway when applicable, initial Full Disk Access, startup/refresh, a small
first export, and replacement updates. Recipients do not need Xcode or Terminal.
The source instructions are in `distribution/Read Me First.txt`.

GitHub commit summary:

```text
Show build numbers and include recipient installation instructions

- Use one version/build source for the UI and packaged metadata
- Display the installed version and build in the app footer
- Create version-labelled ZIPs alongside the latest download
- Include setup and first-export instructions in each ZIP
```

## Dock and Finder icon (0.3.5, Build 10)

The app icon is generated from the current artwork master in
`Sources/VoiceMemoArchiver/Resources/VoiceMark.png` (replaced in Build 11). `scripts/build-icon.sh` converts it into a native
ICNS containing standard/Retina sizes from 16 through 1024 pixels. The app bundle
registers that ICNS with `CFBundleIconFile`, providing the icon for the Dock,
Finder and Applications folder. The wordmark artwork inside the app stays separate.
The icon is included before certificate signing and is carried in both ZIPs.

Quit the app before using the updater so the replacement is loaded with its icon.

GitHub commit summary:

```text
Add the supplied waveform folder artwork as the macOS app icon

- Generate a native ICNS with standard and Retina representations
- Register the icon for Dock, Finder and Applications
- Include the icon in certificate-signed universal app packages
```

## Valley icon and graphical V (0.3.6, Build 11)

The user-supplied Glowing Neon Waveform Valley artwork is now the single master
`Resources/VoiceMark.png` for both the native app icon and the initial V in the
wordmark. The graphical title reads `[V graphic]oice [Me graphic]mo Archiver`.
Dancing Script and the Me graphic remain. The redundant plain window title is
hidden while the graphical title, window controls and app toolbar remain.
The previous waveform-folder icon master is retired.

GitHub commit summary:

```text
Use the valley waveform for the app icon and graphical V

- Share one artwork asset between the app icon and initial V
- Retain the script lettering and Memora Me graphic
- Hide the redundant plain window title
```


## Filename Lab checkpoint 1 (0.4.0, Build 12)

Click a recording row, then **Filename Lab…** in its details. This isolated lab
currently tests transcription; it does not generate or apply filenames. Choose a
short recording first, click **Download Model**, then **Analyze Recording**.
English is the default; Portuguese and automatic detection are also offered.
Use **Listen** or a transcript timestamp to compare the audio with the text.
Analysis is limited to one active, locally validated, single-track recording of
30 minutes or less. Longer audio is rejected rather than truncated.

The optional multilingual Whisper Base download is about 148 MB and is checked
against its pinned size and SHA-256 before saving and loading. It lives in
`~/Library/Application Support/VoiceMemoArchiver/FilenameLab/Models`, separate from
archives. It stays on disk between launches. The loaded model is reused between
analyses; **Release Model** frees it from memory. **Cancel** stops the current job.
Transcripts stay in app memory and are cleared when another recording is chosen.
No recording, title or transcript is uploaded; only the public model is downloaded.
Archive filenames and exports are unchanged by the lab.

The checksum-pinned official whisper.cpp v1.8.2 XCFramework is embedded and signed
with the app; its MIT license is bundled. This checkpoint uses a CPU baseline,
not a GPU speed claim. SwiftPM command-line builds disable Keychain and netrc
credentials because all dependencies are public. If Xcode separately asks for
access to a github.com credential, deny it; the build script does not need that
credential. A codesign request for the existing Apple Development private key is
a separate signing operation.

Validation on the Intel test Mac: all 36 tests passed, including conversion of
48 kHz stereo to 16 kHz mono, AAC M4A decoding with unchanged source bytes,
integrity failures, cancellation entering inference, and real Base
inference on whisper.cpp's public 11-second JFK sample. One run took 29.3 seconds
including cold initialization, then 7.0 seconds reusing the model. These are sample
measurements, not a speed guarantee. No personal recordings were used. The extracted ZIP passed nested signature
verification; both app and framework contain Intel and Apple Silicon slices, and
the extracted framework loads on Intel. Apple
Silicon runtime behavior and native lab interaction still need device acceptance.

Later checkpoints will handle Dream/Interview and journalistic categories,
spoken dates and duplicate date representations, and separate opening-sentence
and whole-recording filename proposals. Those rules are not implemented yet.

GitHub commit summary:

```text
Add a local Whisper Base transcription lab (v0.4.0 build 12)

- Add one-recording transcription with timestamp playback and cancellation
- Verify and cache the optional Base model, reusing it until released
- Embed and sign the universal Whisper framework with the app
- Disable GitHub credential access in public dependency builds
- Add audio conversion, model integrity and offline inference checks
```


## CPU and Metal comparison (0.4.1, Build 13)

The Filename Lab now has **CPU / Metal** processing choices in one app. Both use
the same multilingual Base weights, language options, conventional attention and greedy decoding. CPU
remains the default. Metal requests GPU acceleration; initialization evidence is
shown with the result, including CPU fallback if the framework reports it. A
Metal-initialized result does not mean every operation ran on the GPU.
The pinned framework failed reference transcription on the Intel test Mac with
flash attention and crashed with conventional attention. Therefore Metal is
restricted to native Apple Silicon execution in this build; choosing Metal on
Intel explicitly uses CPU and labels the fallback. Apple Silicon GPU execution
still needs device acceptance; this is not an Intel acceleration improvement.

Choose one short recording and keep the language fixed. Analyze twice with CPU,
then twice with Metal. Compare the second run of each mode for resident inference;
changing modes releases and reloads the single context. Recent results for the
current recording show preparation, model load/check, transcription and total
seconds. Loading includes checksum verification; a reused context has zero load
time. Times use a monotonic clock, and download time is excluded. Release Model
can be used to repeat a cold test. Results stay in memory; no report is exported.

The model cache is unchanged, so an existing Base download can be reused. Archive
naming and copying behavior are unchanged. Filename suggestions remain a later
checkpoint. The build still produces one signed universal app and ZIP containing
both processing options.


Build 13 validation: all 36 tests passed with the public JFK fixture, including
CPU/Metal-selection context reloads, resident reuse, nonzero inference timing,
zero load time on reuse, explicit Intel CPU fallback, and cancellation. Actual
Intel GPU attempts were rejected after empty transcript output with flash
attention and a native Metal error with conventional attention; the final Intel
path never enables GPU execution. Conventional attention is now used in both
modes. The final public-sample resident CPU transcription took 3.37 seconds for
11 seconds of audio; the Metal-selected CPU fallback took 3.00 seconds. These
are CPU measurements, not evidence of GPU acceleration or a controlled speedup.

GitHub commit summary:

```text
Add CPU and Metal lab options with separate timings (build 13)

- Compare preparation, model loading, transcription and total time
- Reload contexts when switching modes and retain recent run results
- Enable the Metal lab path for Apple Silicon with explicit Intel CPU fallback
- Use conventional attention and validate timing, reuse and fallback behavior
```


## Three filename suggestions (0.5.0, Build 14)

The Filename Lab now produces editable, local, extractive titles. It reuses the
existing Base model download; no second title model or remote AI service is used.
These are transcript-wording suggestions, not generative summaries. Their quality
needs testing on the user's recordings, especially whether 30 seconds is enough.

1. Select a recording and open **Filename Lab…**. The current archive filename
   remains visible and is unchanged until you explicitly apply a suggestion.
2. Choose the language and **Analyze First 30 s**. Audio decoding and Whisper
   inference stop at 30 seconds (or the end of a shorter recording). This fills:
   - **Opening sentences**: words from the first two meaningful sentences within
     that clip, skipping introductory category/date boilerplate.
   - **Opening 30 seconds**: a representative sentence selected using recurring
     content words across the entire short transcript.
3. **Analyze Full Recording** fills **Full transcript**, ranking sentences using
   recurring content words across the complete transcript. The two short results
   remain visible. For recordings under 30 seconds, results can naturally match.
4. Expand **Source wording** to review the selected text. Edit a proposal, then
   **Use Filename** to save it as the recording's archive-only filename draft.
   No audio is exported at this step. Standard sanitization, preview/collision
   checks and no-overwrite export still apply. Voice Memos titles stay unchanged.

Recognized introductory categories include Dream, Interview/Interviewing, Field
Notes, Oral History, Press Conference, Briefing, Dispatch, Report/Reporting,
Commentary and Journal/Diary, with a few Portuguese equivalents. A source-title
category is a secondary hint, including after a numeric date prefix. Incidental
mentions later in a story do not establish its category. This is a finite rule
set, not a universal language classifier.

Generated titles omit numeric dates, English/Portuguese month and weekday words,
and supported spelled-out day numbers rather than inserting or inferring a date.
This avoids repeating dates when Memora supplies its date prefix. It may remove
meaningful date-related wording; review and edit the proposals. Existing/manual
filenames are not automatically stripped or changed. No UUID suffix is added.
Empty/boilerplate-only speech produces no invented title. Names use up to eight
content words with an optional category and a bounded length.

The current 30-minute recording limit still applies to this lab. Scope and
separate timing fields identify short and full runs. The Intel CPU fallback and
Apple Silicon Metal testing caveat from Build 13 remain. Suggestions/transcripts
stay in memory; only explicitly applied filename drafts persist locally.

GitHub commit summary:

```text
Add three editable filename suggestion methods (build 14)

- Compare opening sentences, first 30 seconds and full transcript
- Bound short audio decoding and inference to 30 seconds
- Preserve introductory categories and omit duplicate date wording
- Show source evidence and apply archive names only on explicit selection
- Test title extraction, scope boundaries and unchanged source audio
```


Build 14 validation: all 43 tests passed on Intel, including synthetic category
and repeated-date fixtures, a later recurring full-document topic, insufficient
speech, exact 30-second sample limits, and reading only the first 30 seconds of
a 31-second WAV without changing its bytes. Public 11-second Whisper inference
passed for full and opening scopes with resident model reuse. No personal audio
was used. Filename usefulness and the native three-card interaction still need
user acceptance; these checks do not establish semantic title quality.


## Local subject identification (0.6.0, Build 15)

The filename lab now uses a separate **Qwen2.5 1.5B Instruct Q4_K_M** language
model to identify what a recording is about. It replaces the prior extractive
word-selection proposals in the UI. Whisper still transcribes speech; the new
model identifies a recognizable subject or concrete dream scene, with an exact
supporting quote. Prompts ask for noun-phrase titles rather than a retelling and
forbid invented details and psychological dream interpretations. These are
experimental proposals requiring review, not guaranteed factual descriptions.

1. Update the app, select a recording and open **Filename Lab…**.
2. **Download Subject Model** once: about **1.12 GB**, separate from Whisper's
   148 MB. No login, API key, Python installation or paid service is needed to
   run the packaged app. Checksum verification occurs before saving/loading.
3. **Analyze First 30 s** transcribes only that clip and identifies subjects
   separately from its first two meaningful sentences and from the whole clip.
4. **Analyze Full Recording** fills the full-transcript subject proposal while
   retaining the two short proposals. The existing 30-minute audio limit applies.
5. **Identify Subjects from Cached Text** retries all available inputs without
   repeating Whisper. If you transcribed before downloading Qwen, use this button
   afterward. Cached text lasts for the current selected recording/session; it
   is not an import of saved Memora transcripts and is not persisted to disk.
6. Review the **Supporting quote from transcript**, edit a proposal, then
   **Use Filename**. Existing title sanitization, collision preview and no-overwrite
   export checks remain. No automatic rename/export or Voice Memos edits occur.

Recognized introductory categories such as Dream and Interview are supplied by
the app using transcript/source-title hints. The model is asked to omit dates and
category prefixes; numeric date/path-like outputs are rejected. Generated titles
are bounded and an answer without a grounded quote is rejected. Unclear subjects
produce no proposed filename. Quote matching checks grounding only; it cannot
prove that the subject interpretation is correct or eliminate hallucinations.
Long transcripts are covered in bounded parts, then their subject notes are
combined hierarchically rather than silently truncating the document. This may
lose nuance or cross-part relationships, so compare against the original audio.

The app caches both model files under
`~/Library/Application Support/VoiceMemoArchiver/FilenameLab/Models`. Only public
model downloads use the internet. Audio, transcript text and proposals are not
uploaded. Subject inference uses a separate, bundled llama.cpp b8180 helper to
avoid symbol conflicts with Whisper's ggml library. Prompts travel through stdin,
not shell arguments or prompt files; helper diagnostics are discarded and the
helper is run with offline mode. There is no local HTTP server or exposed port.

This first subject implementation loads its model for each pass and exits,
releasing working memory; it does not keep a resident language-model context.
The OS may cache model pages between passes. Subject timing includes checksum,
loading and inference and is shown separately from transcription. Cancel stops
current work; normal app termination kills its launched helpers. Each pass has
an execution timeout and bounded output. The downloaded model remains on disk.
CPU is supported on Intel and Apple Silicon. Selecting Metal requests GPU layers
only on native Apple Silicon; Apple Silicon runtime/performance acceptance remains
pending. The Whisper Intel Metal fallback is unchanged. No acceleration claims
are inferred from cross-compilation alone.

Packaging runs `python3 scripts/prepare-subject-runtime.py` to fetch the two
checksum-pinned official runtime archives, construct universal helpers/libraries,
and embed them in `Contents/Helpers/SubjectRuntime`. All executable code is signed
with the app's selected certificate before the final deep verification. The ZIP
contains the runtime and licenses, not model weights or personal data. For an
Xcode/SwiftPM development run, run that preparation script once first; the debug
locator uses the same prepared runtime. Recipients need only the packaged app.
The ggml MIT and Qwen Apache-2.0 licenses are included with the app resources.

Pinned public sources:
- Runtime: https://github.com/ggml-org/llama.cpp/releases/tag/b8180
- Model: https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/tree/91cad51170dc346986eccefdc2dd33a9da36ead9
- Model SHA-256: `6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e`

GitHub commit summary:

```text
Add local language-model subject titles (v0.6.0 build 15)

- Replace extractive proposals with Qwen subject identification and grounded quotes
- Preserve the three input comparisons and explicit archive-only name approval
- Add a verified optional model download and cached-transcript retries
- Bundle signed Intel/Apple Silicon llama.cpp helpers with offline inference
- Cover prompt grounding, long-document reduction and cancellation in tests
```


Build 15 validation: all 51 tests passed on Intel with no test skips when the
explicit public model fixtures were supplied. Actual Qwen inference produced
`Dream — Hidden rooms in childhood home.m4a` and
`Interview — Lisbon's housing crisis.m4a`, each with a matching supporting quote.
A longer fabricated interview required three passes and successfully combined
subject notes. Active inference cancellation and the complete archive/Whisper
regression suite passed. These short subject runs took roughly 12 seconds each
including loading/checking on this Mac; the three-pass example took about
43 seconds. No private recordings or transcripts were used. Numbered subjects
are currently conservatively rejected along with numeric date titles; manual
archive names remain unrestricted by that model-output check. Subject usefulness
on real recordings, native UI acceptance and Apple Silicon execution remain
user/recipient checks.


## Transcribe once, show three subject titles (0.7.0, Build 16)

Startup and Refresh now show a prominent spinner with **Loading Audio Files…**
while the Voice Memos inventory is read and local audio is checked. It disappears
on success or failure; errors retain the existing permission guidance. It is an
indeterminate indicator rather than an invented completion percentage.

The Filename Lab's default workflow is now:

1. Download Whisper and the subject model if they are not already cached.
2. **Transcribe & Suggest All Three** performs one full-recording Whisper pass.
3. Three inputs are derived from that same result: **First meaningful sentence**
   (skipping date/category boilerplate), **Opening 30 seconds**, and **Full transcript**.
4. Subject identification processes each input separately. All three cards remain
   available together, including an explicit no-title/error message if one input
   is insufficient or fails. One failed proposal no longer hides the others.
5. **Generate All Three Titles** retries from cached text without another audio
   transcription. **Transcribe Again** is the explicit way to rerun Whisper.
6. **Save Transcript…** saves the full recognized text as a UTF-8 `.txt` file in
   a location selected by the user. It adds no automatic sidecar and does not
   assert Memora transcript-metadata compatibility. Save is available even if
   subject-model generation fails. Original audio and Voice Memos are unchanged.

Whisper token timestamps are enabled. Subword byte pieces are grouped into words,
including split UTF-8 characters; a word crossing 30 seconds is excluded entirely.
This avoids including an entire sentence-sized segment that extends past the
boundary. Timing remains estimated, so this is not identical to recognizing a
separate 30-second audio clip. If timing is missing/invalid, the short prefix ends
conservatively rather than borrowing later text. For recordings under 30 seconds,
the entire text is the 30-second input. All three subject calls still occur, but
there is only one transcription. Long full-document subject reduction remains.

The in-memory full transcript survives closing/reopening the lab for the same
recording. Reuse checks UUID, source metadata, path, size, modification time and
inode. Changing recordings, an audio change or quitting the app clears this
single-recording cache. Cached subject retries recheck audio identity. Transcript
text is not automatically saved to disk; choose Save Transcript to keep it.

A **CPU worker threads** control applies to both Whisper and Qwen, bounded by the
Mac's reported active logical processors. Four (or fewer when unavailable)
remains the starting value. Users can test all threads; more threads do not
necessarily mean faster inference. Transcription timing rows report the actual
thread count, and subject timing reports the selected CPU count. Settings changes
apply to the next inference; choose Transcribe Again to apply them to audio if a
transcript is cached. Existing native Apple Silicon Metal selection and explicit
Intel CPU fallback remain. No claim is made of full Neural Engine utilization or
validated Apple Silicon acceleration. Models and dependencies are unchanged.

GitHub commit summary:

```text
Transcribe once for three subject titles and show loading progress (build 16)

- Show Loading Audio Files during startup and refresh
- Derive first-sentence, timed 30-second and full-text inputs from one transcript
- Reuse the current transcript and allow explicit plain-text saving
- Keep independent title results visible and retain filename approval
- Add CPU-thread control and boundary/cache regression coverage
```


Build 16 validation: all 57 tests passed on Intel with the explicit public model
fixtures supplied. A 44-second public speech fixture produced a complete
427-character transcript and a 291-character timed prefix from one Whisper call.
Boundary tests exclude crossing subwords, preserve split UTF-8 bytes, retain
recording categories after intro removal, and detect changed audio identities.
Real Qwen grounding, multi-part reduction and cancellation regressions passed.
One short timing comparison measured Whisper at 3.23 seconds with four threads
and 2.99 seconds with eight; Qwen was 11.66 vs 11.78 seconds including loading.
These single-run CPU measurements are not a general speed guarantee and justify
keeping the default at four while exposing the control. Startup indicator,
Save Transcript panel and native workflow still need user acceptance. Apple
Silicon execution remains a recipient test.


## Base/Small, four titles and nonmodal playback (0.8.0, Build 17)

**Filename Lab** and **Audio Playback** are now independent native windows rather
than sheets. Start playback from a library row, the lab's Listen button or a
transcript timestamp. The floating player keeps play/pause, seeking and ten-second
skip controls. You can scroll/select transcript text, edit a proposed filename,
or use the main library while listening. Closing the lab leaves playback running;
closing the player stops it. Refresh still deliberately stops playback. A running
lab job must be cancelled or completed before closing its window; the main window
and player remain accessible while it works.

The lab's **Transcription model** picker offers multilingual **Base** (~148 MB)
and **Small** (~488 MB). Both may stay downloaded, but only one Whisper context is
loaded at a time. Qwen's separate subject model is unchanged. The selected model
is remembered in app-local preferences. Choose Small, download it once, then use
**Transcribe Small & Suggest Four**. Small is a candidate for better recognition,
not a guarantee; it uses more memory and may take substantially longer on Intel.

Changing Base/Small makes the primary action request a fresh transcription with
the newly selected model. A cached Base transcript is never silently presented
as Small. Cached transcript labels and timing rows name the actual model used.
Context reuse is keyed by model URL, model identity and backend, with each model's
own pinned size/hash. A mismatched model file is rejected. Downloaded Base files
from earlier builds remain usable; switching does not require redownloading them.

One full transcription supplies **four** independent subject-title inputs:

1. First meaningful sentence.
2. First two meaningful sentences.
3. Speech within the opening 30 seconds, using estimated token timing.
4. Full transcript (with subject-note reduction for long text).

Sentence inputs skip date/category boilerplate and are derived from recognized
text; they do not have a fixed 10/20/30-second limit. The second sentence may end
after 30 seconds, which is an intentional comparison against the timed input.
This release still transcribes the entire recording before producing the four
titles. Progressive stopping after one/two sentences is not implemented. Reuse,
Save Transcript, explicit Use Filename, collision checks and original-audio
preservation work as before. The existing 30-minute lab limit remains.

Small uses the same pinned public model-repository revision as Base:
`5359861c739e955e79d9a303bcbc70fb988958b1`, file `ggml-small.bin`,
487,601,967 bytes, SHA-256
`1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b`.
Model weights are optional downloads and are not bundled in the ZIP. Existing
CPU-thread controls and Apple Silicon Metal selection remain; Intel GPU fallback
and the need for Apple Silicon recipient testing are unchanged.

GitHub commit summary:

```text
Add Whisper Small, four title comparisons and nonmodal playback (build 17)

- Offer verified Base/Small downloads and identify the actual cached model
- Compare one sentence, two sentences, first 30 seconds and full transcript
- Move the lab and player into independent windows for simultaneous use
- Preserve playback controls, transcript saving and explicit filename approval
- Test model switching, four input scopes and nonmodal window behavior
```


Build 17 validation: all 60 tests passed on Intel with the public model fixtures
supplied. Actual Small inference returned the expected public speech content,
reused its resident context, rejected a Small file declared as Base, and switched
back to Base without reusing the wrong context. The 11-second public sample took
17.15 seconds cold total and 13.24 seconds resident inference with Small in one
run; this is functionality evidence, not an accuracy or general speed claim.
Four-input tests confirm the second meaningful sentence can lie outside the
30-second prefix. A synthetic native-window smoke test confirmed both windows
are visible without sheet parents or an app modal window, closing the lab leaves
the player open, and closing the player stops it. No personal recordings were
used. Real-world transcription/title quality, listening while scrolling, and
Apple Silicon execution remain user/recipient acceptance checks.

## Production archive, transcription and naming — v0.9.0, build 18

The output panel now has **Archive**, **Transcripts** and **Naming** tabs. Export
selected audio as before, then choose **Transcribe Saved Archive**. Alternatively,
use **Open Saved Archive** to reopen a folder of archived M4A files after restarting.
Audio stays directly in the selected folder; completed transcripts are written
individually to its `transcription` subfolder. No permanent JSON inventory is used.

Choose Whisper Base or Small and the spoken language. Model downloads are shared
with the existing lab. Intel uses CPU; Apple Silicon offers Metal plus CPU, with
runtime backend evidence shown during processing. Apple Silicon execution still
requires recipient qualification. Long recordings use bounded 15-minute windows
with two seconds of overlap; exact overlapping word sequences are removed.
This bounds memory use, but transcription accuracy and chunk-boundary continuity
still need listening checks. The lab retains its existing 30-minute limit.

Each finished TXT is atomically saved and flushed **before** optional Qwen subject
inference. Stop or a crash preserves previously completed files; the interrupted
recording is retried in full. Reopening reconstructs progress from TXT metadata,
recording IDs and audio SHA-256 values. Matching model results are skipped; a
checksum mismatch or ambiguous identity requires review. There is no permanent
filename/proposal catalogue. Suggestions last for the current session and can be
regenerated from saved transcripts. Timing-based suggestions require the current
transcription; reopened TXT supplies sentence and full-text inputs only.

TXT filenames follow Memora's current rule:
`yyyy-mm-dd - audio basename - model.txt` (local calendar date), or omit the date
when unknown. Collisions use `-2`, `-3`, etc. Headers include archive UUID,
embedded recording ID or Memora's exact `memora-recording-prefix-v1` fallback,
identity method, model, operation and relative audio path. Audio file creation
dates are preserved during new exports where the destination filesystem permits;
existing archives may have copy dates, so check dates before relying on them.

In **Naming**, select an audio file. Its existing filename fills the edit field.
The Suggestions menu contains deduplicated alternatives without lab scope labels;
recognized introductory categories such as Dream, Interview and Subject are
retained. Listen in the independent player while scrolling a transcript. Choose
**Review Rename** to inspect the audio and every matching TXT change before
applying. Identity, body text and unrelated header fields are preserved. A hidden,
temporary `.vma-rename-*` folder contains a readable XML recovery plan and staged
TXT files until the coordinated rename completes. An interrupted operation is
reviewed/resumed when reopening the folder; it is not silently discarded.

Dependency checks cover TXT files recursively **inside the chosen archive**.
Other JSON indexes, DOCX/HTML/PDF documents and malformed transcript metadata are
reported; renaming is blocked rather than modifying unknown derived formats.
Dependencies outside this folder are not discoverable automatically: review those
in Memora before renaming. External index rewriting and NVIDIA transcription are
not included in this Mac release. The filename lab remains available.


Build 18 validation: the full 72-test regression suite passed on Intel with
public Whisper and fabricated subject fixtures. A final 22-test focused run also
passed, covering Memora's actual JavaScript TXT reader, native batch inference,
creation-date preservation, long-audio window decoding, embedded/fallback IDs,
rename collisions and interrupted recovery, changed-file refusal, and production
naming-panel rendering. No personal recordings were used. Universal compilation
checks both architectures; Apple Silicon runtime behavior and real archive/title
quality still require user/recipient acceptance.


## Aligned workspace and remembered settings — v0.10.0, build 19

Archive / Transcripts / Naming now occupy the upper header beside the graphical
title. Source and destination title bands, search/action bars and table columns
share their geometry. The destination picker is in its title band; the selected
folder path replaces the explanatory subtitle in a larger font. Each selection
immediately populates the archive table. Export validation runs automatically
with a short debounce, rejects stale plans after selection/name changes, and
retains all existing source, collision and byte-verification checks. The separate
Preview Selected button is gone. Exclusions and warnings remain visible on rows.

Transcripts lists saved audio filenames with checkboxes, Select All and Deselect
All. Highlighting controls playback/reading separately from the checked batch.
**Transcription Settings** opens a popover. Model, language, CPU/Metal choice,
thread count, subject suggestions and optional transcript destination persist in
app preferences. The default destination is the audio archive's `transcription`
folder; another existing folder can be selected. Progress and recording metadata
remain in the individual TXT files, not a JSON catalogue. Reopening scans both
the audio archive and the currently selected external TXT destination. Renaming
updates matching transcripts in these locations and requires the selected external
folder to authorize recovery; dependencies in other folders still need review.

Naming shows recordings with saved transcripts in the same table format.
Highlight a row to reveal the current filename and Suggested Names dropdown;
missing suggestions are generated on highlight when the subject model is available. Suggest Names also allows an explicit retry. Existing playback
and transcript reading remain available. Suggestions remain proposals for review.

Whisper.cpp remains the native shared engine. Intel uses CPU; Apple Silicon can
request Metal, with actual backend evidence reported. This update does not add
Core ML/ANE, MLX, Parakeet, or NVIDIA integration, nor establish a fastest engine.
Base, Small and **Large v3** are available. Large uses the official pinned file
`ggml-large-v3.bin` at revision `5359861c739e955e79d9a303bcbc70fb988958b1`,
3,095,033,483 bytes, SHA-256
`64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2`.
It is an optional 3.1 GB download and uses Memora's `large-v3` model label. Large
requires substantially more resources; it is not automatically downloaded during
builds/tests. Its actual inference and Apple Silicon runtime need recipient/user
qualification. Base/Small inference remains covered by public fixture tests.


Build 19 validation: all 81 regression tests passed with public Base/Small audio
and fabricated subject fixtures. Seven focused final checks passed for layout,
automatic planning, settings, alternate folders and Large rejecting Base weights.
After the destination-specific resume check was added, all 18 affected core and
settings checks passed, including native transcription and Memora TXT parsing.
The native window fixture verifies matching source/destination table positions
and uses no personal recordings. Large v3 weights were not downloaded for these
tests; Large inference quality/performance and Apple Silicon runtime remain
explicit user/recipient qualification work.


## Accessible selection and action states — v0.10.1, build 20

Export and Transcribe use a shared grayscale action style: ready actions have a
solid contrasting fill, solid border and arrow; unavailable actions have a gray
fill, dashed border and minus icon. Both light and dark appearances avoid reliance
on red/green or similar hues. The accessible value identifies Ready/Unavailable.

Source, Transcripts and Naming replace the select/deselect button pair with one
native Select All checkbox. It reflects the selectable rows in the current view:
none is unchecked, some is mixed (dash), all is checked. Clicking none/mixed
selects all; clicking all deselects all. Checking/filtering individual rows updates
that state. This matches Memora's checked/indeterminate selection behavior.

The model is displayed as Large and new TXT names/headers use `large`, with no
version or quantization suffix. No `large-v3` compatibility mapping was added.
The checksum-pinned underlying Large weights and native engine are unchanged.

Read-only comparison with the current Memora checkout found that its desktop
worker requests WebGPU via Transformers.js 4.0.0, and its Large family default
requests an fp16 encoder with a q4 decoder (`js/whisper-desktop-worker.js` and
`js/whisperConfigurations.js`). VMA uses whisper.cpp, the 3.1 GB GGML file, CPU
on Intel and optional Metal on Apple Silicon. VMA also requests token timestamps
for the lab's opening-30-second input and optionally runs Qwen after saving.
Hardware backend, precision, timestamp work and whether subject inference is
included can affect comparisons. This inspection is not a matched benchmark or
proof of which GPU executed a particular Memora run. Intel Metal remains disabled
following earlier failed qualification. No performance/runtime policy changed in
build 20; measure matching audio, language, resident/cold state and transcription
alone before assigning a measured speed ratio to any one difference.


Build 20 validation: nine focused native UI/settings/layout checks passed, including
real NSButton clicks through off/on/mixed states, standard Large TXT names/headers
and action-state rendering. The alternate-destination rename check also passed
with `large`. Enabled/disabled button previews were visually reviewed. No engine
policy or model-weight changes were made, so no transcription-speed improvement
is claimed by these UI tests.
