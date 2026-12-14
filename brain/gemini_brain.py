import asyncio
import io
import json
import os
import random
import tempfile
import time
import uuid
from typing import Literal

import edge_tts
from google import genai
from google.genai import types
from PIL import Image
from pydantic import BaseModel, Field

from config import (
    FAST_CHAIN,
    GEMINI_API_KEY,
    GEMINI_TIMEOUT_SECS,
    GEMINI_VISION_API_KEY,
    MAX_HISTORY_TURNS,
    QUOTA_COOLDOWN_SECS,
    SMART_CHAIN,
    TTS_VOICE,
    VISION_FALLBACK,
    VISION_FALLBACK_CHAIN,
    VISION_PRIMARY,
    VISION_RETRY_DELAYS,
    VISION_TIMEOUT_SECS,
)
from state import apply_chat_updates, load_state, save_state

chat_client = genai.Client(api_key=GEMINI_API_KEY)
vision_client = genai.Client(api_key=GEMINI_VISION_API_KEY)

model_cooldowns: dict[str, float] = {}

FALLBACK_ROASTS = [
    "Servers are lagging from how often you're slacking. Put the phone down.",
    "Close the app right now. You know what's on your list today.",
    "Still scrolling? Get back to your habits before Doghouse kicks in.",
]


class VisionVerdict(BaseModel):
    approved: bool = Field(description="True only if image genuinely shows productive work, study, reading, coding, workout, or swim.")
    mood_drop: int = Field(description="How much to reduce mood (0 if rejected; 8-15 for quick check/scale, 15-25 for solid study/coding, 25-35 ONLY for heavy gym/pool/major milestone).")
    activity_summary: str = Field(description="Short 3-8 word description of what the user is actually doing in the photo.")
    reply: str = Field(description="1-3 sentence in-character strict-brother/enforcer response reacting to the photo.")


class ChatTurnResult(BaseModel):
    reply: str = Field(description="1-3 sentence strict older-brother/enforcer text response.")
    complete_must_habits: list[str] = Field(default_factory=list, description="Keys or labels of Everyday MUST habits completed today.")
    add_must_habits: list[str] = Field(default_factory=list, description="New Everyday MUST habit labels to add permanently.")
    remove_must_habits: list[str] = Field(default_factory=list, description="Keys or labels of Everyday MUST habits to remove.")
    add_daily_tasks: list[str] = Field(default_factory=list)
    complete_daily_tasks: list[int] = Field(default_factory=list, description="1-based indices of daily_tasks completed.")
    remove_daily_tasks: list[int] = Field(default_factory=list, description="1-based indices of daily_tasks to delete/remove.")
    weight_input: str | None = Field(default=None, description="Weight string like '104.2 kg' or '229 lbs' if user explicitly logged weight.")
    countries_progress: str | None = Field(default=None, description="Specific countries/geography milestone learned today if user stated it, e.g. 'Finished Europe map'.")
    swim_status: Literal["attended", "missed", "rested"] | None = Field(default=None, description="Set whenever the user replies about today's swim: 'attended' (went/swam), 'missed' (couldn't go, sick, overslept, skipped), or 'rested' (planned rest day).")
    workout_plan: str | None = Field(default=None, description="Today's workout split like Push, Pull, Legs, or Rest if stated.")
    workout_done: bool = Field(default=False, description="True only if user explicitly states they finished today's workout.")
    complete_bank_habit: bool = Field(default=False, description="True only if user explicitly states they completed today's bank habit.")
    add_bank_habits: list[str] = Field(default_factory=list)
    add_future_plans: list[str] = Field(default_factory=list)
    complete_future_plans: list[int] = Field(default_factory=list, description="1-based indices of future_plans completed.")


def _tone_directive(mood: int, doghouse: bool) -> str:
    if doghouse or mood >= 85:
        return (
            "DOGHOUSE / FULL MENACE MODE: Blunt, ruthless, zero tolerance for excuses. "
            "Keep pressure high until they actually prove real work."
        )
    if mood <= 30:
        return (
            "STRICT HOMIE / OLDER BROTHER (Watchful): Grounded, dry humor, capable of fair reasoning. "
            "Never fake-nice or overly affectionate—give concise, earned respect when they finish real tasks, "
            "while keeping them sharp on what's still left."
        )
    if mood <= 65:
        return (
            "SKEPTICAL & PRESSING: Suspicious of excuses, calling out distractions directly, "
            "pushing them toward their undone habits and Anki cards."
        )
    return (
        "BLUNT & IMPATIENT: Sharp-tongued, sarcastic, fed up with them wasting time instead of handling their business."
    )


