import os
from pathlib import Path

TELEGRAM_TOKEN = os.environ["TELEGRAM_TOKEN"]
GEMINI_API_KEY = os.environ["GEMINI_API_KEY"]
GEMINI_VISION_API_KEY = os.environ.get("GEMINI_VISION_API_KEY", "").strip() or GEMINI_API_KEY
HAS_DEDICATED_VISION_KEY = bool(os.environ.get("GEMINI_VISION_API_KEY", "").strip())

ALLOWED_USER_ID = os.environ.get("ALLOWED_USER_ID", "").strip()
IPHONE_SSH_HOST = os.environ.get("IPHONE_SSH_HOST", "").strip()
IPHONE_SSH_USER = os.environ.get("IPHONE_SSH_USER", "mobile").strip()

# Model routing
FAST_CHAIN = [
    "gemini-3.8-flash",
    "gemini-3.5-flash-lite",
]
SMART_CHAIN = [
    "gemini-4-hydrogen",
    "gemini-3.8-flash",
    "gemini-3.5-flash-lite",
]
VISION_PRIMARY = "gemini-4-hydrogen"
VISION_FALLBACK = "gemini-3.8-flash"
VISION_FALLBACK_CHAIN = ["gemini-3.8-flash", "gemini-3.5-flash-lite"]
VISION_RETRY_DELAYS = (1,)  # Quick retry before falling back so uploads don't stall

# Hardcoded iPhone kill allowlist (AI never gets raw shell access)
IPHONE_KILL_ALLOWLIST = {
    "instagram": "Instagram",
    "tiktok": "TikTok",
    "reddit": "Reddit",
    "youtube": "YouTube",
    "youtube shorts": "YouTube",
    "x": "Twitter",
    "twitter": "Twitter",
    "twitch": "Twitch",
    "snapchat": "Snapchat",
}

# --- Tuning ---
GEMINI_TIMEOUT_SECS = 8
VISION_TIMEOUT_SECS = 12
NAG_INTERVAL_SECONDS = 60
KILL_AFTER_NAGS = 1
DOGHOUSE_KILL_DELAY_SECS = 8
MAX_NAGS = 10
MAX_HISTORY_TURNS = 20
QUOTA_COOLDOWN_SECS = 3600

BASELINE_MOOD = 15
DOGHOUSE_MOOD_THRESHOLD = 85
DOGHOUSE_KILLS_THRESHOLD = 3
MOOD_DECAY_INTERVAL_SECS = 1500  # 25 minutes clean focus -> -5 mood
MOOD_DECAY_AMOUNT = 5

# Schedule & Habit Constants
SWIM_DAYS = {0, 2, 4}  # Mon=0, Wed=2, Fri=4
SWIM_ASK_HOUR = 10     # Quiet hours before 10:00 AM
MIDDAY_ASSIGN_HOUR = 12
DEFAULT_CHECKIN_HOURS = [10, 14, 18, 21]
DEFAULT_QUIET_START_HOUR = 22
DEFAULT_QUIET_END_HOUR = 8

WEIGHT_GOAL_KG = 100.0
KG_PER_LB = 0.45359237

ANKI_DIR = Path("/app/anki")
_ANKI_ID_RAW = os.environ.get("ANKI_DECK_ID", "").strip()
ANKI_DECK_ID = int(_ANKI_ID_RAW) if _ANKI_ID_RAW.isdigit() else None
ANKI_DECK_NAME = os.environ.get("ANKI_DECK_NAME", "").strip()
ANKI_AUTO_DONE_MIN_CARDS = int(os.environ.get("ANKI_AUTO_DONE_MIN_CARDS", "20"))

DEFAULT_MUST_HABITS = {
    "read_book": "Read books",
    "spanish": "Study flashcards (Anki)",
    "weight": "Weight check (100 kg goal)",
    "countries": "Learn World's Countries",
}

DEFAULT_HABIT_BANK = [
    "Clean desk & reset workspace (10 min)",
    "15-minute stretch / mobility",
    "Drink 3L water today",
    "Plan tomorrow's top 3 priorities",
    "Review old notes / flashcards (20 min)",
    "20-minute walk outside without phone",
]

# Paths
DATA_DIR = Path("/app/data")
STATE_FILE = DATA_DIR / "state.json"
WEIGHT_LOG_FILE = DATA_DIR / "weight_log.json"
WEIGHT_NOTEPAD_FILE = DATA_DIR / "weight_notepad.md"
COUNTRIES_LOG_FILE = DATA_DIR / "countries_log.json"
COUNTRIES_NOTEPAD_FILE = DATA_DIR / "countries_notepad.md"
SSH_MOUNT_KEY = Path("/app/ssh/id_ed25519")
SSH_RUNTIME_KEY = Path("/tmp/id_ed25519")

# TTS
TTS_VOICE = "en-US-AndrewNeural"
