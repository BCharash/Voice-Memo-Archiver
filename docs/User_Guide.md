# Voice Memo Archiver user guide

Applies to **v0.10.1 · Build 20**. See the [README](../README.md) for installation
and update commands, and [Read Me First](../distribution/Read%20Me%20First.txt)
for recipient setup.

## Connect the Voice Memos source

Open Apple's Voice Memos and let recordings sync locally. VMA loads the library
on startup and shows **Loading Audio Files…**. Use **Refresh** when the library
changes. If access fails, use **Full Disk Access…**, add the app from Applications
in System Settings, enable it, quit with **⌘Q**, and reopen.

Full Disk Access belongs to the launching app. Xcode, Terminal and the installed
VMA app can have separate grants. VMA can open Settings but cannot grant itself
permission. VoiceMemoInventory is retired; removing its old Settings entry does
not remove the native app.

Browse All Recordings, Years (UTC), Voice Memos folders or Recently Deleted.
Source-folder membership does not indicate deletion. Deleted, unknown-status
and otherwise ineligible rows cannot be archived as eligible recordings merely
because they are visible.

## Understand selection and action states

| Control | Meaning |
|---|---|
| Empty Select All checkbox | No selectable rows in the current view are checked. |
| Dash | Some selectable rows are checked. Click to select all. |
| Check | All selectable rows are checked. Click to deselect all. |
| Row checkbox | Includes/excludes that row in the relevant batch. |
| Row highlight | Chooses the recording to read, listen to or review; does not itself check it. |
| Solid action with arrow | Export/Transcribe is available. |
| Gray action with dashed outline and minus | Action is unavailable while prerequisites are unmet or work is active. |

Select All applies to selectable rows in the current filtered view. Source
selections persist across sidebar/search filters, so the destination can include
checked rows that are not currently visible on the left. **Clear All** in the
archive destination clears the entire source export selection. Transcription
checkboxes are separate from source export checkboxes.

The accessible action states use contrast, border and icon changes in light/dark
appearance; they do not depend on distinguishing red/green or similar hues.

## Archive audio

1. Check recordings in Voice Memo Source. Start with a small batch.
2. Click **Choose…** in the Audio File Destination title band. The folder path
   appears beneath the title. Choose local storage, an external drive or iCloud Drive.
3. Selected filenames populate the destination table immediately. VMA checks
   source eligibility, names and conflicts automatically as selection/names change.
4. Review row warnings/exclusions. The Export button stays unavailable while
   checks are pending, no destination is chosen, or no eligible candidates remain.
5. Click **Export N Recordings**. N is the eligible candidate count once checks
   finish. Original M4A bytes are copied and verified; no audio re-encoding occurs.
6. Review verified/failed results and play spot checks. Verification is local;
   macOS manages any later iCloud upload separately.

Audio saves directly into the selected folder, without extra archive/year nesting
or a JSON receipt. Existing folders are supported. Existing filename conflicts
are excluded; finalization also refuses to overwrite a file that appears after
checks. Duplicate titles may need different output names.

To edit an output name before export, highlight the source row or its pencil and
edit **Save as**. The starting name is the current title plus `.m4a`, without an
appended UUID. The original source title stays visible and unchanged. Drafts
persist in app preferences. **Reset** restores the default; **Will save as** shows
the sanitized name. Names can include or omit `.m4a`; output remains M4A.

**Stop Export** requests cancellation. Verified copies already written remain.
Audio export has no automatic resume/reconciliation: inspect the destination
before retrying, and preserve completed copies. Results are held in memory and
can clear on selection/destination changes or app close.

## Transcribe a saved archive

1. After export, click **Transcribe…**, or switch to **Transcripts** and use
   **Open Archive…** to reopen a folder of saved M4A files.
2. Check the audio files to transcribe. Select All uses the mixed-state behavior
   above. Highlight a row separately to listen or read a completed transcript.
3. Open **Transcription Settings**. Choose Base, Small or Large; download the
   selected model once if needed. Set English, Portuguese or Detect language.
4. Choose CPU/Metal where available and CPU threads. Optionally enable subject
   suggestions and download the separate Qwen model. Missing Qwen does not prevent
   transcription; naming suggestions can be generated later.
5. Keep the default `transcription` subfolder or use **Choose Folder…** for another
   existing destination. **Use transcription Folder** restores the default.
6. Click **Transcribe N Recordings**. Each completed TXT is saved before optional
   subject inference. The status shows progress, issues and the last backend.

Settings for model, language, hardware, threads, subject suggestions and custom
transcript destination are remembered. Downloaded Base/Small/Large files can stay
on disk; the shared engine keeps only one Whisper context resident at a time.
Download sizes and performance details are in the
[transcription guide](Transcription_and_Performance.md).

