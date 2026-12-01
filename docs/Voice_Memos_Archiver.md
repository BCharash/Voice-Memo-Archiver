# Voice Memos Archiver — technical investigation, architecture and implementation plan

> Historical investigation and implementation plan, recorded 27 November 2026.
> Statements below such as “No production code has been written” describe that
> checkpoint. Production archiving, transcription and coordinated naming are now
> implemented. Use the [User Guide](User_Guide.md) and
> [documentation index](README.md) for current behavior and limitations.


Updated 27 November 2026 | Handoff for Codex or ChatGPT

## Executive summary and governing decisions

Build a standalone native macOS utility to archive Apple Voice Memos into ordinary user-selected folders, including iCloud Drive. The user currently exports from iPhone via Share > Options > Editable > Save to Files. Direct copying of the Mac library’s original M4As is supported by the tested examples and avoids re-encoding. The database supplies current titles, dates, source paths and tracking IDs. The application must be independent of Memora and iMuse, useful to other Mac users, and safe by default. No production code has been written.

The user explicitly prioritizes sound architecture over accommodation of rare historical anomalies. Do not duplicate Memora identity generation, rewrite audio metadata, automatically deduplicate, or add special repair logic for individual recordings. Preserve bytes, report exceptions, and keep source access read-only. Memora compatibility is an integration test, not a runtime dependency. Native Memora desktop development remains a separate project.

The principal risk is Apple's undocumented library schema and storage behavior across OS versions, not the few metadata anomalies found in this library. Start implementation now; no further open-ended preliminary investigation is required. Validate each milestone before expanding scope.

## Completed investigation — 27 November

### Native tools and current titles

Neither ExifTool nor Homebrew is installed on the test Mac. Swift 6.2.4 (x86_64-apple-macosx15.0) is available. AVFoundation successfully reads M4A metadata without external tools. Metadata identifiers observed: `itsk/%A9nam` (title), `itlk/com.apple.iTunes.voice-memo-uuid`, `itsk/%A9too` (encoder), `uiso/date` (recording date). The encoder tag is not reliable proof of the original recording device.

Despite its name, `ZENCRYPTEDTITLE` contains readable current titles on this Mac. All 1,216 rows had nonempty titles; all matched `ZCUSTOMLABELFORSORTING`. `ZCUSTOMLABEL` contains a timestamp-like string, not the current title. Do not assume the same field semantics on another schema. No decryption or accessibility automation is needed on the tested system.

```sql
SELECT ZPATH, ZUNIQUEID, ZDATE, ZDURATION, ZLOCALDURATION,
       ZENCRYPTEDTITLE, ZCUSTOMLABELFORSORTING
FROM ZCLOUDRECORDING;
```

Convert Core Data seconds since 2001-01-01 to Unix seconds by adding 978307200. Use the actual database path, not a filename constructed from UUID/date; newly created files may lack a UUID suffix.

### Full-library validation

The initial 1,214-row inventory was superseded by a 1,216-row scan after new recordings appeared. A Swift/SQLite/AVFoundation diagnostic checked each referenced file for existence, size, duration, audio tracks and metadata. Results from the user's diagnostic log `Pasted markdown(20261127-104821).md`:

| Result | Count |
|---|---:|
| Database recordings | 1216 |
| Actual duration mismatch (>1 s) | 1 |
| Missing embedded date | 134 |
| Missing embedded title | 2 |
| Missing embedded Apple UUID | 2 |
| Embedded title differs from database | 134 |
| Embedded Apple UUID differs from database | 1 |

No missing files, reported read errors, invalid audio-track results, local-duration mismatches or reported embedded-date mismatches in this scan. Categories overlap. 1,215/1,216 (99.92%) passed the duration screen; this is not full decoding or proof of integrity. Date comparisons refer to the AVFoundation date tag, not MP4 movie-header creation time.

