#!/usr/bin/env python3
"""Local-only web dashboard: browse work/<slug>/ reviews + clips/<slug>/ files.

Usage: dashboard.py [port]

Config (env):
  VIDEO_WORK             root holding work/ and clips/. Default: current dir.
  VIDEO_DASHBOARD_PORT   port to listen on if not given positionally. Default: 8420.

Read-only. Binds to 127.0.0.1 only — a local dev convenience tool, not a
deployed service, no authentication. stdlib http.server only, no new
dependency; review.md is shown as escaped plain text (not rendered Markdown)
as a deliberate v1 simplification.
"""
import json
import os
import re
import shlex
import sys
import zlib
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, unquote, urlparse

WORK = Path(os.environ.get("VIDEO_WORK", os.getcwd()))
WORK_DIR = WORK / "work"
CLIPS_DIR = WORK / "clips"
ASSETS = Path(__file__).resolve().parents[1] / "docs/assets"
STATIC = {"tokens.css", "base.css", "dashboard.css", "dashboard.js", "mark.svg", "bricolage.woff2"}
TYPES = {
    ".mp4": "video/mp4", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
    ".srt": "text/plain", ".vtt": "text/vtt", ".woff2": "font/woff2",
    ".css": "text/css", ".svg": "image/svg+xml", ".js": "text/javascript",
}


