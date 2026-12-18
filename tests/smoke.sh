#!/usr/bin/env bash
# End-to-end smoke test against a synthetic (never committed) sample clip.
# Covers: ingest.sh, review.py (via VIDEO_JUDGE_PROVIDER=mock, no real API
# call), caption.sh, clip.sh, reframe.sh, thumbnail.py (extraction always,
# mock-provider picking, and graceful degradation with no key), batch.sh,
# dashboard.py (index/slug/media routes + path-traversal guard), backup.sh
# (real rclone copy if rclone is installed, else its graceful-degradation
# path), transcribe.sh's missing-binary path, flayr-publish.py (against
# tests/mock_flayr.py — no real Flayr call), and resumability
# (VIDEO_FORCE=1) for each.
# NOT covered: review.py's/thumbnail.py's real Gemini calls (need a paid
# GEMINI_API_KEY) and transcribe.sh's real-transcription happy path (needs a
# real whisper binary).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HERE/../bin"

TMP="$(mktemp -d)"
DASH_PID=""
MOCK_PID=""
cleanup() {
  [ -n "$DASH_PID" ] && kill "$DASH_PID" 2>/dev/null || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

export VIDEO_WORK="$TMP"
unset VIDEO_FORCE VIDEO_CONFIG 2>/dev/null || true

pass() { echo "[smoke] PASS: $1"; }
fail() { echo "[smoke] FAIL: $1"; exit 1; }
assert_file() { [ -f "$1" ] || fail "expected file missing: $1 ($2)"; }
assert_no_file() { [ ! -f "$1" ] || fail "expected file absent, found: $1 ($2)"; }
mtime() { stat -f%m "$1" 2>/dev/null || stat -c%Y "$1"; }

SAMPLE="$TMP/sample.mp4"
ffmpeg -y -f lavfi -i color=c=gray:s=640x360:d=1 -f lavfi -i anullsrc=r=16000:cl=mono \
  -t 1 -shortest "$SAMPLE" -loglevel error

# --- ingest.sh ---
"$BIN/ingest.sh" "$SAMPLE" demo >/dev/null
assert_file "$TMP/work/demo/source.mp4" "ingest"
assert_file "$TMP/work/demo/meta.json" "ingest"
assert_file "$TMP/work/demo/audio.wav" "ingest"
pass "ingest.sh produced expected files"

# resumability: ingest.sh
m1=$(mtime "$TMP/work/demo/audio.wav"); sleep 1.1
out="$("$BIN/ingest.sh" "$SAMPLE" demo)"
echo "$out" | grep -qi "skip" || fail "ingest.sh did not report a skip on re-run"
m2=$(mtime "$TMP/work/demo/audio.wav")
[ "$m1" = "$m2" ] || fail "ingest.sh re-ran despite existing output"
sleep 1.1
VIDEO_FORCE=1 "$BIN/ingest.sh" "$SAMPLE" demo >/dev/null
m3=$(mtime "$TMP/work/demo/audio.wav")
[ "$m3" != "$m2" ] || fail "VIDEO_FORCE=1 did not force a redo (ingest.sh)"
pass "ingest.sh resumability (skip + VIDEO_FORCE=1)"

# --- transcribe.sh: missing-binary graceful path (no whisper assumed in CI) ---
if command -v whisper-cli >/dev/null 2>&1 || command -v main >/dev/null 2>&1 || command -v whisper >/dev/null 2>&1; then
  echo "[smoke] SKIP: transcribe.sh missing-binary check (a whisper binary IS on PATH here)"
else
  rc=0; "$BIN/transcribe.sh" demo >/dev/null || rc=$?
  [ "$rc" -eq 0 ] || fail "transcribe.sh should exit 0 with no whisper binary, got $rc"
  assert_no_file "$TMP/work/demo/transcript.vtt" "transcribe.sh missing-binary"
  pass "transcribe.sh missing-binary path exits 0, writes nothing"
fi

# --- review.py: mock provider (no real Gemini call, no key needed) ---
VIDEO_JUDGE_PROVIDER=mock "$BIN/review.py" "$SAMPLE" demo >/dev/null
assert_file "$TMP/work/demo/review.md" "review.py mock"
assert_file "$TMP/work/demo/clips.json" "review.py mock"
pass "review.py (mock provider) produced review.md and clips.json"

out="$(VIDEO_JUDGE_PROVIDER=mock "$BIN/review.py" "$SAMPLE" demo)"
echo "$out" | grep -qi "skip" || fail "review.py did not report a skip on re-run"
pass "review.py resumability (skip on re-run)"

rc=0; VIDEO_JUDGE_PROVIDER=bogus-provider "$BIN/review.py" "$SAMPLE" demo >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 0 ] || fail "review.py should still skip (exit 0) for an unknown provider once already reviewed"
pass "review.py skip runs before provider resolution (bogus provider name doesn't matter)"

