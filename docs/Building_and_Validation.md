# Building, sharing and validation

Current app metadata: **v0.10.1 · Build 20**. These instructions were checked
against the repository on 1 December 2026. Runtime use is covered by the
[User Guide](User_Guide.md).

## Build and update

The app targets macOS 15 or later. Building uses Xcode, SwiftPM, Python 3 and the
macOS tools invoked by the repository scripts. No Homebrew/FFmpeg dependency is
required. The pinned Whisper framework and subject helper downloads may require
internet on first preparation. Model weights are separate optional app downloads.

From the project folder:

```sh
./scripts/build-app.sh
open "$(cat .build/app-build-folder.txt)"
```

This builds release slices for `arm64` and `x86_64`, embeds runtimes/resources,
signs and verifies the bundle, and creates both:

```text
.build/Voice Memo Archiver-0.10.1-build20.zip
.build/Voice Memo Archiver.zip
```

The ZIP includes the app and recipient Read Me, not personal recordings, filename
drafts or downloaded model weights. Staging uses a temporary folder to avoid
repository file-provider metadata interfering with strict signature verification.
The temporary app folder path is recorded in `.build/app-build-folder.txt`.

To replace the installed local app, finish active work, quit it, then use:

```sh
./scripts/update-app.sh
```

The updater verifies the built bundle, stages beside the installed app, replaces
only the expected bundle, restores the previous app on failure where possible,
and reopens it. It refuses to interrupt a running app or replace an unrelated app
or symlink. It does not update audio archives or change macOS privacy permissions.
`VOICE_MEMO_INSTALL_DIR` can choose an existing writable install directory;
`VOICE_MEMO_NO_OPEN=1` suppresses reopening for installer checks.

For Xcode development, open `Package.swift`, choose **VoiceMemoArchiver → My Mac**,
and run. Prepare the separate subject runtime first if testing Qwen:

```sh
python3 scripts/prepare-subject-runtime.py
```

An Xcode launch may need Xcode's Full Disk Access; its permission is separate from
Terminal and the installed app. VoiceMemoInventory is no longer an executable
product or scheme. SwiftPM products are defined in [Package.swift](../Package.swift).

## Signing and recipient installation

The build prefers a single available Developer ID Application certificate, then
a single Apple Development certificate. It rejects ambiguous identities and
silent ad hoc fallback. An existing identity can be selected explicitly:

```sh
VOICE_MEMO_SIGNING_IDENTITY="Your existing code signing identity" ./scripts/build-app.sh
```

For an intentional ad hoc test only, both `VOICE_MEMO_ALLOW_ADHOC=1` and
`VOICE_MEMO_SIGNING_IDENTITY=-` can be specified. This is not the regular update
path. No certificate is created and no Keychain trust settings are changed.

The current private-test ZIP is Apple Development certificate-signed with a stable
bundle identifier and hardened runtime. It is not Developer ID notarized. The
script verifies both architecture signatures; actual Apple Silicon execution is
a separate check. Consistent certificate, bundle ID and install location can help
preserve identity across updates, but do not grant or guarantee persistent Full
Disk Access on every recipient's Mac.

Recipients unzip, drag the app into Applications, open/approve it where required,
and grant Full Disk Access themselves. They do not need Xcode, Terminal or a paid
developer membership to run the copy. A notarized release would require an
appropriate Developer ID identity and a separate notarization/stapling workflow.
See the shipped [Read Me First](../distribution/Read%20Me%20First.txt) for the exact
build-20 recipient instructions. The project updater is not an installed
recipient auto-update service.

## Versioning and documentation-only edits

[BuildInfo.plist](../Sources/VoiceMemoArchiver/Resources/BuildInfo.plist) is the
single source for UI, Info.plist and versioned ZIP metadata. Increment Build for
each app/distributable update and change Version as appropriate. Rebuilding
unchanged code does not itself create a new build number. Do not edit compiled
Info.plist files as the version source.

Repository documentation-only edits leave app metadata, the installed app and
existing ZIPs unchanged. This documentation consolidation keeps build 20 and its
recipient Read Me intact. If a later change alters the packaged instructions or
app, update the build/distribution together under [AGENTS.md](../AGENTS.md).
Include a ready-to-use GitHub commit summary with updates; do not create a commit
without the user's request.

## Tests

Run the package tests with Xcode selected:

```sh
swift test --disable-keychain --disable-netrc --disable-sandbox
```

For a restricted environment, direct compiler caches to a writable location:

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/voice-memo-module-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/private/tmp/voice-memo-module-cache \
swift test --disable-keychain --disable-netrc --disable-sandbox
```

Model-dependent tests skip when their public fixtures are not supplied. To
exercise them, point these environment variables at existing public fixtures:

- `VOICE_MEMO_TEST_MODEL`: official pinned Base weights.
- `VOICE_MEMO_TEST_SMALL_MODEL`: official pinned Small weights.
- `VOICE_MEMO_TEST_SUBJECT_MODEL`: pinned Qwen subject weights.
- `VOICE_MEMO_TEST_AUDIO`: public JFK audio fixture used by the inference checks.

The model definitions and expected checksums are in
[ModelStore.swift](../Sources/TranscriptionCore/ModelStore.swift). Do not use personal
Voice Memos files as automated fixtures. The model tests include switching,
checksum rejection, cancellation and synthetic subject inference. Large's
wrong-weight rejection is tested; that is not successful Large inference.

Core tests cover temporary SQLite/WAL reads, source guards, filename conflicts,
copy verification, Memora TXT parsing, recording IDs, completed-result checks,
alternate output folders and interrupted renames. Native UI fixtures cover
nonmodal playback, table alignment, automatic planning, settings persistence and
real mixed-state checkbox interaction. The cross-project TXT-reader test uses a
sibling Memora checkout when available and skips when it is absent; the shipped
app has no Memora runtime dependency.

## Evidence and remaining qualification

| Checkpoint | Recorded evidence |
|---|---|
| Build 19 | 81 regression tests passed with public/fabricated fixtures; later seven focused checks and 18 affected core/settings checks passed. |
| Build 20 | Nine focused UI/settings/layout/name checks and one alternate-destination rename check passed. Action-state rendering was visually inspected. |
| Build 20 packaging | Intel/Apple Silicon slices, extracted ZIP signatures, version/build metadata and bundled recipient instructions were verified. |
| This documentation edit | Local links and whitespace checks only; no app/runtime changes or new inference benchmark. |

Remaining device/user qualification includes Apple Silicon execution/backend and
speed, Large quality/performance, real recording/subject usefulness, diverse
Apple schemas/filesystems and Full Disk Access persistence across actual recipient
updates. Successful compilation, an available API, or a requested backend does
not replace successful device execution. Historical fixture measurements are in
[the archived development record](archive/Development_History_through_Build_20.md).
