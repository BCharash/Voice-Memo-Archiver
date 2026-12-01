# Audio naming and retained subject proposals

Decision record: 1 December 2026. Revision 1.

This shared design is retained in the Voice Memo Archiver and Memora repositories.
It records the agreed direction, verified current behavior, proposed architecture,
and implementation boundaries. It does not implement a file format, rename
operation, native transcript producer, migration, or background batch analysis.
Changes to this shared record should be synchronized between both copies.

## Purpose and decisions

Two naming pathways must coexist:

1. Name audio during initial archiving, optionally transcribing it at the same
   time. Accept the output names before finalizing dependent transcript metadata.
2. Rename audio later, after transcripts and search data already reference it,
   through a coordinated, recoverable operation.

Subject analysis should remain useful even if the user does not apply its names
immediately. Retain generated proposals as reviewable data, associated with stable
recording identity and the exact transcript/input revision used. A filename is a
changeable label and locator, not recording identity. An unused proposal is not
necessarily rejected. Generating, accepting and applying a name are distinct acts.

Memora remains the editing, document-combination and search application. Archiver
can prepare audio, optional transcripts and subject proposals, while remaining
independent and preserving Apple's source library. This record does not authorize
replacing Memora's search model, adding vectors, rewriting audio tags, or deploying
code in either project.

## Current behavior checked against source

| Area | Current behavior | Future work in this record |
|---|---|---|
| Archiver | v0.8.0, Build 17: Base/Small transcription, Qwen subject proposals for one sentence, two sentences, first 30 seconds and full text; explicit filename approval; plain TXT saving | Durable proposals and coordinated archive/transcript finalization |
| Archiver persistence | Filename drafts persist locally. Current transcript/proposals are otherwise an in-memory lab cache. Audio exports add no automatic JSON sidecar. Plain TXT export is not a Memora identity-bearing transcript writer. | Optional portable proposal storage and a qualified Memora-compatible transcript producer |
| Memora audio identity | Embedded ID takes precedence. Supported ID-less files use the exact reproducible prefix method described below. | Preserve this contract; do not generate replacement IDs for renames |
| Memora playback | Shared-folder lookup already resolves Recording ID before basename; actual-file checks and ambiguity handling remain. Manual/unshared paths still use filename/path hints. | Maintain identity-first lookup across supported locations and repair changed locators |
| Memora metadata | Selected TXT headers/text are authoritative. Audio/transcript catalogues are rebuildable IndexedDB observations. | Refresh affected records after deliberate header/name changes |
| Memora Search | MiniLM embeddings and `search-embeddings.json` remain active. Current semantic source/hash keys include `recordingFilename`. | Decouple semantic validity from display names through an explicit compatible migration |

Memora's application build observed during this documentation pass is
`2026-11-26.9`; this is not a new release or device qualification. Historical
statements about required `memora-audio-source.json` or
`memora-transcript-archive.json` inventories are superseded: both inventory
sidecars are retired, while `search-embeddings.json` has a separate active role.
The optional proposal document discussed here must not revive those dependencies.

Current owners checked: Archiver `Sources/TranscriptionCore/SubjectEngine.swift`,
`TranscriptInputs.swift`, `ModelStore.swift` and the filename lab; Memora
`js/reproducibleRecordingIdentity.js`, `recordingIdentity.js`,
`sharedFolderSelection.js`, `audioFolderCache.js`, `transcriptMetadata.js`,
`transcriptCatalogue.js`, `transcriptCacheIdentity.js`, `combine.js`, `semantic.js`
and `searchUI.js`. Source remains authoritative if these implementations change.

## Recording identity: retain the existing contract

The user's recollection of filename plus the first 30 seconds describes an earlier
understanding, not the current algorithm. `memora-recording-prefix-v1` hashes a
fixed method/size frame followed by the first **min(file size, 256000) raw file
bytes**. This is 250 KiB, not decoded audio of a fixed duration. Filename, path and
modification time are excluded. Its digest is represented as the contracted UUID
and accompanying fingerprint evidence. Embedded IDs remain preferred, and fallback
is allowed only after supported container inspection establishes their absence.

A byte-preserving filesystem rename or relocation reproduces the identity. Tag
rewriting, re-encoding, changed size or changed prefix may not. Same-size files
with identical sampled prefixes can share an ID despite differing later bytes.
Do not treat this sample as a full-file integrity hash or silently alter the
algorithm, serialization, version or existing IDs. Preserve duplicate/ambiguous
candidate safeguards and legacy-ID policies.

Archiver's Apple database UUID is internal tracking evidence; it must not blindly
replace the identity established from exported bytes if embedded metadata differs
or is absent. Any native Memora-compatible writer must follow Memora's existing
identity contract, not introduce its own fallback variant or retag source audio.

Keep these concepts separate:

| Concept | Role |
|---|---|
| Recording ID + identity method/evidence | Stable recording association under the existing contract |
| Archive UUID | Transcript collection identity; not a folder-cache ID |
| File location | Authorized source scope, relative path, current display filename |
| Audio revision/integrity evidence | Optional full-file digest from verified copying, plus current observations; not a replacement Recording ID |
| Transcript revision | Body-content hash, variant and recognition provenance |
| Proposal identity | Individual generated result, input scope and analysis provenance |

