---
title: Command-line video tools
---

<section class="features" aria-labelledby="features">
  <h2 id="features">What's in the kit</h2>
  <div class="tools">
    <div><code>pull · ingest</code><h3>Bring in footage</h3><p>Download a Loom share or use a local file. Save metadata and audio beside a link to your original.</p></div>
    <div><code>transcribe · review</code><h3>Find the good parts</h3><p>Transcribe locally with Whisper. Gemini can review your video and transcript to suggest time ranges in JSON.</p></div>
    <div><code>clip · reframe</code><h3>Cut for each screen</h3><p>Cut a manual range or every suggestion. Center-crop clips to vertical 9:16 and square 1:1.</p></div>
    <div><code>caption · thumbnail</code><h3>Add the finishing touches</h3><p>Export SRT subtitles or burn them in with libass. Extract stills and optionally ask Gemini to pick one.</p></div>
    <div><code>batch · dashboard</code><h3>Review a folder</h3><p>Run stages across a batch, skip completed work and check reviews and clips in a read-only local dashboard.</p></div>
    <div><code>backup · publish</code><h3>Back up and hand off</h3><p>Copy originals with rclone. Send a prepared bundle to Flayr as drafts or check it first with <code>--dry-run</code>.</p></div>
  </div>
</section>

<section class="flow" aria-labelledby="pipeline">
  <h2 id="pipeline">How it works</h2>
  <ol>
    <li><code>raws/</code>Original recording</li>
    <li><code>work/demo/</code>Audio and review</li>
    <li><code>clips/demo/</code>Exports and crops</li>
    <li><code>ready/demo/</code>Bundle you assemble</li>
  </ol>
  <p>Each command reads and writes plain files. Set paths in the environment, <code>.videorc</code> or <code>video.toml</code>. Environment variables take priority. Use <code>VIDEO_FORCE=1</code> to repeat a completed stage.</p>
</section>

<section id="quickstart" aria-labelledby="start">
  <div>
    <div class="label kicker">Quickstart</div>
    <h2 id="start">Make your first cut</h2>
    <p>Start with Bash, Git, Python 3 and FFmpeg (including ffprobe). This example generates four seconds of test video with silent audio and cuts the first three.</p>
    <p>Everything here runs locally without a key. Open <code>clips/demo/first-light.mp4</code> to see the result.</p>
  </div>
  <div class="terminal">
    <div class="split"><span class="mono">bash</span><button hidden>Copy commands</button></div>
    <pre><code>git clone https://github.com/mdostal/video-utils.git
cd video-utils
export VIDEO_WORK="$PWD"
ffmpeg -f lavfi -i testsrc2=s=640x360:r=24 \
  -f lavfi -i anullsrc -t 4 -c:v libx264 \
  -c:a aac sample.mp4
bin/video ingest sample.mp4 demo
bin/video clip sample.mp4 demo 0 3 first-light
bin/video dashboard</code></pre>
    <span role="status"></span>
  </div>
</section>

Open [the local dashboard](http://127.0.0.1:8420/) while the command runs. Press **Ctrl+C** to stop it.
For a canned review, run `VIDEO_JUDGE_PROVIDER=mock bin/video review sample.mp4 demo`.
The default Gemini provider sends the video to Google and requires `GEMINI_API_KEY`. See the [pipeline reference](ARCHITECTURE.md) for optional tools and [roadmap](ROADMAP.md) for verification limits.