def page(title, body):
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(title)} · video-utils</title>
<link rel="icon" href="/assets/mark.svg">
<link rel="stylesheet" href="/assets/tokens.css">
<link rel="stylesheet" href="/assets/base.css">
<link rel="stylesheet" href="/assets/dashboard.css">
<script defer src="/assets/dashboard.js"></script>
</head><body><a class="skip" href="#main">Skip to content</a>
<header class="mast"><div class="wrap">
<a class="brand" href="/"><img src="/assets/mark.svg" alt="">video-utils</a>
<span class="label muted">Local · Read only</span>
</div></header><main id="main" class="wrap">{body}</main></body></html>"""


FRAME = (
    '<svg viewBox="0 0 48 32" width="44" height="30" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2">'
    '<rect x="3" y="3" width="42" height="26" rx="4"/><path d="M20 11l9 5-9 5z" fill="currentColor" stroke="none"/></svg>'
)


def transition_name(slug):
    return f"rec-{zlib.crc32(slug.encode()):08x}"


def command_block(text, note):
    """A copyable terminal command with one sentence saying what it does."""
    return (f'<p>{note}</p><div class="cmd"><code>{escape(text)}</code>'
            f'<button type="button" data-copy aria-label="Copy command">Copy</button></div>')


def safe_join(base, rel):
    try:
        root = base.resolve()
        target = (root / rel).resolve()
        return target if root in target.parents else None
    except (OSError, RuntimeError, ValueError):
        return None


def files_for(slug):
    directory = safe_join(CLIPS_DIR, slug)
    if not directory or not directory.is_dir():
        return []
    return sorted(p.name for p in directory.iterdir() if p.is_file() and not p.is_symlink())


def thumbnail(folder):
    image = folder / "thumbnail.jpg"
    if image.is_file() and not image.is_symlink():
        return f"/media/work/{quote(folder.name)}/thumbnail.jpg"
    return ""


STATES = {
    "ready": "Clips ready",
    "reviewed": "Review ready",
    "awaiting": "Awaiting review",
}


def state_of(folder, count):
    return "ready" if count else "reviewed" if (folder / "review.md").is_file() else "awaiting"


def render_index():
    folders = sorted(p for p in WORK_DIR.iterdir() if p.is_dir() and not p.is_symlink()) if WORK_DIR.is_dir() else []
    rows, ready, reviewed = [], 0, 0
    for i, folder in enumerate(folders):
        name = escape(folder.name)
        src = thumbnail(folder)
        style = f' style="view-transition-name:{transition_name(folder.name)}"'
        visual = (f'<span class="thumb"{style}><img src="{src}" alt="" loading="lazy"></span>' if src else
                  f'<span class="thumb placeholder" role="img" aria-label="No thumbnail yet"{style}>{FRAME}</span>')
        count = sum(f.lower().endswith(".mp4") for f in files_for(folder.name))
        state = state_of(folder, count)
        ready += state == "ready"
        reviewed += state != "awaiting"
        rows.append(f"""<li style="--i:{i}"><a href="/slug/{quote(folder.name)}">{visual}
            <span><span class="display">{name}</span><small>{count} clip{'s' if count != 1 else ''}</small></span>
            <span class="status {state}">{STATES[state]}</span>
            <span class="arrow" aria-hidden="true">→</span></a></li>""")
    body = f"""<div class="split"><h1>Recordings</h1>
        <span class="mono muted">{len(rows)} total · {reviewed} reviewed · {ready} with clips</span></div>
        <p class="lede">Review suggestions and play the clips you have cut. This page only reads your
        VIDEO_WORK folder; run <code>bin/video</code> in a terminal to change anything.</p>"""
    if rows:
        body += '<ul class="recordings">' + ''.join(rows) + '</ul>'
    else:
        body += '<div class="empty"><h2>Bring in a recording</h2>' + command_block(
            "bin/video ingest recording.mp4 demo",
            "Use the same VIDEO_WORK folder as this dashboard, then refresh. Ingest copies the audio and metadata into work/.",
        ) + '</div>'
    return page("Recordings", body)


def read_text(path):
    if path.is_symlink() or not path.is_file():
        return ""
    return path.read_text(encoding="utf-8", errors="replace").strip()


def suggestions(folder):
    source = read_text(folder / "clips.json")
    if not source:
        return ""
    try:
        clips = json.loads(source)
        if not isinstance(clips, list) or any(
            not isinstance(c, dict) or "start" not in c or "end" not in c for c in clips
        ):
            raise ValueError
    except ValueError:
        return '<p class="empty">Check clips.json. Each suggestion needs a start and end time.</p>'
    if not clips:
        return "<p>No suggestions yet. Cut a range manually with <code>bin/video clip</code>.</p>"
    rows = []
    for clip in clips:
        label, start, end, why = (escape(str(clip.get(k, ""))) for k in ("label", "start", "end", "why"))
        rows.append(f"""<div class="suggestion"><div class="split"><strong>{label or "Untitled"}</strong>
            <span class="mono">{start} – {end}</span></div><p>{why}</p></div>""")
    return '<h2>Suggested clips</h2>' + "".join(rows)


def render_slug(slug):
    folder = WORK_DIR / slug
    if not slug or slug in (".", "..") or "/" in slug or folder.is_symlink() or not folder.is_dir():
        return None
    files = files_for(slug)
    thumb = thumbnail(folder)
    poster = f' poster="{thumb}"' if thumb else ""
    videos = [n for n in files if n.lower().endswith(".mp4")]
    name_style = f' style="view-transition-name:{transition_name(slug)}"'
    media = []
    for name in files:
        url = f"/media/clips/{quote(slug)}/{quote(name)}"
        if name.lower().endswith(".mp4"):
            media.append(f'<video controls playsinline preload="auto"{poster} src="{url}" aria-label="{escape(name)}"></video>')
        media.append(f'<a class="file" href="{url}">{escape(name)} ↗</a>')
    if not videos:
        # Keep the two-column layout identical for every recording.
        frame = (f'<img src="{thumb}" alt="Thumbnail for {escape(slug)}">' if thumb else
                 f'<div class="blank" role="img" aria-label="No preview yet">{FRAME}<span>No clip yet</span></div>')
        media.insert(0, f'<div class="stage"{name_style}>{frame}</div>')
    else:
        media[0] = f'<div class="stage"{name_style}>{media[0]}</div>'
    review = read_text(folder / "review.md")
    notes = f'<h2>Review</h2><div class="review">{escape(review)}</div>' if review else ""
    notes += suggestions(folder)
    if not notes:
        command = shlex.join(["bin/video", "review", f"work/{slug}/source.mp4", slug])
        notes = ('<div class="empty"><h2>Awaiting review</h2>' + command_block(
            f"VIDEO_JUDGE_PROVIDER=mock {command}",
            "Run this from your work root. The mock provider writes a fixed sample review, so nothing leaves your machine.",
        ) + '</div>')
    elif not videos:
        command = shlex.join(["bin/video", "clip", f"work/{slug}/source.mp4", slug])
        notes += '<div class="empty">' + command_block(
            command, "Cut the suggested ranges into clips, then refresh to play them here.") + '</div>'
    back = '<a class="back" href="/"><span aria-hidden="true">←</span> Recordings</a>'
    return page(slug, f'{back}<h1>{escape(slug)}</h1><div class="workspace"><div>{"".join(media)}</div><div>{notes}</div></div>')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        path = unquote(urlparse(self.path).path)
        if path == "/":
            return self._html(render_index())
        if path.startswith("/slug/") and "\x00" not in path:
            html = render_slug(path[len("/slug/"):])
            if html:
                return self._html(html)
        if path.startswith("/assets/") and path[8:] in STATIC:
            return self._media(ASSETS, path[8:])
        for prefix, base in (("/media/work/", WORK_DIR), ("/media/clips/", CLIPS_DIR)):
            if path.startswith(prefix):
                return self._media(base, path[len(prefix):])
        self._missing()

    def _missing(self):
        self._html(page("Not found", '<a class="back" href="/"><span aria-hidden="true">←</span> Recordings</a><h1>File not found</h1><p>Check the recording name or return to the list.</p>'), 404)

    def _html(self, html, status=200):
        body = html.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _media(self, base, rel):
        target = safe_join(base, rel)
        if not target or not target.is_file():
            return self._missing()
        with target.open("rb") as stream:
            size = os.fstat(stream.fileno()).st_size
            start, end = 0, size - 1
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if match:
                start = int(match[1])
                if match[2]:
                    end = min(end, int(match[2]))
                if start > end:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.end_headers()
                    return
                stream.seek(start)
            self.send_response(206 if match else 200)
            if match:
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Type", TYPES.get(target.suffix.lower(), "application/octet-stream"))
            remaining = end - start + 1
            self.send_header("Content-Length", str(remaining))
            self.end_headers()
            try:
                while remaining:
                    chunk = stream.read(min(remaining, 65536))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
            except (BrokenPipeError, ConnectionResetError):
                pass  # A seek or page change cancelled playback.


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else int(os.environ.get("VIDEO_DASHBOARD_PORT", "8420"))
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"[dashboard] serving http://127.0.0.1:{port}/  (Ctrl+C to stop)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
