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
