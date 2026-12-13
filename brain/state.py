import json
import random
import re
import time
from datetime import datetime

from config import (
    ANKI_AUTO_DONE_MIN_CARDS,
    BASELINE_MOOD,
    COUNTRIES_LOG_FILE,
    COUNTRIES_NOTEPAD_FILE,
    DATA_DIR,
    DEFAULT_CHECKIN_HOURS,
    DEFAULT_HABIT_BANK,
    DEFAULT_MUST_HABITS,
    DEFAULT_QUIET_END_HOUR,
    DEFAULT_QUIET_START_HOUR,
    DOGHOUSE_KILLS_THRESHOLD,
    DOGHOUSE_MOOD_THRESHOLD,
    KG_PER_LB,
    STATE_FILE,
    SWIM_DAYS,
    WEIGHT_GOAL_KG,
    WEIGHT_LOG_FILE,
    WEIGHT_NOTEPAD_FILE,
)


def today_str() -> str:
    return datetime.now().strftime("%Y-%m-%d")


def now_hhmm() -> str:
    return datetime.now().strftime("%H:%M")


def is_swim_day(dt: datetime | None = None) -> bool:
    d = dt or datetime.now()
    return d.weekday() in SWIM_DAYS


def _pick_bank_habit(bank: list[str], previous: str | None = None) -> dict:
    if not bank:
        return {"text": None, "assigned": False, "done": False}
    choices = [h for h in bank if h != previous] or bank
    return {"text": random.choice(choices), "assigned": False, "done": False}


def _fresh_daily_fields(today: str, state: dict) -> None:
    state["mood"] = BASELINE_MOOD
    state["recent_opens"] = {}
    state["kills_today"] = 0
    state["doghouse"] = False
    state["doghouse_reason"] = None
    defs = state.get("must_habit_defs") or dict(DEFAULT_MUST_HABITS)
    state["must_habit_defs"] = defs
    state["must_habits"] = {k: False for k in defs}
    state["daily_tasks"] = []
    state["today_swim"] = {
        "scheduled": is_swim_day(),
        "asked": False,
        "status": None,  # None | "attended" | "missed" | "rested"
    }
    state["today_workout"] = {
        "asked": False,
        "plan": None,  # e.g. "Push", "Pull", "Legs", "Rest"
        "done": False,
    }
    prev_bank = (state.get("today_bank_habit") or {}).get("text")
    state["today_bank_habit"] = _pick_bank_habit(state.get("habit_bank", []), prev_bank)
    state["today_catastrophes"] = []
    state["today_goodnesses"] = []
    state["today_proofs"] = []
    state["mood_credits"] = {}
    state["midday_prompted_date"] = None
    state["prompted_hours_today"] = []
    state["last_reset_date"] = today


def is_hour_quiet(hour: int, start_hour: int, end_hour: int) -> bool:
    if start_hour == end_hour:
        return False
    if start_hour > end_hour:
        return hour >= start_hour or hour < end_hour
    return start_hour <= hour < end_hour


def save_state(state: dict) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2))
    tmp.replace(STATE_FILE)


