# Live update benchmarks

`tools/live_update.py` appends one line per step to `<run>.log` here (local time with offset):
wake → board read → text ready → TTS requested → TTS returned → (TTS downloaded) → mixed → push done → visible on GitHub (api) → visible on GitHub (raw), then a totals block.
The helper's PC-side timing (`LIVE CLIP FIRST SEEN … publish->seen`, `LIVE CLIP PLAYING`) is in `helper\logs\autopilot-*.log` on Jeff's PC.
