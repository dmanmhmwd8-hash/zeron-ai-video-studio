# ZERON AI Video Studio - STATUS

## Phase 9: Scene Detection & Shorts (UI)

### Tested
- phase9_scenes_ui_test.dart: 2 tests pass (scenes screen renders run button; shorts screen renders export button and slider)
- phase9_cancel_test.dart: 1 test pass (cancel sets cancelled state and cleanup removes partial files)
- flutter analyze: clean (0 issues)
- flutter test (full suite, Linux): 440 passed, 5 skipped
- CI Windows desktop build: green on both branches (portable + installer artifacts)

### Not Tested
- Real FFmpeg scene detection on actual video files
- Real shorts export with 9:16 crop
- MediaPipe/SAM tracking (deferred to Phase 11)

### Tracker Limits (Fallback Frame-Difference Centroid)
- Does NOT handle: fast motion (centroid jumps between frames), multiple people (single centroid), cuts inside a shot (abrupt centroid jump)
- Does handle: slow single-subject motion, static subjects, simple panning

### Entry Point
- Route: /projects/:id/scenes (AppRoutes.scenesFor)
- Button: editor AppBar IconButton key 'editorOpenScenes'

### CI Results
- main: run 52985781595 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/52985781595 ; commit 0462ee1cdb5826478838c4e8ed56ccdd53e1852c
  - portable zeron-windows-portable: 146421996 bytes
  - installer zeron-windows-installer: 97492026 bytes
- windows-desktop: run 52985799329 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/52985799329 ; commit 232d1913247ee2397d806e5af927736f082b2eeb
  - portable zeron-windows-portable: 146422089 bytes
  - installer zeron-windows-installer: 97473997 bytes