def load_state() -> dict:
    today = today_str()
    if STATE_FILE.exists():
        data = json.loads(STATE_FILE.read_text())
    else:
        data = {}

    # Ensure persistent top-level fields exist (backward compatible with v5.2)
    data.setdefault("mood", BASELINE_MOOD)
    data.setdefault("last_activity", None)
    data.setdefault("last_open_ts", 0.0)
    data.setdefault("last_decay_ts", time.time())
    data.setdefault("history", [])
    data.setdefault("recent_opens", {})
    data.setdefault("enforcer_enabled", True)
    data.setdefault("voice_enabled", True)
    data.setdefault("habit_bank", list(DEFAULT_HABIT_BANK))
    data.setdefault("future_plans", [])
    data.setdefault("swim_history", [])
    data.setdefault("last_workout", None)
    data.setdefault("kills_today", 0)
    data.setdefault("doghouse", False)
    data.setdefault("doghouse_reason", None)
    data.setdefault("must_habit_defs", dict(DEFAULT_MUST_HABITS))
    data.setdefault("must_habits", {k: False for k in data["must_habit_defs"]})
    data.setdefault("daily_tasks", [])
    data.setdefault("today_swim", {"scheduled": is_swim_day(), "asked": False, "status": None})
    data.setdefault("today_workout", {"asked": False, "plan": None, "done": False})
    data.setdefault("today_bank_habit", _pick_bank_habit(data["habit_bank"]))
    data.setdefault("today_catastrophes", [])
    data.setdefault("today_goodnesses", [])
    data.setdefault("today_proofs", [])
    data.setdefault("mood_credits", {})
    data.setdefault("midday_prompted_date", None)
    data.setdefault("prompted_hours_today", [])
    data.setdefault("checkin_enabled", True)
    data.setdefault("checkin_hours", list(DEFAULT_CHECKIN_HOURS))
    data.setdefault("quiet_start_hour", DEFAULT_QUIET_START_HOUR)
    data.setdefault("quiet_end_hour", DEFAULT_QUIET_END_HOUR)
    data.setdefault("quiet_silences_distractions", False)
    data.setdefault("last_reset_date", today)

    # Migrate legacy v5.2 "tasks" into daily_tasks once if present and not done
    legacy_tasks = data.pop("tasks", None)
    if legacy_tasks and not data["daily_tasks"]:
        for t in legacy_tasks:
            if not t.get("done"):
                data["daily_tasks"].append({"text": t["text"], "done": False})

    # Ensure every active must_habit_defs key exists in must_habits
    for k in data["must_habit_defs"]:
        data["must_habits"].setdefault(k, False)

    if data["last_reset_date"] != today:
        print(f"[DAILY RESET] New day ({today}) — resetting mood to {BASELINE_MOOD} & daily habits.", flush=True)
        _fresh_daily_fields(today, data)
        save_state(data)
    elif not STATE_FILE.exists():
        save_state(data)

    return data


def record_open_streak(state: dict, session_key: str) -> int:
    now = time.time()
    timestamps = state["recent_opens"].get(session_key, [])
    timestamps = [ts for ts in timestamps if now - ts <= 600]
    timestamps.append(now)
    state["recent_opens"][session_key] = timestamps
    state["last_open_ts"] = now
    return len(timestamps)


def log_catastrophe(state: dict, text: str) -> None:
    entries = state.setdefault("today_catastrophes", [])
    entries.append({"time": now_hhmm(), "text": text})
    state["today_catastrophes"] = entries[-50:]


def log_goodness(state: dict, text: str) -> None:
    entries = state.setdefault("today_goodnesses", [])
    entries.append({"time": now_hhmm(), "text": text})
    state["today_goodnesses"] = entries[-50:]


def remove_matching_goodness(state: dict, text: str) -> None:
    entries = state.get("today_goodnesses", [])
    for i in range(len(entries) - 1, -1, -1):
        if entries[i].get("text") == text:
            entries.pop(i)
            return


def apply_mood_credit(state: dict, credit_key: str, amount: int = 10) -> None:
    """Lower mood once per credit_key down to floor and store exact drop so unticking reverses ONLY what was subtracted."""
    credits = state.setdefault("mood_credits", {})
    if credit_key in credits:
        return
    if state.get("doghouse"):
        credits[credit_key] = 0
        return
    floor = BASELINE_MOOD - 5
    old_mood = state["mood"]
    new_mood = max(floor, old_mood - amount)
    actual_drop = max(0, old_mood - new_mood)
    state["mood"] = new_mood
    credits[credit_key] = actual_drop


def revert_mood_credit(state: dict, credit_key: str) -> None:
    """Restore ONLY the exact mood drop previously credited for `credit_key`."""
    credits = state.setdefault("mood_credits", {})
    delta = credits.pop(credit_key, 0)
    if not state.get("doghouse") and delta > 0:
        state["mood"] = min(100, state["mood"] + delta)


def check_doghouse_trigger(state: dict) -> bool:
    """Activate Doghouse if mood >= threshold or kills_today >= threshold. Returns True if newly triggered."""
    if state.get("doghouse"):
        return False
    if state.get("mood", 0) >= DOGHOUSE_MOOD_THRESHOLD:
        state["doghouse"] = True
        state["doghouse_reason"] = f"Mood reached {state['mood']}/100"
        log_catastrophe(state, f"Entered Doghouse Mode ({state['doghouse_reason']})")
        return True
    if state.get("kills_today", 0) >= DOGHOUSE_KILLS_THRESHOLD:
        state["doghouse"] = True
        state["doghouse_reason"] = f"{state['kills_today']} app kills today"
        log_catastrophe(state, f"Entered Doghouse Mode ({state['doghouse_reason']})")
        return True
    return False