## Pathway A: archive before dependent transcripts exist

Proposed sequence:

1. Inspect source identity read-only. Determine requested purpose and destination
   scopes; check for existing outputs/dependent transcripts before treating the
   operation as an initial archive.
2. Optionally transcribe and perform subject identification. Keep results
   provisional until the user accepts output names or explicitly defers naming.
   If durable recovery is desired, make that storage policy explicit.
3. Present audio filename, transcript filename if applicable, and subject proposals.
   Preserve Dream/Interview or another recognized category. Keep recording date
   distinct from subject; render a date at most once under the chosen naming
   policy. Preserve Memora's date/model/operation conventions where applicable.
4. Check name collisions without overwriting existing files. Accept an audio name
   independently from accepting a generated proposal; users may edit or retain
   their original name. Avoid duplicate equivalent date representations.
5. Save and byte-verify the audio under the accepted name, using Archiver's
   existing temporary/no-overwrite protections. Leave Apple's original untouched.
6. Finalize and save transcript metadata only after the actual audio name/location
   is established. Use the accepted name in its first-line audio label and
   `Audio Relative Path`, preserve the Recording ID and correct method evidence,
   and use the destination collection's Archive UUID and actual audio-folder hint.
   Do not falsely represent a provisional text file as a committed transcript.
7. Verify saved transcript/body/identity and record which outputs completed.
   Persist optional proposals according to the user's retention choice. Publish
   refreshed caches only after observing the committed files.

Audio and transcript saving is not one atomic filesystem transaction. A successful
audio copy followed by a failed TXT write must retain recoverable transcription
work and report the incomplete step. Retry must revalidate destination files and
must not overwrite an unrelated file. Naming acceptance does not prove that the
physical rename/save completed; execution state is separate from review state.

### Two processing purposes

- **Archive with full transcript:** one full transcription can feed all four input
  scopes and the saved transcript. It must not be repeated merely to generate
  another title.
- **Name-only analysis:** the user may later choose one/two meaningful sentences as
  sufficient context. Progressive recognition and reliable sentence-boundary
  stopping are future work. Track actual coverage and any overlap recognition;
  never label partial text as a full transcript or claim an unprocessed full-text
  proposal. Existing Build 17 still transcribes the entire recording.

Sentence boundaries are estimates, not pre-known audio durations. A date/category
introduction should not consume the meaningful-sentence count. Compare sentence
and timed scopes before selecting a default; short scopes may miss a later subject.

## Pathway B: rename audio with existing dependents

Memora is the natural owner of coordinated rename for its existing linked
transcripts. Archiver can supply a proposed name. A rename performed by another
app must be reconciled explicitly, not assumed to update every dependent record.

1. Resolve the recording within granted source scope by ID and verify the actual
   file. Enumerate linked transcript variants in accessible selected folders,
   including model variants, translations and edited versions. Report coverage;
   a browser cannot discover every copy on the filesystem or another device.
2. Preview old/new audio names, affected TXT headers, collisions, inaccessible
   dependents and any optional TXT-file renames. Pause conflicting inference,
   edits or refresh operations for the affected scope.
3. Stage a recoverable operation record containing identity, old/new locations,
   observed file revisions, planned changes and step completion. Do not equate
   this journal with authoritative recording identity.
4. Perform a byte-preserving rename where supported. If the transport needs
   copy-and-remove, create without overwrite and verify the complete copy before
   removing the old file. A temporary duplicate Recording ID must not trigger
   silent deduplication or an ordinary inventory publication midway through work.
5. Update all accessible dependent TXT audio-name/path fields without rewriting
   bodies, Recording IDs, Archive UUIDs, recording dates, model or operation data.
   An audio basename rename alone does not change `Original Audio Folder`.
6. Reopen current file snapshots; refresh audio/transcript catalogue entries,
   in-memory playback references and search metadata/index records. Use existing
   revision checks and source locks so another tab's newer edits are not replaced.
7. Verify completion and retain recovery state until all intended steps finish.
   If interruption makes rollback unsafe, preserve the files and report an
   incomplete operation with a concrete resume path.

TXT filenames can stay unchanged initially; their internal audio references need
updating. Renaming TXT files too is a separate reviewed action involving their own
cache keys, version preferences and references. Browser capabilities differ:
permissioned directory handles may support writes that file-input snapshots do
not. Manual/share-based platforms need a guided reconciliation flow; access to a
transcript folder does not grant access to an unselected audio parent.

Shared-folder ID-first playback may already recover a renamed audio file after
inventory refresh. That does not rewrite stale TXT header labels, manual filename
hints or semantic cache keys, so it is not a complete rename operation.

## Retain Qwen results for later use

Qwen currently produces structured text: **subject**, a verbatim supporting
**quote**, and an **uncertain** flag. These are not search embeddings, stored
attention/KV state or audio-signal vectors. The downloaded model weights are
separate from each recording's generated results. Saving results avoids rerunning
subject inference simply because the user postponed applying a name.

