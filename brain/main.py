import asyncio
import hashlib
import io
import random
import shlex
import shutil
import time
import urllib.parse
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from pydantic import BaseModel
from telegram import Update
from telegram.ext import (
    Application,
    CommandHandler,
    ContextTypes,
    MessageHandler,
    filters,
)

from anki_reader import get_anki_spanish_stats
from config import (
    ALLOWED_USER_ID,
    BASELINE_MOOD,
    DOGHOUSE_KILL_DELAY_SECS,
    DOGHOUSE_MOOD_THRESHOLD,
    IPHONE_KILL_ALLOWLIST,
    IPHONE_SSH_HOST,
    IPHONE_SSH_USER,
    KILL_AFTER_NAGS,
    MAX_NAGS,
    MIDDAY_ASSIGN_HOUR,
    MOOD_DECAY_AMOUNT,
    MOOD_DECAY_INTERVAL_SECS,
    NAG_INTERVAL_SECONDS,
    SSH_MOUNT_KEY,
    SSH_RUNTIME_KEY,
    SWIM_ASK_HOUR,
    TELEGRAM_TOKEN,
    WEIGHT_GOAL_KG,
)
from gemini_brain import (
    generate_reply,
    judge_vision_proof,
    process_natural_chat,
    should_send_voice,
    synthesize_voice_ogg,
)
from state import (
    add_must_habit_def,
    apply_mood_credit,
    apply_vision_proof_result,
    check_doghouse_trigger,
    check_proof_eligibility,
    is_hour_quiet,
    load_countries_log,
    load_state,
    load_weight_log,
    log_catastrophe,
    log_goodness,
    make_snapshot,
    mark_swim_status,
    mark_workout_done,
    record_countries_progress,
    record_open_streak,
    record_weight,
    remove_matching_goodness,
    remove_must_habit_def,
    resolve_must_key,
    revert_mood_credit,
    save_state,
    sync_anki_completion,
    today_str,
)

brain_lock = asyncio.Lock()
active_sessions: dict[str, dict] = {}
bg_tasks: list[asyncio.Task] = []
latest_mac_alert: dict = {"id": 0, "title": "", "body": ""}


def record_mac_alert(title: str, body: str) -> None:
    latest_mac_alert["id"] += 1
    latest_mac_alert["title"] = title
    latest_mac_alert["body"] = body


# --- iPhone SSH Enforcer ---
def setup_ssh_key() -> None:
    if SSH_MOUNT_KEY.exists():
        shutil.copyfile(SSH_MOUNT_KEY, SSH_RUNTIME_KEY)
        import os
        os.chmod(SSH_RUNTIME_KEY, 0o600)
        print(f"[SSH READY] Key loaded for {IPHONE_SSH_USER}@{IPHONE_SSH_HOST}", flush=True)
    else:
        print("[SSH WARNING] /app/ssh/id_ed25519 not found — iPhone kill switch disabled.", flush=True)


async def kill_iphone_app(app_name: str) -> tuple[bool, str, bool]:
    """Kill allowlisted app via SSH. Returns (ok, message, ssh_unreachable)."""
    binary = IPHONE_KILL_ALLOWLIST.get(app_name.strip().lower())
    if not binary:
        return False, f"'{app_name}' is not on IPHONE_KILL_ALLOWLIST.", False
    if not IPHONE_SSH_HOST or not SSH_RUNTIME_KEY.exists():
        return False, "iPhone SSH host or key is not configured.", True

    cmd = [
        "ssh",
        "-i", str(SSH_RUNTIME_KEY),
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "ConnectTimeout=5",
        "-o", "BatchMode=yes",
        f"{IPHONE_SSH_USER}@{IPHONE_SSH_HOST}",
        f"/var/jb/usr/bin/killall -9 {binary}",
    ]
    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        _, stderr = await asyncio.wait_for(proc.communicate(), timeout=10)
        err_msg = stderr.decode("utf-8", errors="ignore").strip()
        if proc.returncode == 0:
            print(f"[KILL SWITCH] Killed {binary} on iPhone!", flush=True)
            return True, f"Killed {binary}.", False

        ssh_down = proc.returncode == 255 or any(
            k in err_msg.lower()
            for k in ("connection refused", "timed out", "no route to host", "permission denied", "unreachable")
        )
        print(f"[KILL SWITCH MISS] {binary} (code {proc.returncode}, ssh_down={ssh_down}): {err_msg}", flush=True)
        return False, err_msg or f"Process '{binary}' not running (code {proc.returncode}).", ssh_down
    except Exception as e:
        print(f"[KILL SWITCH ERROR] {e}", flush=True)
        return False, str(e), True


async def trigger_iphone_ambush(title: str, message: str) -> tuple[bool, str]:
    """Open Pocket Goggins on iPhone via SSH uiopen so it fires simultaneous speaker roast + notification."""
    if not IPHONE_SSH_HOST or not SSH_RUNTIME_KEY.exists():
        return False, "iPhone SSH host or key is not configured."

    q = urllib.parse.urlencode(
        {"title": title[:80], "msg": message[:320]},
        quote_via=urllib.parse.quote,
    )
    deep_link = f"pocketgoggins://roast?{q}"
    cmd = [
        "ssh",
        "-i", str(SSH_RUNTIME_KEY),
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "ConnectTimeout=5",
        "-o", "BatchMode=yes",
        f"{IPHONE_SSH_USER}@{IPHONE_SSH_HOST}",
        f"/var/jb/usr/bin/uiopen {shlex.quote(deep_link)}",
    ]
    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        _, stderr = await asyncio.wait_for(proc.communicate(), timeout=10)
        err_msg = stderr.decode("utf-8", errors="ignore").strip()
        if proc.returncode == 0:
            print("[AMBUSH] Triggered Pocket Goggins speaker + notification on iPhone!", flush=True)
            return True, "Triggered Pocket Goggins alert on iPhone."
        return False, err_msg or f"uiopen returned code {proc.returncode}"
    except Exception as e:
        return False, str(e)


async def send_tg_safe(text: str, silent: bool = False, voice_mood: int | None = None, event_kind: str = "") -> None:
    if not ALLOWED_USER_ID:
        return
    try:
        state = load_state()
        if voice_mood is not None and should_send_voice(voice_mood, event_kind, state.get("voice_enabled", True)):
            ogg = await synthesize_voice_ogg(text, voice_mood)
            if ogg:
                await tg_app.bot.send_voice(
                    chat_id=int(ALLOWED_USER_ID),
                    voice=io.BytesIO(ogg),
                    caption=text[:1024],
                    disable_notification=silent,
                )
                return
        await tg_app.bot.send_message(
            chat_id=int(ALLOWED_USER_ID),
            text=text,
            disable_notification=silent,
        )
    except Exception as e:
        print(f"[TELEGRAM SEND ERROR] {e}", flush=True)


async def send_reply_maybe_voice(update: Update, text: str, mood: int, event_kind: str = "chat") -> None:
    state = load_state()
    if should_send_voice(mood, event_kind, state.get("voice_enabled", True)):
        ogg = await synthesize_voice_ogg(text, mood)
        if ogg:
            await update.message.reply_voice(voice=io.BytesIO(ogg), caption=text[:1024])
            return
    await update.message.reply_text(text)


# --- Snapshot Helper (syncs Anki safely) ---
async def get_fresh_snapshot(sync_anki: bool = True) -> dict:
    anki = await asyncio.to_thread(get_anki_spanish_stats)
    async with brain_lock:
        state = load_state()
        if sync_anki and sync_anki_completion(state, anki):
            save_state(state)
        return make_snapshot(state, anki)