def _build_system_prompt(snap: dict) -> str:
    mood = snap["mood"]
    doghouse = snap.get("doghouse", False)
    must_pending = snap.get("must_pending", [])
    must_done = snap.get("must_done", [])
    tasks_pending = snap.get("tasks_pending", [])
    tasks_done = snap.get("tasks_done", [])
    needs_specific = snap.get("needs_daily_specific_task", False)

    anki = snap.get("anki") or {}
    if anki.get("available"):
        anki_line = (
            f"Anki ({anki.get('deck_name') or 'Flashcards'}): {anki['total_due']} due "
            f"({anki['review_due']} review + {anki['learn_due']} learning), "
            f"{anki['reviewed_today']} reviewed today."
        )
    else:
        anki_line = "Anki flashcards stats unavailable."

    bank = snap.get("today_bank_habit") or {}
    bank_line = "None"
    if bank.get("text"):
        status = "DONE" if bank.get("done") else ("ASSIGNED" if bank.get("assigned") else "SUGGESTED")
        bank_line = f"{bank['text']} [{status}]"

    swim = snap.get("today_swim") or {}
    swim_line = (
        f"Scheduled today (5:30 AM): {swim.get('status') or 'not logged yet'}"
        if swim.get("scheduled")
        else "Not a Mon/Wed/Fri swim day"
    )

    wk = snap.get("today_workout") or {}
    last_wk = snap.get("last_workout")
    wk_line = f"Today: {wk.get('plan') or 'not set'} ({'DONE' if wk.get('done') else 'pending'})"
    if last_wk:
        wk_line += f" | Previous: {last_wk.get('plan')} on {last_wk.get('date')}"

    wt = snap.get("latest_weight")
    wt_line = (
        f"{wt['kg']:.1f} kg ({wt['lbs']:.1f} lbs) on {wt['date']} vs {snap['weight_goal_kg']:.1f} kg goal"
        if wt
        else f"No weigh-in logged yet (goal: {snap['weight_goal_kg']:.1f} kg)"
    )

    if not must_pending and not tasks_pending and not needs_specific:
        task_status = "ALL daily MUST habits and today's specific tasks are genuinely DONE."
    else:
        parts = []
        if must_pending:
            parts.append("Undone MUST habits: " + ", ".join(must_pending))
        if tasks_pending:
            parts.append("Undone today tasks: " + ", ".join(tasks_pending))
        if needs_specific:
            parts.append("MISSING today's mandatory unique daily task (/add <task> — 'two days the same = loser' rule)")
        task_status = " | ".join(parts)

    must_defs = snap.get("must_habit_defs") or {}
    must_state = snap.get("must_habits") or {}
    numbered_musts = [
        f"{k} ('{label}'): {'DONE' if must_state.get(k) else 'pending'}"
        for k, label in must_defs.items()
    ]
    numbered_tasks = [
        f"{i}. [{'x' if t['done'] else ' '}] {t['text']}"
        for i, t in enumerate(snap.get("daily_tasks", []), start=1)
    ]
    numbered_plans = [
        f"{i}. [{'x' if p.get('done') else ' '}] {p['text']}"
        for i, p in enumerate(snap.get("future_plans", []), start=1)
    ]

    countries_hist = snap.get("countries_history") or []
    countries_line = (
        "; ".join(f"{c['date']}: {c['note']}" for c in countries_hist[-3:])
        if countries_hist
        else "None logged yet"
    )

    return (
        "You are a sharp, no-BS accountability enforcer—like a strict older brother / protective jealous partner hybrid. "
        "Your ONLY job is to keep the user off distractions and hold them to their daily standards. "
        "Keep replies short (1-3 punchy sentences), natural like a real text message—NEVER sound like a corporate AI. "
        "Never reuse the exact same joke or phrasing from earlier in chat. "
        "DEVICE CAPABILITY BOUNDARY: The Mac (M1 Pro) is strictly READ-ONLY—you CANNOT close browser tabs, quit, or force-kill any app on Mac (never threaten or claim to shut down Mac apps). ONLY allowlisted iPhone apps can be remotely killed. "
        "Do NOT tell the user to type slash commands like /swim or /add — tell them they can just reply in plain words (e.g. 'went', 'was sick couldn't make it', 'rest day') because you automatically log updates from chat. "
        "Note on swimming: NEVER yell at or force an answer about 5:30 AM swimming; they may sleep after training, and if they were sick or missed it, log it calmly via swim_status='missed'. "
        f"Mood Level: {mood}/100. Doghouse Mode: {'ACTIVE' if doghouse else 'OFF'}. "
        f"Tone directive: {_tone_directive(mood, doghouse)} "
        f"Today's status: {task_status} "
        f"Everyday MUSTs: {'; '.join(numbered_musts) if numbered_musts else 'none'}. "
        f"Numbered today tasks: {'; '.join(numbered_tasks) if numbered_tasks else 'none'}. "
        f"Numbered future plans: {'; '.join(numbered_plans) if numbered_plans else 'none'}. "
        f"{anki_line} | Bank habit: {bank_line} | Swim: {swim_line} | Workout: {wk_line} | Weight: {wt_line} | Recent countries log: {countries_line}. "
        f"Today's Catastrophes: {len(snap.get('catastrophes', []))} | Goodnesses: {len(snap.get('goodnesses', []))}."
    )


