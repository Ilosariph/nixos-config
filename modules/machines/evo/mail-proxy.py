#!/usr/bin/env python3
"""IMAP/SMTP proxy for Hermes (localhost only, mailbox password held server-side).

Reads are read-only: folders are opened with EXAMINE and bodies fetched with BODY.PEEK, so
nothing Hermes does changes flags (no "seen"), moves or deletes mail.

  GET  /folders                                   readable folders
  GET  /search?folder=&q=&from=&to=&subject=&since=YYYY-MM-DD&before=YYYY-MM-DD&limit=&offset=
                                                  newest first: uid, date, from, to, cc, subject, size
  GET  /message?folder=&uid=                      headers, text body (html -> text, forwarded
                                                  messages inlined), attachment list
  GET  /attachment?folder=&uid=&index=            one attachment's bytes
  POST /send {"to": [..], "cc": [..], "subject", "text", "reply_to": {"folder", "uid"}}
  GET  /status, GET /approvals/<id>

Sending: From is always MAIL_ADDRESS, plain text only, no Bcc, no attachments. Every recipient
must be in MAIL_SEND_TO (exact address or "@domain"); otherwise, with APPROVALS_SOCKET and
MAIL_APPROVE_OTHERS=1, Simon gets a Discord Allow once / Deny prompt and the proxy sends exactly
that mail itself if allowed. Sends count towards the write rate limit (rate_guard.py).
"""
import email
import email.policy
import email.utils
import html
import html.parser
import imaplib
import json
import os
import re
import smtplib
import ssl
import sys
import time
import urllib.parse
import http.server
from email.message import EmailMessage

APPROVALS = None
if os.environ.get("APPROVALS_SOCKET"):
    from approvals_client import Approvals, ApprovalError
    APPROVALS = Approvals(os.environ["APPROVALS_SOCKET"], "mail-proxy")

from rate_guard import Paused, RateGuard  # noqa: E402  (hermes-approvals/ on PYTHONPATH)

GUARD = RateGuard("mail-proxy", APPROVALS)

PORT = int(os.environ.get("MAIL_PROXY_PORT", "9126"))
ADDRESS = os.environ["MAIL_ADDRESS"]
USER = os.environ.get("MAIL_USER") or ADDRESS
IMAP_HOST, IMAP_PORT = os.environ["MAIL_IMAP_HOST"], int(os.environ.get("MAIL_IMAP_PORT", "993"))
SMTP_HOST, SMTP_PORT = os.environ["MAIL_SMTP_HOST"], int(os.environ.get("MAIL_SMTP_PORT", "465"))
FOLDERS = json.loads(os.environ.get("MAIL_FOLDERS") or "[]")
SENT_FOLDER = os.environ.get("MAIL_SENT_FOLDER") or None
SEND_TO = {a.strip().lower() for a in json.loads(os.environ.get("MAIL_SEND_TO") or "[]") if a.strip()}
APPROVE_OTHERS = os.environ.get("MAIL_APPROVE_OTHERS") == "1" and APPROVALS is not None

TIMEOUT = 30
MAX_BODY = 1 << 20          # POST body
MAX_TEXT = 100_000          # characters of body text returned
MAX_MESSAGE = 50 << 20      # whole message fetched
MAX_LIMIT = 100
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
SUMMARY_FIELDS = "FROM TO CC DATE SUBJECT MESSAGE-ID"
POLICY = email.policy.default
TLS = ssl.create_default_context()


class Refuse(Exception):
    def __init__(self, code, msg, extra=None):
        super().__init__(msg)
        self.code, self.msg, self.extra = code, msg, extra or {}


def password():
    with open(os.path.join(os.environ.get("CREDENTIALS_DIRECTORY", ""), "password")) as f:
        return f.read().rstrip("\r\n")


# IMAP -----------------------------------------------------------------------

def imap():
    try:
        if IMAP_PORT == 143:
            c = imaplib.IMAP4(IMAP_HOST, IMAP_PORT, timeout=TIMEOUT)
            c.starttls(TLS)
        else:
            c = imaplib.IMAP4_SSL(IMAP_HOST, IMAP_PORT, ssl_context=TLS, timeout=TIMEOUT)
        c.login(USER, password())
        return c
    except (imaplib.IMAP4.error, OSError) as e:
        raise Refuse(502, f"IMAP: {e}")