# --- Background Loops ---
async def nag_loop(session_key: str, device: str, app_name: str, doghouse_at_start: bool) -> None:
    ssh_warned = False
    try:
        for cycle in range(1, MAX_NAGS + 1):
            wait_secs = (
                DOGHOUSE_KILL_DELAY_SECS
                if (doghouse_at_start and cycle == 1 and device.lower() == "iphone")
                else NAG_INTERVAL_SECONDS
            )
            await asyncio.sleep(wait_secs)

            if session_key not in active_sessions:
                return

            active_sessions[session_key]["nags"] = cycle
            elapsed_label = (
                f"{DOGHOUSE_KILL_DELAY_SECS}s (Doghouse kill-on-sight)"
                if (doghouse_at_start and cycle == 1 and device.lower() == "iphone")
                else f"{max(1, round((cycle * NAG_INTERVAL_SECONDS) / 60))} min"
            )

            killed = False
            ssh_down = False
            state_check = load_state()
            in_doghouse = state_check.get("doghouse", False)

            if device.lower() == "iphone" and (in_doghouse or cycle >= KILL_AFTER_NAGS):
                if state_check.get("enforcer_enabled", True) and app_name.lower() in IPHONE_KILL_ALLOWLIST:
                    killed, _, ssh_down = await kill_iphone_app(app_name)

            anki = await asyncio.to_thread(get_anki_spanish_stats)
            async with brain_lock:
                state = load_state()
                sync_anki_completion(state, anki)
                state["mood"] = min(100, state["mood"] + 10)
                if killed:
                    state["kills_today"] = state.get("kills_today", 0) + 1
                    log_catastrophe(state, f"Auto-killed {app_name} on iPhone")
                newly_doghouse = check_doghouse_trigger(state)
                save_state(state)
                snap = make_snapshot(state, anki)

            if killed:
                prompt = (
                    f"[EVENT] ENFORCEMENT EXECUTED: User stayed on {app_name} ({elapsed_label}), "
                    f"so you REMOTELY FORCE-CLOSED {app_name} right in their face! "
                    + ("They just entered DOGHOUSE MODE too—tell them to send a photo proof of work to unlock. " if newly_doghouse else "")
                    + "Gloat briefly and tell them to get back to their list."
                )
                roast = await generate_reply(prompt, snap, brain_lock, smart=False)
                await send_tg_safe(roast, silent=False, voice_mood=snap["mood"], event_kind="kill")
                asyncio.create_task(trigger_iphone_ambush(f"Pocket Goggins · Mood {snap['mood']}/100", roast))
                return

            ssh_note = ""
            if ssh_down and not ssh_warned:
                ssh_warned = True
                ssh_note = "\n\n(Note: iPhone SSH unreachable — if you rebooted, re-run NathanLR & check Tailscale.)"

            mac_boundary = (
                " (Mac is READ-ONLY: do NOT claim or threaten to shut down or kill Mac apps/tabs.)"
                if device.lower() != "iphone"
                else ""
            )
            prompt = (
                f"[EVENT] ESCALATION #{cycle}: User is STILL on {app_name} on {device} ({elapsed_label} wasted).{mac_boundary} "
                + ("DOGHOUSE MODE just activated! Warn them iPhone apps will now be killed on sight until Vision photo proof. " if newly_doghouse else "")
                + "Call them out with a fresh roast."
            )
            roast = await generate_reply(prompt, snap, brain_lock, smart=False)
            await send_tg_safe(roast + ssh_note, silent=False, voice_mood=snap["mood"], event_kind="escalation")
            if device.lower() == "mac":
                record_mac_alert(f"Pocket Goggins · Mood {snap['mood']}/100", roast)
            if device.lower() == "iphone" and (snap["mood"] >= 75 or in_doghouse) and not ssh_down:
                asyncio.create_task(trigger_iphone_ambush(f"Pocket Goggins · Mood {snap['mood']}/100", roast))
    except asyncio.CancelledError:
        pass
    finally:
        active_sessions.pop(session_key, None)


async def mood_decay_loop() -> None:
    """Cool mood down naturally (-5 per 25 mins) when user stays clean."""
    while True:
        await asyncio.sleep(300)  # check every 5 mins
        try:
            if active_sessions:
                continue
            now = time.time()
            async with brain_lock:
                state = load_state()
                if state.get("doghouse"):
                    continue
                if now - state.get("last_open_ts", 0.0) < MOOD_DECAY_INTERVAL_SECS:
                    continue
                if now - state.get("last_decay_ts", 0.0) < MOOD_DECAY_INTERVAL_SECS:
                    continue
                all_must = all(state["must_habits"].values())
                all_tasks = bool(state["daily_tasks"]) and all(t["done"] for t in state["daily_tasks"])
                floor = 10 if (all_must and all_tasks) else BASELINE_MOOD
                if state["mood"] > floor:
                    state["mood"] = max(floor, state["mood"] - MOOD_DECAY_AMOUNT)
                state["last_decay_ts"] = now
                save_state(state)
        except Exception as e:
            print(f"[DECAY LOOP ERROR] {e}", flush=True)


async def daily_checkin_loop() -> None:
    """Proactive configurable AI check-ins during active hours (respecting Quiet Hours)."""
    while True:
        await asyncio.sleep(60)
        try:
            if not ALLOWED_USER_ID:
                continue
            now_dt = datetime.now()
            cur_hour = now_dt.hour
            today = today_str()
            send_swim_prompt = False
            send_work_prompt = False
            assigned_bank_text = None

            async with brain_lock:
                state = load_state()
                q_start = int(state.get("quiet_start_hour", 22))
                q_end = int(state.get("quiet_end_hour", 8))
                quiet_now = is_hour_quiet(cur_hour, q_start, q_end)

                swim = state["today_swim"]
                if (
                    not quiet_now
                    and swim.get("scheduled")
                    and not swim.get("asked")
                    and swim.get("status") is None
                    and cur_hour >= SWIM_ASK_HOUR
                ):
                    swim["asked"] = True
                    send_swim_prompt = True

                if state.get("checkin_enabled", True) and not quiet_now:
                    hours = sorted({int(h) for h in (state.get("checkin_hours") or [10, 14, 18, 21]) if 0 <= int(h) <= 23})
                    prompted = [int(h) for h in (state.get("prompted_hours_today") or [])]
                    if cur_hour in hours and cur_hour not in prompted:
                        prompted.append(cur_hour)
                        state["prompted_hours_today"] = prompted
                        has_pending_musts = any(not done for done in (state.get("must_habits") or {}).values())
                        has_pending_tasks = (not state.get("daily_tasks")) or any(not t.get("done") for t in state.get("daily_tasks", []))
                        bank = state["today_bank_habit"]
                        if cur_hour >= MIDDAY_ASSIGN_HOUR and state.get("midday_prompted_date") != today:
                            state["midday_prompted_date"] = today
                            if bank.get("text") and not bank.get("assigned") and not bank.get("done"):
                                bank["assigned"] = True
                                assigned_bank_text = bank["text"]
                        if has_pending_musts or has_pending_tasks or assigned_bank_text:
                            send_work_prompt = True

                save_state(state)

            if send_swim_prompt:
                snap = await get_fresh_snapshot()
                msg = await generate_reply(
                    "[CHECK-IN] Calmly check if they made their scheduled morning swim/session today. They can reply naturally in plain words—do NOT mention slash commands.",
                    snap,
                    brain_lock,
                    smart=False,
                )
                await send_tg_safe(msg, silent=True, voice_mood=snap["mood"], event_kind="checkin")

            if send_work_prompt:
                snap = await get_fresh_snapshot()
                parts = [f"It's {cur_hour:02d}:00 — check in sharply on what's still undone today and push them to execute right now."]
                if snap["needs_daily_specific_task"]:
                    parts.append("They STILL haven't set today's unique specific task.")
                if assigned_bank_text:
                    parts.append(f"You also assigned today's bonus habit from the bank: '{assigned_bank_text}'.")
                msg = await generate_reply(
                    "[PROACTIVE CHECK-IN] " + " ".join(parts),
                    snap,
                    brain_lock,
                    smart=False,
                )
                await send_tg_safe(msg, silent=False, voice_mood=snap["mood"], event_kind="checkin")
        except Exception as e:
            print(f"[CHECKIN LOOP ERROR] {e}", flush=True)