| Year (UTC) | Count | MB | Hours |
|---|---:|---:|---:|
| 2016 | 165 | 882.74 | 6.76 |
| 2017 | 230 | 264.08 | 7.56 |
| 2018 | 213 | 234.87 | 6.76 |
| 2019 | 124 | 135.47 | 3.60 |
| 2020 | 149 | 172.50 | 4.54 |
| 2021 | 112 | 128.01 | 3.72 |
| 2022 | 21 | 29.82 | 0.75 |
| 2023 | 184 | 695.90 | 13.09 |
| 2024 | 3 | 2.31 | 0.07 |
| 2026 | 15 | 1.43 | 0.04 |

Reported total 2.547 GB, 46.89 hours. No 2025 rows reported. Missing date tags concentrated in 2019–2020; stale titles largely in 2023. The database supplies the missing descriptive metadata. Do not patch source or exported audio to correct it.

### Controlled rename and edit experiments

Disposable recording `A1A54445-F4F5-4888-8403-EA9E714347AC`, path `20261127 103055.m4a`, original date 2026-11-27 10:30:55 UTC.

| Action | Observed outcome |
|---|---|
| Create on Mac | DB duration 8.14 s; title Archiver Test Original |
| Rename on Mac | Embedded title updated; UUID/date unchanged |
| Trim on Mac | DB duration 4.0 s; AVFoundation 4.0036875 s; UUID/date/path unchanged |
| Append on Mac | AVFoundation 14.8858125 s; UUID/date unchanged |
| Rename on iPhone | Mac UI updated in ~3 s; DB title updated; M4A retained old title even after playback |
| Trim on iPhone | Mac M4A duration 6.996 s; embedded title now current; UUID/date unchanged; encoder changed |

Consequences: use DB title for naming; DB UUID tracks a logical recording, not an immutable audio version. A checksum can detect changed bytes but cannot alone distinguish metadata-only changes from audio edits. Duration alone cannot detect equal-duration edits. No need for audio-only hashing in initial export. If incremental archiving needs finer classification later, evaluate it separately.

### Exceptional recordings and official Editable exports

* Incomplete `20241217 074220-D3E01839.m4a`: expected 130.025 s, local and actual ~2.047 s. User reports full iPhone playback. Exclude from normal export, report and offer manual recovery. No force-download mechanism established.
* `20261116 071017-17CCB613.m4a`: no Apple metadata exposed by AVFoundation; DB UUID `17CCB613-A538-418A-B47A-4209735FC4CD`, expected/local 20.5 s; title indicates imported iMuse recording. Custom iMuse identity may exist; not verified and not an archiver requirement.
* `20210422 192000-189A63A4.m4a` (Night time bird song): DB UUID `189A63A4-99C4-4B65-9E6D-7BB70A29AD2A`, embedded `49F8F544-A9A9-4435-8B42-7F0AC1D8FC3B`. Only DB UUID exists as a current DB row. Official iPhone Editable export retains the embedded UUID, not DB UUID. Rechecked uploaded export with ffprobe: 308639 bytes, no title tag, movie creation time 2021-04-22 18:20:01 UTC (DB 18:20:00). Cause of discrepancy unknown. Internal audio payload was not compared for this example.
* `20200414 104256-428A0E15.m4a`: DB UUID `428A0E15-F723-42E8-BFFE-AF870B7A61B6`, DB date 2020-04-14 09:42:56 UTC, expected 58.7 s. Both internal file and official Editable export lack Apple UUID and standard date tag. Both have movie creation time 09:47:55 UTC, which is not the DB recording start. Internal title present; export title absent. Both 507149 bytes. Rechecked both actual uploads during this update using ffmpeg stream-copy hash: identical AAC SHA-256 `d1fd6a6c5d0bfa247185bca0b629e93d6d97612ac452e61c85ac1cb03680e106`. First differing byte at zero-based offset 494330. Direct copying preserves more metadata in this example. Do not invent missing embedded identities.

### Memora source review and compatibility

Reviewed supplied `recordingIdentity.js`, `reproducibleRecordingIdentity.js`, `metadata(20261127-110314).js`, `audioInventory.js`, `identityDialog.js`.

