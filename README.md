# Voice Memo Archiver

A local native macOS utility for archiving original Apple Voice Memos audio.
Requires macOS 15 or later and Xcode to build. No Homebrew or external audio tools.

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

The app is a local development build, ad hoc signed, not notarized for distribution.
You can also open `Package.swift` in Xcode, select **VoiceMemoArchiver → My Mac**
and press **⌘R**. The native app is the only executable product.

1. Open Apple Voice Memos and let the library sync.
2. Give **Voice Memo Archiver** Full Disk Access in **System Settings → Privacy &
   Security → Full Disk Access → +**. In the picker use **⇧⌘G** and enter the path
   `/Applications`, then select **Voice Memo Archiver.app**.
   Quit the app completely and reopen it after granting access. Xcode launches
   may instead need Full Disk Access for Xcode. Terminal's access is separate.
3. Click **Load Library**. Browse **All Recordings**, **Years (UTC)**, source
   **Voice Memos Folders**, or **Recently Deleted**. Source folders with unreadable
   names are shown by their numeric ID. Browsing never moves or renames sources.
4. Search titles, check individual recordings or use **Select Visible**. Selection
   persists across sidebar filters; the count always covers the whole selection.
   Recently Deleted and unknown-status recordings cannot be selected for export.
5. **Choose Destination…** to select a folder on local storage, an external drive
   or iCloud Drive. Audio is saved directly in this selected folder; existing
   filename conflicts are excluded and existing files are preserved.
6. Click **Preview Selected**. Review candidates, warnings and exclusions, then
   **Export Recordings**. Selected recordings from several years are saved together directly in the
   destination, with no additional subfolders or JSON sidecar.
7. Review verified/excluded/failed counts and **Show Destination in Finder**. Playback spot checks remain useful alongside byte verification.

Exports run off the UI thread and report progress. **Stop Export** requests
cancellation. Verified copies remain in the selected folder. The app shows the
report in memory and writes no JSON file; keep interrupted destinations for
inspection. Automatic resume/reconciliation is not implemented. Changing selection or destination
invalidates preview. Source checks are repeated before writing and around copying.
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
  length-bounded `title -- full-database-UUID.m4a` inside UTC year folders.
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
[Voice_Memos_Archiver.md](docs/Voice_Memos_Archiver.md). Earlier plan-only statements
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

By default the script uses ad hoc signing, whose designated requirement is tied
to a specific build. Replacing the app can therefore require permission again.
When a suitable signing certificate and private key are already configured, the
build can use it without changing bundle identity:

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
with `VOICE_MEMO_SIGNING_IDENTITY`, just as for the build script. Ad hoc builds
can still require manual Full Disk Access approval after replacement.

Commit summary: `Add a one-command local app updater with rollback protection`.
