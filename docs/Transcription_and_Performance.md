# Transcription and performance

Current VMA behavior: **v0.10.1 · Build 20**, source checked 1 December 2026.
This document records configurations and evidence, not a claim that one engine
is universally fastest. For operation, see the [User Guide](User_Guide.md).

## Engines and models

VMA uses the pinned **whisper.cpp 1.8.2** XCFramework for speech recognition and
an independent **llama.cpp b8180** helper for Qwen subject identification.
Both are local runtimes. Qwen identifies proposed recording subjects; it does
not replace Whisper and does not produce search embeddings in this app.

| Model shown in VMA | Optional download, approximately | New TXT model label |
|---|---:|---|
| Base | 148 MB | `base` |
| Small | 488 MB | `small` |
| Large | 3.1 GB | `large` |
| Qwen subject model | 1.12 GB | Separate filename-suggestion step, not a Whisper label |

Large's underlying artifact is the official `ggml-large-v3.bin`, 3,095,033,483 bytes,
SHA-256 `64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2`,
pinned at repository revision `5359861c739e955e79d9a303bcbc70fb988958b1`.
The artifact's technical filename does not change the user-facing `large` naming
convention. No compatibility mapping from the previous transcript label is added.

Download sizes are not measurements of resident RAM or speed. Weights can remain
on disk together; only one Whisper context is resident in the shared engine.
Models are checksum-verified before loading. A request for Large must not silently
use Base/Small weights. The subject helper loads/exits per pass, releasing its
process memory afterward. No account or API key is required for public downloads.

The runtime and exact sizes/hashes are defined in
[Package.swift](../Package.swift),
[ModelStore.swift](../Sources/TranscriptionCore/ModelStore.swift) and
[prepare-subject-runtime.py](../scripts/prepare-subject-runtime.py).

## Hardware and processing policy

| Area | VMA build 20 |
|---|---|
| Intel | Explicit CPU path; the pinned framework failed earlier Intel GPU qualification. |
| Apple Silicon | CPU or Metal selection; initialization may report Metal, CPU fallback, or an unconfirmed requested backend. Actual device qualification is still needed. |
| CPU threads | User-selectable, bounded by active logical processors; starting value is up to four. More is not guaranteed faster. |
| Flash attention | Disabled in this build. |
| Word timing | Token timestamps enabled, including for subject inputs based on the opening 30 seconds. |
| Recognition | Greedy sampling, no translation, explicit English/Portuguese/auto language selection. |
| Long production audio | Up to 15-minute windows with two-second overlap and exact word-overlap removal. |
| Filename Lab | Full recording pass, currently limited to 30 minutes. |
| Qwen | Optional subject inference after each completed TXT save; separate from recognition time. |

Core ML/Neural Engine acceleration, MLX, Parakeet, NVIDIA and an alternate Intel
GPU backend are not implemented in the current production path. This is a scope
statement, not evidence that these other approaches would be faster or better.

Sources: [WhisperEngine.swift](../Sources/TranscriptionCore/WhisperEngine.swift),
[SavedArchive.swift](../Sources/ArchiveCore/SavedArchive.swift) and
[ArchiveWorkspace.swift](../Sources/VoiceMemoArchiver/ArchiveWorkspace.swift).

## Why Memora Large can be faster on the same Mac

The user reported that VMA Large was much slower than Memora Large on the same
Intel MacBook. A read-only comparison confirmed the following configuration
differences; no matched benchmark has isolated their individual effects.

| Aspect | VMA | Memora desktop configuration inspected |
|---|---|---|
| Runtime | Native whisper.cpp | Transformers.js 4.0.0 desktop worker |
| Backend | CPU explicitly selected on Intel | Requests WebGPU |
| Large representation | 3.1 GB GGML artifact | ONNX repository with requested fp16 encoder and q4 decoder |
| Work being observed | Can include checksum/model load, decoding, recognition, disk save and optional Qwen | Worker reports its recognition call separately from model load |
| Segmentation | Production windows up to 15 minutes | 30-second chunks with five-second stride |

Memora sources checked: `js/whisper-desktop-worker.js` and
`js/whisperConfigurations.js` at checkout commit `e353417` on 1 December 2026;
these two files had no local modifications at inspection. This is a source
snapshot, not a live check of a particular browser session's operator placement.

**Inference:** GPU acceleration and the different precision/representation are
plausible major contributors to the reported difference. Additional timing work,
loading and Qwen can also affect an end-to-end comparison. Requesting WebGPU is
not by itself a measurement proving which device executed every operator. The
app being native does not guarantee faster recognition than a GPU-backed browser.
Build 20 changes accessibility/naming, not the backend or model weights, and
therefore makes no transcription-speed improvement claim.

## A useful matched comparison

Use a public or deliberately shareable recording; avoid circulating private audio
or transcripts merely to report timing.

1. Use the same audio file and spoken-language setting in both apps. Record the
   exact app/browser builds, Mac model, model artifact/precision and backend report.
2. In VMA, temporarily disable subject suggestions so Qwen is outside the measured
   transcription comparison. Record the existing setting to restore afterward.
3. Keep CPU-thread settings and other significant workloads stable.
4. Measure a cold run separately from a second run with weights already resident.
   Do not compare one app's loading-inclusive total to another's recognition-only time.
5. Record preparation, model/check/load and recognition separately where exposed.
   VMA's lab provides detailed timings; the production status is not a full profiler.
6. Repeat warm runs rather than relying on one observation. Record audio duration
   and real-time factor: recognition seconds divided by audio seconds.
7. Listen/read for omissions and transcription errors as well as timing. Different
   precisions and runtimes do not establish equal output quality automatically.
8. Treat results as device/configuration evidence, not a universal model ranking.

This describes a proposed measurement procedure; it has not been executed as a
matched VMA-versus-Memora benchmark. Existing public Base/Small test timings in the
[development history](archive/Development_History_through_Build_20.md) are narrow
functionality observations, not a Large performance comparison. The user's Large
runtime report is distinct from the agent's fixture qualification: the agent did
not download/run the full Large weights for the build-19/20 automated checks.
