#!/usr/bin/env python3
"""Google Calendar API proxy for Hermes (localhost only, credentials held server-side).

Auth: a Google service account (JSON key from $CREDENTIALS_DIRECTORY/sa.json) with only the
calendar.events scope. It sees exactly the calendars shared with its email; no Drive scope,
so attachment files can never be opened with its token.

Only calendars listed in CALENDARS (JSON {id: name}) are reachable, even if more are shared.

Reads (GET, Google's own paths):
  /calendars                                              configured calendars (synthetic)
  /calendar/v3/calendars/<cal>/events                     list (query passed through)
  /calendar/v3/calendars/<cal>/events/<id>                get
  /calendar/v3/calendars/<cal>/events/<id>/instances      instances of a recurring event
Every JSON response is stripped of all `attachments` keys (fail closed: non-JSON 2xx -> 502).

Writes, never notifying attendees (sendUpdates=none):
  POST   /calendar/v3/calendars/<cal>/events              create -> tagged extendedProperties.private.hermes=1
  PATCH  /calendar/v3/calendars/<cal>/events/<id>         update, only Hermes-tagged events
  DELETE /calendar/v3/calendars/<cal>/events/<id>         delete, only Hermes-tagged events
Body fields are allowlisted (no attachments/attendees/conferenceData/extendedProperties).
Everything else is rejected (403).

With APPROVALS_SOCKET set (hermes-approvals), a PATCH/DELETE on an event Hermes didn't
create asks Simon on Discord (Allow once / Always allow / Deny); if allowed, this proxy runs
exactly that stored request itself ("always" first tags the event as Hermes').
Hermes gets 403 + {"approval": {"id", "status"}} and can poll GET /approvals/<id>.
"""
import http.server
import json
import os
import re
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request

APPROVALS = None
if os.environ.get("APPROVALS_SOCKET"):
    from approvals_client import Approvals, ApprovalError
    APPROVALS = Approvals(os.environ["APPROVALS_SOCKET"], "calendar-proxy")

from rate_guard import Paused, RateGuard  # noqa: E402  (hermes-approvals/ on PYTHONPATH)

GUARD = RateGuard("calendar-proxy", APPROVALS)

UPSTREAM = "https://www.googleapis.com"
SCOPES = ["https://www.googleapis.com/auth/calendar.events"]
PORT = int(os.environ.get("CALENDAR_PROXY_PORT", "9124"))
CALENDARS = json.loads(os.environ.get("CALENDARS") or "{}")
TAG_KEY, TAG_VALUE = "hermes", "1"
TIMEOUT = 30
MAX_BODY = 1 << 20

# Fields Hermes may set on create/update.
EVENT_FIELDS = {
    "summary", "description", "location", "start", "end", "recurrence", "reminders",
    "colorId", "transparency", "visibility",
}
# Query params forwarded on reads (anything else, e.g. supportsAttachments, is dropped).
READ_PARAMS = {
    "timeMin", "timeMax", "q", "singleEvents", "orderBy", "maxResults", "pageToken",
    "showDeleted", "timeZone", "updatedMin", "iCalUID", "originalStart",
    "privateExtendedProperty", "sharedExtendedProperty", "eventTypes", "syncToken",
}
PASS_HEADERS = ("content-type",)

SEG = r"([A-Za-z0-9_.@%+\-]+)"
EVENTS = re.compile(rf"^/calendar/v3/calendars/{SEG}/events$")
EVENT = re.compile(rf"^/calendar/v3/calendars/{SEG}/events/([A-Za-z0-9_]+)$")
INSTANCES = re.compile(rf"^/calendar/v3/calendars/{SEG}/events/([A-Za-z0-9_]+)/instances$")


class Refuse(Exception):
    def __init__(self, code, msg, extra=None):
        super().__init__(msg)
        self.code, self.msg, self.extra = code, msg, extra or {}


class NotOwned(Refuse):
    def __init__(self, event_id, event):
        super().__init__(403, f"event {event_id} was not created by Hermes; only Hermes' own events may be changed")
        self.event = event


_creds = None
_creds_lock = threading.Lock()


def token():
    global _creds
    from google.auth.transport.requests import Request
    from google.oauth2 import service_account

    with _creds_lock:
        if _creds is None:
            cred_dir = os.environ.get("CREDENTIALS_DIRECTORY", "")
            _creds = service_account.Credentials.from_service_account_file(
                os.path.join(cred_dir, "sa.json"), scopes=SCOPES)
        if not _creds.valid:
            try:
                _creds.refresh(Request())
            except Exception as e:
                raise Refuse(502, f"token refresh failed: {e}")
        return _creds.token


