import json
import os
import shutil
import sqlite3
import tempfile
import time
from datetime import datetime

from config import ANKI_DECK_ID, ANKI_DECK_NAME, ANKI_DIR


def _resolve_decks(cur: sqlite3.Cursor) -> tuple[list[int] | None, str]:
    """Return (deck_id_list_or_None_for_all, display_deck_name)."""
    deck_map: dict[int, str] = {}
    has_decks_table = cur.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='decks'"
    ).fetchone()
    if has_decks_table:
        for did, name in cur.execute("SELECT id, name FROM decks"):
            deck_map[int(did)] = str(name)
    else:
        row = cur.execute("SELECT decks FROM col").fetchone()
        if row and row[0]:
            try:
                parsed = json.loads(row[0])
                for did_str, info in parsed.items():
                    deck_map[int(did_str)] = str(info.get("name", did_str))
            except Exception:
                pass

    if ANKI_DECK_ID is not None:
        return [ANKI_DECK_ID], deck_map.get(ANKI_DECK_ID, f"Deck {ANKI_DECK_ID}")

    if ANKI_DECK_NAME:
        q = ANKI_DECK_NAME.lower()
        matches = [(did, name) for did, name in deck_map.items() if q in name.lower()]
        if matches:
            label = matches[0][1] if len(matches) == 1 else f"{ANKI_DECK_NAME} ({len(matches)} decks)"
            return [m[0] for m in matches], label
        return [-1], f"{ANKI_DECK_NAME} (not found)"

    return None, "All Anki Decks"


def get_anki_stats() -> dict:
    """Safely read Anki collection stats via a temp copy (supports specific deck or all decks)."""
    db_src = ANKI_DIR / "collection.anki2"
    if not db_src.exists():
        return {"available": False, "reason": "Anki database not mounted"}

    try:
        with tempfile.TemporaryDirectory() as tmpdir:
            for fname in ("collection.anki2", "collection.anki2-wal", "collection.anki2-shm"):
                src = ANKI_DIR / fname
                if src.exists():
                    shutil.copy2(src, os.path.join(tmpdir, fname))

            con = sqlite3.connect(os.path.join(tmpdir, "collection.anki2"))
            cur = con.cursor()

            crt_row = cur.execute("SELECT crt FROM col").fetchone()
            crt = int(crt_row[0]) if crt_row else 0
            days_elapsed = int((time.time() - crt) // 86400) if crt else 0

            deck_ids, deck_name = _resolve_decks(cur)
            if deck_ids is not None:
                placeholders = ",".join("?" for _ in deck_ids)
                did_clause = f"did IN ({placeholders})"
                c_did_clause = f"c.did IN ({placeholders})"
                did_params: tuple = tuple(deck_ids)
            else:
                did_clause = "1=1"
                c_did_clause = "1=1"
                did_params = ()

            learn_due = cur.execute(
                f"SELECT COUNT(*) FROM cards WHERE {did_clause} AND queue IN (1, 3)",
                did_params,
            ).fetchone()[0]
            review_due = cur.execute(
                f"SELECT COUNT(*) FROM cards WHERE {did_clause} AND queue = 2 AND due <= ?",
                did_params + (days_elapsed,),
            ).fetchone()[0]
            new_avail = cur.execute(
                f"SELECT COUNT(*) FROM cards WHERE {did_clause} AND queue = 0",
                did_params,
            ).fetchone()[0]

            today_midnight_ms = int(
                datetime.now().replace(hour=0, minute=0, second=0, microsecond=0).timestamp() * 1000
            )
            reviewed_today = cur.execute(
                f"SELECT COUNT(DISTINCT r.cid) FROM revlog r "
                f"JOIN cards c ON r.cid = c.id "
                f"WHERE {c_did_clause} AND r.id >= ?",
                did_params + (today_midnight_ms,),
            ).fetchone()[0]

            last_rev_ms = cur.execute(
                f"SELECT MAX(r.id) FROM revlog r JOIN cards c ON r.cid = c.id WHERE {c_did_clause}",
                did_params,
            ).fetchone()[0]

            mature_cards = cur.execute(
                f"SELECT COUNT(*) FROM cards WHERE {did_clause} AND queue = 2 AND ivl >= 21",
                did_params,
            ).fetchone()[0]
            young_cards = cur.execute(
                f"SELECT COUNT(*) FROM cards WHERE {did_clause} AND queue = 2 AND ivl < 21",
                did_params,
            ).fetchone()[0]
            unique_words = cur.execute(
                f"SELECT COUNT(DISTINCT nid) FROM cards WHERE {did_clause} AND queue = 2",
                did_params,
            ).fetchone()[0]
            total_reviews, total_ms = cur.execute(
                f"SELECT COUNT(*), COALESCE(SUM(time), 0) FROM revlog r "
                f"JOIN cards c ON r.cid = c.id WHERE {c_did_clause}",
                did_params,
            ).fetchone()
            con.close()

            return {
                "available": True,
                "deck_name": deck_name,
                "learn_due": int(learn_due),
                "review_due": int(review_due),
                "total_due": int(learn_due) + int(review_due),
                "new_available": int(new_avail),
                "reviewed_today": int(reviewed_today),
                "mature_cards": int(mature_cards),
                "young_cards": int(young_cards),
                "total_learned": int(mature_cards) + int(young_cards),
                "unique_words": int(unique_words),
                "total_reviews": int(total_reviews),
                "study_hours": round(float(total_ms) / 3600000.0, 1),
                "last_sync": (
                    datetime.fromtimestamp(last_rev_ms / 1000).strftime("%Y-%m-%d %H:%M")
                    if last_rev_ms
                    else None
                ),
            }
    except Exception as e:
        return {"available": False, "reason": str(e)}


# Backward-compatible alias
get_anki_spanish_stats = get_anki_stats
