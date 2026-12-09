"""Website content deploy proxy for Hermes (stdlib only).

Hermes POSTs a zip to http://127.0.0.1:$PORT/deploy/<site>; this proxy checks it and forwards
it to that site's website content webhook. Sites: $SITES (JSON {name: public URL}); webhook URL
of each (the URL is the credential) in $CREDENTIALS_DIRECTORY/site-<name>, never visible to
Hermes. Only those webhooks are
reachable, with no ?folder= override, so Hermes can replace those sites' content and nothing
else (no auth, compose, other stacks).

Checks before anything leaves evo: size cap, valid zip (CRC), no absolute/../symlink entries,
file count + uncompressed size caps, index.html at the root. Each attempt counts towards the
write rate limit (rate_guard). With APPROVALS_SOCKET + SITE_APPROVE=1 every deploy is a Discord
prompt (Allow once / Deny) showing size, sha256 and the file list; the proxy uploads the exact
bytes it showed. Hermes polls GET /approvals/<id>.
"""
import collections
import hashlib
import http.server
import io
import json
import os
import re
import stat
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

APPROVE = os.environ.get("SITE_APPROVE") == "1"
APPROVALS = None
if os.environ.get("APPROVALS_SOCKET"):
    from approvals_client import Approvals, ApprovalError
    APPROVALS = Approvals(os.environ["APPROVALS_SOCKET"], "site-deploy-proxy")

from rate_guard import Paused, RateGuard  # noqa: E402  (hermes-approvals/ on PYTHONPATH)

GUARD = RateGuard("site-deploy-proxy", APPROVALS)

PORT = int(os.environ.get("SITE_DEPLOY_PORT", "9125"))
MAX_BYTES = int(os.environ.get("SITE_MAX_BYTES", str(25 << 20)))
MAX_UNCOMPRESSED = int(os.environ.get("SITE_MAX_UNCOMPRESSED", str(200 << 20)))
MAX_FILES = int(os.environ.get("SITE_MAX_FILES", "5000"))
MAX_PENDING = 3
TIMEOUT = 660
CRED = os.environ.get("CREDENTIALS_DIRECTORY", "")

LOCK = threading.Lock()
PENDING = set()  # sha256 of zips waiting for approval
HISTORY = collections.deque(maxlen=10)


class Refuse(Exception):
    def __init__(self, code, msg, extra=None):
        super().__init__(msg)
        self.code, self.msg, self.extra = code, msg, extra or {}


def cred(name):
    with open(os.path.join(CRED, name)) as f:
        return f.read().strip()


def webhook_url(site):
    url = cred(f"site-{site}")
    p = urllib.parse.urlsplit(url)
    if p.scheme != "https" or not p.netloc or p.query:
        sys.exit(f"site-deploy-proxy: webhook URL of {site} must be https without a query")
    return url


def check_zip(data):
    """Validate the archive; return (summary fields, file list)."""
    try:
        zf = zipfile.ZipFile(io.BytesIO(data))
    except zipfile.BadZipFile as e:
        raise Refuse(400, f"not a valid zip: {e}")
    with zf:
        infos = zf.infolist()
        files = [i for i in infos if not i.is_dir()]
        if not files:
            raise Refuse(400, "zip is empty")
        if len(infos) > MAX_FILES:
            raise Refuse(400, f"too many entries ({len(infos)} > {MAX_FILES})")
        total = sum(i.file_size for i in infos)
        if total > MAX_UNCOMPRESSED:
            raise Refuse(400, f"uncompressed size {total} > {MAX_UNCOMPRESSED} bytes")
        for i in infos:
            n = i.filename
            if n.startswith("/") or "\\" in n or re.match(r"^[A-Za-z]:", n) \
                    or ".." in n.split("/") or "\0" in n:
                raise Refuse(400, f"bad path in zip: {n!r}")
            if stat.S_ISLNK(i.external_attr >> 16):
                raise Refuse(400, f"symlinks are not allowed: {n!r}")
        if "index.html" not in {i.filename for i in files}:
            raise Refuse(400, "index.html must be at the zip root (zip the folder's contents, "
                              "not the folder: `cd dist && zip -qr ../site.zip .`)")
        try:
            bad = zf.testzip()
        except Exception as e:
            raise Refuse(400, f"zip is corrupt: {e}")
        if bad:
            raise Refuse(400, f"zip is corrupt (CRC) at {bad!r}")
        names = sorted(i.filename for i in files)
    exts = collections.Counter((os.path.splitext(n)[1].lower() or "(none)") for n in names)
    return {
        "bytes": len(data), "uncompressed": total, "files": len(names),
        "sha256": hashlib.sha256(data).hexdigest(),
        "types": ", ".join(f"{e} {c}" for e, c in exts.most_common(12)),
    }, names


