import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

enum TileStatus: Equatable {
    case empty
    case typing
    case correct
    case present
    case absent

    var color: Color {
        switch self {
        case .empty: return Color.white.opacity(0.06)
        case .typing: return Color.white.opacity(0.16)
        case .correct: return Color(red: 0.18, green: 0.72, blue: 0.44)
        case .present: return Color(red: 0.85, green: 0.62, blue: 0.16)
        case .absent: return Color.black.opacity(0.45)
        }
    }
}

struct WordleView: View {
    @AppStorage("wordle_wins") private var wins = 0
    @AppStorage("wordle_streak") private var streak = 0
    @AppStorage("wordle_daily_date") private var completedDailyDate = ""

    @State private var isDailyMode = true
    @State private var targetWord = ""
    @State private var guesses: [String] = []
    @State private var currentGuess = ""
    @State private var gameOver = false
    @State private var won = false
    @State private var bannerMessage: String?
    @State private var copiedFeedback = false
    #if os(macOS)
    @State private var keyMonitor: Any?
    #endif

    private let maxGuesses = 6
    private let wordLength = 5

    private let keyRows = [
        ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
        ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
        ["ENTER", "Z", "X", "C", "V", "B", "N", "M", "DEL"],
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                GlassCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("WORDLE")
                                .font(.system(size: 20, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                            Text(isDailyMode ? "Daily Challenge (\(todayKey()))" : "Unlimited Practice")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }
                        Spacer()
                        HStack(spacing: 10) {
                            statBadge(label: "Wins", value: "\(wins)", color: EnforcerTheme.chill)
                            statBadge(label: "Streak", value: "\(streak)", color: EnforcerTheme.accentViolet)
                        }
                    }
                }

                // Mode switcher
                HStack(spacing: 10) {
                    Button(isDailyMode ? "Daily Word ✓" : "Daily Word") {
                        isDailyMode = true
                        startNewGame(daily: true)
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(isDailyMode ? EnforcerTheme.accentViolet : Color.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)

                    Button(!isDailyMode ? "Unlimited ✓" : "Unlimited") {
                        isDailyMode = false
                        startNewGame(daily: false)
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(!isDailyMode ? EnforcerTheme.accentViolet : Color.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)

                    Spacer()

                    if !isDailyMode || gameOver {
                        Button("New Word") {
                            isDailyMode = false
                            startNewGame(daily: false)
                        }
                        .font(.caption.weight(.bold))
                        .buttonStyle(.bordered)
                    }
                }

                if let msg = bannerMessage {
                    Text(msg)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(won ? EnforcerTheme.chill : EnforcerTheme.warning)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.09), in: Capsule())
                }