# --- Telegram Security ---
def is_authorized(update: Update) -> bool:
    return bool(ALLOWED_USER_ID) and str(update.effective_user.id) == ALLOWED_USER_ID


# --- Telegram Commands ---
async def cmd_help(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    await update.message.reply_text(
        "Jealous AI Enforcer (Phase 3)\n"
        "/today (or /tasks) — Full dashboard, Anki, Mood & Catastrophes\n"
        "/add <task> | /del <num> — Add or remove today's daily task\n"
        "/must [add <label> | del <key>] — Add or remove Everyday MUST habits\n"
        "/done <num | habit_key> — Complete task or MUST habit\n"
        "/weight <num> [kg|lbs] — Log weight (100 kg goal, writes notepad)\n"
        "/countries [what you learned] — Log dated geography progress\n"
        "/swim [yes|no|rest] — Log Mon/Wed/Fri swim attendance\n"
        "/workout [push|pull|legs|rest|done] — Set or finish workout\n"
        "/bank [add <text> | del <num> | pick | done] — Habit bank\n"
        "/plan [add <text> | done <num> | del <num>] — Future plans\n"
        "/doghouse [status|off] — Doghouse status (send a photo to earn out!)\n"
        "/voice | /say <text> — Toggle TTS voice notes / test voice\n"
        "/ambush [text] — Trigger iPhone speaker + notification roast\n"
        "/enforcer | /kill <app> | /stop | /calm | /forget | /clear\n"
        "/checkin [on|off | hours 9,13,17,21 | quiet 22 8] — AI nag schedule"
    )


async def cmd_myid(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    await update.message.reply_text(f"Your Telegram User ID is: {update.effective_user.id}")


async def cmd_today(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    snap = await get_fresh_snapshot()
    state = load_state()
    watching = ", ".join(active_sessions.keys()) if active_sessions else "Nothing"
    enforcer = "ON" if state.get("enforcer_enabled", True) else "OFF (roast-only)"
    voice = "ON" if state.get("voice_enabled", True) else "OFF"
    doghouse = f"ACTIVE ({snap['doghouse_reason']})" if snap["doghouse"] else "OFF"

    lines = [
        f"Mood: {snap['mood']}/100 | Doghouse: {doghouse}",
        f"Kill Switch: {enforcer} | Voice Notes: {voice} | Active: {watching}",
        "",
        "EVERYDAY MUST HABITS:",
    ]
    for k, label in snap["must_habit_defs"].items():
        mark = "[x]" if snap["must_habits"].get(k) else "[ ]"
        extra = ""
        if k == "spanish" and snap["anki"].get("available"):
            a = snap["anki"]
            extra = f" — {a['total_due']} due ({a['review_due']} rev + {a['learn_due']} learn), {a['reviewed_today']} today"
        elif k == "weight" and snap["latest_weight"]:
            w = snap["latest_weight"]
            extra = f" — {w['kg']:.1f} kg ({w['lbs']:.1f} lbs)"
        elif k == "countries" and snap.get("latest_countries"):
            c = snap["latest_countries"]
            extra = f" — last ({c['date']}): {c['note']}"
        lines.append(f"  {mark} {label} ({k}){extra}")

    lines.append("")
    lines.append("TODAY'S SPECIFIC TASKS (min 1 unique/day):")
    if snap["daily_tasks"]:
        for idx, t in enumerate(snap["daily_tasks"], start=1):
            lines.append(f"  {idx}. {'[x]' if t['done'] else '[ ]'} {t['text']}")
    else:
        lines.append("  [!] NONE SET YET — use /add <task>")

    bank = snap["today_bank_habit"]
    if bank.get("text"):
        bstatus = "[x]" if bank.get("done") else ("[assigned]" if bank.get("assigned") else "[suggested]")
        lines.append(f"\nDAILY BANK HABIT: {bstatus} {bank['text']}")

    swim = snap["today_swim"]
    if swim.get("scheduled"):
        lines.append(f"SWIM (M/W/F 5:30 AM): {swim.get('status') or 'not logged'} (/swim yes|no)")

    wk = snap["today_workout"]
    last_wk = snap.get("last_workout")
    prev_str = f" (prev: {last_wk['plan']} on {last_wk['date']})" if last_wk else ""
    lines.append(
        f"WORKOUT: {wk.get('plan') or 'not set'} — {'DONE' if wk.get('done') else 'pending'}{prev_str} (/workout push|pull|rest|done)"
    )

    lines.append(f"\nGOODNESSES ({len(snap['goodnesses'])}):")
    for g in snap["goodnesses"][-5:]:
        lines.append(f"  + [{g['time']}] {g['text']}")
    if not snap["goodnesses"]:
        lines.append("  (none yet)")

    lines.append(f"CATASTROPHES ({len(snap['catastrophes'])}):")
    for c in snap["catastrophes"][-5:]:
        lines.append(f"  - [{c['time']}] {c['text']}")
    if not snap["catastrophes"]:
        lines.append("  (clean so far)")

    await update.message.reply_text("\n".join(lines))


async def cmd_add(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    task_text = " ".join(context.args).strip()
    if not task_text:
        await update.message.reply_text("Usage: /add Finish chapter 3 notes")
        return

    async with brain_lock:
        state = load_state()
        state["daily_tasks"].append({"text": task_text, "done": False})
        save_state(state)
    snap = await get_fresh_snapshot()

    reply = await generate_reply(
        f"[EVENT] User set today's specific task: '{task_text}'. Acknowledge it briefly like a strict older brother.",
        snap,
        brain_lock,
        smart=False,
    )
    await update.message.reply_text(reply)


async def cmd_del(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args or not context.args[0].isdigit():
        await update.message.reply_text("Usage: /del 1 (use /today to see task numbers)")
        return
    idx = int(context.args[0]) - 1
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["daily_tasks"]):
            await update.message.reply_text("That task number doesn't exist.")
            return
        removed = state["daily_tasks"].pop(idx)
        save_state(state)
    await update.message.reply_text(f"Removed today's task: {removed['text']}")


async def cmd_must(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    args = context.args
    async with brain_lock:
        state = load_state()
        defs = state.get("must_habit_defs", {})
        if not args:
            lines = ["EVERYDAY MUST HABITS:"]
            for k, label in defs.items():
                mark = "[x]" if state["must_habits"].get(k) else "[ ]"
                lines.append(f"  {mark} {label} (key: {k})")
            lines.append("\nCommands: /must add <label>  |  /must del <key_or_name>")
            await update.message.reply_text("\n".join(lines))
            return
        sub = args[0].lower()
        if sub == "add" and len(args) > 1:
            label = " ".join(args[1:]).strip()
            res = add_must_habit_def(state, label)
            if not res:
                await update.message.reply_text("Couldn't add MUST habit (empty or already exists).")
                return
            save_state(state)
            await update.message.reply_text(f"Added Everyday MUST habit: {res[1]} (key: {res[0]})")
            return
        if sub == "del" and len(args) > 1:
            target = " ".join(args[1:]).strip()
            res = remove_must_habit_def(state, target)
            if not res:
                await update.message.reply_text(f"No MUST habit matched '{target}'.")
                return
            save_state(state)
            await update.message.reply_text(f"Removed Everyday MUST habit: {res[1]} ({res[0]})")
            return
    await update.message.reply_text("Usage: /must [add <label> | del <key_or_name>]")


async def cmd_done(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args:
        await update.message.reply_text(
            "Usage: /done 1  OR  /done <habit_key | bank | workout>"
        )
        return

    arg = " ".join(context.args).strip().lower()
    completed_label = None
    async with brain_lock:
        state = load_state()
        defs = state.get("must_habit_defs", {})
        must_key = resolve_must_key(state, arg)
        if arg.isdigit():
            idx = int(arg) - 1
            if idx < 0 or idx >= len(state["daily_tasks"]):
                await update.message.reply_text("That task number doesn't exist.")
                return
            t = state["daily_tasks"][idx]
            if not t["done"]:
                t["done"] = True
                apply_mood_credit(state, f"task:{t['text']}", 10)
                log_goodness(state, f"Task done: {t['text']}")
            completed_label = t["text"]
        elif must_key and must_key in defs:
            if not state["must_habits"].get(must_key):
                state["must_habits"][must_key] = True
                apply_mood_credit(state, f"habit:{must_key}", 10)
                log_goodness(state, f"MUST habit: {defs[must_key]}")
            completed_label = defs[must_key]
        elif arg == "bank":
            bank = state["today_bank_habit"]
            if bank.get("text") and not bank.get("done"):
                bank["done"] = True
                bank["assigned"] = True
                apply_mood_credit(state, "bank", 10)
                log_goodness(state, f"Bank habit: {bank['text']}")
            completed_label = bank.get("text") or "Bank habit"
        elif arg == "workout":
            wk = state["today_workout"]
            mark_workout_done(state)
            completed_label = f"Workout ({wk['plan']})"
        else:
            await update.message.reply_text(
                "Unknown item. Use a task number (/done 1), a MUST key (/must), bank, or workout."
            )
            return
        save_state(state)

    snap = await get_fresh_snapshot()
    reply = await generate_reply(
        f"[EVENT] User completed '{completed_label}'. Mood is now {snap['mood']}/100. Give a brief, unsentimental strict-brother acknowledgment.",
        snap,
        brain_lock,
        smart=False,
    )
    await send_reply_maybe_voice(update, reply, snap["mood"], event_kind="done")


async def cmd_weight(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args:
        entries = load_weight_log()
        if not entries:
            await update.message.reply_text("Usage: /weight 104.5  OR  /weight 230 lbs (Goal: 100.0 kg)")
            return
        latest = entries[-1]
        await update.message.reply_text(
            f"Latest ({latest['date']}): {latest['kg']:.1f} kg ({latest['lbs']:.1f} lbs)\n"
            f"Goal: {WEIGHT_GOAL_KG:.1f} kg | Delta: {latest['kg'] - WEIGHT_GOAL_KG:+.1f} kg\n"
            "Log today with: /weight <number> [kg|lbs]"
        )
        return

    raw = " ".join(context.args)
    async with brain_lock:
        state = load_state()
        res = record_weight(state, raw)
        if not res:
            await update.message.reply_text("Couldn't parse weight. Example: /weight 104.2  or  /weight 230 lbs")
            return
        apply_mood_credit(state, "habit:weight", 5)
        save_state(state)

    e = res["entry"]
    prev_note = f" (prev: {res['prev_kg']:.1f} kg)" if res["prev_kg"] else ""
    await update.message.reply_text(
        f"Logged in weight notepad: {e['kg']:.1f} kg ({e['lbs']:.1f} lbs){prev_note}\n"
        f"Goal: {WEIGHT_GOAL_KG:.1f} kg | Delta: {res['delta_kg']:+.1f} kg"
    )


async def cmd_countries(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args:
        entries = load_countries_log()
        if not entries:
            await update.message.reply_text("No countries progress logged yet. Example: /countries Finished Europe's map")
            return
        lines = ["RECENT COUNTRIES PROGRESS:"]
        for e in entries[-10:]:
            lines.append(f"  • [{e['date']}] {e['note']}")
        lines.append("\nLog new milestone: /countries <what you learned>")
        await update.message.reply_text("\n".join(lines))
        return

    note = " ".join(context.args).strip()
    async with brain_lock:
        state = load_state()
        res = record_countries_progress(state, note)
        if not res:
            await update.message.reply_text("Usage: /countries Finished Europe's map")
            return
        if not res["was_done"]:
            apply_mood_credit(state, "habit:countries", 10)
        save_state(state)

    await update.message.reply_text(
        f"Logged in countries notepad [{res['entry']['date']}]: {res['entry']['note']}\n"
        f"Mood: {state['mood']}/100"
    )


async def cmd_swim(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    arg = context.args[0].strip().lower() if context.args else ""
    if arg not in ("yes", "no", "rest"):
        await update.message.reply_text("Usage: /swim yes  |  /swim no  |  /swim rest")
        return

    status_map = {"yes": "attended", "no": "missed", "rest": "rested"}
    status = status_map[arg]
    async with brain_lock:
        state = load_state()
        mark_swim_status(state, status)
        save_state(state)

    snap = await get_fresh_snapshot()
    reply = await generate_reply(
        f"[EVENT] User logged swimming status as '{status}'. Respond calmly (NO yelling for swimming).",
        snap,
        brain_lock,
        smart=False,
    )
    await update.message.reply_text(reply)


async def cmd_workout(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args:
        snap = await get_fresh_snapshot()
        wk = snap["today_workout"]
        last_wk = snap.get("last_workout")
        await update.message.reply_text(
            f"Today's workout: {wk.get('plan') or 'Not set'} ({'DONE' if wk.get('done') else 'pending'})\n"
            f"Last logged: {last_wk['plan'] + ' on ' + last_wk['date'] if last_wk else 'None'}\n"
            "Set/complete: /workout push | pull | legs | rest | done"
        )
        return

    arg = " ".join(context.args).strip()
    low = arg.lower()
    async with brain_lock:
        state = load_state()
        wk = state["today_workout"]
        if low == "done":
            if mark_workout_done(state):
                msg = f"Marked {wk['plan']} DONE. Mood: {state['mood']}/100."
            else:
                msg = f"{wk.get('plan') or 'Workout'} is already marked done today (Mood unchanged at {state['mood']}/100)."
        elif low == "rest":
            wk["plan"] = "Rest"
            wk["done"] = True
            state["last_workout"] = {"date": today_str(), "plan": "Rest"}
            msg = "Logged today as a Rest day."
        else:
            wk["plan"] = arg.title()
            wk["done"] = False
            msg = f"Workout plan set to: {wk['plan']}. Mark finished with /workout done."
        save_state(state)
    await update.message.reply_text(msg)


async def cmd_bank(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    args = context.args
    async with brain_lock:
        state = load_state()
        bank = state["habit_bank"]
        today_b = state["today_bank_habit"]

        if not args:
            lines = [f"Today's bank habit: {today_b.get('text') or 'None'} ({'DONE' if today_b.get('done') else 'pending'})\n", "HABIT BANK:"]
            for idx, item in enumerate(bank, start=1):
                lines.append(f"  {idx}. {item}")
            lines.append("\nCommands: /bank add <habit> | /bank del <num> | /bank pick | /bank done")
            await update.message.reply_text("\n".join(lines))
            return

        sub = args[0].lower()
        if sub == "add" and len(args) > 1:
            text = " ".join(args[1:]).strip()
            bank.append(text)
            save_state(state)
            await update.message.reply_text(f"Added to Habit Bank: '{text}'")
            return
        if sub == "del" and len(args) > 1 and args[1].isdigit():
            idx = int(args[1]) - 1
            if 0 <= idx < len(bank):
                removed = bank.pop(idx)
                save_state(state)
                await update.message.reply_text(f"Removed from Habit Bank: '{removed}'")
                return
            await update.message.reply_text("Invalid bank habit number.")
            return
        if sub == "pick":
            if bank:
                choices = [h for h in bank if h != today_b.get("text")] or bank
                state["today_bank_habit"] = {"text": random.choice(choices), "assigned": True, "done": False}
                save_state(state)
                await update.message.reply_text(f"Today's assigned bank habit: {state['today_bank_habit']['text']}")
                return
        if sub == "done":
            if today_b.get("text") and not today_b.get("done"):
                today_b["done"] = True
                today_b["assigned"] = True
                state["mood"] = max(BASELINE_MOOD - 5, state["mood"] - 10)
                log_goodness(state, f"Bank habit: {today_b['text']}")
                save_state(state)
            await update.message.reply_text(f"Bank habit done! Mood: {state['mood']}/100.")
            return
    await update.message.reply_text("Usage: /bank [add <text> | del <num> | pick | done]")


async def cmd_plan(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    args = context.args
    async with brain_lock:
        state = load_state()
        plans = state["future_plans"]
        if not args:
            if not plans:
                await update.message.reply_text("No future plans saved yet. Use /plan add <plan>")
                return
            lines = ["FUTURE PLANS:"]
            for idx, p in enumerate(plans, start=1):
                lines.append(f"  {idx}. {'[x]' if p.get('done') else '[ ]'} {p['text']}")
            lines.append("\nCommands: /plan add <text> | /plan done <num> | /plan del <num>")
            await update.message.reply_text("\n".join(lines))
            return

        sub = args[0].lower()
        if sub == "add" and len(args) > 1:
            text = " ".join(args[1:]).strip()
            plans.append({"text": text, "done": False, "created": today_str()})
            save_state(state)
            await update.message.reply_text(f"Saved future plan: '{text}'")
            return
        if sub in ("done", "del") and len(args) > 1 and args[1].isdigit():
            idx = int(args[1]) - 1
            if 0 <= idx < len(plans):
                if sub == "done":
                    plans[idx]["done"] = True
                    log_goodness(state, f"Future plan completed: {plans[idx]['text']}")
                    msg = f"Completed plan: {plans[idx]['text']}"
                else:
                    removed = plans.pop(idx)
                    msg = f"Deleted plan: {removed['text']}"
                save_state(state)
                await update.message.reply_text(msg)
                return
    await update.message.reply_text("Usage: /plan [add <text> | done <num> | del <num>]")


async def cmd_doghouse(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    arg = context.args[0].lower() if context.args else "status"
    async with brain_lock:
        state = load_state()
        if arg == "off":
            state["doghouse"] = False
            state["doghouse_reason"] = None
            if state["mood"] >= DOGHOUSE_MOOD_THRESHOLD:
                state["mood"] = 60
            save_state(state)
            await update.message.reply_text("Doghouse override cleared. Stay sharp.")
            return
        if arg == "on":
            state["doghouse"] = True
            state["doghouse_reason"] = "Manual activation"
            save_state(state)
            await update.message.reply_text("Doghouse Mode ACTIVE: allowlisted apps kill in 8s until you send a work photo.")
            return
        status = f"ACTIVE ({state.get('doghouse_reason')})" if state.get("doghouse") else "OFF"
    await update.message.reply_text(
        f"Doghouse Mode: {status}\n"
        "Triggers at Mood >= 85 or 3+ kills/day. Send a photo of real work anytime to earn Mood drop & unlock."
    )


async def cmd_voice(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    async with brain_lock:
        state = load_state()
        new_val = not state.get("voice_enabled", True)
        state["voice_enabled"] = new_val
        save_state(state)
    await update.message.reply_text(f"Telegram TTS voice notes: {'ON' if new_val else 'OFF'}")


async def cmd_say(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    text = " ".join(context.args).strip() or "Put your phone down and get back to your tasks."
    ogg = await synthesize_voice_ogg(text, load_state()["mood"])
    if ogg:
        await update.message.reply_voice(voice=io.BytesIO(ogg), caption=text)
    else:
        await update.message.reply_text("TTS synthesis failed.")


async def cmd_ambush(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    snap = await get_fresh_snapshot()
    msg = " ".join(context.args).strip() or "Put your phone down and finish what you started."
    ok, detail = await trigger_iphone_ambush(f"Pocket Goggins · Mood {snap['mood']}/100", msg)
    await update.message.reply_text("Ambush fired on iPhone!" if ok else f"Ambush failed: {detail}")


async def cmd_calm(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    async with brain_lock:
        state = load_state()
        if state.get("doghouse"):
            await update.message.reply_text(
                "Nice try. You're in Doghouse Mode—send a Vision photo proof of real work (or use /doghouse off if testing)."
            )
            return
        state["mood"] = BASELINE_MOOD
        save_state(state)
    await update.message.reply_text(f"Mood reset to {BASELINE_MOOD}/100. Your habits and tasks stay.")


async def cmd_enforcer(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    async with brain_lock:
        state = load_state()
        new_val = not state.get("enforcer_enabled", True)
        state["enforcer_enabled"] = new_val
        save_state(state)
    status = "ON — auto-kill active." if new_val else "OFF — roast-only mode."
    await update.message.reply_text(f"iPhone Kill Switch is now {status}")


async def cmd_kill(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    if not context.args:
        allowed = ", ".join(sorted(IPHONE_KILL_ALLOWLIST.keys()))
        await update.message.reply_text(f"Usage: /kill Instagram\nAllowed apps: {allowed}")
        return
    ok, msg, ssh_down = await kill_iphone_app(context.args[0])
    if ok:
        await update.message.reply_text(f"Executed: {msg} Stay off it.")
    elif ssh_down:
        await update.message.reply_text(f"iPhone SSH unreachable ({msg}). If you rebooted, re-run NathanLR & check Tailscale.")
    else:
        await update.message.reply_text(f"Kill failed: {msg}")


async def cmd_stop(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    count = len(active_sessions)
    for info in list(active_sessions.values()):
        info["task"].cancel()
    active_sessions.clear()
    await update.message.reply_text(f"Stopped {count} active nagging timer(s).")


async def cmd_forget(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    async with brain_lock:
        state = load_state()
        state["history"] = []
        state["recent_opens"] = {}
        save_state(state)
    await update.message.reply_text("Chat memory wiped.")


async def cmd_checkin(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    args = [a.strip() for a in (context.args or []) if a.strip()]
    async with brain_lock:
        state = load_state()
        if args:
            sub = args[0].lower()
            if sub == "off":
                state["checkin_enabled"] = False
            elif sub == "on":
                state["checkin_enabled"] = True
            elif sub == "hours" and len(args) >= 2:
                parsed = []
                for part in ",".join(args[1:]).split(","):
                    part = part.strip()
                    if part.isdigit():
                        parsed.append(max(0, min(23, int(part))))
                if parsed:
                    state["checkin_hours"] = sorted(set(parsed))
                    state["checkin_enabled"] = True
            elif sub == "quiet" and len(args) >= 3 and args[1].isdigit() and args[2].isdigit():
                state["quiet_start_hour"] = max(0, min(23, int(args[1])))
                state["quiet_end_hour"] = max(0, min(23, int(args[2])))
            save_state(state)

        enabled = "ON" if state.get("checkin_enabled", True) else "OFF"
        hrs = ", ".join(f"{int(h):02d}:00" for h in state.get("checkin_hours", [10, 14, 18, 21]))
        qs = int(state.get("quiet_start_hour", 22))
        qe = int(state.get("quiet_end_hour", 8))

    await update.message.reply_text(
        f"Check-ins: {enabled}\nHours: {hrs}\nDo Not Disturb: {qs:02d}:00 -> {qe:02d}:00\n"
        "Change with `/checkin off`, `/checkin hours 9,12,16,20`, or `/checkin quiet 22 8`."
    )


async def cmd_clear(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    async with brain_lock:
        state = load_state()
        state["daily_tasks"] = []
        state["mood"] = BASELINE_MOOD
        state["doghouse"] = False
        state["doghouse_reason"] = None
        state["history"] = []
        state["recent_opens"] = {}
        save_state(state)
    await update.message.reply_text(f"Daily tasks & memory wiped; Mood reset to {BASELINE_MOOD}/100.")


async def _evaluate_and_apply_vision_proof(raw_bytes: bytes, caption: str) -> dict:
    """Shared anti-duplicate/cooldown Vision Proof pipeline for Telegram & App."""
    image_hash = hashlib.sha256(raw_bytes).hexdigest()
    async with brain_lock:
        state = load_state()
        block_reason = check_proof_eligibility(state, image_hash)
        cur_mood = state["mood"]
        cur_doghouse = bool(state.get("doghouse", False))

    if block_reason:
        return {
            "approved": False,
            "mood_drop": 0,
            "mood": cur_mood,
            "doghouse": cur_doghouse,
            "was_doghouse": False,
            "model_used": "guard",
            "summary": "Proof blocked (duplicate/cooldown)",
            "reply": block_reason,
        }

    snap = await get_fresh_snapshot()
    verdict, model_used = await judge_vision_proof(raw_bytes, caption, snap)
    if verdict.approved:
        async with brain_lock:
            state = load_state()
            recheck_reason = check_proof_eligibility(state, image_hash)
            if recheck_reason:
                return {
                    "approved": False,
                    "mood_drop": 0,
                    "mood": state["mood"],
                    "doghouse": bool(state.get("doghouse", False)),
                    "was_doghouse": False,
                    "model_used": "guard",
                    "summary": "Proof blocked (concurrent duplicate/cooldown)",
                    "reply": recheck_reason,
                }
            drop, new_mood, was_doghouse = apply_vision_proof_result(
                state, image_hash, verdict.mood_drop, verdict.activity_summary
            )
            save_state(state)
        return {
            "approved": True,
            "mood_drop": drop,
            "mood": new_mood,
            "doghouse": False,
            "was_doghouse": was_doghouse,
            "model_used": model_used,
            "summary": verdict.activity_summary,
            "reply": verdict.reply,
        }
    return {
        "approved": False,
        "mood_drop": 0,
        "mood": snap["mood"],
        "doghouse": bool(snap["doghouse"]),
        "was_doghouse": False,
        "model_used": model_used,
        "summary": verdict.activity_summary,
        "reply": verdict.reply,
    }


# --- Photo Proof-of-Work Handler ---
async def handle_photo(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        return
    await context.bot.send_chat_action(chat_id=update.effective_chat.id, action="typing")
    photo = update.message.photo[-1]
    tg_file = await context.bot.get_file(photo.file_id)
    raw_bytes = bytes(await tg_file.download_as_bytearray())
    caption = (update.message.caption or "").strip()

    res = await _evaluate_and_apply_vision_proof(raw_bytes, caption)
    if res["approved"]:
        badge = f"[Proof Approved | Mood -{res['mood_drop']} -> {res['mood']}/100 | {res['model_used']}]"
        if res["was_doghouse"]:
            badge += "\n[DOGHOUSE CLEARED]"
        await update.message.reply_text(f"{badge}\n{res['reply']}")
    else:
        await update.message.reply_text(f"[Proof Rejected | {res['model_used']}]\n{res['reply']}")


async def handle_chat(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not is_authorized(update):
        if not ALLOWED_USER_ID:
            await update.message.reply_text("Send /myid first to lock this bot to your account.")
        return

    snap = await get_fresh_snapshot()
    reply, updates, new_mood = await process_natural_chat(update.message.text, snap, brain_lock)
    if updates:
        reply = f"{reply}\n\n[Updated: {' | '.join(updates)} | Mood: {new_mood}/100]"
    await send_reply_maybe_voice(update, reply, new_mood, event_kind="chat")


# --- Wire Up Telegram + FastAPI Together ---
tg_app = (
    Application.builder()
    .token(TELEGRAM_TOKEN)
    .connect_timeout(20)
    .read_timeout(20)
    .build()
)
for cmd, fn in (
    ("start", cmd_help),
    ("help", cmd_help),
    ("myid", cmd_myid),
    ("today", cmd_today),
    ("tasks", cmd_today),
    ("add", cmd_add),
    ("del", cmd_del),
    ("must", cmd_must),
    ("done", cmd_done),
    ("weight", cmd_weight),
    ("countries", cmd_countries),
    ("swim", cmd_swim),
    ("workout", cmd_workout),
    ("bank", cmd_bank),
    ("plan", cmd_plan),
    ("plans", cmd_plan),
    ("doghouse", cmd_doghouse),
    ("voice", cmd_voice),
    ("say", cmd_say),
    ("ambush", cmd_ambush),
    ("calm", cmd_calm),
    ("enforcer", cmd_enforcer),
    ("kill", cmd_kill),
    ("stop", cmd_stop),
    ("forget", cmd_forget),
    ("checkin", cmd_checkin),
    ("clear", cmd_clear),
):
    tg_app.add_handler(CommandHandler(cmd, fn))

tg_app.add_handler(MessageHandler(filters.PHOTO, handle_photo))
tg_app.add_handler(MessageHandler(filters.TEXT & ~filters.COMMAND, handle_chat))


@asynccontextmanager
async def lifespan(app: FastAPI):
    setup_ssh_key()
    await tg_app.initialize()
    await tg_app.start()
    await tg_app.updater.start_polling(drop_pending_updates=True)
    bg_tasks.append(asyncio.create_task(mood_decay_loop()))
    bg_tasks.append(asyncio.create_task(daily_checkin_loop()))
    yield
    for t in bg_tasks:
        t.cancel()
    bg_tasks.clear()
    for info in list(active_sessions.values()):
        info["task"].cancel()
    active_sessions.clear()
    await tg_app.updater.stop()
    await tg_app.stop()
    await tg_app.shutdown()


app = FastAPI(title="Pocket Goggins Brain v6", lifespan=lifespan)


# --- Pydantic Models ---
class ActivityEvent(BaseModel):
    device: str
    app: str
    status: str = "opened"
    duration_mins: int = 1


class TextPayload(BaseModel):
    text: str


class WeightPayload(BaseModel):
    value: str


class SwimPayload(BaseModel):
    status: str  # attended | missed | rested


class WorkoutPayload(BaseModel):
    plan: str
    done: bool = False


# --- REST API Endpoints (for Shortcuts, Mac Snitch, and Upcoming Native Mac & iOS Apps) ---
@app.get("/health")
async def health():
    snap = await get_fresh_snapshot()
    state = load_state()
    return {
        "status": "alive",
        "version": "6.0",
        "mood": snap["mood"],
        "doghouse": snap["doghouse"],
        "kills_today": snap["kills_today"],
        "enforcer_enabled": state.get("enforcer_enabled", True),
        "voice_enabled": state.get("voice_enabled", True),
        "last_reset_date": state.get("last_reset_date"),
        "daily_tasks_count": len(snap["daily_tasks"]),
        "anki_spanish_due": snap["anki"].get("total_due") if snap["anki"].get("available") else None,
        "memory_msgs": len(snap["history"]),
        "active_sessions": list(active_sessions.keys()),
    }


@app.get("/api/dashboard")
async def api_dashboard():
    snap = await get_fresh_snapshot()
    state = load_state()
    return {
        "mood": snap["mood"],
        "doghouse": snap["doghouse"],
        "doghouse_reason": snap["doghouse_reason"],
        "kills_today": snap["kills_today"],
        "enforcer_enabled": state.get("enforcer_enabled", True),
        "voice_enabled": state.get("voice_enabled", True),
        "must_habits": [
            {"key": k, "label": label, "done": bool(snap["must_habits"].get(k))}
            for k, label in snap["must_habit_defs"].items()
        ],
        "daily_tasks": snap["daily_tasks"],
        "needs_daily_specific_task": snap["needs_daily_specific_task"],
        "today_bank_habit": snap["today_bank_habit"],
        "habit_bank": state.get("habit_bank", []),
        "today_swim": snap["today_swim"],
        "today_workout": snap["today_workout"],
        "last_workout": snap["last_workout"],
        "anki_spanish": snap["anki"],
        "weight_goal_kg": WEIGHT_GOAL_KG,
        "latest_weight": snap["latest_weight"],
        "weight_history": load_weight_log()[-30:],
        "latest_countries": snap.get("latest_countries"),
        "countries_history": load_countries_log()[-30:],
        "future_plans": snap["future_plans"],
        "catastrophes": snap["catastrophes"],
        "goodnesses": snap["goodnesses"],
        "active_sessions": list(active_sessions.keys()),
        "latest_mac_alert": latest_mac_alert,
        "checkin_enabled": state.get("checkin_enabled", True),
        "checkin_hours": state.get("checkin_hours", [10, 14, 18, 21]),
        "quiet_start_hour": state.get("quiet_start_hour", 22),
        "quiet_end_hour": state.get("quiet_end_hour", 8),
        "quiet_silences_distractions": state.get("quiet_silences_distractions", False),
    }


@app.post("/api/tasks")
async def api_add_task(payload: TextPayload):
    async with brain_lock:
        state = load_state()
        state["daily_tasks"].append({"text": payload.text.strip(), "done": False})
        save_state(state)
    return {"ok": True}


@app.post("/api/tasks/{idx}/done")
async def api_done_task(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["daily_tasks"]):
            raise HTTPException(status_code=404, detail="Task not found")
        t = state["daily_tasks"][idx]
        if not t["done"]:
            t["done"] = True
            apply_mood_credit(state, f"task:{t['text']}", 10)
            log_goodness(state, f"Task done: {t['text']}")
            save_state(state)
    return {"ok": True, "mood": state["mood"]}


@app.post("/api/tasks/{idx}/toggle")
async def api_toggle_task(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["daily_tasks"]):
            raise HTTPException(status_code=404, detail="Task not found")
        t = state["daily_tasks"][idx]
        if t["done"]:
            t["done"] = False
            revert_mood_credit(state, f"task:{t['text']}")
            remove_matching_goodness(state, f"Task done: {t['text']}")
        else:
            t["done"] = True
            apply_mood_credit(state, f"task:{t['text']}", 10)
            log_goodness(state, f"Task done: {t['text']}")
        save_state(state)
    return {"ok": True, "done": t["done"], "mood": state["mood"]}


@app.delete("/api/tasks/{idx}")
async def api_delete_task(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["daily_tasks"]):
            raise HTTPException(status_code=404, detail="Task not found")
        removed = state["daily_tasks"].pop(idx)
        save_state(state)
    return {"ok": True, "removed": removed["text"]}


@app.post("/api/musts")
async def api_add_must(payload: TextPayload):
    async with brain_lock:
        state = load_state()
        res = add_must_habit_def(state, payload.text)
        if not res:
            raise HTTPException(status_code=400, detail="Invalid or duplicate MUST habit")
        save_state(state)
    return {"ok": True, "key": res[0], "label": res[1]}


@app.delete("/api/musts/{target}")
async def api_delete_must(target: str):
    async with brain_lock:
        state = load_state()
        res = remove_must_habit_def(state, target)
        if not res:
            raise HTTPException(status_code=404, detail="MUST habit not found")
        save_state(state)
    return {"ok": True, "key": res[0], "label": res[1]}


@app.post("/api/habits/{key}/done")
async def api_done_habit(key: str):
    async with brain_lock:
        state = load_state()
        defs = state.get("must_habit_defs", {})
        resolved = resolve_must_key(state, key)
        if not resolved or resolved not in defs:
            raise HTTPException(status_code=404, detail="Unknown habit key")
        if not state["must_habits"].get(resolved):
            state["must_habits"][resolved] = True
            apply_mood_credit(state, f"habit:{resolved}", 10)
            log_goodness(state, f"MUST habit: {defs[resolved]}")
            save_state(state)
    return {"ok": True, "mood": state["mood"]}


@app.post("/api/habits/{key}/toggle")
async def api_toggle_habit(key: str):
    async with brain_lock:
        state = load_state()
        defs = state.get("must_habit_defs", {})
        resolved = resolve_must_key(state, key)
        if not resolved or resolved not in defs:
            raise HTTPException(status_code=404, detail="Unknown habit key")
        cur = bool(state["must_habits"].get(resolved))
        state["must_habits"][resolved] = not cur
        if cur:
            revert_mood_credit(state, f"habit:{resolved}")
            remove_matching_goodness(state, f"MUST habit: {defs[resolved]}")
        else:
            apply_mood_credit(state, f"habit:{resolved}", 10)
            log_goodness(state, f"MUST habit: {defs[resolved]}")
        save_state(state)
    return {"ok": True, "done": not cur, "mood": state["mood"]}


@app.post("/api/weight")
async def api_log_weight(payload: WeightPayload):
    async with brain_lock:
        state = load_state()
        res = record_weight(state, payload.value)
        if not res:
            raise HTTPException(status_code=400, detail="Invalid weight")
        apply_mood_credit(state, "habit:weight", 5)
        save_state(state)
    return res


@app.post("/api/countries")
async def api_log_countries(payload: TextPayload):
    async with brain_lock:
        state = load_state()
        res = record_countries_progress(state, payload.text)
        if not res:
            raise HTTPException(status_code=400, detail="Countries note cannot be empty")
        if not res["was_done"]:
            apply_mood_credit(state, "habit:countries", 10)
        save_state(state)
    return res


@app.post("/api/swim")
async def api_swim(payload: SwimPayload):
    if payload.status not in ("attended", "missed", "rested"):
        raise HTTPException(status_code=400, detail="status must be attended, missed, or rested")
    async with brain_lock:
        state = load_state()
        mark_swim_status(state, payload.status)
        save_state(state)
    return {"ok": True, "mood": state["mood"]}


@app.post("/api/workout")
async def api_workout(payload: WorkoutPayload):
    async with brain_lock:
        state = load_state()
        state["today_workout"]["plan"] = payload.plan.strip()
        if payload.done:
            mark_workout_done(state, payload.plan)
        save_state(state)
    return {"ok": True, "mood": state["mood"]}


@app.post("/api/bank/add")
async def api_bank_add(payload: TextPayload):
    async with brain_lock:
        state = load_state()
        state["habit_bank"].append(payload.text.strip())
        save_state(state)
    return {"ok": True, "habit_bank": state["habit_bank"]}


@app.post("/api/bank/done")
async def api_bank_done():
    async with brain_lock:
        state = load_state()
        b = state["today_bank_habit"]
        if b.get("text") and not b.get("done"):
            b["done"] = True
            b["assigned"] = True
            apply_mood_credit(state, "bank", 10)
            log_goodness(state, f"Bank habit: {b['text']}")
            save_state(state)
    return {"ok": True, "mood": state["mood"]}


@app.post("/api/bank/toggle")
async def api_bank_toggle():
    async with brain_lock:
        state = load_state()
        b = state["today_bank_habit"]
        if b.get("text"):
            if b.get("done"):
                b["done"] = False
                revert_mood_credit(state, "bank")
                remove_matching_goodness(state, f"Bank habit: {b['text']}")
            else:
                b["done"] = True
                b["assigned"] = True
                apply_mood_credit(state, "bank", 10)
                log_goodness(state, f"Bank habit: {b['text']}")
            save_state(state)
    return {"ok": True, "done": bool(b.get("done")), "mood": state["mood"]}


@app.post("/api/bank/pick")
async def api_bank_pick():
    async with brain_lock:
        state = load_state()
        bank = state.get("habit_bank", [])
        if bank:
            cur = (state.get("today_bank_habit") or {}).get("text")
            choices = [h for h in bank if h != cur] or bank
            state["today_bank_habit"] = {"text": random.choice(choices), "assigned": True, "done": False}
            save_state(state)
    return {"ok": True, "today_bank_habit": state["today_bank_habit"]}


@app.delete("/api/bank/{idx}")
async def api_bank_delete(idx: int):
    async with brain_lock:
        state = load_state()
        bank = state.get("habit_bank", [])
        if idx < 0 or idx >= len(bank):
            raise HTTPException(status_code=404, detail="Bank habit not found")
        removed = bank.pop(idx)
        save_state(state)
    return {"ok": True, "removed": removed}


@app.post("/api/plans")
async def api_plan_add(payload: TextPayload):
    async with brain_lock:
        state = load_state()
        state["future_plans"].append({"text": payload.text.strip(), "done": False, "created": today_str()})
        save_state(state)
    return {"ok": True}


@app.post("/api/plans/{idx}/done")
async def api_plan_done(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["future_plans"]):
            raise HTTPException(status_code=404, detail="Plan not found")
        state["future_plans"][idx]["done"] = True
        log_goodness(state, f"Future plan completed: {state['future_plans'][idx]['text']}")
        save_state(state)
    return {"ok": True}


@app.post("/api/plans/{idx}/toggle")
async def api_plan_toggle(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["future_plans"]):
            raise HTTPException(status_code=404, detail="Plan not found")
        p = state["future_plans"][idx]
        if p.get("done"):
            p["done"] = False
            remove_matching_goodness(state, f"Future plan completed: {p['text']}")
        else:
            p["done"] = True
            log_goodness(state, f"Future plan completed: {p['text']}")
        save_state(state)
    return {"ok": True, "done": p["done"]}


@app.delete("/api/plans/{idx}")
async def api_plan_delete(idx: int):
    async with brain_lock:
        state = load_state()
        if idx < 0 or idx >= len(state["future_plans"]):
            raise HTTPException(status_code=404, detail="Plan not found")
        removed = state["future_plans"].pop(idx)
        save_state(state)
    return {"ok": True, "removed": removed["text"]}


@app.post("/api/enforcer/toggle")
async def api_enforcer_toggle():
    async with brain_lock:
        state = load_state()
        new_val = not state.get("enforcer_enabled", True)
        state["enforcer_enabled"] = new_val
        save_state(state)
    return {"ok": True, "enforcer_enabled": new_val}


class CheckinConfigPayload(BaseModel):
    enabled: bool = True
    hours: list[int] = [10, 14, 18, 21]
    quiet_start: int = 22
    quiet_end: int = 8
    quiet_silences_distractions: bool = False


@app.post("/api/checkin/config")
async def api_checkin_config(payload: CheckinConfigPayload):
    clean_hours = sorted({max(0, min(23, int(h))) for h in payload.hours})
    async with brain_lock:
        state = load_state()
        state["checkin_enabled"] = payload.enabled
        state["checkin_hours"] = clean_hours or [10, 14, 18, 21]
        state["quiet_start_hour"] = max(0, min(23, int(payload.quiet_start)))
        state["quiet_end_hour"] = max(0, min(23, int(payload.quiet_end)))
        state["quiet_silences_distractions"] = bool(payload.quiet_silences_distractions)
        save_state(state)
    return {"ok": True}


@app.post("/api/iphone/ambush")
async def api_iphone_ambush(payload: TextPayload):
    snap = await get_fresh_snapshot()
    ok, detail = await trigger_iphone_ambush(
        f"Pocket Goggins · Mood {snap['mood']}/100",
        payload.text.strip() or "Get back to work.",
    )
    return {"ok": ok, "detail": detail}


@app.post("/api/proof")
async def api_upload_proof(file: UploadFile = File(...), caption: str = Form("")):
    raw_bytes = await file.read()
    res = await _evaluate_and_apply_vision_proof(raw_bytes, caption)
    return {k: res[k] for k in ("approved", "mood_drop", "mood", "doghouse", "model_used", "summary", "reply")}


@app.post("/api/chat")
async def api_chat(payload: TextPayload):
    snap = await get_fresh_snapshot()
    reply, updates, new_mood = await process_natural_chat(payload.text, snap, brain_lock)
    return {
        "reply": reply,
        "updates": updates,
        "mood": new_mood,
        "doghouse": load_state().get("doghouse", False),
    }


@app.post("/activity")
async def report_activity(event: ActivityEvent):
    if not ALLOWED_USER_ID:
        raise HTTPException(status_code=400, detail="ALLOWED_USER_ID not configured yet")

    print(f"[ACTIVITY] {event.device} | {event.app} | {event.status}", flush=True)
    session_key = f"{event.device}:{event.app}"

    if event.status.lower() == "closed":
        session = active_sessions.pop(session_key, None)
        if session:
            session["task"].cancel()
            if session["nags"] > 0:
                snap = await get_fresh_snapshot()
                reply = await generate_reply(
                    f"[EVENT] User finally closed {event.app} on {event.device} after ignoring {session['nags']} warning(s). Give a brief 1-sentence strict-brother comment.",
                    snap,
                    brain_lock,
                    smart=False,
                )
                asyncio.create_task(send_tg_safe(reply, silent=False))
                if event.device.lower() == "mac":
                    record_mac_alert(f"Pocket Goggins · Mood {snap['mood']}/100", reply)
        return {"status": "timer_stopped", "session": session_key}

    old = active_sessions.pop(session_key, None)
    if old:
        old["task"].cancel()

    anki = await asyncio.to_thread(get_anki_spanish_stats)
    async with brain_lock:
        state = load_state()
        sync_anki_completion(state, anki)
        prev = state.get("last_activity")
        open_count = record_open_streak(state, session_key)
        state["mood"] = min(100, state["mood"] + 10)
        state["last_activity"] = event.model_dump()
        log_catastrophe(state, f"Opened {event.app} on {event.device}")
        newly_doghouse = check_doghouse_trigger(state)
        in_doghouse = state.get("doghouse", False)
        save_state(state)
        snap = make_snapshot(state, anki)

    task = asyncio.create_task(nag_loop(session_key, event.device, event.app, in_doghouse))
    active_sessions[session_key] = {"task": task, "nags": 0}

    switch_note = ""
    if prev and prev.get("device") != event.device:
        switch_note = f" Earlier they were caught on {prev['app']} on their {prev['device']}!"

    streak_note = ""
    if open_count >= 2:
        streak_note = f" This is the #{open_count} time they opened {event.app} in the last 10 minutes!"

    doghouse_note = ""
    if in_doghouse:
        doghouse_note = (
            " DOGHOUSE MODE IS ACTIVE: warn them this iPhone app gets killed in 8 seconds until they send Vision photo proof!"
            if event.device.lower() == "iphone"
            else " DOGHOUSE MODE IS ACTIVE (iPhone apps kill on sight, Mac remains read-only)."
        )
    if newly_doghouse:
        doghouse_note = " They JUST crossed into Doghouse Mode!" + doghouse_note

    mac_note = (
        " Mac is strictly READ-ONLY: do NOT threaten or claim you can kill/shut down Mac apps or tabs—tell them to close it."
        if event.device.lower() != "iphone"
        else ""
    )

    prompt = (
        f"[EVENT] User just opened {event.app} on {event.device}.{streak_note}{switch_note}{doghouse_note}{mac_note} "
        "Call them out immediately without repeating previous insults."
    )
    roast = await generate_reply(prompt, snap, brain_lock, smart=False)

    silent_tg = event.device.lower() == "iphone" and not in_doghouse
    asyncio.create_task(send_tg_safe(roast, silent=silent_tg, voice_mood=snap["mood"], event_kind="escalation"))

    return {
        "sent": True,
        "mood": snap["mood"],
        "doghouse": in_doghouse,
        "open_count": open_count,
        "roast": roast,
    }