def strip_attachments(obj):
    if isinstance(obj, dict):
        return {k: strip_attachments(v) for k, v in obj.items() if k != "attachments"}
    if isinstance(obj, list):
        return [strip_attachments(v) for v in obj]
    return obj


def calendar(raw):
    """URL-decoded calendar id; refuse unless configured."""
    cal = urllib.parse.unquote(raw)
    if cal not in CALENDARS:
        raise Refuse(403, f"calendar {cal!r} not allowed; see GET /calendars")
    return cal


def cal_path(cal, *rest):
    return "/".join(["/calendar/v3/calendars", urllib.parse.quote(cal, safe="@")] + list(rest))


def upstream(method, path, body=None, params=None):
    query = urllib.parse.urlencode(params or [], doseq=True)
    url = UPSTREAM + path + (f"?{query}" if query else "")
    headers = {"Authorization": f"Bearer {token()}", "Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            return r.status, r.headers, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read()
    except (urllib.error.URLError, OSError) as e:
        raise Refuse(502, f"upstream unreachable: {e}")


def hermes_event(cal, event_id):
    status, _, raw = upstream("GET", cal_path(cal, "events", event_id))
    if status != 200:
        raise Refuse(404 if status in (403, 404, 410) else 502, f"event {event_id} not found")
    event = json.loads(raw)
    tag = ((event.get("extendedProperties") or {}).get("private") or {}).get(TAG_KEY)
    if tag != TAG_VALUE:
        raise NotOwned(event_id, event)
    return event


def must(result):
    status, _, raw = result
    if status not in (200, 201, 204):
        raise RuntimeError(f"google -> {status}: {raw[:300].decode(errors='replace')}")
    return f"google -> {status}"


def tag_event(cal, event_id):
    """Mark an existing event as Hermes' (keeps its other private properties)."""
    status, _, raw = upstream("GET", cal_path(cal, "events", event_id))
    if status != 200:
        raise RuntimeError(f"event lookup failed: {status}")
    props = ((json.loads(raw).get("extendedProperties") or {}).get("private") or {})
    props[TAG_KEY] = TAG_VALUE
    must(upstream("PATCH", cal_path(cal, "events", event_id),
                  {"extendedProperties": {"private": props}}, [("sendUpdates", "none")]))


def when(t):
    t = t or {}
    return t.get("dateTime") or t.get("date") or ""


def event_fields(cal, event):
    org = event.get("organizer") or {}
    return [
        ["Calendar", f"{CALENDARS.get(cal, cal)}"],
        ["When", f"{when(event.get('start'))} → {when(event.get('end'))}"],
        ["Recurring", "yes" if event.get("recurrence") or event.get("recurringEventId") else ""],
        ["Location", event.get("location") or ""],
        ["Organizer", "" if org.get("self") else (org.get("displayName") or org.get("email") or "")],
        ["Description", re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", event.get("description") or "")).strip()[:500]],
    ]


def check_fields(body):
    if not isinstance(body, dict):
        raise Refuse(400, "body must be a JSON object")
    bad = sorted(set(body) - EVENT_FIELDS)
    if bad:
        raise Refuse(400, f"fields not allowed: {bad}; allowed: {sorted(EVENT_FIELDS)}")


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        print(f"[calendar-proxy] {format % args}", flush=True)

    def _send(self, code, body, headers=None):
        self.send_response(code)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _send_json(self, code, data):
        self._send(code, json.dumps(data).encode(), {"Content-Type": "application/json"})

    def _relay(self, status, headers, raw):
        if raw:
            try:
                raw = json.dumps(strip_attachments(json.loads(raw))).encode()
            except ValueError:
                if 200 <= status < 300:
                    raise Refuse(502, "non-JSON upstream response withheld")
                raw = b'{"error": "upstream error (non-JSON body withheld)"}'
        self._send(status, raw, {"Content-Type": "application/json"})

    def _body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            raise Refuse(413, "body too large")
        try:
            return json.loads(self.rfile.read(length)) if length else {}
        except ValueError as e:
            raise Refuse(400, f"invalid JSON: {e}")

    def _handle(self, fn):
        path, _, query = self.path.partition("?")
        if self.command not in ("GET", "HEAD"):
            try:
                GUARD.check("delete" if self.command == "DELETE" else "write", f"{self.command} {path}")
            except Paused as e:
                return self._send_json(429, {"error": str(e)})
        params = [(k, v) for k, v in urllib.parse.parse_qsl(query, keep_blank_values=True)]
        try:
            fn(path, params)
        except Refuse as e:
            self._send_json(e.code, {"error": e.msg, **e.extra})
        except Exception as e:
            self._send_json(500, {"error": f"proxy error: {e!r}"})

    def _guarded(self, cal, event_id, what, change, run, allow_always=True):
        """Run a write on a Hermes event; for any other event ask Simon on Discord instead."""
        try:
            hermes_event(cal, event_id)
        except NotOwned as e:
            if APPROVALS is None:
                raise
            key = f"{self.command} {self.path} {json.dumps(change, sort_keys=True)}"

            def always():
                tag_event(cal, event_id)
                return must(run())

            try:
                approval = APPROVALS.request(
                    key, f"{what} event: {e.event.get('summary', '(no title)')}", event_fields(cal, e.event),
                    change if isinstance(change, str) else json.dumps(change, indent=1, ensure_ascii=False),
                    lambda: must(run()), always if allow_always else None)
            except ApprovalError as ae:
                raise Refuse(403, f"{e.msg}; {ae}")
            raise Refuse(403, f"{e.msg}. Asked Simon for approval on Discord; if he allows it, the "
                              f"proxy runs this exact request itself. Don't retry; check "
                              f"GET /approvals/{approval['id']}.", {"approval": approval})
        return self._relay(*run())

    # Reads -----------------------------------------------------------------

    def _get(self, path, params):
        params = [(k, v) for k, v in params if k in READ_PARAMS]
        if m := re.match(r"^/approvals/([0-9a-f]+)$", path):
            st = APPROVALS.get(m[1]) if APPROVALS else None
            if st is None:
                raise Refuse(404, "unknown approval")
            return self._send_json(200, st)
        if path in ("/calendars", "/calendars/"):
            return self._send_json(200, [{"id": k, "name": v} for k, v in CALENDARS.items()])
        if m := EVENTS.match(path):
            return self._relay(*upstream("GET", cal_path(calendar(m[1]), "events"), params=params))
        if m := EVENT.match(path):
            return self._relay(*upstream("GET", cal_path(calendar(m[1]), "events", m[2]), params=params))
        if m := INSTANCES.match(path):
            return self._relay(*upstream("GET", cal_path(calendar(m[1]), "events", m[2], "instances"), params=params))
        raise Refuse(404, "not found")

    def do_GET(self):
        self._handle(self._get)

    def do_HEAD(self):
        self._handle(self._get)

    # Writes ----------------------------------------------------------------

    def _post(self, path, params):
        if m := EVENTS.match(path):
            cal = calendar(m[1])
            body = self._body()
            check_fields(body)
            body["extendedProperties"] = {"private": {TAG_KEY: TAG_VALUE}}
            return self._relay(*upstream("POST", cal_path(cal, "events"), body,
                                         [("sendUpdates", "none")]))
        raise Refuse(403, "write not allowed")

    def _patch(self, path, params):
        if m := EVENT.match(path):
            cal = calendar(m[1])
            body = self._body()
            check_fields(body)
            return self._guarded(cal, m[2], "update", body, lambda: upstream(
                "PATCH", cal_path(cal, "events", m[2]), body, [("sendUpdates", "none")]))
        raise Refuse(403, "write not allowed")

    def _delete(self, path, params):
        if m := EVENT.match(path):
            cal = calendar(m[1])
            return self._guarded(cal, m[2], "DELETE", "delete event", lambda: upstream(
                "DELETE", cal_path(cal, "events", m[2]), None, [("sendUpdates", "none")]),
                allow_always=False)
        raise Refuse(403, "write not allowed")

    def do_POST(self):
        self._handle(self._post)

    def do_PATCH(self):
        self._handle(self._patch)

    def do_DELETE(self):
        self._handle(self._delete)

    def do_PUT(self):
        self._send_json(403, {"error": "use PATCH for updates"})


def main():
    if not CALENDARS:
        sys.exit("calendar-proxy: no calendars configured, refusing to start")
    token()  # fail fast on a broken key
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"calendar-proxy listening on 127.0.0.1:{PORT}, {len(CALENDARS)} calendar(s)", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
