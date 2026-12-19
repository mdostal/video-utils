# video-utils

Turn a recording into short, captioned clips with composable command-line tools.

[Documentation and interactive preview](https://mdostal.github.io/video-utils/) · [More tools](https://tools.mdostal.com/) · [MIT](LICENSE)

![Local review of a synthetic mountain sunrise with a suggested time range and playable clip](docs/assets/dashboard.png)

## Install

On macOS or Linux, install Git, Bash, Python 3 and FFmpeg with ffprobe.
Run the scripts directly from the checkout.

```bash
git clone https://github.com/mdostal/video-utils.git
cd video-utils
bin/video --help
```

## Quickstart

Make a four-second test recording and cut the first three seconds. The mock review is a fixed
example. These commands need no keys or network access after installation.

```bash
export VIDEO_WORK="$PWD"
ffmpeg -f lavfi -i testsrc2=s=640x360:r=24 \
  -f lavfi -i anullsrc -t 4 -c:v libx264 \
  -c:a aac sample.mp4
bin/video ingest sample.mp4 demo
VIDEO_JUDGE_PROVIDER=mock bin/video review sample.mp4 demo
bin/video clip sample.mp4 demo 0 3 first-light
bin/video dashboard
```

Open [the dashboard](http://127.0.0.1:8420/) and choose **demo** to play
`clips/demo/first-light.mp4`. Press Ctrl+C to stop the server. Keep real footage outside this
checkout and point `VIDEO_WORK` at your own working folder.

For real suggestions, the default Gemini provider sends the video and any transcript to Google.
Set `GEMINI_API_KEY` and use `VIDEO_FORCE=1 bin/video review sample.mp4 demo` to replace the
mock results. To stay local, skip review and supply time ranges to `clip`.

## What's here

| Tool | Does | Needs |
|---|---|---|
| `bin/video <subcommand> [args...]` | One entrypoint wrapping every stage below (`--help` for usage) | — |
| `bin/loom-pull.sh <url> [name]` | Download a Loom share → `$VIDEO_RAWS` | curl |
| `bin/ingest.sh <video> [slug]` | Register a raw → `work/<slug>/` + metadata + audio | ffmpeg/ffprobe |
| `bin/transcribe.sh <slug>` | Local Whisper transcript → `transcript.vtt`/`.txt` | whisper.cpp (or `VIDEO_WHISPER_BIN`) |
| `bin/review.py <video> [slug]` | **LLM judge** (pluggable provider, Gemini by default) → `review.md` + `clips.json` (uses the transcript if present) | Gemini key (or `VIDEO_JUDGE_PROVIDER=mock` for no-key testing) |
| `bin/clip.sh <video> <slug> [start end name]` | Cut shorts from `clips.json` or a manual range | ffmpeg |
| `bin/caption.sh <slug>` | `.srt` from the transcript; optional burn-in into clips | ffmpeg (+ `libass` for burn-in) |
| `bin/reframe.sh <slug>` | 9:16 and 1:1 center-crop exports of cut clips | ffmpeg/ffprobe |
| `bin/thumbnail.py <video> [slug]` | Candidate frames + optional LLM-picked hook frame | ffmpeg/ffprobe (+ Gemini key for picking) |
| `bin/batch.sh [raws-dir]` | Run the full pipeline unattended over every raw in a folder | (same as the stages it runs) |
| `bin/dashboard.py [port]` | Local web view of `work/`/`clips/` — reviews, clips, thumbnails | — (binds to `127.0.0.1` only) |
| `bin/backup.sh [raws-dir]` | Push raws to a backup target (Drive, S3, ...) | rclone (configured via `rclone config`) |
| `bin/flayr-publish.py <ready-dir> [--brand B] [--platforms a,b] [--dry-run]` | Send each clip in a `ready/<slug>/` bundle to [Flayr](https://flayr.social) as a draft post (video + caption) in the chosen brand | a Flayr API key (`FLAYR_API_KEY`) |

## Config (env)
See `.env.example`. Key ones: `GEMINI_API_KEY` (or `GEMINI_SECRET_NAME`/`_PROJECT` to pull it from
gcloud Secret Manager), `VIDEO_RAWS` (raw archive dir), `VIDEO_WORK` (where `work/` and `clips/` are written).

### Config file (optional)
Every tool also checks a `.videorc` (`KEY=VALUE` lines) or `video.toml` (a flat `[video]` table,
`key = "value"` lines) in the current directory — or `$VIDEO_CONFIG` for an explicit path. **Env
always wins**; the config file only fills in values you haven't exported. Keys are the exact env
var name (e.g. `VIDEO_WHISPER_MODEL`, not a shortened alias). Don't commit your `.videorc`/`video.toml`
to this repo — they're per-consuming-repo config, already `.gitignore`d.

## Reference

- [Architecture](docs/ARCHITECTURE.md) covers file conventions, resumability and optional providers.
- [Roadmap](docs/ROADMAP.md) distinguishes working stages from planned and unverified paths.
- Run `bash tests/smoke.sh` to exercise the pipeline on synthetic footage.
- To preview the site, install `mkdocs` (`pip install mkdocs`) and run `mkdocs serve`. The site and dashboard
  share [design tokens](.pHive/brand/tokens.json). Run `python3 .pHive/brand/build.py` after changing them.

[![smoke](https://github.com/mdostal/video-utils/actions/workflows/smoke.yml/badge.svg)](https://github.com/mdostal/video-utils/actions/workflows/smoke.yml)