def sync_anki_completion(state: dict, anki: dict) -> bool:
    """Auto-mark Spanish MUST habit done if user reviewed >= threshold cards today."""
    if not anki.get("available"):
        return False
    if state["must_habits"].get("spanish"):
        return False
    reviewed = anki.get("reviewed_today", 0)
    total_due = anki.get("total_due", 0)
    if reviewed >= ANKI_AUTO_DONE_MIN_CARDS or (reviewed > 0 and total_due == 0):
        state["must_habits"]["spanish"] = True
        log_goodness(state, f"Spanish Anki: {reviewed} cards reviewed today")
        return True
    return False


# --- Weight Tracker & Notepad ---
def load_weight_log() -> list[dict]:
    if WEIGHT_LOG_FILE.exists():
        return json.loads(WEIGHT_LOG_FILE.read_text())
    return []


def parse_weight_input(raw: str) -> tuple[float, float, str] | None:
    m = re.search(r"(\d+(?:\.\d+)?)\s*(kg|kilo|kilos|lb|lbs|pound|pounds)?", raw.strip().lower())
    if not m:
        return None
    val = float(m.group(1))
    unit_raw = m.group(2) or "kg"
    if unit_raw.startswith(("lb", "pound")):
        lbs = round(val, 2)
        kg = round(val * KG_PER_LB, 2)
        unit = "lbs"
    else:
        kg = round(val, 2)
        lbs = round(val / KG_PER_LB, 2)
        unit = "kg"
    if not (30 <= kg <= 300):
        return None
    return kg, lbs, unit


def _write_weight_notepad(entries: list[dict]) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Weight Tracker Notepad",
        f"**Goal:** {WEIGHT_GOAL_KG:.1f} kg ({WEIGHT_GOAL_KG / KG_PER_LB:.1f} lbs)",
        "",
    ]
    if entries:
        latest = entries[-1]
        diff = latest["kg"] - WEIGHT_GOAL_KG
        sign = "+" if diff > 0 else ""
        lines.append(
            f"**Latest ({latest['date']}):** {latest['kg']:.1f} kg ({latest['lbs']:.1f} lbs) "
            f"| Delta to goal: {sign}{diff:.1f} kg"
        )
        if len(entries) >= 2:
            total_change = latest["kg"] - entries[0]["kg"]
            csign = "+" if total_change > 0 else ""
            lines.append(f"**Overall change since {entries[0]['date']}:** {csign}{total_change:.1f} kg")
        lines.extend(["", "| Date | Weight (kg) | Weight (lbs) | Logged As |", "| --- | --- | --- | --- |"])
        for e in reversed(entries[-30:]):
            lines.append(f"| {e['date']} | {e['kg']:.1f} | {e['lbs']:.1f} | {e['input_unit']} |")
    else:
        lines.append("No weigh-ins logged yet. Use `/weight 105` or `/weight 231 lbs`.")
    WEIGHT_NOTEPAD_FILE.write_text("\n".join(lines) + "\n")


def record_weight(state: dict, raw_input: str) -> dict | None:
    parsed = parse_weight_input(raw_input)
    if not parsed:
        return None
    kg, lbs, unit = parsed
    entries = load_weight_log()
    entry = {
        "date": today_str(),
        "time": now_hhmm(),
        "kg": kg,
        "lbs": lbs,
        "input_unit": unit,
    }
    entries.append(entry)
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    WEIGHT_LOG_FILE.write_text(json.dumps(entries, indent=2))
    _write_weight_notepad(entries)

    was_done = state["must_habits"].get("weight", False)
    state["must_habits"]["weight"] = True
    if not was_done:
        log_goodness(state, f"Logged weight: {kg:.1f} kg ({lbs:.1f} lbs)")
    return {
        "entry": entry,
        "delta_kg": round(kg - WEIGHT_GOAL_KG, 2),
        "prev_kg": entries[-2]["kg"] if len(entries) >= 2 else None,
        "count": len(entries),
    }


def load_countries_log() -> list[dict]:
    if COUNTRIES_LOG_FILE.exists():
        return json.loads(COUNTRIES_LOG_FILE.read_text())
    return []