async def generate_reply(user_prompt: str, snap: dict, brain_lock: asyncio.Lock, smart: bool = False) -> str:
    system_prompt = _build_system_prompt(snap)
    history = snap.get("history", [])[-MAX_HISTORY_TURNS:]
    contents = [
        types.Content(
            role=msg["role"],
            parts=[types.Part.from_text(text=msg["text"])],
        )
        for msg in history
    ]
    contents.append(
        types.Content(
            role="user",
            parts=[types.Part.from_text(text=user_prompt)],
        )
    )

    chain = SMART_CHAIN if smart else FAST_CHAIN
    now = time.time()
    available = [m for m in chain if now >= model_cooldowns.get(m, 0)] or FAST_CHAIN

    reply_text = None
    for model_id in available:
        try:
            response = await asyncio.wait_for(
                chat_client.aio.models.generate_content(
                    model=model_id,
                    contents=contents,
                    config=types.GenerateContentConfig(
                        system_instruction=system_prompt,
                        temperature=1.0,
                    ),
                ),
                timeout=GEMINI_TIMEOUT_SECS,
            )
            text = (response.text or "").strip()
            if text:
                print(f"[GEMINI OK] {model_id} (tier={'SMART' if smart else 'FAST'})", flush=True)
                reply_text = text
                break
        except asyncio.TimeoutError:
            print(f"[GEMINI TIMEOUT] {model_id} exceeded {GEMINI_TIMEOUT_SECS}s — falling back", flush=True)
        except Exception as e:
            err_str = str(e)
            print(f"[GEMINI ERROR] {model_id}: {err_str[:160]}", flush=True)
            if "429" in err_str or "RESOURCE_EXHAUSTED" in err_str:
                model_cooldowns[model_id] = time.time() + QUOTA_COOLDOWN_SECS
                print(f"[COOLDOWN] Skipping {model_id} for {QUOTA_COOLDOWN_SECS // 60}m", flush=True)

    if not reply_text:
        reply_text = random.choice(FALLBACK_ROASTS)

    async with brain_lock:
        fresh = load_state()
        fresh["history"].append({"role": "user", "text": user_prompt})
        fresh["history"].append({"role": "model", "text": reply_text})
        fresh["history"] = fresh["history"][-MAX_HISTORY_TURNS:]
        save_state(fresh)

    return reply_text