def upload(site, data):
    """POST the zip to the webhook; return the (sanitised) JSON result or raise."""
    headers = {"Content-Type": "application/zip", "User-Agent": "site-deploy-proxy"}
    req = urllib.request.Request(WEBHOOKS[site], data=data, method="POST", headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            status, raw = r.status, r.read(1 << 16)
    except urllib.error.HTTPError as e:
        status, raw = e.code, e.read(1 << 16)
    except (urllib.error.URLError, OSError) as e:
        raise Refuse(502, f"upstream unreachable: {e}")
    try:
        body = json.loads(raw)
    except ValueError:
        body = {"error": "non-JSON upstream response withheld (login page or proxy error?)"}
    if not isinstance(body, dict):
        body = {"error": "unexpected upstream response"}
    return status, body


def deploy(site, data, summary):
    status, body = upload(site, data)
    ok = 200 <= status < 300 and body.get("ok") is True
    HISTORY.appendleft({"time": time.strftime("%Y-%m-%d %H:%M:%S"), "site": site, "sha256": summary["sha256"],
                        "files": summary["files"], "ok": ok, "status": status, "result": body})
    print(f"[site-deploy-proxy] deploy {site} {summary['sha256'][:12]} -> {status} {json.dumps(body)}", flush=True)
    return ok, status, body


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        print(f"[site-deploy-proxy] {format % args}", flush=True)

    def _send_json(self, code, data):
        raw = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(raw)

    def _handle(self, fn):
        try:
            fn()
        except Refuse as e:
            self._send_json(e.code, {"ok": False, "error": e.msg, **e.extra})
        except Exception as e:
            self._send_json(500, {"ok": False, "error": f"proxy error: {e!r}"})

    def _get(self):
        path = self.path.partition("?")[0]
        if m := re.match(r"^/approvals/([0-9a-f]+)$", path):
            st = APPROVALS.get(m[1]) if APPROVALS else None
            if st is None:
                raise Refuse(404, "unknown approval")
            return self._send_json(200, st)
        if path in ("/sites", "/sites/"):
            return self._send_json(200, [{"name": k, "url": v} for k, v in SITES.items()])
        if path in ("/", "/status"):
            return self._send_json(200, {
                "sites": [{"name": k, "url": v} for k, v in SITES.items()],
                "approval_required": APPROVE, "max_bytes": MAX_BYTES,
                "max_uncompressed": MAX_UNCOMPRESSED, "max_files": MAX_FILES,
                "recent": list(HISTORY)})
        raise Refuse(404, "not found")

    def _post(self):
        path, _, query = self.path.partition("?")
        m = re.match(r"^/deploy/([a-z0-9][a-z0-9-]*)/?$", path)
        if not m:
            raise Refuse(404, f"use POST /deploy/<site>; sites: {', '.join(SITES)}")
        site = m[1]
        if site not in SITES:
            raise Refuse(404, f"unknown site {site!r}; you may deploy to: {', '.join(SITES)}")
        if query:
            raise Refuse(400, "no query parameters allowed (the site's folder is fixed)")
        ctype = (self.headers.get("Content-Type") or "").split(";")[0].strip().lower()
        if ctype not in ("application/zip", "application/x-zip-compressed", "application/octet-stream"):
            raise Refuse(415, "send the zip as the raw body: -H 'Content-Type: application/zip' --data-binary @site.zip")
        try:
            length = int(self.headers.get("Content-Length") or "")
        except ValueError:
            raise Refuse(411, "Content-Length required")
        if length > MAX_BYTES:
            raise Refuse(413, f"zip larger than {MAX_BYTES} bytes")
        data = self.rfile.read(length)
        note = (self.headers.get("X-Deploy-Note") or "").strip()[:300]
        summary, names = check_zip(data)
        try:
            GUARD.check("write", f"deploy {site} {summary['files']} files {summary['sha256'][:12]}")
        except Paused as e:
            raise Refuse(429, str(e))
        if not (APPROVE and APPROVALS):
            ok, status, body = deploy(site, data, summary)
            return self._send_json(status if ok else (status if status >= 400 else 502),
                                   {**body, "sha256": summary["sha256"]})
        sha = summary["sha256"]
        key = f"{site} {sha}"
        with LOCK:
            if key not in PENDING and len(PENDING) >= MAX_PENDING:
                raise Refuse(429, f"{MAX_PENDING} deploys already wait for approval; wait for Simon")
            PENDING.add(key)

        def run():
            try:
                ok, status, body = deploy(site, data, summary)
            finally:
                with LOCK:
                    PENDING.discard(key)
            if not ok:
                raise RuntimeError(f"HTTP {status}: {body.get('error') or body}")
            return f"deployed {body.get('files')} files to {site} ({body.get('folder')})"

        shown = "\n".join(names[:40]) + (f"\n… +{len(names) - 40} more" if len(names) > 40 else "")
        fields = [["Site", f"{site} ({SITES[site]})"],
                  ["Size", f"{summary['bytes']} B zip, {summary['uncompressed']} B unpacked"],
                  ["Files", f"{summary['files']} ({summary['types']})"],
                  ["sha256", sha]]
        if note:
            fields.append(["Hermes' note (untrusted)", note])
        try:
            approval = APPROVALS.request(f"deploy {key}", f"deploy website: {site}", fields, shown, run)
        except ApprovalError as e:
            with LOCK:
                PENDING.discard(key)
            raise Refuse(503, str(e))
        # The client deduplicates identical pending zips; an expired/denied one frees its slot.
        threading.Thread(target=self._release_later, args=(approval["id"], key), daemon=True).start()
        self._send_json(202, {"ok": False, "sha256": sha, "approval": approval,
                              "message": "Asked Simon for approval on Discord; if he allows it the proxy "
                                         "uploads exactly this zip. Don't resend it; check "
                                         f"GET /approvals/{approval['id']}."})

    @staticmethod
    def _release_later(pid, key):
        while (APPROVALS.get(pid) or {}).get("status") == "pending":
            time.sleep(30)
        with LOCK:
            PENDING.discard(key)

    def do_GET(self):
        self._handle(self._get)

    def do_HEAD(self):
        self._handle(self._get)

    def do_POST(self):
        self._handle(self._post)

    def _refuse(self):
        self._send_json(405, {"ok": False, "error": "only POST /deploy/<site>, GET /sites, GET /status, GET /approvals/<id>"})

    do_PUT = do_PATCH = do_DELETE = _refuse


SITES = json.loads(os.environ.get("SITES") or "{}")
WEBHOOKS = {}


def main():
    if not SITES:
        sys.exit("site-deploy-proxy: no sites configured, refusing to start")
    for site in SITES:
        WEBHOOKS[site] = webhook_url(site)
    if APPROVE and not APPROVALS:
        sys.exit("site-deploy-proxy: SITE_APPROVE=1 but no APPROVALS_SOCKET, refusing to start")
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"site-deploy-proxy listening on 127.0.0.1:{PORT}, sites {', '.join(SITES)}, approval {'on' if APPROVE else 'off'}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
