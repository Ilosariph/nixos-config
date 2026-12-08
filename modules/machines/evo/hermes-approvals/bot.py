#!/usr/bin/env python3
"""Discord approval bot for Hermes' write proxies (vikunja-proxy, calendar-proxy).

A proxy that refuses a write (item not Hermes-owned) asks this bot over a unix socket; the
bot posts the item + the proposed change with buttons (Allow once / Always allow / Deny).
Only DISCORD_ALLOWED_USERS may click. The proxy waits for the decision and then runs the
stored request itself, so what gets executed is exactly what was shown.

Socket API (APPROVALS_SOCKET, group-restricted; the hermes container can't reach it):
  POST /request      {"source", "title", "fields": [[name, value], ...], "change", "actions", "labels"} -> {"id"}
  GET  /wait/<id>?timeout=s   -> {"decision": null|"once"|"always"|"deny"|"expired"}
  POST /result/<id>  {"ok": bool, "text": str}  -> shown on the Discord message
The bot uses its own Discord application (not Hermes' token): Hermes can't click or ack.
"""
import asyncio
import os
import secrets
import time

import discord
from aiohttp import web

SOCK = os.environ["APPROVALS_SOCKET"]
CHANNEL = int(os.environ["DISCORD_CHANNEL"])
USERS = {int(u) for u in os.environ["DISCORD_ALLOWED_USERS"].split(",") if u.strip()}
TTL = int(os.environ.get("APPROVALS_TTL", "86400"))
MAX_PENDING = int(os.environ.get("APPROVALS_MAX_PENDING", "10"))
LABELS = {"once": "Allow once", "always": "Always allow", "deny": "Deny"}
STYLES = {"once": discord.ButtonStyle.primary, "always": discord.ButtonStyle.success,
          "deny": discord.ButtonStyle.danger}
DONE_TEXT = {"once": "✅ Allowed once", "always": "✅ Always allowed", "deny": "⛔ Denied",
             "expired": "⌛ Expired"}


def read_token():
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], "token")) as f:
        return f.read().strip()


def cut(s, n):
    s = str(s)
    return s if len(s) <= n else s[: n - 1] + "…"


class Pending:
    def __init__(self, data):
        self.data = data
        self.created = time.monotonic()
        self.decision = None
        self.event = asyncio.Event()
        self.message = None
        self.embed = None


class Bot(discord.Client):
    def __init__(self):
        super().__init__(intents=discord.Intents.none())
        self.pending = {}
        self.channel = None

    # -- socket API --------------------------------------------------------

    async def setup_hook(self):
        app = web.Application(client_max_size=64 * 1024)
        app.router.add_post("/request", self.h_request)
        app.router.add_get("/wait/{id}", self.h_wait)
        app.router.add_post("/result/{id}", self.h_result)
        runner = web.AppRunner(app)
        await runner.setup()
        if os.path.exists(SOCK):
            os.unlink(SOCK)
        await web.UnixSite(runner, SOCK).start()
        os.chmod(SOCK, 0o660)
        self.loop.create_task(self.expire_loop())
        print(f"hermes-approvals: socket {SOCK}, channel {CHANNEL}", flush=True)

    async def get_channel_(self):
        if self.channel is None:
            self.channel = await self.fetch_channel(CHANNEL)
        return self.channel

    async def h_request(self, req):
        data = await req.json()
        live = [p for p in self.pending.values() if p.decision is None]
        if len(live) >= MAX_PENDING:
            return web.json_response({"error": f"{len(live)} approvals already pending"}, status=429)
        actions = [a for a in data.get("actions", ["once", "always", "deny"]) if a in LABELS]
        if "deny" not in actions:
            actions.append("deny")
        pid = secrets.token_hex(6)
        p = Pending(data)
        embed = discord.Embed(
            title=cut(f"Hermes wants to: {data.get('title', '?')}", 256),
            colour=discord.Colour.orange())
        for name, value in data.get("fields", [])[:20]:
            if value not in (None, ""):
                embed.add_field(name=cut(name, 256), value=cut(value, 1024), inline=False)
        embed.add_field(name="Change", value=f"```{cut(data.get('change', ''), 1000)}```", inline=False)
        embed.set_footer(text=f"{data.get('source', '?')} · {pid}")
        view = discord.ui.View(timeout=None)
        for a in actions:
            label = cut((data.get("labels") or {}).get(a) or LABELS[a], 80)
            view.add_item(discord.ui.Button(label=label, style=STYLES[a], custom_id=f"hap:{pid}:{a}"))
        view.stop()  # clicks are handled in on_interaction, not by the view
        mentions = " ".join(f"<@{u}>" for u in sorted(USERS))
        ch = await self.get_channel_()
        p.embed = embed
        p.message = await ch.send(content=f"{mentions} permission request", embed=embed, view=view,
                                  allowed_mentions=discord.AllowedMentions(users=True))
        self.pending[pid] = p
        return web.json_response({"id": pid})

    async def h_wait(self, req):
        p = self.pending.get(req.match_info["id"])
        if p is None:
            return web.json_response({"decision": "expired"})
        timeout = min(float(req.query.get("timeout", "60")), 600)
        try:
            await asyncio.wait_for(p.event.wait(), timeout)
        except asyncio.TimeoutError:
            pass
        return web.json_response({"decision": p.decision})

    async def h_result(self, req):
        pid = req.match_info["id"]
        p = self.pending.pop(pid, None)
        if p is None:
            return web.json_response({"ok": False}, status=404)
        data = await req.json()
        icon = "✔️" if data.get("ok") else "❌"
        p.embed.add_field(name="Result", value=cut(f"{icon} {data.get('text', '')}", 1024), inline=False)
        try:
            await p.message.edit(embed=p.embed)
        except discord.HTTPException as e:
            print(f"hermes-approvals: edit failed: {e}", flush=True)
        return web.json_response({"ok": True})

    # -- decisions ---------------------------------------------------------

    async def decide(self, p, decision, who):
        p.decision = decision
        p.event.set()
        p.embed.colour = discord.Colour.red() if decision in ("deny", "expired") else discord.Colour.green()
        p.embed.add_field(name="Decision", value=f"{DONE_TEXT[decision]}{f' by {who}' if who else ''}",
                          inline=False)

    async def on_interaction(self, interaction: discord.Interaction):
        cid = (interaction.data or {}).get("custom_id", "")
        if interaction.type != discord.InteractionType.component or not cid.startswith("hap:"):
            return
        _, pid, action = cid.split(":", 2)
        if interaction.user.id not in USERS:
            return await interaction.response.send_message("Not allowed.", ephemeral=True)
        p = self.pending.get(pid)
        if p is None or p.decision is not None or action not in LABELS:
            return await interaction.response.edit_message(view=None)
        await self.decide(p, action, interaction.user.display_name)
        await interaction.response.edit_message(embed=p.embed, view=None)

    async def expire_loop(self):
        while True:
            await asyncio.sleep(60)
            now = time.monotonic()
            for pid, p in list(self.pending.items()):
                if p.decision is None and now - p.created > TTL:
                    await self.decide(p, "expired", None)
                    try:
                        await p.message.edit(embed=p.embed, view=None)
                    except discord.HTTPException:
                        pass
                # Decided but never reported back (proxy gone): drop after a while.
                if p.decision is not None and now - p.created > TTL + 3600:
                    self.pending.pop(pid, None)


if __name__ == "__main__":
    Bot().run(read_token(), log_handler=None)
