"""Client side of hermes-approvals for the Hermes proxies (stdlib only, threads).

Approvals(sock).request(...) asks Simon on Discord and returns {"id", "status": "pending"}
at once; a background thread waits for the decision and runs the stored callable
(once/always) itself. Hermes can poll the outcome via the proxy's GET /approvals/<id>.
"""
import http.client
import json
import socket
import threading
import time


class _UnixHTTP(http.client.HTTPConnection):
    def __init__(self, path, timeout):
        super().__init__("localhost", timeout=timeout)
        self._path = path

    def connect(self):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(self.timeout)
        s.connect(self._path)
        self.sock = s


class ApprovalError(Exception):
    pass


class Approvals:
    MAX_KEEP = 200
    MAX_WAIT = 2 * 86400

    def __init__(self, sock, source):
        self.sock = sock
        self.source = source
        self.lock = threading.Lock()
        self.by_key = {}
        self.status = {}

    def _call(self, method, path, body=None, timeout=15):
        conn = _UnixHTTP(self.sock, timeout)
        try:
            data = json.dumps(body).encode() if body is not None else None
            conn.request(method, path, body=data, headers={"Content-Type": "application/json"})
            r = conn.getresponse()
            raw = r.read()
            out = json.loads(raw) if raw else {}
            if r.status >= 400:
                raise ApprovalError(out.get("error") or f"approvals: HTTP {r.status}")
            return out
        finally:
            conn.close()

    def request(self, key, title, fields, change, run_once, run_always=None, labels=None):
        """Ask for approval of one exact write. Identical pending requests are deduplicated."""
        with self.lock:
            pid = self.by_key.get(key)
            if pid and self.status.get(pid, {}).get("status") == "pending":
                return {"id": pid, **self.status[pid]}
        actions = ["once", "always", "deny"] if run_always else ["once", "deny"]
        try:
            res = self._call("POST", "/request", {
                "source": self.source, "title": title, "fields": fields,
                "change": change, "actions": actions, "labels": labels or {}})
        except (OSError, ApprovalError) as e:
            raise ApprovalError(f"could not ask for approval: {e}")
        pid = res["id"]
        with self.lock:
            self.status[pid] = {"status": "pending", "title": title}
            self.by_key[key] = pid
            while len(self.status) > self.MAX_KEEP:
                self.status.pop(next(iter(self.status)))
        threading.Thread(target=self._wait, args=(pid, run_once, run_always), daemon=True).start()
        return {"id": pid, "status": "pending"}

    def get(self, pid):
        with self.lock:
            return self.status.get(pid)

    def _set(self, pid, **kw):
        with self.lock:
            self.status.setdefault(pid, {}).update(kw)

    def _wait(self, pid, run_once, run_always):
        deadline = time.monotonic() + self.MAX_WAIT
        decision = None
        while decision is None and time.monotonic() < deadline:
            try:
                decision = self._call("GET", f"/wait/{pid}?timeout=300", timeout=330).get("decision")
            except (OSError, ApprovalError, ValueError):
                time.sleep(30)
        decision = decision or "expired"
        if decision in ("once", "always"):
            try:
                text = (run_always if decision == "always" and run_always else run_once)()
                ok = True
            except Exception as e:  # report every failure back to Discord + Hermes
                text, ok = str(e), False
            self._set(pid, status="done" if ok else "failed", decision=decision, result=text)
            try:
                self._call("POST", f"/result/{pid}", {"ok": ok, "text": text})
            except (OSError, ApprovalError):
                pass
        else:
            self._set(pid, status="denied" if decision == "deny" else "expired", decision=decision)