* `recordingIdentity.js` parses structured Apple iTunes freeform `voice-memo-uuid` and custom iMuse identities. Valid embedded UUID wins; conflicting/invalid/unsupported identity blocks resolution rather than falling back.
* `reproducibleRecordingIdentity.js` uses fallback only when supported container has no embedded identity. SHA-256 of UTF-8 frame `memora-recording-prefix-v1\n<file size>\n256000\n` followed by first min(size,256000) bytes; first 16 digest bytes with UUID v8 and RFC variant bits set. Filename and filesystem dates do not enter hash. Metadata or size changes can change fallback ID even with identical audio.
* Recomputed fallback for both 2020 uploads during this update: `553c0e2a-487e-83fc-b929-c39e1d25b574`. Their first 256000 bytes and total sizes match. This is a low-level fingerprint test, not a run of the full production resolver; `transcriptMetadata.js` was not supplied. No universal equivalence claim.
* `metadata.js` derives movie creation time from `mvhd` (1904 epoch), treating it as recording date only with Apple embedded identity. This is distinct from `uiso/date` and DB start date.
* `audioInventory.js` calls the reproducible resolver; duplicate IDs are reported. `identityDialog.js` is UI only.

**Final decision:** keep Memora's identity logic exclusively in Memora. The archiver uses database UUID to track its own exports and full-file SHA-256 for copy integrity. Do not port the fallback algorithm, inject UUIDs, change Memora, or attempt to repair historical archive IDs. Test actual Memora import as an external acceptance check; report any incompatibility without redesigning around rare cases.

## Historical investigation (26 November, retained for reproducibility)