Long recordings are processed in bounded 15-minute windows with two seconds of
overlap. Exact overlapping word sequences are removed; boundary accuracy still
needs listening checks. The lab has a separate 30-minute recording limit.

### Stop, restart and change destination

**Stop** preserves completed TXT files. After a crash/restart, reopen the same
audio archive and transcript destination, choose the intended model and check
files again. Matching saved results are skipped using recording identity, model,
selected destination and audio checksum. Changed/unverifiable audio requires review.
The interrupted recording is processed again in full; partial work within that
recording is not resumed.

A result in another folder does not count as completion for a newly chosen
transcript destination. Changing destinations can therefore produce another
transcript there. VMA does not automatically move previously saved TXT files.
Keep track of earlier external destinations before later renames.

## Naming and playback

The **Naming** tab lists recordings with saved transcripts. Highlight one to
reveal its existing audio filename and **Suggested Names** dropdown. If Qwen is
available and no proposals are cached, highlighting requests suggestions.
**Suggest Names** allows an explicit retry. Without the subject model, you can
still edit the current filename manually.

Proposals are deduplicated and omit the lab's input-scope labels. Recognized
introductory categories such as Dream, Interview and Subject are preserved.
Suggestions may be wrong: listen, read and edit before using them. The default
field starts with the existing audio filename, and nothing is renamed merely
because a suggestion was generated or selected.

Click **Review Rename…** to inspect the proposed audio filename and each linked
TXT change, then **Apply / Resume Rename**. The operation updates transcript
filenames and relative audio-path metadata while preserving recording identity,
body text and unrelated header fields. Existing targets are preserved.

The player is a separate window with pause/play, seeking and skip controls. You
can listen while scrolling transcripts or working elsewhere in the app. Closing
the player stops it; closing the lab leaves it running. Refresh stops playback.

### Rename recovery and dependencies

A temporary hidden `.vma-rename-*` folder contains a readable XML plan and staged
TXT files while a rename is pending. Reopen the archive and choose **Review
Pending Rename** to inspect/resume it. Retain recovery files until the operation
finishes. **Cancel Before Rename** is available only before the audio move starts.

VMA scans TXT dependencies recursively inside the audio archive and immediate
TXT files in the currently selected external transcript folder. Recovery of an
external TXT rename requires that original folder to be selected/authorized.
Unknown JSON indexes, DOCX/HTML/PDF outputs and malformed metadata are reported;
renaming is blocked instead of rewriting unknown formats. Other external folders
are not discovered automatically. Do naming work before importing the archive
into Memora where practical; review/rebuild affected external dependencies there.

## File naming and recording identity

Audio starts with a title-based `.m4a` name. TXT uses Memora's convention:

```text
yyyy-mm-dd - audio basename - model.txt
2026-12-01 - Dream — Garden by the river - large.txt
```

The prefix uses the recording's local calendar date and is omitted when unknown.
The sidebar's year grouping uses UTC, so a recording near midnight may have a
different local-date year. TXT collisions use `-2`, `-3`, etc. Model labels are
`base`, `small`, `large`, with no version or quantization designation. No legacy
model-label mapping is provided. Existing files are not mass-renamed on upgrade.

Recording ID is independent of the filename. Embedded IDs take precedence; the
supported fallback uses Memora's exact `memora-recording-prefix-v1` method: file
size plus up to 256,000 raw bytes, not a filename hash or decoded 30-second clip.
Ambiguous/duplicate identities require review. TXT metadata includes archive UUID,
recording ID/method, model, operation, duration, relative audio path and VMA's
completion/checksum information. File identity metadata is not subject embeddings.

New exports attempt to preserve the database recording date as file creation time
without changing audio bytes. Some destination filesystems may not support this;
older copies can also have copy dates. Review unexpected dates before relying on
TXT date prefixes. Source embedded metadata is not rewritten to repair dates.

## Filename Lab and retained data

Open Filename Lab from a highlighted eligible source row. It compares subjects
from the first meaningful sentence, first two meaningful sentences, opening
30 seconds and full text, derived from one transcription. Sentence inputs are
text boundaries, not fixed 10/20-second clips. The current lab still transcribes
the full recording; it does not stop recognition after two sentences.

**Generate All Four Titles** reuses cached text. **Use Filename** changes a
pre-export draft. The lab's **Save Transcript…** is a manual plain-text export;
use production transcription for automatic Memora-compatible TXT metadata.

Production proposals live in memory and may be regenerated from saved TXT.
Reopened TXT has no reliable word timing, so it supplies sentence/full-text inputs,
not a fabricated 30-second input. There is no permanent JSON inventory, stored
proposal catalogue or search-embedding export. Portable retained Qwen results and
broader Memora index migrations remain design proposals, not build-20 features.