def _write_countries_notepad(entries: list[dict]) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    lines = ["# Countries & Geography Progress Log", ""]
    if entries:
        lines.extend(["| Date | Time | What You Learned |", "| --- | --- | --- |"])
        for e in reversed(entries[-60:]):
            lines.append(f"| {e['date']} | {e['time']} | {e['note']} |")
    else:
        lines.append("No geography milestones logged yet. Tell the AI or use `/countries Finished Europe's map`.")
    COUNTRIES_NOTEPAD_FILE.write_text("\n".join(lines) + "\n")


def record_countries_progress(state: dict, note: str) -> dict | None:
    cleaned = note.strip()
    if not cleaned:
        return None
    entries = load_countries_log()
    entry = {"date": today_str(), "time": now_hhmm(), "note": cleaned}
    entries.append(entry)
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    COUNTRIES_LOG_FILE.write_text(json.dumps(entries, indent=2))
    _write_countries_notepad(entries)

    was_done = state["must_habits"].get("countries", False)
    state["must_habits"]["countries"] = True
    log_goodness(state, f"Countries: {cleaned}")
    return {"entry": entry, "was_done": was_done, "count": len(entries)}


def _slugify_must_key(label: str, existing: dict) -> str:
    base = re.sub(r"[^a-z0-9]+", "_", label.lower()).strip("_") or "habit"
    base = base[:28].strip("_") or "habit"
    key = base
    n = 2
    while key in existing:
        key = f"{base}_{n}"
        n += 1
    return key


def add_must_habit_def(state: dict, label: str, key: str | None = None) -> tuple[str, str] | None:
    cleaned = label.strip()
    if not cleaned:
        return None
    defs = state.setdefault("must_habit_defs", dict(DEFAULT_MUST_HABITS))
    for k, existing_label in defs.items():
        if existing_label.lower() == cleaned.lower():
            return None
    final_key = (re.sub(r"[^a-z0-9_]+", "_", key.lower()).strip("_") if key else None) or _slugify_must_key(cleaned, defs)
    if final_key in defs:
        final_key = _slugify_must_key(cleaned, defs)
    defs[final_key] = cleaned
    state.setdefault("must_habits", {})[final_key] = False
    return final_key, cleaned


def remove_must_habit_def(state: dict, target: str) -> tuple[str, str] | None:
    q = target.strip().lower()
    if not q:
        return None
    defs = state.setdefault("must_habit_defs", dict(DEFAULT_MUST_HABITS))
    match_key = None
    if q in defs:
        match_key = q
    else:
        for k, label in defs.items():
            if label.lower() == q:
                match_key = k
                break
        if not match_key:
            hits = [k for k, label in defs.items() if q in k.lower() or q in label.lower()]
            if len(hits) == 1:
                match_key = hits[0]
    if not match_key:
        return None
    removed_label = defs.pop(match_key)
    state.get("must_habits", {}).pop(match_key, None)
    return match_key, removed_label


def resolve_must_key(state: dict, target: str) -> str | None:
    q = target.strip().lower()
    defs = state.get("must_habit_defs") or {}
    if q in defs:
        return q
    for k, label in defs.items():
        if label.lower() == q or q in label.lower():
            return k
    return None


def make_snapshot(state: dict, anki: dict | None = None) -> dict:
    weight_entries = load_weight_log()
    latest_weight = weight_entries[-1] if weight_entries else None
    countries_entries = load_countries_log()
    latest_countries = countries_entries[-1] if countries_entries else None
    defs = state.get("must_habit_defs") or dict(DEFAULT_MUST_HABITS)
    must_done = [defs[k] for k, done in state["must_habits"].items() if done and k in defs]
    must_pending = [defs[k] for k, done in state["must_habits"].items() if not done and k in defs]
    tasks_pending = [t["text"] for t in state["daily_tasks"] if not t["done"]]
    tasks_done = [t["text"] for t in state["daily_tasks"] if t["done"]]

    return {
        "mood": state["mood"],
        "doghouse": state.get("doghouse", False),
        "doghouse_reason": state.get("doghouse_reason"),
        "kills_today": state.get("kills_today", 0),
        "must_habit_defs": dict(defs),
        "must_habits": dict(state["must_habits"]),
        "must_done": must_done,
        "must_pending": must_pending,
        "daily_tasks": list(state["daily_tasks"]),
        "tasks_pending": tasks_pending,
        "tasks_done": tasks_done,
        "needs_daily_specific_task": len(state["daily_tasks"]) == 0,
        "today_bank_habit": dict(state.get("today_bank_habit") or {}),
        "today_swim": dict(state.get("today_swim") or {}),
        "today_workout": dict(state.get("today_workout") or {}),
        "last_workout": state.get("last_workout"),
        "latest_weight": latest_weight,
        "weight_goal_kg": WEIGHT_GOAL_KG,
        "latest_countries": latest_countries,
        "countries_history": countries_entries[-10:],
        "future_plans": list(state.get("future_plans", [])),
        "catastrophes": list(state.get("today_catastrophes", [])),
        "goodnesses": list(state.get("today_goodnesses", [])),
        "today_proofs": list(state.get("today_proofs", [])),
        "anki": anki or {},
        "history": list(state.get("history", [])),
    }