                // 6x5 Board
                VStack(spacing: 6) {
                    ForEach(0..<maxGuesses, id: \.self) { row in
                        HStack(spacing: 6) {
                            ForEach(0..<wordLength, id: \.self) { col in
                                let info = tileInfo(row: row, col: col)
                                Text(info.letter)
                                    .font(.system(size: 22, weight: .black, design: .rounded))
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(info.status.color)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(
                                                info.status == .typing ? Color.white.opacity(0.45) : Color.white.opacity(0.1),
                                                lineWidth: 1.2
                                            )
                                    )
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                if gameOver {
                    HStack(spacing: 12) {
                        Button(copiedFeedback ? "Copied Grid!" : "Share Result") {
                            copyGrid()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EnforcerTheme.chill)

                        Button("Play Another") {
                            isDailyMode = false
                            startNewGame(daily: false)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // On-screen Keyboard
                VStack(spacing: 6) {
                    ForEach(keyRows, id: \.self) { row in
                        HStack(spacing: 4) {
                            ForEach(row, id: \.self) { key in
                                Button {
                                    handleKeyTap(key)
                                } label: {
                                    Text(key == "DEL" ? "⌫" : key)
                                        .font(.system(size: key.count > 1 ? 11 : 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(keyForeground(key))
                                        .frame(maxWidth: key.count > 1 ? 54 : 34, minHeight: 42)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(keyBackground(key))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .onAppear {
            if targetWord.isEmpty {
                startNewGame(daily: isDailyMode)
            }
            installMacKeyMonitor()
        }
        .onDisappear {
            removeMacKeyMonitor()
        }
    }

    private func statBadge(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(EnforcerTheme.subtleText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func todayKey() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: Date())
    }

    private func startNewGame(daily: Bool) {
        guesses = []
        currentGuess = ""
        gameOver = false
        won = false
        copiedFeedback = false
        bannerMessage = nil

        if daily {
            let key = todayKey()
            var hash = 5381
            for scalar in key.unicodeScalars {
                hash = ((hash << 5) &+ hash) &+ Int(scalar.value)
            }
            let idx = abs(hash) % Self.targetWords.count
            targetWord = Self.targetWords[idx]
            if completedDailyDate == key {
                bannerMessage = "Daily word already cleared today — feel free to switch to Unlimited!"
            }
        } else {
            targetWord = Self.targetWords.randomElement() ?? "FOCUS"
        }
    }

    private func tileInfo(row: Int, col: Int) -> (letter: String, status: TileStatus) {
        if row < guesses.count {
            let guess = guesses[row]
            let statuses = evaluateGuess(guess, target: targetWord)
            let ch = String(Array(guess)[col])
            return (ch, statuses[col])
        } else if row == guesses.count && !gameOver {
            let chars = Array(currentGuess)
            if col < chars.count {
                return (String(chars[col]), .typing)
            }
        }
        return ("", .empty)
    }

    private func evaluateGuess(_ guess: String, target: String) -> [TileStatus] {
        let gChars = Array(guess)
        var tChars: [Character?] = Array(target)
        var result = Array(repeating: TileStatus.absent, count: wordLength)

        for i in 0..<wordLength {
            if gChars[i] == tChars[i] {
                result[i] = .correct
                tChars[i] = nil
            }
        }
        for i in 0..<wordLength where result[i] != .correct {
            if let matchIdx = tChars.firstIndex(of: gChars[i]) {
                result[i] = .present
                tChars[matchIdx] = nil
            }
        }
        return result
    }

    private func keyStatus(_ key: String) -> TileStatus {
        var best: TileStatus = .empty
        for guess in guesses {
            let statuses = evaluateGuess(guess, target: targetWord)
            for (idx, ch) in guess.enumerated() where String(ch) == key {
                let st = statuses[idx]
                if st == .correct { return .correct }
                if st == .present { best = .present }
                else if st == .absent && best == .empty { best = .absent }
            }
        }
        return best
    }

    private func keyBackground(_ key: String) -> Color {
        if key == "ENTER" { return EnforcerTheme.accentViolet }
        if key == "DEL" { return Color.white.opacity(0.24) }
        let st = keyStatus(key)
        return st == .empty ? Color.white.opacity(0.28) : st.color
    }

    private func keyForeground(_ key: String) -> Color {
        if key.count > 1 { return .white }
        return keyStatus(key) == .absent ? Color.white.opacity(0.32) : .white
    }

    private func handleKeyTap(_ key: String) {
        guard !gameOver else { return }
        if key == "DEL" {
            if !currentGuess.isEmpty {
                currentGuess.removeLast()
                bannerMessage = nil
            }
            return
        }
        if key == "ENTER" {
            submitGuess()
            return
        }
        if currentGuess.count < wordLength && key.count == 1 {
            currentGuess.append(key)
            bannerMessage = nil
        }
    }

    private func submitGuess() {
        guard currentGuess.count == wordLength else {
            bannerMessage = "Need 5 letters"
            return
        }
        let upper = currentGuess.uppercased()
        guard isValidEnglishWord(upper) else {
            bannerMessage = "Not in word list: \(upper)"
            return
        }

        guesses.append(upper)
        currentGuess = ""

        if upper == targetWord {
            won = true
            gameOver = true
            wins += 1
            streak += 1
            if isDailyMode {
                completedDailyDate = todayKey()
            }
            bannerMessage = "Locked in! Solved in \(guesses.count)/\(maxGuesses)."
        } else if guesses.count >= maxGuesses {
            won = false
            gameOver = true
            streak = 0
            bannerMessage = "Word was \(targetWord). Stay sharp."
        }
    }

    private func isValidEnglishWord(_ word: String) -> Bool {
        if Self.targetWordSet.contains(word) || Self.extraValidWords.contains(word) {
            return true
        }
        let lower = word.lowercased()
        #if os(macOS)
        let range = NSSpellChecker.shared.checkSpelling(of: lower, startingAt: 0)
        return range.location == NSNotFound
        #elseif os(iOS)
        let checker = UITextChecker()
        let range = NSRange(location: 0, length: lower.utf16.count)
        let miss = checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0, wrap: false, language: "en")
        return miss.location == NSNotFound
        #else
        return true
        #endif
    }

    private func copyGrid() {
        let title = isDailyMode ? "Pocket Goggins Wordle (\(todayKey()))" : "Pocket Goggins Wordle"
        let header = "\(title) \(won ? "\(guesses.count)" : "X")/\(maxGuesses)"
        let rows = guesses.map { g -> String in
            evaluateGuess(g, target: targetWord).map { st in
                switch st {
                case .correct: return "🟩"
                case .present: return "🟨"
                default: return "⬛"
                }
            }.joined()
        }
        let text = ([header] + rows).joined(separator: "\n")
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
        copiedFeedback = true
    }

    private func installMacKeyMonitor() {
        #if os(macOS)
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let chars = event.charactersIgnoringModifiers?.uppercased() {
                if event.keyCode == 36 || event.keyCode == 76 {
                    handleKeyTap("ENTER")
                    return nil
                }
                if event.keyCode == 51 {
                    handleKeyTap("DEL")
                    return nil
                }
                if chars.count == 1, let ch = chars.first, ch >= "A" && ch <= "Z" {
                    handleKeyTap(String(ch))
                    return nil
                }
            }
            return event
        }
        #endif
    }

    private func removeMacKeyMonitor() {
        #if os(macOS)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        #endif
    }

    private static let targetWords: [String] = [
        "ABOUT", "ABOVE", "ABUSE", "ACTOR", "ACUTE", "ADMIT", "ADOPT", "ADULT", "AFTER", "AGAIN",
        "AGENT", "AGREE", "AHEAD", "ALARM", "ALBUM", "ALERT", "ALIKE", "ALIVE", "ALLOW", "ALONE",
        "ALONG", "ALTER", "AMONG", "ANGER", "ANGLE", "ANGRY", "APART", "APPLE", "APPLY", "ARENA",
        "ARGUE", "ARISE", "ARRAY", "ASIDE", "ASSET", "AUDIO", "AUDIT", "AVOID", "AWARD", "AWARE",
        "BADLY", "BAKER", "BASIC", "BASIS", "BEACH", "BEGAN", "BEGIN", "BEGUN", "BEING", "BELOW",
        "BENCH", "BILLY", "BIRTH", "BLACK", "BLAME", "BLIND", "BLOCK", "BLOOD", "BOARD", "BOOST",
        "BOOTH", "BOUND", "BRAIN", "BRAND", "BREAD", "BREAK", "BREED", "BRIEF", "BRING", "BROAD",
        "BROKE", "BROWN", "BUILD", "BUILT", "BUYER", "CABLE", "CALIF", "CARRY", "CATCH", "CAUSE",
        "CHAIN", "CHAIR", "CHART", "CHASE", "CHEAP", "CHECK", "CHEST", "CHIEF", "CHILD", "CHINA",
        "CHOSE", "CIVIL", "CLAIM", "CLASS", "CLEAN", "CLEAR", "CLICK", "CLOCK", "CLOSE", "COACH",
        "COAST", "COULD", "COUNT", "COURT", "COVER", "CRAFT", "CRASH", "CREAM", "CRIME", "CROSS",
        "CROWD", "CROWN", "CURVE", "CYCLE", "DAILY", "DANCE", "DATED", "DEALT", "DEATH", "DEBUT",
        "DELAY", "DEPTH", "DOING", "DOUBT", "DOZEN", "DRAFT", "DRAMA", "DRAWN", "DREAM", "DRESS",
        "DRINK", "DRIVE", "DROVE", "DYING", "EAGER", "EARLY", "EARTH", "EIGHT", "ELITE", "EMPTY",
        "ENEMY", "ENJOY", "ENTER", "ENTRY", "EQUAL", "ERROR", "EVENT", "EVERY", "EXACT", "EXIST",
        "EXTRA", "FAITH", "FALSE", "FAULT", "FIBER", "FIELD", "FIFTH", "FIFTY", "FIGHT", "FINAL",
        "FIRST", "FIXED", "FLASH", "FLEET", "FLOOR", "FLUID", "FOCUS", "FORCE", "FORTH", "FORTY",
        "FORUM", "FOUND", "FRAME", "FRANK", "FRAUD", "FRESH", "FRONT", "FRUIT", "FULLY", "FUNNY",
        "GIANT", "GIVEN", "GLASS", "GLOBE", "GOING", "GRACE", "GRADE", "GRAND", "GRANT", "GRASS",
        "GREAT", "GREEN", "GROSS", "GROUP", "GROWN", "GUARD", "GUESS", "GUEST", "GUIDE", "HAPPY",
        "HARRY", "HEART", "HEAVY", "HENCE", "HORSE", "HOTEL", "HOUSE", "HUMAN", "IDEAL", "IMAGE",
        "INDEX", "INNER", "INPUT", "ISSUE", "JOINT", "JONES", "JUDGE", "KNOWN", "LABEL", "LARGE",
        "LASER", "LATER", "LAUGH", "LAYER", "LEARN", "LEASE", "LEAST", "LEAVE", "LEGAL", "LEVEL",
        "LIGHT", "LIMIT", "LINKS", "LIVES", "LOCAL", "LOGIC", "LOOSE", "LOWER", "LUCKY", "LUNCH",
        "LYING", "MAGIC", "MAJOR", "MAKER", "MARCH", "MATCH", "MAYBE", "MAYOR", "MEANT", "MEDIA",
        "METAL", "MIGHT", "MINOR", "MINUS", "MIXED", "MODEL", "MONEY", "MONTH", "MORAL", "MOTOR",
        "MOUNT", "MOUSE", "MOUTH", "MOVIE", "MUSIC", "NEEDS", "NEVER", "NEWLY", "NIGHT", "NOISE",
        "NORTH", "NOTED", "NOVEL", "NURSE", "OCCUR", "OCEAN", "OFFER", "OFTEN", "ORDER", "OTHER",
        "OUGHT", "PAINT", "PANEL", "PAPER", "PARTY", "PEACE", "PHASE", "PHONE", "PHOTO", "PIECE",
        "PILOT", "PITCH", "PLACE", "PLAIN", "PLANE", "PLANT", "PLATE", "POINT", "POUND", "POWER",
        "PRESS", "PRICE", "PRIDE", "PRIME", "PRINT", "PRIOR", "PRIZE", "PROOF", "PROUD", "PROVE",
        "QUEEN", "QUICK", "QUIET", "QUITE", "RADIO", "RAISE", "RANGE", "RAPID", "RATIO", "REACH",
        "REACT", "READY", "REFER", "RIGHT", "RIVAL", "RIVER", "ROBOT", "ROUGH", "ROUND", "ROUTE",
        "ROYAL", "RURAL", "SCALE", "SCENE", "SCOPE", "SCORE", "SENSE", "SERVE", "SEVEN", "SHALL",
        "SHAPE", "SHARE", "SHARP", "SHEET", "SHELF", "SHELL", "SHIFT", "SHIRT", "SHOCK", "SHOOT",
        "SHORT", "SHOWN", "SIGHT", "SINCE", "SIXTH", "SIXTY", "SIZED", "SKILL", "SLEEP", "SLIDE",
        "SMALL", "SMART", "SMILE", "SMITH", "SMOKE", "SOLID", "SOLVE", "SORRY", "SOUND", "SOUTH",
        "SPACE", "SPARE", "SPEAK", "SPEED", "SPEND", "SPENT", "SPLIT", "SPOKE", "SPORT", "STAFF",
        "STAGE", "STAKE", "STAND", "START", "STATE", "STEAM", "STEEL", "STICK", "STILL", "STOCK",
        "STONE", "STOOD", "STORE", "STORM", "STORY", "STRIP", "STUCK", "STUDY", "STUFF", "STYLE",
        "SUGAR", "SUITE", "SUPER", "SWEET", "SWEAT", "TABLE", "TAKEN", "TASTE", "TAXES", "TEACH",
        "TEETH", "TEXAS", "THANK", "THEFT", "THEIR", "THEME", "THERE", "THESE", "THICK", "THING",
        "THINK", "THIRD", "THOSE", "THREE", "THREW", "THROW", "TIGHT", "TIMES", "TIRED", "TITLE",
        "TODAY", "TOPIC", "TOTAL", "TOUCH", "TOUGH", "TOWER", "TRACK", "TRADE", "TRAIN", "TREAT",
        "TREND", "TRIAL", "TRIED", "TRIES", "TRUCK", "TRULY", "TRUST", "TRUTH", "TWICE", "UNDER",
        "UNDUE", "UNION", "UNITY", "UNTIL", "UPPER", "UPSET", "URBAN", "USAGE", "USUAL", "VALID",
        "VALUE", "VIDEO", "VIRUS", "VISIT", "VITAL", "VOICE", "WASTE", "WATCH", "WATER", "WHEEL",
        "WHERE", "WHICH", "WHILE", "WHITE", "WHOLE", "WHOSE", "WOMAN", "WOMEN", "WORLD", "WORRY",
        "WORSE", "WORST", "WORTH", "WOULD", "WOUND", "WRITE", "WRONG", "WROTE", "YIELD", "YOUNG",
        "YOUTH", "GRIND", "CRUSH", "BRAVE", "BLAZE", "CLIMB", "DRILL", "FLAME", "HASTE", "PRIDE",
    ]
    private static let targetWordSet = Set(targetWords)
    private static let extraValidWords: Set<String> = [
        "ADIEU", "CRANE", "SLATE", "STARE", "ROAST", "AUDIO", "RAISE", "ARISE", "IRATE", "SNARE",
        "ORATE", "TRAIN", "BRAIN", "PLUMB", "CHILL", "ANKIS", "MOODS", "GOALS", "TASKS",
    ]
}
