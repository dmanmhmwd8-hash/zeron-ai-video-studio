# ZERON AI Video Studio - Status

## Phase 9: Scene Detection & Shorts (UI)

### Tested
- phase9_scenes_ui_test.dart: 2 tests pass (scenes screen renders run button, shorts screen renders export button and slider)
- phase9_cancel_test.dart: 1 test pass (cancel sets cancelled state and cleanup removes partial files)
- flutter analyze: clean

### Not Tested
- Real FFmpeg scene detection on actual video files
- Real shorts export with 9:16 crop
- MediaPipe/SAM tracking (deferred to Phase 11)
- CI build on windows-desktop and main

### Tracker Limits (Fallback Frame-Difference Centroid)
- Does NOT handle: fast motion (centroid jumps between frames), multiple people (single centroid), cuts inside a shot (abrupt centroid jump)
- Does handle: slow single-subject motion, static subjects, simple panning

### Entry Point
- Route: /projects/:id/scenes (AppRoutes.scenesFor)
- Button: editor AppBar IconButton key 'editorOpenScenes'

### CI Status
- windows-desktop: run 52959163888 (failed - install deps)
- main: run 52959164002 (failed - analyze)