Proposed portable storage: an **optional archive-level proposal document**, with
`memora-subject-proposals.json` as a working filename, keyed by Recording ID and
containing distinct analysis runs/proposals. The format is not implemented or
finalized. A browser cache can accelerate use but must not be its only durable
copy if the results should travel with an archive.

This is purposeful user analysis, not a debug receipt, mandatory audio inventory,
permission grant, ID authority or replacement for TXT metadata. Missing/deleting
it must not prevent audio inventory, transcript reading, playback or Search.
Do not store proposals in `search-embeddings.json` merely because both use models.
No embedding-model change or vector generation is requested by this design.

### Logical information to retain

| Group | Proposed data |
|---|---|
| Association | Recording ID, method/evidence reference, appropriate collection/archive scope; historical filename only as an observation |
| Revision | Transcript body-content hash, exact analyzed-input hash and hash/normalization versions; optional verified audio revision digest |
| Transcription | Base/Small or other recognizer, weights/config identity, language, full/partial coverage and actual processed ranges |
| Subject inference | Qwen model/weights revision, quantization, runtime/config, prompt version/hash, input-selector version and creation time |
| Input scope | First meaningful sentence, first two meaningful sentences, first 30 seconds or full transcript; timing/selection provenance |
| Raw result | Original subject, supporting quote, uncertainty, quote-verification result and relevant failure state |
| User review | Not reviewed, accepted, dismissed, or edited-and-accepted; retain edited/accepted text separately, with timestamps/history |
| Application | Intended name, actual applied name, related save/rename operation and completion state |

Several proposals may share the same title; keep their separate input scopes and
provenance rather than collapsing them. Multiple Base/Small runs or later Qwen
versions must not overwrite earlier evidence silently. Retain the original model
answer when the user edits its title. A matching quote proves that quoted wording
exists, not that the proposed subject interpretation is correct.

**Not used today is not dismissed.** Persist eligible unreviewed results when the
user chooses Keep suggestions for later. Merely producing or retaining a proposal
must not rename anything. A later review can accept/edit/apply it through Pathway
B. Review acceptance and actual filesystem application remain separately visible.

If transcript content changes, retain earlier proposals with a stale/source-revision
label and offer regeneration. A pure rename does not invalidate subject analysis
when recording/audio revision, transcript text and input selection are unchanged.
Model/prompt changes create new analysis runs; whether to regenerate is a policy
choice, not silent replacement of an accepted name. Retention and deletion controls
should be explicit. There is no need to store every prompt, raw log, tensor or
intermediate chunk note by default.

## Search and cache migration boundaries

The current stable Recording ID is already filename-independent. The remaining
filename sensitivity is in locators, visible TXT metadata and some cache keys.
Current Memora `semantic.js` includes `recordingFilename` in semantic source keys
and transcript hashes. `transcriptCacheIdentity.js` also includes the TXT filename
in its variant key. Changing these existing formats without migration would break
reuse or mix unrelated records.

Target separation:

- Recording/variant identity establishes association.
- Text content, representation type, embedding model and configuration establish
  whether existing vectors are valid.
- Filename/path/display metadata establishes presentation and current location.
- Subject proposal validity follows its own input hash and analysis provenance.

A deliberate rename should refresh location/display data without needing new
vectors for unchanged text. Initially, it is acceptable to refresh/reindex only
affected transcripts using current rules. Reusing/rekeying existing embeddings
requires a validated migration that preserves source scope, variant distinctions,
legacy compatibility and duplicate safeguards. Do not reset the whole library,
change existing prefix IDs or mix embedding spaces to implement naming.

## Proposed delivery checkpoints and acceptance

1. **Representation contract:** agree schema/version, optional storage location,
   input-hash rules, identity association, retention and review semantics. Test
   round-trip persistence without requiring proposals for ordinary archive use.
2. **Retention-only experiment:** save/reopen all four proposals without renaming.
   Verify not-reviewed versus dismissed, edited acceptance, Base/Small provenance,
   stale-source detection, duplicate-copy ambiguity and optional-file absence.
3. **Initial archive/transcript finalization:** use disposable files; accept names
   before dependent metadata is committed. Verify Memora reads native-produced
   identity-bearing TXT correctly. Plain TXT export alone is not that proof.
4. **Existing-file rename:** test a supported desktop transport first, including
   multiple transcript variants, collisions, stale revisions and interruptions
   after every write. Qualify manual/mobile reconciliation separately.
5. **Cache/hash improvements:** migrate filename-sensitive derived keys only after
   tests establish correct scope/identity/content reuse and preserved Search.
6. **Optional quick naming:** measure first/two-sentence stopping independently of
   full transcription; record coverage and boundary behavior before integration.

No application change, schema bump, data migration, model download, automatic
proposal persistence or rename is authorized merely by this documentation record.
The user requested documentation in both projects; implementation needs a later
explicit instruction. Current source/runtime qualification remains as recorded in
each project's existing handoff and release notes.
