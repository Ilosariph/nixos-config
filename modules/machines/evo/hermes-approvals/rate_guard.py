"""Write rate limit for the Hermes proxies (stdlib only).

Every write attempt (incl. ones that end up as approval requests) is counted per proxy.
Limits: HERMES_RATE_LIMITS="write:10:60,delete:3:60,write:60:3600" (kind:max:seconds; a
delete also counts as a write). Exceeding one pauses ALL writes of that proxy:
  - with hermes-approvals: Simon gets a Discord prompt (Resume writes / Keep paused); writes
    stay paused until he resumes. If the prompt expires, the next write asks again.
  - without: writes resume by themselves after HERMES_RATE_PAUSE seconds (default 900).
"""
import collections
import os
import threading
import time


class Paused(Exception):
    pass


class RateGuard:
    def __init__(self, source, approvals=None):
        self.source = source
        self.approvals = approvals
        spec = os.environ.get("HERMES_RATE_LIMITS", "write:10:60,delete:3:60,write:60:3600")
        self.limits = [(k, int(n), int(s)) for k, n, s in (x.split(":") for x in spec.split(",") if x)]
        self.window = max(s for _, _, s in self.limits)
        self.auto_resume = int(os.environ.get("HERMES_RATE_PAUSE", "900"))
        self.lock = threading.Lock()
        self.events = collections.deque()  # (time, kind, what)
        self.paused_at = None
        self.reason = ""
        self.prompt = None
        self.prompt_at = 0.0

    def resume(self):
        with self.lock:
            self.paused_at = None
            self.prompt = None
            self.events.clear()
        print(f"[{self.source}] writes resumed", flush=True)
        return "writes resumed"

    def _notify(self):
        if self.approvals is None:
            return
        st = (self.approvals.get(self.prompt) or {}).get("status") if self.prompt else None
        if st == "pending":
            return
        # "Keep paused" -> don't ask again for 30 min, however often Hermes retries.
        if st == "denied" and time.monotonic() - self.prompt_at < 1800:
            return
        recent = "\n".join(w for _, _, w in list(self.events)[-15:])
        try:
            res = self.approvals.request(
                f"rate-pause {self.paused_at}", f"pause: too many writes ({self.source})",
                [["Reason", self.reason], ["Status", "All writes through this proxy are paused."]],
                recent or "-", self.resume, labels={"once": "Resume writes", "deny": "Keep paused"})
            self.prompt, self.prompt_at = res["id"], time.monotonic()
        except Exception as e:
            print(f"[{self.source}] could not send pause prompt: {e}", flush=True)

    def check(self, kind, what):
        """Count one write attempt; raise Paused when writes are (or now become) paused."""
        with self.lock:
            now = time.monotonic()
            if self.paused_at is not None and self.approvals is None \
                    and now - self.paused_at > self.auto_resume:
                self.paused_at = None
                self.events.clear()
            if self.paused_at is None:
                while self.events and now - self.events[0][0] > self.window:
                    self.events.popleft()
                self.events.append((now, kind, f"{time.strftime('%H:%M:%S')} {what}"))
                for k, n, s in self.limits:
                    count = sum(1 for t, kk, _ in self.events
                                if now - t <= s and (k == "write" or kk == k))
                    if count > n:
                        self.paused_at = now
                        self.reason = f"{count} {k}s in {s}s (limit {n})"
                        print(f"[{self.source}] writes paused: {self.reason}", flush=True)
                        break
            if self.paused_at is None:
                return
            self._notify()
            how = ("Simon got a Discord prompt to resume them" if self.approvals
                   else f"they resume automatically after {self.auto_resume // 60} min")
            raise Paused(f"writes paused: {self.reason}; {how}. Stop writing until then.")