def apply_chat_updates(state: dict, actions: dict) -> list[str]:
    """Apply allowlisted structured state updates extracted from natural chat. Returns human-readable summary lines."""
    notes: list[str] = []
    handled_musts: set[str] = set()

    wt_raw = actions.get("weight_input")
    if wt_raw:
        res = record_weight(state, str(wt_raw))
        if res:
            handled_musts.add("weight")
            apply_mood_credit(state, "habit:weight", 5)
            e = res["entry"]
            notes.append(f"✓ Weight: {e['kg']:.1f} kg ({e['lbs']:.1f} lbs)")

    countries_note = actions.get("countries_progress")
    if countries_note:
        cres = record_countries_progress(state, str(countries_note))
        if cres:
            handled_musts.add("countries")
            if not cres["was_done"]:
                apply_mood_credit(state, "habit:countries", 10)
            notes.append(f"✓ Countries: {cres['entry']['note']}")

    for label in actions.get("add_must_habits") or []:
        added = add_must_habit_def(state, str(label))
        if added:
            notes.append(f"+ MUST habit: {added[1]} ({added[0]})")

    for target in actions.get("remove_must_habits") or []:
        removed = remove_must_habit_def(state, str(target))
        if removed:
            notes.append(f"- MUST habit removed: {removed[1]}")

    defs = state.get("must_habit_defs") or {}
    for raw_key in actions.get("complete_must_habits") or []:
        key = resolve_must_key(state, str(raw_key))
        if not key or key in handled_musts:
            continue
        if not state["must_habits"].get(key):
            state["must_habits"][key] = True
            apply_mood_credit(state, f"habit:{key}", 10)
            log_goodness(state, f"MUST habit: {defs[key]}")
            notes.append(f"✓ {defs[key]}")

    for task_text in actions.get("add_daily_tasks") or []:
        cleaned = str(task_text).strip()
        if cleaned and not any(t["text"].lower() == cleaned.lower() for t in state["daily_tasks"]):
            state["daily_tasks"].append({"text": cleaned, "done": False})
            notes.append(f"+ Today task: {cleaned}")

    for num in actions.get("complete_daily_tasks") or []:
        if isinstance(num, int) and 1 <= num <= len(state["daily_tasks"]):
            t = state["daily_tasks"][num - 1]
            if not t["done"]:
                t["done"] = True
                apply_mood_credit(state, f"task:{t['text']}", 10)
                log_goodness(state, f"Task done: {t['text']}")
                notes.append(f"✓ Task #{num}: {t['text']}")

    remove_indices = sorted(
        {num for num in (actions.get("remove_daily_tasks") or []) if isinstance(num, int) and 1 <= num <= len(state["daily_tasks"])},
        reverse=True,
    )
    for num in remove_indices:
        removed_t = state["daily_tasks"].pop(num - 1)
        notes.append(f"- Removed task: {removed_t['text']}")

    swim_status = actions.get("swim_status")
    if swim_status in ("attended", "missed", "rested") and mark_swim_status(state, swim_status):
        notes.append(f"✓ Swim: {swim_status}")

    wk_plan = actions.get("workout_plan")
    wk_done = bool(actions.get("workout_done"))
    wk = state["today_workout"]
    if wk_plan:
        cleaned_plan = str(wk_plan).strip().title()
        if cleaned_plan.lower() == "rest":
            wk["plan"] = "Rest"
            wk["done"] = True
            state["last_workout"] = {"date": today_str(), "plan": "Rest"}
            notes.append("✓ Workout: Rest day")
        elif wk.get("plan") != cleaned_plan:
            wk["plan"] = cleaned_plan
            notes.append(f"+ Workout plan: {cleaned_plan}")
    if wk_done and mark_workout_done(state):
        notes.append(f"✓ Workout done: {wk['plan']}")

    if actions.get("complete_bank_habit"):
        b = state["today_bank_habit"]
        if b.get("text") and not b.get("done"):
            b["done"] = True
            b["assigned"] = True
            apply_mood_credit(state, "bank", 10)
            log_goodness(state, f"Bank habit: {b['text']}")
            notes.append(f"✓ Bank habit: {b['text']}")

    for item in actions.get("add_bank_habits") or []:
        cleaned = str(item).strip()
        if cleaned and cleaned not in state["habit_bank"]:
            state["habit_bank"].append(cleaned)
            notes.append(f"+ Bank habit: {cleaned}")

    for plan_text in actions.get("add_future_plans") or []:
        cleaned = str(plan_text).strip()
        if cleaned and not any(p["text"].lower() == cleaned.lower() for p in state["future_plans"]):
            state["future_plans"].append({"text": cleaned, "done": False, "created": today_str()})
            notes.append(f"+ Future plan: {cleaned}")

    for num in actions.get("complete_future_plans") or []:
        if isinstance(num, int) and 1 <= num <= len(state["future_plans"]):
            p = state["future_plans"][num - 1]
            if not p.get("done"):
                p["done"] = True
                log_goodness(state, f"Future plan completed: {p['text']}")
                notes.append(f"✓ Plan #{num}: {p['text']}")

    return notes


