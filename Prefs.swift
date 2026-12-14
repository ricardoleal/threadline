import AppKit
import Foundation

enum TimerSound: String, CaseIterable {
    case none = "None"
    case basso = "Basso", blow = "Blow", bottle = "Bottle", frog = "Frog"
    case funk = "Funk", glass = "Glass", hero = "Hero", morse = "Morse"
    case ping = "Ping", pop = "Pop", purr = "Purr", sosumi = "Sosumi"
    case submarine = "Submarine", tink = "Tink"
}

@MainActor
enum TimerSoundPlayer {
    private static var current: NSSound?
    private static let repeatDelegate = RepeatDelegate()

    static func stop() {
        repeatDelegate.remaining = 0
        let sound = current
        current = nil
        sound?.stop()
    }

    static func play(_ choice: TimerSound, volume: Float, repetitions: Int = 1) throws {
        stop()
        guard choice != .none, volume > 0 else { return }
        guard let sound = NSSound(named: NSSound.Name(choice.rawValue))?.copy() as? NSSound else {
            throw SoundError.unavailable(choice.rawValue)
        }
        try play(sound, volume: volume, repetitions: repetitions)
    }

    static func play(_ sound: NSSound, volume: Float, repetitions: Int) throws {
        stop()
        guard volume > 0 else { return }
        sound.volume = volume
        sound.delegate = repeatDelegate
        repeatDelegate.remaining = min(5, max(1, repetitions)) - 1
        guard sound.play() else { throw SoundError.playback(sound.name ?? "unknown") }
        current = sound
    }

    private final class RepeatDelegate: NSObject, NSSoundDelegate {
        var remaining = 0

        nonisolated func sound(_ sound: NSSound, didFinishPlaying successfully: Bool) {
            Task { @MainActor in
                guard sound === current else { return }
                guard successfully else {
                    NSLog("Threadline sound playback failed: %@", sound.name ?? "unknown")
                    stop()
                    return
                }
                guard remaining > 0 else {
                    current = nil
                    return
                }
                remaining -= 1
                if !sound.play() {
                    NSLog("Threadline could not repeat sound: %@", sound.name ?? "unknown")
                    stop()
                }
            }
        }
    }

    enum SoundError: LocalizedError {
        case unavailable(String), playback(String)

        var errorDescription: String? {
            switch self {
            case .unavailable(let name): "The macOS sound \(name) is unavailable."
            case .playback(let name): "Could not play the macOS sound \(name)."
            }
        }
    }
}

enum TimerMode: String, CaseIterable {
    case pomodoro, freestyle
}

enum PomodoroEndBehavior: String {
    case breakTimer, warning
}

/// Reads the values saved by the Timer tab in Settings, with defaults.
enum Prefs {
    static var timerMode: TimerMode {
        TimerMode(rawValue: UserDefaults.standard.string(forKey: "timerMode") ?? "") ?? .pomodoro
    }
    static var pomodoroEndBehavior: PomodoroEndBehavior {
        PomodoroEndBehavior(rawValue: UserDefaults.standard.string(forKey: "pomodoroEndBehavior") ?? "") ?? .breakTimer
    }
    static var repeatBreakWarnings: Bool { flag("repeatBreakWarnings", false) }
    static var allowBreakReminderPostpone: Bool { flag("allowBreakReminderPostpone", true) }
    static var focus: TimeInterval { minutes("focusMinutes", 25) }
    static var shortBreak: TimeInterval { minutes("shortBreakMinutes", 5) }
    static var longBreak: TimeInterval { minutes("longBreakMinutes", 15) }
    static var longBreakEvery: Int {
        let v = UserDefaults.standard.integer(forKey: "longBreakEvery")
        return v > 0 ? v : 4
    }
    static var resumeWithRemaining: Bool { flag("resumeWithRemaining", true) }
    static var autoStartBreaks: Bool { flag("autoStartBreaks", true) }
    static var countBreaksInProject: Bool { flag("countBreaksInProject", true) }
    /// Identity shown on exported PDF timesheets.
    static var profileName: String { text("profileName") }
    static var profileEmail: String { text("profileEmail") }
    static var playSound: Bool { flag("playSound", true) }
    static var reminderSound: TimerSound {
        TimerSound(rawValue: UserDefaults.standard.string(forKey: "reminderSound") ?? "") ?? .glass
    }
    static var breakFinishedSound: TimerSound {
        TimerSound(rawValue: UserDefaults.standard.string(forKey: "breakFinishedSound") ?? "") ?? .ping
    }
    static var soundVolume: Float {
        let value = UserDefaults.standard.object(forKey: "soundVolume") as? Double ?? 1
        return value.isFinite ? Float(min(1, max(0, value))) : 1
    }
    static var soundRepetitions: Int {
        let value = UserDefaults.standard.object(forKey: "soundRepetitions") as? Int ?? 1
        return min(5, max(1, value))
    }

    private static func minutes(_ key: String, _ fallback: Int) -> TimeInterval {
        let v = UserDefaults.standard.integer(forKey: key)
        return TimeInterval((v > 0 ? v : fallback) * 60)
    }

    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    private static func text(_ key: String) -> String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
