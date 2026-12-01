# Voice Memo Archiver

A native macOS app for copying original Apple Voice Memos into ordinary folders,
optionally transcribing the saved audio and reviewing suggested filenames.

Current app: **v0.10.1 · Build 20**. Requires **macOS 15 or later**. The packaged
app supports Intel and Apple Silicon. Xcode is required to build from source;
recipients do not need Xcode, Terminal or an Apple Developer membership to run it.

## Start using the app

1. Extract the sharing ZIP and drag **Voice Memo Archiver.app** to **Applications**.
2. Open it and grant **Full Disk Access** in macOS **System Settings → Privacy &
   Security**. The app's **Full Disk Access…** button opens guidance and Settings.
   Quit with **⌘Q** and reopen after granting access.
3. Open Apple's Voice Memos and allow recordings to sync. VMA loads the library
   automatically; use **Refresh** to rescan.
4. Check a few recordings. In **Audio File Destination**, click **Choose…** and
   select a folder. The selected filenames appear in the matching destination table.
5. Review row warnings, then click **Export N Recordings**. Validation happens
   automatically; there is no separate Preview Selected step. Play the copies
   and check the verified/failed results before archiving a larger batch.

The current private-test ZIP is certificate-signed but **not notarized**. A recipient
may need **Open Anyway** after attempting to open it. Follow the bundled
[Read Me First](distribution/Read%20Me%20First.txt) for installation details.

## Archive, Transcripts and Naming

| Tab | What to do |
|---|---|
| **Archive** | Select recordings, review automatic checks and export original M4A bytes directly to the chosen folder. Existing names are preserved rather than overwritten. |
| **Transcripts** | Open a saved archive, check audio files, open **Transcription Settings**, then **Transcribe N Recordings**. Each completed TXT is saved immediately. |
| **Naming** | Highlight a recording with a saved transcript. Keep, edit or choose a suggested audio filename, then **Review Rename…** before applying linked audio/TXT changes. |

**Select All** is one checkbox: empty means none, a dash means some, and a check
means all selectable rows in the current view. Clicking empty/mixed selects all;
clicking checked deselects all. Highlighting a row controls listening and reading
separately from checking it for a batch. Export and Transcribe use distinct
fills, outlines and icons for available/unavailable states, without relying on hue.

The player opens independently so you can listen while scrolling transcripts.
The Filename Lab remains available for single-recording experiments.

## Transcription and filenames

**Transcription Settings** remembers Base/Small/Large, language, CPU/Metal choice,
thread count, subject suggestions and the optional transcript destination.
The default output is the archive's `transcription` subfolder.

TXT filenames follow Memora's convention:

```text
2026-12-01 - Dream — Garden by the river - large.txt
```

The date is a local calendar date and is omitted when unknown. Model labels are
`base`, `small` and `large`; no version/quantization suffix is added to the label.
Recording identity is stored separately from filenames. There is no permanent
JSON inventory or proposal catalogue in the archive. Completed TXT files support
transcription recovery; suggestions are kept in memory and can be regenerated.

VMA uses **whisper.cpp**. This build uses CPU on Intel and offers Metal on Apple
Silicon. Memora's desktop worker requests WebGPU and different Large precision
settings, so a native app is not automatically faster. The
[transcription and performance guide](docs/Transcription_and_Performance.md)
separates verified configuration differences from unmeasured speed explanations.

## Update or build locally

Finish active work and quit VMA, then run:

```sh
cd "$HOME/Documents/GitHub/Voice Memo Archiver"
./scripts/update-app.sh
```

The updater builds/verifies, replaces the app in Applications with rollback
protection, and reopens it. To build a sharing ZIP without installing:

```sh
./scripts/build-app.sh
open "$(cat .build/app-build-folder.txt)"
```

The build writes `.build/Voice Memo Archiver-0.10.1-build20.zip` and the latest alias
`.build/Voice Memo Archiver.zip`. Model weights are optional downloads, not bundled.
Keep signing identity, bundle identifier and install location consistent between
updates; initial Full Disk Access is still granted by each recipient.

## Documentation

- [User Guide](docs/User_Guide.md): selection, archiving, transcription, naming and recovery.
- [Transcription and Performance](docs/Transcription_and_Performance.md): engines, models, timings and Memora comparison.
- [Building and Validation](docs/Building_and_Validation.md): packaging, signing, tests and evidence limits.
- [Documentation index](docs/README.md): current guides and clearly marked historical/design records.

The original VoiceMemoInventory executable has been retired. Any leftover Full
Disk Access entry can be removed with **−** in Settings. Source-library reads,
local checksum verification and the app's export rules do not establish support
for every Apple Voice Memos database layout. Apple Silicon execution and real-world
transcription/subject quality still require device/user qualification.