def mark_swim_status(state: dict, status: str) -> bool:
    """Record daily swim status without double-logging or double-dropping mood."""
    if state["today_swim"].get("status") == status:
        return False
    state["today_swim"]["status"] = status
    state["today_swim"]["asked"] = True
    state["swim_history"].append({"date": today_str(), "status": status})
    state["swim_history"] = state["swim_history"][-60:]
    if status == "attended":
        log_goodness(state, "Attended 5:30 AM swimming")
        apply_mood_credit(state, "swim", 10)
    return True


def mark_workout_done(state: dict, plan: str | None = None) -> bool:
    """Mark today's workout finished once without double-dropping mood."""
    wk = state["today_workout"]
    if plan and plan.strip():
        wk["plan"] = plan.strip()
    if wk.get("done"):
        return False
    wk["done"] = True
    if not wk.get("plan"):
        wk["plan"] = "Workout"
    state["last_workout"] = {"date": today_str(), "plan": wk["plan"]}
    apply_mood_credit(state, "workout", 12)
    log_goodness(state, f"Workout finished ({wk['plan']})")
    return True


def check_proof_eligibility(state: dict, image_hash: str) -> str | None:
    """Block exact duplicate photo hashes today while letting Hydrogen judge new photos by task."""
    proofs = state.get("today_proofs") or []
    if any(p.get("hash") == image_hash for p in proofs):
        return "Duplicate photo detected — you already submitted this exact image today. Do real work instead of recycling photos."
    return None


def apply_vision_proof_result(state: dict, image_hash: str, verdict_drop: int, summary: str) -> tuple[int, int, bool]:
    """Apply an approved Vision Proof mood drop and record it against today's proofs."""
    drop = max(8, min(35, int(verdict_drop)))
    was_doghouse = bool(state.get("doghouse", False))
    new_mood = max(BASELINE_MOOD, state["mood"] - drop)
    if was_doghouse and new_mood >= DOGHOUSE_MOOD_THRESHOLD:
        new_mood = min(new_mood, 65)
    state["mood"] = new_mood
    state["doghouse"] = False
    state["doghouse_reason"] = None
    proofs = state.setdefault("today_proofs", [])
    proofs.append({
        "ts": time.time(),
        "time": now_hhmm(),
        "hash": image_hash,
        "summary": summary,
        "mood_drop": drop,
    })
    state["today_proofs"] = proofs[-30:]
    log_goodness(state, f"Vision proof ({summary}, -{drop} mood)")
    return drop, new_mood, was_doghouse