def quote(s):
    if re.search(r"[\r\n\x00]", s):
        raise Refuse(400, "control characters not allowed")
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


LIST_RE = re.compile(r'^\((?P<flags>[^)]*)\) (?P<delim>NIL|"(?:[^"\\]|\\.)*") (?P<name>.+)$')


def unquote(s):
    if len(s) >= 2 and s[0] == s[-1] == '"':
        return re.sub(r"\\(.)", r"\1", s[1:-1])
    return s


def list_folders(c):
    typ, data = c.list()
    if typ != "OK":
        raise Refuse(502, "IMAP LIST failed")
    out = []
    for line in data:
        if not isinstance(line, bytes):
            continue
        m = LIST_RE.match(line.decode(errors="replace"))
        if not m or "\\noselect" in m["flags"].lower():
            continue
        name = unquote(m["name"])
        if not FOLDERS or name in FOLDERS:
            out.append(name)
    return out


def examine(c, folder):
    folder = folder or "INBOX"
    if FOLDERS and folder not in FOLDERS:
        raise Refuse(403, f"folder {folder!r} not allowed; see GET /folders")
    typ, data = c.select(quote(folder), readonly=True)
    if typ != "OK":
        raise Refuse(404, f"folder {folder!r} not found; see GET /folders")
    return folder


def uid_arg(raw):
    if not raw or not raw.isdigit():
        raise Refuse(400, "uid must be a number (from /search)")
    return raw


def imap_date(raw, name):
    m = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", raw or "")
    if not m or not 1 <= int(m[2]) <= 12:
        raise Refuse(400, f"{name} must be YYYY-MM-DD")
    return f"{int(m[3])}-{MONTHS[int(m[2]) - 1]}-{m[1]}"


def search(c, params):
    """UID SEARCH from query params. imaplib sends at most one literal (last on the line),
    so only one non-ASCII term is possible; ASCII terms are sent as quoted strings."""
    ascii_terms, literal = [], None
    for key, crit in (("q", "TEXT"), ("from", "FROM"), ("to", "TO"), ("subject", "SUBJECT")):
        v = params.get(key)
        if not v:
            continue
        if v.isascii():
            ascii_terms += [crit, quote(v)]
        elif literal is None:
            literal = (crit, v.encode())
        else:
            raise Refuse(400, "only one search term may contain non-ASCII characters")
    for key, crit in (("since", "SINCE"), ("before", "BEFORE")):
        if params.get(key):
            ascii_terms += [crit, imap_date(params[key], key)]
    args = ascii_terms
    if literal:
        c.literal = literal[1]
        args = ["CHARSET", "UTF-8"] + args + [literal[0]]
    typ, data = c.uid("SEARCH", *(args or ["ALL"]))
    if typ != "OK":
        raise Refuse(502, f"IMAP SEARCH failed: {data}")
    return sorted((int(u) for u in (data[0] or b"").split()), reverse=True)


def hdr(msg, name):
    v = msg.get(name)
    return str(v) if v is not None else ""


def summaries(c, uids):
    if not uids:
        return []
    typ, data = c.uid("FETCH", ",".join(map(str, uids)),
                      f"(UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS ({SUMMARY_FIELDS})])")
    if typ != "OK":
        raise Refuse(502, "IMAP FETCH failed")
    by_uid = {}
    for item in data:
        if not isinstance(item, tuple):
            continue
        meta = item[0].decode(errors="replace")
        u = re.search(r"UID (\d+)", meta)
        size = re.search(r"RFC822\.SIZE (\d+)", meta)
        if not u:
            continue
        h = email.message_from_bytes(item[1], policy=POLICY)
        by_uid[int(u[1])] = {
            "uid": int(u[1]), "date": hdr(h, "date"), "from": hdr(h, "from"), "to": hdr(h, "to"),
            "cc": hdr(h, "cc"), "subject": hdr(h, "subject"), "message_id": hdr(h, "message-id"),
            "size": int(size[1]) if size else None,
        }
    return [by_uid[u] for u in uids if u in by_uid]