# --- caption.sh: no transcript -> expected failure ---
rc=0; "$BIN/caption.sh" demo >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "caption.sh should fail without a transcript"
pass "caption.sh fails as expected with no transcript.vtt"

# Inject a minimal fixture transcript (independent of a real whisper binary)
# so caption.sh's srt-generation and resumability paths are still covered.
cat > "$TMP/work/demo/transcript.vtt" <<'EOF'
WEBVTT

1
00:00:00.000 --> 00:00:01.000
Smoke test cue.
EOF

"$BIN/caption.sh" demo >/dev/null
assert_file "$TMP/work/demo/transcript.srt" "caption.sh srt"
pass "caption.sh generated transcript.srt from a fixture transcript"

m1=$(mtime "$TMP/work/demo/transcript.srt"); sleep 1.1
out="$("$BIN/caption.sh" demo)"
echo "$out" | grep -qi "skip" || fail "caption.sh did not report a skip on re-run"
m2=$(mtime "$TMP/work/demo/transcript.srt")
[ "$m1" = "$m2" ] || fail "caption.sh re-ran despite existing transcript.srt"
sleep 1.1
VIDEO_FORCE=1 "$BIN/caption.sh" demo >/dev/null
m3=$(mtime "$TMP/work/demo/transcript.srt")
[ "$m3" != "$m2" ] || fail "VIDEO_FORCE=1 did not force a redo (caption.sh srt)"
pass "caption.sh resumability (skip + VIDEO_FORCE=1)"

# --- clip.sh: manual-range mode + resumability ---
"$BIN/clip.sh" "$SAMPLE" demo 0 1 testclip >/dev/null 2>&1
assert_file "$TMP/clips/demo/testclip.mp4" "clip.sh manual-range"
pass "clip.sh manual-range wrote testclip.mp4"

m1=$(mtime "$TMP/clips/demo/testclip.mp4"); sleep 1.1
out="$("$BIN/clip.sh" "$SAMPLE" demo 0 1 testclip 2>&1)"
echo "$out" | grep -qi "skip" || fail "clip.sh did not report a skip on re-run"
m2=$(mtime "$TMP/clips/demo/testclip.mp4")
[ "$m1" = "$m2" ] || fail "clip.sh re-ran despite existing output"
sleep 1.1
VIDEO_FORCE=1 "$BIN/clip.sh" "$SAMPLE" demo 0 1 testclip >/dev/null 2>&1
m3=$(mtime "$TMP/clips/demo/testclip.mp4")
[ "$m3" != "$m2" ] || fail "VIDEO_FORCE=1 did not force a redo (clip.sh)"
pass "clip.sh resumability (skip + VIDEO_FORCE=1)"

# --- reframe.sh: both aspects + resumability ---
"$BIN/reframe.sh" demo >/dev/null
assert_file "$TMP/clips/demo/testclip.9x16.mp4" "reframe.sh"
assert_file "$TMP/clips/demo/testclip.1x1.mp4" "reframe.sh"
pass "reframe.sh wrote both 9x16 and 1x1 crops"

m1=$(mtime "$TMP/clips/demo/testclip.9x16.mp4"); sleep 1.1
out="$("$BIN/reframe.sh" demo)"
echo "$out" | grep -qi "skip" || fail "reframe.sh did not report a skip on re-run"
m2=$(mtime "$TMP/clips/demo/testclip.9x16.mp4")
[ "$m1" = "$m2" ] || fail "reframe.sh re-ran despite existing output"
sleep 1.1
VIDEO_FORCE=1 "$BIN/reframe.sh" demo >/dev/null
m3=$(mtime "$TMP/clips/demo/testclip.9x16.mp4")
[ "$m3" != "$m2" ] || fail "VIDEO_FORCE=1 did not force a redo (reframe.sh)"
pass "reframe.sh resumability (skip + VIDEO_FORCE=1)"

