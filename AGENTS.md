# Voice Memo Archiver workflow

- For every update to the app or its distributable, increment `Build` in
  `Sources/VoiceMemoArchiver/Resources/BuildInfo.plist`. Update `Version` as
  appropriate. This file is the single source for UI and packaging metadata.
- Include the version/build and a ready-to-use GitHub commit title and summary
  in the final response for each code update. Do not create commits unless asked.
- Keep recipient installation guidance in `distribution/Read Me First.txt`
  consistent with the packaged app and permission/signing behavior.