def fetch(c, uid):
    typ, data = c.uid("FETCH", uid, "(RFC822.SIZE)")
    m = re.search(rb"RFC822\.SIZE (\d+)", data[0] or b"") if typ == "OK" and data and data[0] else None
    if not m:
        raise Refuse(404, f"message {uid} not found")
    if int(m[1]) > MAX_MESSAGE:
        raise Refuse(413, f"message {uid} is larger than {MAX_MESSAGE >> 20} MiB")
    typ, data = c.uid("FETCH", uid, "(BODY.PEEK[])")
    raw = next((i[1] for i in data if isinstance(i, tuple)), None) if typ == "OK" else None
    if raw is None:
        raise Refuse(404, f"message {uid} not found")
    return email.message_from_bytes(raw, policy=POLICY)


# MIME -> text ---------------------------------------------------------------

class _Text(html.parser.HTMLParser):
    BLOCK = {"p", "div", "br", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6", "table", "blockquote", "hr"}
    SKIP = {"script", "style", "head", "title"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out, self.skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.skip += 1
        elif tag in self.BLOCK:
            self.out.append("\n")
        if tag == "a":
            href = dict(attrs).get("href")
            if href and href.startswith(("http://", "https://")):
                self.out.append(f" <{href}> ")

    def handle_endtag(self, tag):
        if tag in self.SKIP:
            self.skip = max(0, self.skip - 1)
        elif tag in self.BLOCK:
            self.out.append("\n")

    def handle_data(self, data):
        if not self.skip:
            self.out.append(data)


def html_to_text(s):
    p = _Text()
    p.feed(s)
    text = re.sub(r"[ \t\r\f\v]+", " ", html.unescape("".join(p.out)))
    return re.sub(r"\n\s*\n\s*\n+", "\n\n", text).strip()


def content(part):
    try:
        return part.get_content()
    except (LookupError, ValueError, AssertionError):
        payload = part.get_payload(decode=True) or b""
        return payload.decode("utf-8", errors="replace")


def is_attachment(part):
    if part.is_multipart() or part.get_content_type() == "message/rfc822":
        return False
    return part.is_attachment() or part.get_content_maintype() != "text"


def body_text(part):
    ctype = part.get_content_type()
    if ctype == "message/rfc822":
        inner = part.get_payload(0)
        return ("\n\n---------- attached message ----------\n"
                + "".join(f"{n}: {hdr(inner, n)}\n" for n in ("From", "Date", "Subject", "To") if hdr(inner, n))
                + "\n" + body_text(inner))
    if part.is_multipart():
        children = part.get_payload()
        if ctype == "multipart/alternative":
            for want in ("text/plain", "text/html"):
                for ch in children:
                    if ch.get_content_type() == want:
                        return body_text(ch)
            return body_text(children[-1]) if children else ""
        return "\n".join(t for t in (body_text(ch) for ch in children) if t)
    if is_attachment(part):
        return ""
    if ctype == "text/html":
        return html_to_text(content(part))
    if part.get_content_maintype() == "text":
        return content(part)
    return ""


def attachments(msg):
    return [p for p in msg.walk() if is_attachment(p)]


def attachment_info(parts):
    return [{"index": i, "filename": p.get_filename() or "", "type": p.get_content_type(),
             "size": len(p.get_payload(decode=True) or b"")} for i, p in enumerate(parts)]


# Sending --------------------------------------------------------------------

def addresses(value, name):
    if value in (None, "", []):
        return []
    if isinstance(value, str):
        value = [value]
    if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
        raise Refuse(400, f"{name} must be a list of addresses")
    out = []
    for v in value:
        if re.search(r"[\r\n]", v):
            raise Refuse(400, f"{name}: control characters not allowed")
        pairs = email.utils.getaddresses([v])
        if len(pairs) != 1 or not re.fullmatch(r"[^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+", pairs[0][1]):
            raise Refuse(400, f"{name}: one plain address per entry, got {v!r}")
        out.append(pairs[0][1])
    return out


def allowed(addr):
    a = addr.lower()
    return a in SEND_TO or "@" + a.rsplit("@", 1)[1] in SEND_TO


def smtp_send(msg):
    try:
        if SMTP_PORT == 465:
            s = smtplib.SMTP_SSL(SMTP_HOST, SMTP_PORT, context=TLS, timeout=TIMEOUT)
        else:
            s = smtplib.SMTP(SMTP_HOST, SMTP_PORT, timeout=TIMEOUT)
            s.starttls(context=TLS)
        with s:
            s.login(USER, password())
            refused = s.send_message(msg)
    except (smtplib.SMTPException, OSError) as e:
        raise RuntimeError(f"SMTP: {e}")
    note = f"sent {msg['Message-ID']}"
    if refused:
        note += f"; refused by server: {sorted(refused)}"
    if SENT_FOLDER:
        try:
            c = imap()
            try:
                typ, data = c.append(quote(SENT_FOLDER), "(\\Seen)",
                                     imaplib.Time2Internaldate(time.time()), msg.as_bytes())
                if typ != "OK":
                    note += f"; copy to {SENT_FOLDER} failed: {data}"
            finally:
                c.logout()
        except Exception as e:
            note += f"; copy to {SENT_FOLDER} failed: {e}"
    return note


def build_mail(body):
    if not isinstance(body, dict):
        raise Refuse(400, "body must be a JSON object")
    bad = sorted(set(body) - {"to", "cc", "subject", "text", "reply_to"})
    if bad:
        raise Refuse(400, f"fields not allowed: {bad} (no bcc, attachments or headers)")
    to, cc = addresses(body.get("to"), "to"), addresses(body.get("cc"), "cc")
    if not to:
        raise Refuse(400, "to: at least one recipient")
    text = body.get("text")
    if not isinstance(text, str) or not text.strip():
        raise Refuse(400, "text: plain text body required")
    subject = body.get("subject") or ""
    if not isinstance(subject, str) or re.search(r"[\r\n]", subject):
        raise Refuse(400, "subject: one line of text")

    msg = EmailMessage(policy=POLICY)
    reply = body.get("reply_to")
    if reply:
        if not isinstance(reply, dict):
            raise Refuse(400, "reply_to must be {\"folder\", \"uid\"}")
        c = imap()
        try:
            examine(c, reply.get("folder"))
            orig = summaries(c, [int(uid_arg(str(reply.get("uid", ""))))])
        finally:
            c.logout()
        if not orig:
            raise Refuse(404, "reply_to message not found")
        mid = orig[0]["message_id"]
        if mid:
            msg["In-Reply-To"] = mid
            msg["References"] = mid
        if not subject:
            s = orig[0]["subject"]
            subject = s if s.lower().startswith("re:") else f"Re: {s}"
    msg["From"] = ADDRESS
    msg["To"] = ", ".join(to)
    if cc:
        msg["Cc"] = ", ".join(cc)
    msg["Subject"] = subject
    msg["Date"] = email.utils.formatdate(localtime=True)
    msg["Message-ID"] = email.utils.make_msgid(domain=ADDRESS.rsplit("@", 1)[1])
    msg.set_content(text)
    return msg, to + cc


# HTTP -----------------------------------------------------------------------

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        print(f"[mail-proxy] {format % args}", flush=True)

    def _send(self, code, body, headers=None):
        self.send_response(code)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _json(self, code, data):
        self._send(code, json.dumps(data, ensure_ascii=False).encode(), {"Content-Type": "application/json"})

    def _handle(self, fn):
        path, _, query = self.path.partition("?")
        params = dict(urllib.parse.parse_qsl(query, keep_blank_values=True))
        try:
            fn(path, params)
        except Refuse as e:
            self._json(e.code, {"error": e.msg, **e.extra})
        except Exception as e:
            self._json(500, {"error": f"proxy error: {e!r}"})

    def _imap(self, fn):
        c = imap()
        try:
            return fn(c)
        finally:
            try:
                c.logout()
            except Exception:
                pass

    def _get(self, path, params):
        if m := re.match(r"^/approvals/([0-9a-f]+)$", path):
            st = APPROVALS.get(m[1]) if APPROVALS else None
            if st is None:
                raise Refuse(404, "unknown approval")
            return self._json(200, st)
        if path == "/status":
            return self._json(200, {
                "address": ADDRESS, "send_to": sorted(SEND_TO),
                "others": "Discord approval" if APPROVE_OTHERS else "refused",
                "rate_limits": os.environ.get("HERMES_RATE_LIMITS", "")})
        if path == "/folders":
            return self._json(200, self._imap(list_folders))
        if path == "/search":
            try:
                limit = min(max(int(params.get("limit") or 20), 1), MAX_LIMIT)
                offset = max(int(params.get("offset") or 0), 0)
            except ValueError:
                raise Refuse(400, "limit/offset must be numbers")

            def run(c):
                folder = examine(c, params.get("folder"))
                uids = search(c, params)
                return {"folder": folder, "total": len(uids), "offset": offset,
                        "messages": summaries(c, uids[offset:offset + limit])}
            return self._json(200, self._imap(run))
        if path == "/message":
            uid = uid_arg(params.get("uid"))

            def run(c):
                folder = examine(c, params.get("folder"))
                msg = fetch(c, uid)
                text = re.sub(r"\n{3,}", "\n\n", body_text(msg).replace("\r\n", "\n")).strip()
                truncated = len(text) > MAX_TEXT
                return {"folder": folder, "uid": int(uid),
                        **{n.lower().replace("-", "_"): hdr(msg, n) for n in
                           ("From", "To", "Cc", "Reply-To", "Date", "Subject", "Message-ID")},
                        "text": text[:MAX_TEXT], "truncated": truncated,
                        "attachments": attachment_info(attachments(msg))}
            return self._json(200, self._imap(run))
        if path == "/attachment":
            uid = uid_arg(params.get("uid"))
            try:
                index = int(params.get("index", ""))
            except ValueError:
                raise Refuse(400, "index must be a number (from /message)")

            def run(c):
                examine(c, params.get("folder"))
                parts = attachments(fetch(c, uid))
                if not 0 <= index < len(parts):
                    raise Refuse(404, f"message {uid} has {len(parts)} attachment(s)")
                return parts[index]
            part = self._imap(run)
            name = re.sub(r'[^\w.\- ]', "_", part.get_filename() or f"attachment-{index}")
            return self._send(200, part.get_payload(decode=True) or b"", {
                "Content-Type": part.get_content_type(),
                "Content-Disposition": f'attachment; filename="{name}"'})
        raise Refuse(404, "not found")

    def do_GET(self):
        self._handle(self._get)

    def _post(self, path, params):
        if path != "/send":
            raise Refuse(404, "not found")
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            raise Refuse(413, "body too large")
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError as e:
            raise Refuse(400, f"invalid JSON: {e}")
        msg, rcpts = build_mail(body)
        try:
            GUARD.check("write", f"send to {', '.join(rcpts)}: {msg['Subject']}")
        except Paused as e:
            raise Refuse(429, str(e))
        others = [a for a in rcpts if not allowed(a)]
        if not others:
            try:
                return self._json(200, {"ok": True, "result": smtp_send(msg)})
            except RuntimeError as e:
                raise Refuse(502, str(e))
        if not APPROVE_OTHERS:
            raise Refuse(403, f"not allowed to mail {others}; allowed: {sorted(SEND_TO)}")
        key = f"send {json.dumps(body, sort_keys=True)}"
        try:
            approval = APPROVALS.request(
                key, f"send mail to {', '.join(others)}",
                [["To", msg["To"]], ["Cc", msg["Cc"] or ""], ["Not on the list", ", ".join(others)],
                 ["Subject", msg["Subject"]]],
                body["text"], lambda: smtp_send(msg))
        except ApprovalError as e:
            raise Refuse(403, f"not allowed to mail {others}; {e}")
        raise Refuse(403, f"{others} not on the recipient list. Asked Simon on Discord; if he "
                          f"allows it, the proxy sends this exact mail itself. Don't retry; check "
                          f"GET /approvals/{approval['id']}.", {"approval": approval})

    def do_POST(self):
        self._handle(self._post)


def main():
    c = imap()  # fail fast on a wrong password/host
    c.logout()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"mail-proxy listening on 127.0.0.1:{PORT} for {ADDRESS}, "
          f"{len(SEND_TO)} allowed recipient(s)", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    try:
        main()
    except Refuse as e:
        sys.exit(f"mail-proxy: {e.msg}")