# --- thumbnail.py: extraction (always) + picking (mock provider, no real API) ---
VIDEO_THUMBNAIL_COUNT=3 VIDEO_JUDGE_PROVIDER=mock "$BIN/thumbnail.py" "$SAMPLE" demo >/dev/null
n=$(ls "$TMP/work/demo/thumbnails"/frame-*.jpg 2>/dev/null | wc -l | tr -d ' ')
[ "$n" = "3" ] || fail "expected 3 thumbnail frames, got $n"
assert_file "$TMP/work/demo/thumbnail.jpg" "thumbnail.py mock pick"
pass "thumbnail.py extracted 3 frames and mock-picked one"

m1=$(mtime "$TMP/work/demo/thumbnails/frame-01.jpg"); sleep 1.1
out="$(VIDEO_THUMBNAIL_COUNT=3 VIDEO_JUDGE_PROVIDER=mock "$BIN/thumbnail.py" "$SAMPLE" demo)"
echo "$out" | grep -qi "skip" || fail "thumbnail.py did not report a skip on re-run"
m2=$(mtime "$TMP/work/demo/thumbnails/frame-01.jpg")
[ "$m1" = "$m2" ] || fail "thumbnail.py re-extracted despite existing frames"
pass "thumbnail.py resumability (extraction + pick both skip on re-run)"

rc=0
env -u GEMINI_API_KEY -u GEMINI_SECRET_NAME VIDEO_JUDGE_PROVIDER=gemini VIDEO_FORCE=1 \
  "$BIN/thumbnail.py" "$SAMPLE" demo >/dev/null || rc=$?
[ "$rc" -eq 0 ] || fail "thumbnail.py should exit 0 even when picking fails (no Gemini key)"
pass "thumbnail.py degrades gracefully when picking fails (no key, still exit 0)"

# --- batch.sh: unattended folder pass (mock provider, no real API) ---
BATCH_RAWS="$TMP/batch-raws"
mkdir -p "$BATCH_RAWS"
ffmpeg -y -f lavfi -i color=c=white:s=320x240:d=1 -f lavfi -i anullsrc=r=16000:cl=mono \
  -t 1 -shortest "$BATCH_RAWS/batch-a.mp4" -loglevel error

rc=0; "$BIN/batch.sh" /no/such/dir >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "batch.sh should exit non-zero for a nonexistent directory"
pass "batch.sh fails on a nonexistent directory"

mkdir -p "$TMP/empty-raws"
out="$(VIDEO_JUDGE_PROVIDER=mock "$BIN/batch.sh" "$TMP/empty-raws")"
echo "$out" | grep -qi "no video files found" || fail "batch.sh did not report an empty folder correctly"
pass "batch.sh handles an empty folder (notice, exit 0)"

out="$(VIDEO_JUDGE_PROVIDER=mock "$BIN/batch.sh" "$BATCH_RAWS" 2>&1)"
echo "$out" | grep -q "1 ok, 0 failed, 1 total" || fail "batch.sh summary line was wrong on first run: $(echo "$out" | tail -1)"
assert_file "$TMP/clips/batch-a/01-mock-clip.9x16.mp4" "batch.sh full pipeline"
pass "batch.sh ran the full pipeline unattended for one raw (mock provider)"

out="$(VIDEO_JUDGE_PROVIDER=mock "$BIN/batch.sh" "$BATCH_RAWS" 2>&1)"
echo "$out" | grep -qi "skip" || fail "batch.sh re-run did not show resumability skips"
echo "$out" | grep -q "1 ok, 0 failed, 1 total" || fail "batch.sh summary line was wrong on re-run"
pass "batch.sh re-run is resumable (skips completed stages)"

# --- dashboard.py: index/slug/media routes + path-traversal guard ---
DASH_PORT="${SMOKE_DASH_PORT:-18999}"
"$BIN/dashboard.py" "$DASH_PORT" >/dev/null 2>&1 &
DASH_PID=$!
for _ in $(seq 1 30); do
  curl -s -o /dev/null "http://127.0.0.1:$DASH_PORT/" && break
  sleep 0.2
