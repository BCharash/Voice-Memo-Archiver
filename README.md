# Voice Memo Archiver
Native macOS utility for lossless archiving of Apple Voice Memos.

## First milestone

The Swift package contains a read-only inventory tool for macOS 15 or later.
It reports counts by UTC year, local file sizes, measured audio durations and
row-level issues. Active, recently deleted and shared status still need to be
checked against Voice Memos. The tool has no export command.

## Run on your Mac

1. Pull the latest changes into your Mac clone and open `Package.swift` in Xcode.
2. Select the **VoiceMemoInventory** scheme and **My Mac**.
3. Open Voice Memos and let its list load. In Xcode, press **⌘R**. The report
   appears in the debug console. Show it with **⇧⌘Y** if needed.
4. If macOS denies library access, add Xcode under **System Settings → Privacy
   & Security → Full Disk Access**, quit Xcode and reopen it. You can remove
   that access after testing. If access still fails, try the Terminal command
   below with Full Disk Access enabled for Terminal.
5. Compare the database row count and year totals with your expectations and
   check for the known incomplete recording in the 2024 results. Report the
   totals and issue messages without including personal recording titles.

With Xcode selected as the command-line toolchain, run `swift run VoiceMemoInventory`
from the Mac clone as an alternative to Xcode. Run `swift test` for the synthetic
fixture tests, which use temporary databases and do not access your library.

The inventory uses a SQLite read-only connection. For a WAL-mode library it
requires the existing WAL and shared-memory files. SQLite uses the shared-memory
file for database coordination. Audio checks inspect tracks and duration.

## Investigating UI count differences

Run `swift run VoiceMemoInventory --status` from Terminal with Full Disk Access.
This read-only diagnostic reports table counts, column names, numeric status/folder
value counts, flag/folder combinations and stored per-folder recording counts.
It checks both the main database and, when present, the alternate
`EncryptedCloudRecordings/EncryptedCloudRecordings.db`. Counts from the two
databases are separate snapshots and must not be added as unique recordings. It does not print recording titles,
identities, paths or user folder names. Unknown field meanings remain unknown;
these counts do not establish active/deleted eligibility.

On 27 November 2026 the user confirmed 1,202 All Recordings and 14 Recently Deleted
in the Mac sidebar, matching 1,216 main database rows in total. The 48 recordings
in folder 1 belong to the user's Ashram Audio Log folder, not Recently Deleted.
The alternate database is empty. Folder membership must not be used as deletion
status. The diagnostic also reports null/zero/nonzero states of `ZEVICTIONDATE`
and their flag combinations; the field's meaning remains unverified. No active
or deleted eligibility rule has been implemented.

For a local comparison with Recently Deleted, run:

```sh
swift run VoiceMemoInventory --review-deleted
```

This opt-in report displays private recording titles and recording dates in the
Mac's local time zone. Compare them locally with the Recently Deleted list;
there is no need to share titles. It selects only nonzero numeric
`ZEVICTIONDATE` values, which matched 14 rows in the user's diagnostic. Matching
counts alone do not confirm the field's meaning. The normal inventory still
includes every row, and no export eligibility or deletion action is implemented.