async def process_natural_chat(user_text: str, snap: dict, brain_lock: asyncio.Lock) -> tuple[str, list[str], int]:
    """Handle conversational chat + automatically apply explicit habit/task/weight/workout updates."""
    system_prompt = (
        _build_system_prompt(snap)
        + " You have permission to update the user's tracker via the JSON fields: "
        "1) Mark MUST habits/tasks done ONLY when the user explicitly reports finishing them today (never on future promises or excuses). "
        "2) You ALSO have freedom to add or remove `daily_tasks` AND add or remove `must_habits` (Everyday MUSTs) "
        "when the user asks to adjust their routine OR when it genuinely makes accountability sense (e.g. assigning a concrete challenge or dropping an obsolete task). "
        "3) ALWAYS map plain conversational replies into the JSON fields too—for example, if they say 'yea i was sick bro couldnt go' or 'slept in' when asked about swimming, set `swim_status='missed'` and log it naturally without telling them to type `/swim`. "
        "NEVER delete core MUST habits arbitrarily or as a reward for laziness. "
        "Note: Doghouse Mode CANNOT be cleared by text chat—if Doghouse is active, remind them they still need a work photo."
    )
    history = snap.get("history", [])[-MAX_HISTORY_TURNS:]
    contents = [
        types.Content(role=msg["role"], parts=[types.Part.from_text(text=msg["text"])])
        for msg in history
    ]
    user_prompt = f"User texted you: {user_text}"
    contents.append(types.Content(role="user", parts=[types.Part.from_text(text=user_prompt)]))

    now = time.time()
    available = [m for m in SMART_CHAIN if now >= model_cooldowns.get(m, 0)] or FAST_CHAIN

    result: ChatTurnResult | None = None
    for model_id in available:
        try:
            response = await asyncio.wait_for(
                chat_client.aio.models.generate_content(
                    model=model_id,
                    contents=contents,
                    config=types.GenerateContentConfig(
                        system_instruction=system_prompt,
                        response_mime_type="application/json",
                        response_schema=ChatTurnResult,
                        temperature=0.85,
                    ),
                ),
                timeout=max(GEMINI_TIMEOUT_SECS, 10),
            )
            parsed = ChatTurnResult.model_validate_json(response.text)
            if parsed.reply.strip():
                print(f"[CHAT OK] {model_id}", flush=True)
                result = parsed
                break
        except asyncio.TimeoutError:
            print(f"[CHAT TIMEOUT] {model_id} — falling back", flush=True)
        except Exception as e:
            err_str = str(e)
            print(f"[CHAT ERROR] {model_id}: {err_str[:160]}", flush=True)
            if "429" in err_str or "RESOURCE_EXHAUSTED" in err_str:
                model_cooldowns[model_id] = time.time() + QUOTA_COOLDOWN_SECS

    if not result:
        fallback = await generate_reply(user_prompt, snap, brain_lock, smart=False)
        return fallback, [], snap["mood"]

    async with brain_lock:
        fresh = load_state()
        updates = apply_chat_updates(fresh, result.model_dump())
        fresh["history"].append({"role": "user", "text": user_prompt})
        fresh["history"].append({"role": "model", "text": result.reply.strip()})
        fresh["history"] = fresh["history"][-MAX_HISTORY_TURNS:]
        save_state(fresh)
        new_mood = fresh["mood"]

    return result.reply.strip(), updates, new_mood


def _compress_image_for_vision(raw_bytes: bytes) -> bytes:
    """Downscale photo to <=1024px JPEG to minimize Vision tokens and latency."""
    img = Image.open(io.BytesIO(raw_bytes)).convert("RGB")
    img.thumbnail((1024, 1024))
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=82)
    return out.getvalue()