done

code=$(curl -s -o "$TMP/dash-index.html" -w "%{http_code}" "http://127.0.0.1:$DASH_PORT/")
[ "$code" = "200" ] || fail "dashboard index returned $code"
grep -q "demo" "$TMP/dash-index.html" || fail "dashboard index did not list the demo slug"
rm -f "$TMP/dash-index.html"
pass "dashboard.py index lists the demo slug"

code=$(curl -s -o "$TMP/dash-slug.html" -w "%{http_code}" "http://127.0.0.1:$DASH_PORT/slug/demo")
[ "$code" = "200" ] || fail "dashboard slug view returned $code"
grep -qi "review" "$TMP/dash-slug.html" || fail "dashboard slug view missing review content"
rm -f "$TMP/dash-slug.html"
pass "dashboard.py slug view renders review + clips"

code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$DASH_PORT/slug/does-not-exist")
[ "$code" = "404" ] || fail "dashboard unknown slug should be 404, got $code"
pass "dashboard.py 404s an unknown slug"

code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$DASH_PORT/media/work/demo/thumbnail.jpg")
[ "$code" = "200" ] || fail "dashboard media route returned $code"
pass "dashboard.py serves a real media file"

code=$(curl -s -o "$TMP/dash-trav.out" -w "%{http_code}" "http://127.0.0.1:$DASH_PORT/media/work/demo/../../../../../../etc/passwd")
grep -q "root:" "$TMP/dash-trav.out" && fail "dashboard path-traversal guard leaked /etc/passwd"
[ "$code" = "404" ] || fail "dashboard path-traversal request should 404, got $code"
rm -f "$TMP/dash-trav.out"
pass "dashboard.py blocks a path-traversal request"

url="http://127.0.0.1:$DASH_PORT"
code=$(curl -s -r 0-15 -o "$TMP/range" -w "%{http_code}" "$url/media/work/demo/thumbnail.jpg")
[ "$code" = "206" ] && [ "$(wc -c < "$TMP/range")" -eq 16 ] || fail "dashboard range request"
code=$(curl -s -o /dev/null -w "%{http_code}" "$url/assets/tokens.css")
[ "$code" = "200" ] || fail "dashboard styles unavailable"
mkdir -p "$TMP/work/cut #1"
printf '%s' '<script>alert(1)</script>' > "$TMP/work/cut #1/review.md"
echo 'null' > "$TMP/work/cut #1/clips.json"
curl -fsS "$url/slug/cut%20%231" > "$TMP/review.html"
grep -q '&lt;script&gt;' "$TMP/review.html" || fail "dashboard review must be plain text"
grep -q 'Check clips.json' "$TMP/review.html" || fail "dashboard malformed suggestions"
code=$(curl --path-as-is -s -o /dev/null -w "%{http_code}" "$url/slug/../work/demo")
[ "$code" = "404" ] || fail "dashboard should reject nested slugs"
pass "dashboard serves byte ranges, styles and safe review text"

kill "$DASH_PID" 2>/dev/null || true
wait "$DASH_PID" 2>/dev/null || true
DASH_PID=""

# --- backup.sh: rclone-based, optional, graceful ---
BACKUP_RAWS="$TMP/backup-raws"
mkdir -p "$BACKUP_RAWS"
echo "fake raw" > "$BACKUP_RAWS/vid1.mp4"

rc=0; "$BIN/backup.sh" /no/such/raws-dir >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "backup.sh should exit non-zero for a nonexistent directory"
pass "backup.sh fails on a nonexistent directory"

out="$(env -u VIDEO_BACKUP_REMOTE "$BIN/backup.sh" "$BACKUP_RAWS")"
echo "$out" | grep -qi "VIDEO_BACKUP_REMOTE" || fail "backup.sh did not report the unset remote clearly"
pass "backup.sh is a no-op (exit 0) when VIDEO_BACKUP_REMOTE is unset"

if command -v rclone >/dev/null 2>&1; then
  BACKUP_DEST="$TMP/backup-dest"
  mkdir -p "$BACKUP_DEST"
  VIDEO_BACKUP_REMOTE="$BACKUP_DEST" "$BIN/backup.sh" "$BACKUP_RAWS" >/dev/null
  assert_file "$BACKUP_DEST/vid1.mp4" "backup.sh rclone copy"
  pass "backup.sh copied raws to a local-path pseudo-remote via rclone"
