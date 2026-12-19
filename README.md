# OAFLIX Analyst iOS

Native SwiftUI first implementation of OAFLIX Analyst, built with iOS 16+ and XcodeGen. Run `bash scripts/generate-project.sh` and open the generated project. CI runs simulator tests and packages an unsigned simulator app.

Features: original OAFLIX launcher asset and launch intro; secure existing account sign-in and live creator/super-admin Studio membership verification; import local MP4/MOV/M4V or download an authorized Studio submission to an app-private temporary workspace; actual local video validation and playback; one active job; scene-change frame sampling; offline-only Apple speech recognition with timed subtitle drafts where device/language supports it; manual subtitle and metadata editing; local SRT/VTT/JSON and MP4-clip export; explicit Share/Save to Files; cancellable jobs and restricted workspace cleanup. No source video is removed, no paid AI or cloud fallbacks, and no automatic publishing.

Not yet equivalent to Android's full model pipeline. Sampled visual changes are heuristic, not semantic AI; no Whisper model manager, content-warning classifiers, story generation, vertical reframing, automatic trailer assembly or direct accepted-output Studio upload in this build. Speech requires supported on-device recognizer and permission; physical-device performance and playback need verification. Save accepted outputs before clearing the workspace.

No production database, Storage policy, Edge Function, Android or website changes. The Appetize workflow needs the repository Actions secret `APPETIZE_API_TOKEN` configured directly in GitHub. Never include a server secret in source.
