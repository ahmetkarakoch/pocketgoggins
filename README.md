# Pocket Goggins — Cross-Device AI Accountability Enforcer

A zero-server-capable, cross-device accountability coach built in SwiftUI (iOS + macOS), powered by **Google Gemini** (`BYOK`), native notifications, Vision Proof-of-Work, customizable check-in schedules, and offline geography/word games.

> No Docker, Python server, or Terminal required in **Zero-Server Mode** — just install the app and follow the built-in 6-step Setup & User Guide Wizard.

---

## Download & Install (No Coding or Xcode Needed)

The files inside the `app/` folder are the **raw Swift source code** (for developers). **To actually install the app on your iPhone or Mac, go to the Releases page:**

👉 **[Download Pocket Goggins (Latest Release)](https://github.com/ahmetkarakoch/pocketgoggins/releases/latest)**

### iPhone / iPad (`PocketGoggins.ipa`)
Because this is a free `$0` open-source app (not on Apple's paid App Store), install the `.ipa` file using any standard iOS sideloader:
* **TrollStore (iOS 14.0–16.6.1 / 17.0):** Download `PocketGoggins.ipa` → share/open in TrollStore → **Install**. (Permanent, no 7-day resigning needed.)
* **Regular non-jailbroken iPhone (iOS 16+):** Download `PocketGoggins.ipa` and install for free using **AltStore**, **SideStore**, or **Sideloadly** with your normal Apple ID.

### Mac (`PocketGoggins-Mac.zip` — Universal Apple Silicon & Intel)

**Easiest 1-line install (no Gatekeeper "damaged/broken" warning):**
```bash
curl -fsSL https://github.com/ahmetkarakoch/pocketgoggins/releases/latest/download/PocketGoggins-Mac.zip -o /tmp/PocketGoggins-Mac.zip && rm -rf "/Applications/Pocket Goggins.app" && ditto -x -k /tmp/PocketGoggins-Mac.zip /Applications && xattr -cr "/Applications/Pocket Goggins.app" && rm /tmp/PocketGoggins-Mac.zip && open "/Applications/Pocket Goggins.app"
```

**Or manual `.zip` download:**
1. Download `PocketGoggins-Mac.zip` from **[Releases](https://github.com/ahmetkarakoch/pocketgoggins/releases/latest)**, double-click to unzip, and drag **Pocket Goggins.app** into **Applications**.
2. Because the app isn't notarized with a paid \$99/yr Apple Developer ID, browsers tag downloaded `.zip` files with macOS quarantine (which can trigger *"Pocket Goggins is damaged and can't be opened"*). Run this once in Terminal before opening:
   ```bash
   xattr -cr "/Applications/Pocket Goggins.app"
   ```

---

## Features

1. **Built-in 6-Step Setup Wizard & AI Routine Builder**
   * Guides new users through creating free **Google AI Studio API keys** (1 key for Chat/Tracking + optional 2nd key for Vision Proof-of-Work) with live **Verify Key** diagnostics.
   * **Plain-English AI Routine Builder:** Describe your weekly routine in your own words (daily MUSTs, classes/cardio days, gym splits, optional weight goal) and Gemini automatically populates your schedule, habits, and reminders — every single item stays editable inline on **Today** too.
   * **Multi-Device Support (Unlimited Devices):**
     * **Solo Device Mode:** 100% local Swift Brain (`local_brain_state.json`), zero external servers.
     * **Mac Menu Bar Sync Hub (`Network.framework` + Bonjour):** One toggle lets your Mac host a built-in local sync server (`port 8765`, auto-discovered on Wi-Fi/Tailscale) — zero Docker or Terminal needed.
     * **GitHub Gist Cloud Sync:** Optional 1-tap private GitHub Gist sync so any number of iPhones, iPads, and Macs share live state from anywhere (even over cellular without a Mac).
     * **Power-User Docker Server (`brain/`):** Optional self-hosted mode for a 24/7 Telegram bot + `edge-tts` voice notes, optional Anki flashcard telemetry, and jailbroken SSH app-kill enforcement.
2. **Accountability Engine, Check-In Intensity & Quiet Hours**
   * Dynamic **Mood Meter (`0–100`)**, **Doghouse Lockdown Mode**, daily midnight rollover, 25-minute clean-focus mood decay, **Everyday MUSTs**, **Today's Unique Tasks**, **Daily Habit Bank**, **Future Plans**, **Coach Avatar** upload/URL picker, **Requests & Recommendations** notepad, and a **Goodnesses/Catastrophes** audit ledger.
   * **Custom AI Push Intensity & Do Not Disturb:** Pick preset intensities (*Light 2×/day*, *Strict 4×/day*, *Hardcore 6×/day*, *Hourly*) or choose exact hours, plus configure Quiet Hours so notifications stay silent while you sleep.
   * **Vision Proof-of-Work:** Upload camera/library work photos with caption + preview; includes SHA-256 duplicate-hash and same-task anti-farming protections.
3. **Distraction Monitoring (`AppIntents` + Read-Only Mac Snitch)**
   * **iPhone Shortcuts (`AppIntents`):** Built-in **Check Distraction** and **Closed Distraction** actions eliminate custom URL/JSON blocks — works with a **1-Automation Multi-App Gatekeeper** (*When ANY selected distracting app opens → Check Distraction → Go to Home Screen*; add Apple's **Speak Text** action after Check Distraction for live speaker/AirPods audio roasts too).
   * **macOS App (`Read-Only`):** Watches distracting websites/apps (`NSWorkspace` + Accessibility/AppleEvents) and fires native macOS notifications without closing tabs or killing apps on your work Mac.
4. **Built-in Offline Brain Breaks (`World's Countries` + `Wordle`)**
   * Crisp Retina vector map quizzes across **Europe, Asia, Africa, North America, South America, Oceania, and World (197 countries)** with optional **Capitals** and **Flags** quiz modes (`world_maps.json` from public-domain Natural Earth data), auto-logging wins to your Countries tracker.
   * Native 5-letter **Wordle** with full keyboard state coloring.

---

## Repo Layout

```text
pocketgoggins/
├── app/                # XcodeGen + SwiftUI multiplatform app (macOS + iOS)
│   ├── project.yml
│   ├── build_apps.sh   # Builds Mac .app + TrollStore/sideloadable PocketGoggins.ipa
│   ├── Shared/         # Shared SwiftUI views, LocalBrainEngine, Gemini REST, Gist sync, AppIntents
│   ├── Mac/            # Menu bar app, LocalHubServer (NWListener), MacActivityMonitor
│   └── iOS/            # iOS app, camera proof picker, AVSpeechSynthesizer alert engine
├── brain/              # Optional Docker Python backend (Telegram bot + Anki + SSH killall)
├── ios-tweak/          # Optional rootless SpringBoard & YouTube Shorts .deb hooks for jailbroken iOS
└── LICENSE             # MIT License
```

## Quick Build (macOS / Xcode)

```bash
cd app
./build_apps.sh
```

* Outputs `app/build/DerivedData/Build/Products/Release/Pocket Goggins.app` (macOS) and `app/build/PocketGoggins.ipa` (iOS, sideload via TrollStore, AltStore, or SideStore).

---

## Security Warning: Keep All Keys Secret!

> **NEVER share, post, screenshot, or commit your Gemini API keys, Telegram Bot Token, GitHub Personal Access Token, or `brain/.env` file.** Anyone who gets your keys can drain your quota, rack up charges if billing is enabled, or take over your Telegram bot. Each user brings their own free keys and keeps them strictly private on their own device/server.

---

## Optional: Self-Hosted Docker Server + 24/7 Telegram Bot (`brain/`)

You do **not** need Docker or Telegram for **Zero-Server Mode** (everything runs inside the SwiftUI app). Only follow this section if you want an always-on server running your own Telegram bot:

1. **Install Docker** on a Mac, Windows, or Linux machine that stays powered on ([Docker Desktop](https://www.docker.com/products/docker-desktop/) or Docker Engine) and open it so the Docker daemon is running.
2. **Download / clone this repo** onto that machine and open a terminal inside the `brain/` folder:
   ```bash
   cd brain
   cp .env.example .env
   ```
3. **Create a Telegram bot:** Message [`@BotFather`](https://t.me/BotFather) on Telegram → send `/newbot` → choose a display name and username ending in `bot` → copy the HTTP API Bot Token.
4. **Configure `.env`:** Open `brain/.env` and paste your `TELEGRAM_TOKEN=` and `GEMINI_API_KEY=` (leave `ALLOWED_USER_ID=` blank for the first boot).
5. **Start the container:**
   ```bash
   docker compose up -d --build
   ```
   Verify it started cleanly with `docker compose logs -f` (`Ctrl + C` to exit logs).
6. **Lock the bot to yourself:** Open your **own new bot** in Telegram and send `/myid`. It replies with your numeric Telegram User ID — paste it into `ALLOWED_USER_ID=` in `brain/.env`, then reload:
   ```bash
   docker compose up -d --force-recreate
   ```
7. **Connect the mobile/Mac app (optional):** Pick **Self-Hosted Server** inside Pocket Goggins and enter `http://YOUR-SERVER-IP:8000` (e.g., over Tailscale). Full server commands live in `brain/RUNBOOK.md`.

---

## Optional: Connecting Anki Flashcard Stats (`brain/` Docker Only)

By default, **Anki card tracking is off** (Pocket Goggins does not include any personal flashcard database, and Zero-Server iOS mode cannot read desktop SQLite files). If you run the **Self-Hosted Docker (`brain/`)** backend on the same machine as Anki (or a self-hosted `anki-sync-server`), you can connect your live Anki stats read-only so the AI checks your due cards & daily reviews automatically:

1. **Find your Anki profile folder** (the folder that contains `collection.anki2`):
   * **macOS Desktop Anki:** `~/Library/Application Support/Anki2/<Your Profile Name>` (usually `User 1`)
   * **Windows Desktop Anki:** `%APPDATA%\Anki2\<Your Profile Name>`
   * **Linux Desktop Anki:** `~/.local/share/Anki2/<Your Profile Name>`
   * **Self-hosted `anki-sync-server`:** `~/anki-server/anki_data/<your_username>`
2. **Mount that folder read-only (`:ro`) in `brain/docker-compose.yml`:**
   Open `brain/docker-compose.yml` and uncomment the Anki line under `volumes:` with your real folder path:
   ```yaml
   volumes:
     - ./data:/app/data
     - ./ssh:/app/ssh:ro
     - ~/Library/Application Support/Anki2/User 1:/app/anki:ro
   ```
   *(Because it is mounted `:ro` and `anki_reader.py` copies the database to a temporary directory before querying, it will never corrupt or lock your Anki collection.)*
3. **Choose which deck to track (optional):**
   In `brain/.env`:
   * Leave `ANKI_DECK_NAME=` blank to track **all decks combined**.
   * Or set `ANKI_DECK_NAME=Spanish` (partial case-insensitive match works!) or `ANKI_DECK_ID=<numeric_id>` to focus on one deck.
   * Optionally change `ANKI_AUTO_DONE_MIN_CARDS=20` (default: completing 20+ cards today automatically checks off your study habit!).
4. **Apply the changes:**
   ```bash
   cd brain
   docker compose up -d --force-recreate
   ```
   Test `/today` in Telegram or open the **Today** tab in the app — your live Anki due cards, reviews today, and study hours card will appear automatically.