else
  out="$(VIDEO_BACKUP_REMOTE="$TMP/backup-dest" "$BIN/backup.sh" "$BACKUP_RAWS")"
  echo "$out" | grep -qi "rclone" || fail "backup.sh did not report missing rclone clearly"
  pass "backup.sh degrades gracefully when rclone is not installed"
fi

# --- flayr-publish.py: against a local mock of the Flayr v2 API ---
READY="$TMP/ready/pub-demo"
mkdir -p "$READY"
cp "$SAMPLE" "$READY/01-hook.mp4"
cp "$SAMPLE" "$READY/02-payoff.mp4"
cp "$SAMPLE" "$READY/03-extra.mp4"  # 3rd upload hits the mock's one-off 429
echo "Shared caption for the bundle" > "$READY/caption.md"
echo "Hook-specific caption" > "$READY/01-hook.md"

out="$("$BIN/flayr-publish.py" "$READY" --brand "Dostal Tech" --platforms linkedin --dry-run)"
echo "$out" | grep -q "send: 01-hook.mp4" || fail "flayr-publish.py --dry-run did not list the clips"
pass "flayr-publish.py --dry-run lists the bundle without network"

rc=0; env -u FLAYR_API_KEY "$BIN/flayr-publish.py" "$READY" >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "flayr-publish.py should fail without FLAYR_API_KEY"
pass "flayr-publish.py refuses to run without FLAYR_API_KEY"

MOCK_PORT=${SMOKE_MOCK_PORT:-$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')}
MOCK_LOG="$TMP/mock-flayr.jsonl"
python3 "$HERE/mock_flayr.py" "$MOCK_PORT" "$MOCK_LOG" & MOCK_PID=$!
for _ in $(seq 1 50); do curl -s "http://127.0.0.1:$MOCK_PORT/" >/dev/null 2>&1 && break; sleep 0.1; done
export FLAYR_API_URL="http://127.0.0.1:$MOCK_PORT" FLAYR_API_KEY="flayr_sk_test"

out="$("$BIN/flayr-publish.py" "$READY" --brand "dostal tech" --platforms linkedin,youtube)"
echo "$out" | grep -q "rate-limited" || fail "flayr-publish.py did not wait out the mock 429"
assert_file "$READY/flayr.json" "flayr-publish receipt"
[ "$(wc -l < "$MOCK_LOG" | tr -d ' ')" = "3" ] || fail "flayr-publish.py should create one draft per clip"
python3 - "$MOCK_LOG" <<'PY' || fail "flayr-publish.py sent the wrong draft payload"
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
hook = next(r for r in rows if r["text"] == "Hook-specific caption")
other = next(r for r in rows if r["text"] == "Shared caption for the bundle")
assert hook["brandId"] == "cp_tech" and other["brandId"] == "cp_tech"
assert hook["platforms"] == ["linkedin", "youtube"]
assert hook["videoStorageId"].startswith("st_") and hook["sourceLabel"] == "video-pipeline: pub-demo"
PY
pass "flayr-publish.py uploads each clip and files a draft in the named brand (waiting out a 429)"

out="$("$BIN/flayr-publish.py" "$READY" --brand "Dostal Tech")"
echo "$out" | grep -qi "skip" || fail "flayr-publish.py did not skip already-sent clips"
[ "$(wc -l < "$MOCK_LOG" | tr -d ' ')" = "3" ] || fail "flayr-publish.py re-sent clips on re-run"
pass "flayr-publish.py is resumable (skips clips recorded in flayr.json)"

rc=0; VIDEO_FORCE=1 "$BIN/flayr-publish.py" "$READY" --brand "Nope Brand" >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "flayr-publish.py should fail for an unknown brand"
pass "flayr-publish.py fails clearly for an unknown brand"

kill "$MOCK_PID" 2>/dev/null || true
wait "$MOCK_PID" 2>/dev/null || true
MOCK_PID=""
unset FLAYR_API_URL FLAYR_API_KEY

echo "[smoke] ALL PASS"
