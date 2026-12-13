# Pocket Goggins — Self-Hosted Docker & Server Runbook (`brain/`)

> **SECURITY WARNING:** Never commit your `.env` file or share your `TELEGRAM_TOKEN`, `GEMINI_API_KEY`, `GEMINI_VISION_API_KEY`, or SSH private keys with anyone!

## First-Time Setup (Beginner Step-by-Step)

1. **Install Docker:** Download and start [Docker Desktop](https://www.docker.com/products/docker-desktop/) (macOS/Windows) or Docker Engine (Linux) on the computer you want running 24/7.
2. **Download this repo** onto that machine and open Terminal in the `brain/` folder:
   ```bash
   cd pocket-goggins-public/brain
   cp .env.example .env
   ```
3. **Create your Telegram Bot:** Message `@BotFather` in Telegram → send `/newbot` → copy your Bot Token.
4. **Edit `.env`:** Paste `TELEGRAM_TOKEN=` and `GEMINI_API_KEY=` (plus optional `GEMINI_VISION_API_KEY=` for Vision Proof-of-Work). Leave `ALLOWED_USER_ID=` blank for the very first boot.
5. **Start Docker:**
   ```bash
   docker compose up -d --build
   ```
6. **Lock the bot to your Telegram account:** Message `/myid` to your **own new bot** in Telegram. Paste the numeric ID it replies with into `ALLOWED_USER_ID=` in `.env`, then apply it:
   ```bash
   docker compose up -d --force-recreate
   ```

---

## Container Reference (`docker-compose.yml` / `pocket-goggins-brain`)

### Key Files
* `brain/config.py` — Environment loading, model routing chains (`FAST_CHAIN`, `SMART_CHAIN`, `VISION_PRIMARY`/`VISION_FALLBACK`), `IPHONE_KILL_ALLOWLIST`, `MUST_HABITS`, `DEFAULT_HABIT_BANK`, and tuning constants.
* `brain/state.py` — `state.json` persistence, daily midnight rollover (`BASELINE_MOOD = 15`), Mood decay, Doghouse triggers, Habit Bank, Catastrophes/Goodnesses, Weight Tracker, and Countries log.
* `brain/anki_reader.py` — Optional read-only SQLite reader for Anki collections mounted at `/app/anki:ro` (`ANKI_DECK_NAME` / `ANKI_DECK_ID` or all decks combined if blank).
* `brain/gemini_brain.py` — Dual Gemini clients (`GEMINI_API_KEY` for chat/tracking, `GEMINI_VISION_API_KEY` for Vision Proof-of-Work), persona, 503 retry/fallback, image compression, and `edge-tts` + `ffmpeg` OGG voice synthesis.
* `brain/main.py` — FastAPI REST API (`8000`), Telegram bot commands & photo handler, `nag_loop`, `mood_decay_loop`, and `daily_checkin_loop`.
* `brain/.env` — Private secrets (**never distribute**).
* `brain/Dockerfile` & `docker-compose.yml` — Python 3.12-slim + `openssh-client` + `tzdata` + `ffmpeg`; mounts `./data:/app/data` and `./ssh:/app/ssh:ro`.

### Control Commands (run inside `brain/`)
* Status: `docker compose ps`
* Live logs: `docker compose logs -f`
* Last 40 log lines: `docker compose logs --tail=40`
* Rebuild & apply code edits: `docker compose up -d --build`
* Reload after `.env` edit only: `docker compose up -d --force-recreate`
* Stop / Start: `docker compose down` / `docker compose up -d`
* Health check: `curl -s http://YOUR-SERVER-IP:8000/health`
* Dashboard JSON: `curl -s http://YOUR-SERVER-IP:8000/api/dashboard | python3 -m json.tool`

### Telegram Bot Commands (`@your_bot`)
* **Natural Language Updates:** Just text naturally (e.g., *"I read my book for 30 mins today"*, *"I weighed 104.2 kg"*, *"Doing push day today, add finish math hw"*) — AI updates `state.json` automatically and shows `[Updated: ...]` (slash commands still work too).
* `/today` (or `/tasks`) — Full daily dashboard (Mood, Doghouse, MUST habits + Anki Top 5000 due count, Today's Specific Tasks, Bank habit, Swim/Workout, Weight, Goodnesses & Catastrophes)
* `/add <task>` | `/del <num>` — Add or remove today's unique daily task
* `/must [add <label> | del <key>]` — Add or remove Everyday MUST habits (the AI can also add/remove tasks and MUST habits in chat)
* `/done <num | habit_key>` — Mark task or habit done (`read_book`, `spanish`, `weight`, `countries`, `bank`, `workout`, or any custom MUST key)
* `/weight <num> [kg|lbs]` — Log weight toward 100 kg goal (updates `weight_log.json` & `weight_notepad.md`)
* `/countries [note]` — Log dated countries/geography milestone (updates `countries_log.json` & `countries_notepad.md`)
* `/swim [yes|no|rest]` — Log Mon/Wed/Fri 5:30 AM swimming attendance
* `/workout [push|pull|legs|rest|done]` — Set or finish today's workout
* `/bank [add <text> | del <num> | pick | done]` — Manage Random Daily Habit Bank
* `/plan [add <text> | done <num> | del <num>]` — Manage Future Plans
* `/doghouse [status|off|on]` — Check or override Doghouse Mode
* `/voice` / `/say <text>` — Toggle TTS voice notes or test voice synthesis
* `/ambush [text]` — Open Pocket Goggins on iPhone via SSH and fire simultaneous speaker + notification roast
* **Send a Photo** — Vision Proof-of-Work check (`GEMINI_VISION_API_KEY`, `gemini-4-hydrogen` first; blocks duplicate image hashes and has Hydrogen reject same-task/repetitive photos against `today_proofs`, while still allowing legitimately different tasks anytime)
* `/enforcer` | `/kill <app>` | `/stop` | `/calm` | `/forget` | `/clear` | `/myid`

---

## iPhone Snitch & Tweaks (`PocketGogginsSnitch.deb` v1.0.1 — `com.jealousai.springboardsnitch`)
* **Components:**
  * `PocketGogginsSnitch.dylib` (`SpringBoard`) — Watches `FBSDisplayLayoutMonitor` for `Instagram`, `TikTok`, `Reddit`, `Twitter`, `Twitch`, and `Snapchat`, plus forwards YouTube Shorts Darwin notifications (`com.jealousai.shorts.opened`/`closed`) over Tailscale HTTP and auto-closes Shorts when YouTube leaves foreground or is force-killed.
  * `PocketGogginsShorts.dylib` (`com.google.ios.youtube`) — Hooks Shorts/Reel controllers (`YTShortsPlayerViewController`, `YTReelWatchRootViewController`, `YTAppReelWatchRootViewController`, `YTReelContainerViewController`, `YTReelPlayerViewController`) and notifies `SpringBoard` via Darwin notifications (leaving regular YouTube videos alone and avoiding `YouTube.app`'s ATS HTTP block).
* **Important NathanLR Requirement:** After installing/re-jailbreaking with NathanLR, ensure **YouTube** is enabled inside **NathanLR → Inject into Apps** (`appstorehelper.dylib`), otherwise user-app tweaks will not load inside `YouTube.app`.
* **Rebuild `.deb` from Mac:** `cd ~/jealous-ai/ios-tweak && ./build_tweak.sh` (packages `/var/mobile/Documents/PocketGogginsSnitch.deb` via `dpkg-deb`; install in Filza and Respring).