## Tested environment and access
Intel MacBook Pro 2018, macOS 15.7.7 (user's known environment); iPhone 12 Pro Max. Terminal initially could cd into the library but ls returned Operation not permitted. System Settings > Privacy & Security > Full Disk Access (above the Security section), grant Terminal, quit with Cmd-Q and reopen: access succeeded. Full Disk Access is broad; revoke Terminal access when no longer needed. A future app may need its own permission; do not assume Terminal's grant transfers. Initial investigation used only read-only queries and copies to Desktop. Later controlled edits were performed by the user through Voice Memos on a disposable test recording.

Library path:
```
$HOME/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings
```
Contains M4A files, `.CloudRecordings_SUPPORT`, `CloudRecordings.db` and its `-wal`/`-shm`, and `EncryptedCloudRecordings/EncryptedCloudRecordings.db` plus WAL/SHM. Private Apple schema, not a supported API; probe dynamically and fail safely on unknown layouts. Use SQLite read-only mode with WAL awareness; never write, checkpoint or use immutable mode on a live WAL database. Do not copy just the DB and assume it is current.

## Observed inventory
- 1,214 M4A files, directory total 2.7 GB; oldest sampled date May 2016.
- `ZCLOUDRECORDING` in main database: 1,214 rows; `ZRECORDING`: 0 rows (not a count of downloaded recordings).
- All 1,214 rows have nonempty paths and every referenced path passed a shell `-f` existence check. Unique path count, orphan count, actual audio integrity and deleted status not yet verified.
- All rows report nonzero local duration; 1,213 have expected duration minus local duration <= 1 second; one has a larger deficit. This is a database screen, not proof that all other files are intact.
- All 1,214 rows have nonempty `ZENCRYPTEDTITLE` and timestamp-like `ZCUSTOMLABEL`. The second database has zero `ZCLOUDRECORDING` rows. Do not assume this on other Macs.
- Many early files occur in pairs with identical timestamps and durations but distinct UUIDs and file sizes. They are separate DB entries, not necessarily different audio. One pair verified identical audio payload; do not silently deduplicate by content or date.

## Schema observed
Main `ZCLOUDRECORDING` columns (types omitted):
```
Z_PK Z_ENT Z_OPT ZFLAGS ZSHAREDFLAGS ZSILENCEREMOVERENABLED ZFOLDER
ZDATE ZDURATION ZEVICTIONDATE ZLOCALDURATION ZMTLAYERMIX ZPLAYBACKPOSITION
ZPLAYBACKRATE ZCUSTOMLABEL ZCUSTOMLABELFORSORTING ZENCRYPTEDTITLE ZPATH
ZUNIQUEID ZAUDIOFUTUREUUIDS ZAUDIODIGEST ZAUDIOFUTURE ZMTAUDIOFUTURE
```
Main `ZRECORDING`: `Z_PK Z_ENT Z_OPT ZITUNESPERSISTENTID ZLABELPRESET ZPENDINGRESTORE ZRECORDINGID ZSYNCED ZDATE ZDURATION ZCUSTOMLABEL ZPATH ZUNIQUEID`.
Other relevant main tables: ZFOLDER, ZDATABASEPROPERTY, ZENTITYREVISION, ZMIGRATION, Z_METADATA, Z_MODELCACHE, Z_PRIMARYKEY, CloudKit/Core Data tracking tables. Folder triggers exist; never write to these tables. Flags, eviction dates, audio future blobs and digest semantics are not yet understood.
Second DB `ZCLOUDRECORDING`: `Z_PK Z_ENT Z_OPT ZENCRYPTEDSHAREDFLAGS ZFLAGS ZSHAREDFLAGS ZFOLDER ZDATE ZDATEFORSORTING ZDURATION ZENCRYPTEDDATE ZENCRYPTEDDURATION ZENCRYPTEDEVICTIONDATE ZEVICTIONDATE ZCUSTOMLABEL ZCUSTOMLABELFORSORTING ZENCRYPTEDCUSTOMLABEL ZENCRYPTEDUNIQUEID ZPATH ZUNIQUEID ZAUDIODIGEST ZAUDIOFUTURE ZENCRYPTEDAUDIOFUTURE`.

## Reproducible read-only diagnostics
Run one step at a time when guiding user. Historical commands from 26 November; superseded by the completed diagnostics below.
```sh
cd "$HOME/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings"
ls -lah | head -30
find . -type f -iname '*.m4a' | wc -l
du -sh .
find . -iname '*.db*' -o -iname '*.sqlite*'
sqlite3 -readonly CloudRecordings.db '.tables'
sqlite3 -readonly CloudRecordings.db '.schema ZCLOUDRECORDING' '.schema ZRECORDING'
sqlite3 -readonly CloudRecordings.db "SELECT 'Cloud recordings', COUNT(*) FROM ZCLOUDRECORDING UNION ALL SELECT 'Local recordings', COUNT(*) FROM ZRECORDING;"
sqlite3 -readonly -header -column CloudRecordings.db "SELECT ZCUSTOMLABEL, datetime(ZDATE+978307200,'unixepoch') AS RecordingDate, ZUNIQUEID, ZPATH, ZDURATION, ZLOCALDURATION FROM ZCLOUDRECORDING ORDER BY ZDATE LIMIT 5;"
sqlite3 -readonly -header -column CloudRecordings.db "SELECT COUNT(*) AS Total, SUM(CASE WHEN ZLOCALDURATION IS NULL OR ZLOCALDURATION=0 THEN 1 ELSE 0 END) AS NoLocalAudio, SUM(CASE WHEN ZDURATION-ZLOCALDURATION>1 THEN 1 ELSE 0 END) AS IncompleteAudio, SUM(CASE WHEN ZPATH IS NULL OR ZPATH='' THEN 1 ELSE 0 END) AS MissingPath FROM ZCLOUDRECORDING;"
sqlite3 -readonly -header -column CloudRecordings.db "SELECT ZCUSTOMLABEL, ZPATH, ZDURATION, ZLOCALDURATION, ROUND(ZDURATION-ZLOCALDURATION,2) AS MissingSeconds FROM ZCLOUDRECORDING WHERE ZDURATION-ZLOCALDURATION>1;"
sqlite3 -readonly CloudRecordings.db 'SELECT ZPATH FROM ZCLOUDRECORDING;' | while IFS= read -r f; do [ -f "$f" ] || printf 'Missing: %s\n' "$f"; done
sqlite3 -readonly -header -column CloudRecordings.db "SELECT COUNT(*) AS Total, SUM(CASE WHEN ZENCRYPTEDTITLE IS NOT NULL AND ZENCRYPTEDTITLE!='' THEN 1 ELSE 0 END) AS EncryptedTitles, SUM(CASE WHEN ZCUSTOMLABEL LIKE '____-__-__T%' THEN 1 ELSE 0 END) AS DateLabels FROM ZCLOUDRECORDING;"
sqlite3 -readonly 'EncryptedCloudRecordings/EncryptedCloudRecordings.db' 'SELECT COUNT(*) FROM ZCLOUDRECORDING;'
```

## Incomplete recording test
`20241217 074220-D3E01839.m4a`, DB date 2024-12-17 07:42:20 UTC, expected 130.025333 s, local 2.046667 s, deficit 127.98 s. `afinfo` independently measured 2.046667 s, AAC mono 48 kHz, 17,590 audio bytes, 98 packets. User reports full playback on iPhone but only 2 seconds on Mac. Mac playback did not recover it. Context menu: Copy, Delete, Share, Edit Recording, Trim Recording, Duplicate, Services; no obvious download command. No supported force-download-all mechanism established. Do not delete, edit, duplicate or manipulate sync state to force recovery. Offer manual iPhone Editable export of missing/incomplete items, then validate UUID and duration. Full iPhone playback does not prove cloud server copy is complete.

## Verified binary comparisons
Rechecked actual uploaded files during preparation of this handoff with ffprobe and a top-level ISO BMFF atom parser (SHA-256 of mdat payload). These are measured results, not just inferred from names. Files themselves are not included in this ZIP for privacy.

| File | Bytes | Embedded UUID | Embedded title | Embedded creation_time UTC | Container duration s |
|---|---:|---|---|---|---:|
| 20160522 022807-088E1568.m4a | 922997 | 088E1568-8F6F-4DC6-B228-8075A83B7670 | Dream Sun Morning 5/21 | 2016-05-22 01:30:41 | 111.014603 |
| 20160522 022807-4CD30ED1.m4a | 20380520 | 4CD30ED1-DAD7-4F9B-876C-0BA7F9D53ED9 | Dream Sun Morning 5/21 | 2016-05-22 01:30:41 | 111.014603 |
| Dream Sun Morning 5-21.m4a (archived Editable) | 20380520 | 4CD30ED1-DAD7-4F9B-876C-0BA7F9D53ED9 | absent | 2016-05-22 01:30:41 | 111.014603 |
| 20230106 074600-9E566336.m4a | 1759176 | 9E566336-9B03-417B-B210-BFBA02926ED5 | Dream Friday morning 1.6.23 | 2023-01-06 07:46:00 | 205.461333 |
| Dream Friday morning 1.6.23.m4a (archived Editable) | 1759176 | 9E566336-9B03-417B-B210-BFBA02926ED5 | absent | 2023-01-06 07:46:00 | 205.461333 |
| New Recording.m4a (2026, provenance unconfirmed) | 146628 | 7DBAB5B8-7FEA-4F0D-888D-DD7AA76153E5 | absent | 2026-10-07 12:18:26 | 16.682667 |

2016 three files: identical mdat SHA-256 `ffc49c4b014d2f1b5549933d986ee98101e70847416bdffd38442a92a330892f`; mdat box size 902453 bytes (includes 8-byte header). AAC mono 44.1 kHz, 65032 bps, 4781 packets. Both large files have a 19457575-byte `free` box; this is padding, not audio. Internal encoder iOS 13.1.2; archived encoder iPhone 26.7.1. Database date for both 01:28:07 UTC, expected duration 110.9666667, local 110.966712; embedded creation time is 154 seconds later. `mdls` filesystem creation date for small file is 2021-05-19, not recording date. `afinfo -i` only exposed approximate duration, not UUID/title. Preserve both date sources; do not rewrite embedded date. Group by DB recording start date with explicit timezone policy; do not couple archive organization to Memora’s date extraction convention.

2023 pair: identical mdat SHA-256 `dd4befe970258f407ad2a4f2c22586741ac61f6db8fdece5aa07f5247459c8c0`; mdat box 1716022 bytes. AAC mono 48 kHz. DB expected 205.4 s, local 205.417333 s, date matches embedded date. Internal encoder iPad 15.8.1; archived iPhone 26.7.1. Both pairs preserve UUID and audio payload, but container metadata differs. This supports direct copying for tested examples, not proof for all recordings or actual Memora ID equivalence (run its real parser). 2026 sample has no matching internal comparison yet.


## Target architecture

Recommended native Swift core with SwiftUI presentation, SQLite3, AVFoundation, CryptoKit and Foundation. Separate source adapter from application logic so future Apple schema changes are localized. No network backend, telemetry, Homebrew, FFmpeg or Memora dependency in production. CLI/test harness may share the same core. Do not start with Tauri merely to reuse JavaScript identity logic; that requirement has been removed.

| Component | Responsibility |
|---|---|
| LibraryReader / schema adapter | Discover library, permission checks, read-only snapshot, normalize supported records; fail safely on unknown schema |
| RecordingValidator | Resolve safe paths, availability, readable audio tracks and duration, classify warnings vs blockers |
| ArchiveManager | Selection, year grouping, naming, destination checks, dry-run plan, manifest and later incremental reconciliation |
| FileExporter | Stream original bytes, verify checksum, finalize without overwrite, cancellation and recovery |
| SwiftUI / CLI | Present inventory, warnings, plan, progress and report; never bypass core safety rules |

Suggested normalized record: database UUID, current title and title source, UTC recording start, expected/local duration, relative source path, optional folder/status evidence. Validation adds actual duration, size, availability and issues. Export plan adds destination relative path and disposition. Export receipt adds source UUID, original title/date, relative output path, bytes, full-file SHA-256, verification time and result. Keep schema-versioned manifest independent of Memora. Store only necessary metadata; no absolute source paths required in portable manifests. No separate SQLite archive database required for first release.

### Safety invariants

- Open Apple SQLite read-only with WAL awareness; short consistent read transaction; no checkpoint, migrations, triggers or source writes. Probe schema and required field types before queries. Unknown active/deleted/shared status must be visible; verify UI counts and status semantics before claiming complete library coverage.
- Resolve paths inside library root, reject traversal and symlink escapes. Reject destination within source tree or alias to it. Never mutate source or manipulate sync state.
- Use DB title and start date for archive naming/grouping. Proposed default UTC year (matches diagnostic); decide local-year option before release. Preserve UTC timestamp in manifest. Sanitize slash, control characters, Windows reserved names, trailing dots/spaces, Unicode/case collisions and long names. Deterministic UUID suffix for collisions; no silent overwrites.
- Missing or stale embedded metadata is informational, not a blocker. Missing/invalid DB identity, unsafe path, missing file, unreadable/unsupported audio, unknown eligibility or materially incomplete duration require explicit review or exclusion. Start with absolute duration discrepancy >1 second as a screen; refine with tests, not as a proof of integrity.
- Copy original bytes including padding and unknown metadata. Use temporary destination file, streaming SHA-256, independent destination verification and atomic no-clobber finalization on same volume where supported. Check source stability before/after and revalidate relevant DB row if changed. Avoid holding entire audio in RAM. Handle disk full, permissions, cancellation, iCloud placeholders and concurrent changes. Never report verified if source changed during copy or finalization failed.
- Distinguish locally verified export from iCloud upload. Do not promise cloud synchronization. Keep manifests/reports consistent with completed files; interrupted operations must be reconcilable, not silently counted as success.

## Implementation roadmap and acceptance gates

### Phase 1A — read-only core and inventory

Create separate repository/project. Implement normalized model, schema adapter for observed main DB, permission diagnostics, source path checks, AVFoundation validation and annual aggregation. Include synthetic SQLite fixtures, no personal recordings in repository. Reproduce current Mac scan (allow count changes from live library). Confirm visible active recordings against Voice Memos UI, including Recently Deleted/shared behavior; unknown statuses explicitly flagged. Test schema mismatch, nulls, missing paths, invalid durations and permission denial. No export yet. Gate: no source writes; complete accounting of every discovered row, errors visible.

### Phase 1B — initial export

Implement plan preview, year/date range/all selection, destination picker, annual `Voice Memos YYYY` folders, collision handling, byte copy and verified receipts. Dry-run first; show selected, eligible, excluded, existing/conflict counts and estimated size. Use a fresh test destination initially, not existing Memora archives. Test a small set including old/new, duplicate titles, Unicode, large padded file, incomplete file, and edited test recording. Then export a selected year and compare file counts, checksums, playback and Memora import. Gate: no overwrite or source mutation, all outcomes accounted for, exact bytes verified, cancellation recoverable. Manifest introduced now to enable later incremental work; no complex synchronization engine.

### Phase 1C — usable native UI

Inventory screen with permission/schema status and year counts/size/duration; selection and destination; preview and warnings; export progress/cancel; final report with verified/skipped/failed counts and actionable reasons. Avoid displaying private titles in logs by default outside local reports. UI should not require Terminal after installation. Keep local-only behavior. Gate: repeat export workflow without developer assistance.

### Phase 2 — incremental archiving

Use prior manifest mapping DB UUID to destination file and verified checksum. Classify new, unchanged, renamed, changed bytes, missing destination, destination modified and ambiguous/untracked. Do not assume existing manually exported files have a matching DB UUID or checksum. Initially treat untracked files as conflicts, not as automatic matches. For rename with unchanged bytes, preview safe rename or leave existing file; for changed bytes, preserve existing version unless user explicitly approves replacement/version policy. Do not infer audio edits from checksum alone; optional audio-only fingerprint later if useful. Never propagate source deletion to archive automatically. Handle interrupted manifests, stale paths, simultaneous sessions and iCloud conflict copies. Gate: idempotent rerun, no duplicate creation for known unchanged entries, explicit approval for destructive destination actions, no source changes.

### Phase 3 — broader compatibility and distribution

Test other macOS releases and Apple Silicon, different database layouts and title accessibility, nonempty alternate DB, cloud-only recordings, layered recordings and active/deleted/shared status. Layered or unsupported formats remain flagged until preservation semantics tested; no silent flattening. Investigate download assistance only if needed; no private sync manipulation. Manual iPhone Editable recovery remains acceptable. Build universal arm64/x86_64 if supported by chosen Xcode/deployment target. Document Full Disk Access for app itself, Gatekeeper and direct distribution; verify current signing/notarization requirements. Local development and ad hoc direct distribution are intended to avoid paid membership, but distribution friction must be tested. No disabling security globally.

## Testing matrix and priorities

| Priority | Scenario | Expected result |
|---|---|---|
| P0 | Unknown schema or permission denied | Clear failure, no writes |
| P0 | Missing/truncated audio or unsafe path | Excluded, reason visible |
| P0 | Duplicate names, case/Unicode collision | Unique safe names, no overwrite |
| P0 | Source changes, disk full, cancellation | No false success; recoverable partial output |
| P0 | Existing destination file | Preserve existing bytes |
| P0 | Old and recent valid M4A | Byte-identical verified export |
| P1 | Stale/missing title or embedded UUID/date | DB naming, unchanged audio, informational warning |
| P1 | DB/embedded UUID conflict | Preserve original bytes and DB tracking identity |
| P1 | Actual Memora import | Validate identity/playback on sample, no runtime coupling |
| P1 | Rerun/rename/edit (phase 2) | Accurate preview and safe reconciliation |
| P2 | Other OS, cloud-only, layered, shared/deleted | Supported adapter or explicit unsupported status |

## Decisions still to confirm

Default folder naming and UTC vs local year, manifest placement/name, collision suffix presentation, status eligibility rules, minimum supported macOS, distribution signing approach, and phase 2 version/replacement policy. These are proposed implementation defaults, not user-approved details. Do not block read-only core work on cosmetic decisions. No need to solve automatic iCloud download or historical identity repair before first export.

## Immediate next action for Codex

Review this handoff, propose a small native project layout and Phase 1A implementation, then implement only the read-only core with tests. Reuse the successful diagnostic approach rather than repeating metadata experiments. Keep the user informed one step at a time during interactive Mac testing. No changes to Memora/iMuse. Do not include private audio or database dumps in source control. The original 26 November handoff and subsequent diagnostic log are evidence; this updated plan supersedes their older recommendations where they conflict.

## Evidence limitations

One Mac/OS environment tested; no full-library decode, cross-version schema validation, complete deleted/shared/layered semantics, automatic cloud download or cloud upload confirmation. The new binary checks in this update were performed on the available 2020 pair and 2021 official export; older comparison results are retained from the original handoff. Full Memora resolver execution and native app implementation remain outstanding. No production code or Apple source library changes were made in preparing this document.