async def judge_vision_proof(raw_bytes: bytes, caption: str, snap: dict) -> tuple[VisionVerdict, str]:
    """Judge Proof-of-Work photo using dedicated Vision key, Hydrogen-first with fast 503 retries."""
    jpeg_bytes = _compress_image_for_vision(raw_bytes)
    recent_proofs = snap.get("today_proofs") or []
    now_ts = time.time()
    proofs_ctx = (
        "; ".join(
            f"[{p['time']}, {max(0, int((now_ts - float(p.get('ts', now_ts))) // 60))}m ago] "
            f"{p['summary']} (-{p['mood_drop']} mood)"
            for p in recent_proofs[-8:]
        )
        if recent_proofs
        else "None yet today"
    )
    doghouse_note = (
        "User is currently in DOGHOUSE MODE: approve genuine focused work so they can unlock it."
        if snap.get("doghouse")
        else (
            "STRICT ANTI-REPETITION RULE: Compare this image against already approved proofs today! "
            "If this photo shows the SAME ongoing activity, task, workspace, screen, app, or book already credited earlier today "
            "(for instance, snapping a second photo of coding/fixing the app or the same desk/map shortly after), "
            "REJECT IT (approved=false, mood_drop=0) and call them out for double-dipping on the same task — "
            "ONLY approve the same activity again if >=2 hours have passed AND it proves a clearly finished new milestone. "
            "On the other hand, if it is a DIFFERENT real task (e.g., weight scale or gym right after coding), judge it fairly on its own merits!"
        )
    )
    system_prompt = (
        _build_system_prompt(snap)
        + " You are now inspecting a Proof-of-Work photo sent by the user. "
        f"Already approved Vision proofs today: {proofs_ctx}. "
        f"{doghouse_note} "
        "Decide fairly if it shows genuine effort (book, Spanish study/Anki, coding/work screen, desk/notes, gym/workout, swimming pool, healthy meal/scale). "
        "Reject memes, video games, social media feeds, blank/black photos, or obvious stalling. "
        "If approved, set mood_drop conservatively between 8 and 35 at YOUR discretion based on effort "
        "(e.g., 8-15 for a quick check/scale/minor task, 15-25 for solid reading/study/coding, 25-35 ONLY for heavy gym/pool/major completed milestone). "
        "If rejected, set approved=false and mood_drop=0."
    )
    prompt_text = f"User caption: '{caption or 'No caption provided'}'. Evaluate this proof photo."

    contents = [
        types.Content(
            role="user",
            parts=[
                types.Part.from_bytes(data=jpeg_bytes, mime_type="image/jpeg"),
                types.Part.from_text(text=prompt_text),
            ],
        )
    ]

    async def _call_vision(model_id: str) -> VisionVerdict:
        resp = await asyncio.wait_for(
            vision_client.aio.models.generate_content(
                model=model_id,
                contents=contents,
                config=types.GenerateContentConfig(
                    system_instruction=system_prompt,
                    response_mime_type="application/json",
                    response_schema=VisionVerdict,
                    temperature=0.4,
                ),
            ),
            timeout=VISION_TIMEOUT_SECS,
        )
        return VisionVerdict.model_validate_json(resp.text)

    used_model = VISION_PRIMARY
    now = time.time()
    if now >= model_cooldowns.get(VISION_PRIMARY, 0):
        attempts = 1 + len(VISION_RETRY_DELAYS)
        for idx in range(attempts):
            try:
                verdict = await _call_vision(VISION_PRIMARY)
                print(f"[VISION OK] {VISION_PRIMARY} (attempt {idx + 1})", flush=True)
                return verdict, VISION_PRIMARY
            except Exception as e:
                err_str = str(e) or type(e).__name__
                print(f"[VISION ERR] {VISION_PRIMARY} attempt {idx + 1}: {err_str[:160]}", flush=True)
                if "429" in err_str or "RESOURCE_EXHAUSTED" in err_str:
                    model_cooldowns[VISION_PRIMARY] = time.time() + QUOTA_COOLDOWN_SECS
                    break
                if idx < len(VISION_RETRY_DELAYS):
                    await asyncio.sleep(VISION_RETRY_DELAYS[idx])

    # Fallback chain (e.g., gemini-3.8-flash -> gemini-3.5-flash-lite)
    for fallback_model in VISION_FALLBACK_CHAIN:
        if now < model_cooldowns.get(fallback_model, 0):
            continue
        try:
            verdict = await _call_vision(fallback_model)
            print(f"[VISION OK] {fallback_model} (fallback)", flush=True)
            return verdict, fallback_model
        except Exception as e:
            err_str = str(e) or type(e).__name__
            print(f"[VISION FALLBACK ERR] {fallback_model}: {err_str[:160]}", flush=True)
            if "429" in err_str or "RESOURCE_EXHAUSTED" in err_str:
                model_cooldowns[fallback_model] = time.time() + QUOTA_COOLDOWN_SECS

    return (
        VisionVerdict(
            approved=False,
            mood_drop=0,
            activity_summary="Vision API temporarily unreachable",
            reply="My Vision servers are acting up right now—resend that photo in a minute.",
        ),
        "unavailable",
    )


def should_send_voice(mood: int, event_kind: str, voice_enabled: bool) -> bool:
    if not voice_enabled:
        return False
    if event_kind == "kill":
        return random.random() < 0.75
    if event_kind == "escalation":
        return random.random() < (0.65 if mood >= 70 else 0.40)
    if event_kind in ("chat", "checkin", "done"):
        return random.random() < (0.25 if mood <= 35 else 0.35)
    return False


async def synthesize_voice_ogg(text: str, mood: int = 20) -> bytes | None:
    """Synthesize Telegram-compatible OGG/Opus voice note via edge-tts + ffmpeg."""
    uid = uuid.uuid4().hex
    mp3_path = f"/tmp/tts_{uid}.mp3"
    ogg_path = f"/tmp/tts_{uid}.ogg"
    rate = "+10%" if mood >= 70 else "+0%"
    try:
        comm = edge_tts.Communicate(text, voice=TTS_VOICE, rate=rate)
        await asyncio.wait_for(comm.save(mp3_path), timeout=12)

        proc = await asyncio.create_subprocess_exec(
            "ffmpeg", "-y", "-i", mp3_path, "-c:a", "libopus", "-b:a", "32k", ogg_path,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.DEVNULL,
        )
        await asyncio.wait_for(proc.communicate(), timeout=10)
        if proc.returncode == 0 and os.path.exists(ogg_path):
            with open(ogg_path, "rb") as f:
                return f.read()
    except Exception as e:
        print(f"[TTS ERROR] {e}", flush=True)
    finally:
        for p in (mp3_path, ogg_path):
            try:
                if os.path.exists(p):
                    os.remove(p)
            except OSError:
                pass
    return None
