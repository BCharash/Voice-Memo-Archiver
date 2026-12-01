# Voice Memo Archiver documentation

Current guides describe **v0.10.1 · Build 20**, checked against source on
1 December 2026. Documentation edits alone do not increment the app build or
replace its ZIP. Release metadata is maintained in
[BuildInfo.plist](../Sources/VoiceMemoArchiver/Resources/BuildInfo.plist).

## Current guides

| Document | Purpose |
|---|---|
| [Project README](../README.md) | Quick start, current workflow and update commands. |
| [User Guide](User_Guide.md) | Selection, export, settings, naming, playback and recovery. |
| [Transcription and Performance](Transcription_and_Performance.md) | Native engine, model labels, Memora comparison and measurement boundaries. |
| [Building and Validation](Building_and_Validation.md) | Build/sign/share workflow, tests and known qualification limits. |
| [Read Me First](../distribution/Read%20Me%20First.txt) | Recipient instructions included in the build-20 ZIP. |

## Historical and shared design records

| Document | How to read it |
|---|---|
| [Development history through build 20](archive/Development_History_through_Build_20.md) | Preserves the former long README, release notes and earlier measurements. UI labels and instructions may be superseded. |
| [Original Voice Memos investigation](Voice_Memos_Archiver.md) | Historical 27 November schema/file investigation and implementation plan. Its plan-only status is not the current app status. |
| [Audio naming and retained subject proposals](Audio_Naming_and_Retained_Subject_Proposals.md) | Shared VMA/Memora decision record from the build-17 checkpoint. Some batch/TXT/rename work was implemented afterward; portable proposal persistence, embedding storage and broader Memora migrations remain proposals. |

The shared design record is preserved unchanged here so it stays synchronized
with its Memora copy. Use the current guides for VMA's implementation status.
Nothing in these documentation changes modifies Memora's application or search
indexes. Future plans are not implemented features or an authorization to deploy.
