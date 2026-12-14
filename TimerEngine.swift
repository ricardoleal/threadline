import AppKit
import Foundation
import Observation
import SwiftData

/// One timer at a time. Starting another item pauses the current one and keeps its remaining time.
@MainActor
@Observable
final class TimerEngine {
    enum Phase { case focus, shortBreak, longBreak }
    enum BreakWarningAction { case continueWorking, startBreak, postpone(BreakExtension) }
    enum BreakExtension: Int, CaseIterable { case five = 5, ten = 10, fifteen = 15 }

    private(set) var current: WorkItem?
    private(set) var lastPaused: WorkItem?
    private(set) var phase: Phase = .focus
    private(set) var mode: TimerMode = .pomodoro
    private(set) var remaining: TimeInterval = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var isRunning = false
    private(set) var persistenceError: String?
    private(set) var soundError: String?
    private(set) var breakWarning: UUID?
    private(set) var breakFinishedPrompt: UUID?
    /// The note field in the menu bar. Saved on pause/stop as the entry note and the resume note.
    var draftNote = ""

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let playSound: @MainActor (TimerSound, Float, Int) throws -> Void
    @ObservationIgnored private let stopSound: @MainActor () -> Void
    @ObservationIgnored private var endsAt: Date?
    @ObservationIgnored private var segmentStart: Date?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var focusDone = 0
    @ObservationIgnored private var elapsedAtStart: TimeInterval = 0
    @ObservationIgnored private var endBehavior: PomodoroEndBehavior = .breakTimer
    @ObservationIgnored private var repeatWarnings = false
    @ObservationIgnored private var warningInterval: TimeInterval = 0
    @ObservationIgnored private var warningCount = 0
    @ObservationIgnored private var postponedWarningUntil: Date?

    init(context: ModelContext, now: @escaping () -> Date = Date.init,
         playSound: @escaping @MainActor (TimerSound, Float, Int) throws -> Void = TimerSoundPlayer.play,
         stopSound: @escaping @MainActor () -> Void = TimerSoundPlayer.stop) {
        self.context = context
        self.now = now
        self.playSound = playSound
        self.stopSound = stopSound
    }

    // MARK: Display

    var timeString: String {
        let overdue = mode == .pomodoro && phase == .focus && remaining < 0
        let seconds = mode == .freestyle ? elapsed.rounded(.down)
            : overdue ? (-remaining).rounded(.down) : remaining.rounded(.up)
        let s = Int(max(0, seconds))
        let time = mode == .freestyle && s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
        return overdue ? "+\(time)" : time
    }

    var phaseLength: TimeInterval {
        switch phase {
        case .focus: Prefs.focus
        case .shortBreak: Prefs.shortBreak
        case .longBreak: Prefs.longBreak
        }
    }

    var progress: Double {
        guard mode == .pomodoro else { return 0 }
        guard phaseLength > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / phaseLength))
    }

    var breakDue: Bool {
        mode == .pomodoro && phase == .focus && endBehavior == .warning && remaining <= 0 && current != nil
    }

    var phaseName: String {
        if mode == .freestyle { return "Freestyle" }
        if breakDue { return "Break due" }
        if breakFinished { return "Break finished" }
        return phase == .focus ? "Focus" : "Break"
    }

    var breakFinished: Bool {
        current != nil && mode == .pomodoro && phase != .focus && !isRunning && remaining == 0
    }

    var menuBarTitle: String? {
        guard let item = current else { return nil }
        let raw = item.jiraKey ?? item.title
        let label = raw.count > 16 ? "\(raw.prefix(15))…" : raw
        return "\(breakDue ? "⚠ " : "")\(timeString) · \(label)"
    }

    // MARK: Actions

    /// Starts an item. Whatever is running is paused first, so nothing is lost.
    func start(_ item: WorkItem, fresh: Bool = false) {
        if current != nil { pause() }
        lastPaused = nil
        current = item
        mode = Prefs.timerMode
        endBehavior = Prefs.pomodoroEndBehavior
        repeatWarnings = Prefs.repeatBreakWarnings
        warningInterval = Prefs.focus
        phase = .focus
        let reuse = !fresh && Prefs.resumeWithRemaining
        if mode == .freestyle {
            elapsed = (!fresh ? item.pausedElapsed : nil) ?? 0
            remaining = 0
            item.pausedElapsed = nil
        } else {
            remaining = (reuse ? item.pausedRemaining : nil) ?? Prefs.focus
            if reuse, remaining == 0, endBehavior == .warning {
                remaining = -(item.pausedOvertime ?? 0)
            }
            elapsed = 0
            item.pausedRemaining = nil
            item.pausedOvertime = nil
        }
        warningCount = remaining <= 0 && mode == .pomodoro && endBehavior == .warning
            ? 1 + Int(max(0, -remaining) / warningInterval) : 0
        item.pausedAt = nil
        draftNote = ""
        run()
    }

    /// Continues the current item after a break ended or when breaks do not start by themselves.
    func resumeCurrent() {
        guard current != nil, !isRunning else { return }
        stopSound()
        if breakFinished, let item = current {
            start(item, fresh: true)
        } else {
            run()
        }
    }

    /// Pauses the running item. It moves to the Paused list with its remaining time and note.
    func pause() {
        guard let item = current else { return }
        let note = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if isRunning { updateClock() }
        if isRunning { logEntry(for: item, note: phase == .focus ? note : "", isBreak: phase != .focus) }
        if mode == .freestyle {
            item.pausedElapsed = elapsed
        } else if phase == .focus {
            item.pausedRemaining = max(0, remaining)
            item.pausedOvertime = remaining < 0 ? -remaining : nil
        } else {
            item.pausedRemaining = nil
            item.pausedOvertime = nil
        }
        if !note.isEmpty { item.resumeNote = note }
        item.pausedAt = now()
        lastPaused = item
        finish(item)
    }

    func prepareToQuit() throws {
        if current != nil { pause() }
        try context.save()
        persistenceError = nil
    }

    func clearPersistenceError() { persistenceError = nil }

    func forgetPaused(_ item: WorkItem) {
        if lastPaused?.persistentModelID == item.persistentModelID {
            lastPaused = nil
        }
    }

    func startBreak() {
        guard isRunning, breakDue else { return }
        segmentEnded(startBreakImmediately: true)
    }

    @discardableResult
    func handleBreakWarning(action: BreakWarningAction, warning: UUID) -> Bool {
        guard warning == breakWarning, isRunning, breakDue else { return false }
        switch action {
        case .continueWorking:
            stopSound()
            breakWarning = nil
            return true
        case .startBreak:
            startBreak()
            return true
        case .postpone(let duration):
            guard Prefs.allowBreakReminderPostpone else { return false }
            postponedWarningUntil = now().addingTimeInterval(TimeInterval(duration.rawValue * 60))
            stopSound()
            breakWarning = nil
            return true
        }
    }

    func dismissBreakWarning(_ warning: UUID) {
        if breakWarning == warning {
            stopSound()
            breakWarning = nil
        }
    }

    func dismissBreakFinishedPrompt(_ prompt: UUID) {
        if breakFinishedPrompt == prompt {
            stopSound()
            breakFinishedPrompt = nil
        }
    }

    @discardableResult
    func handleBreakFinished(prompt: UUID, extensionMinutes: BreakExtension? = nil) -> Bool {
        guard prompt == breakFinishedPrompt, breakFinished else { return false }
        if let extensionMinutes {
            extendBreak(extensionMinutes)
        } else {
            resumeCurrent()
        }
        return true
    }

    func extendBreak(_ duration: BreakExtension) {
        guard breakFinished else { return }
        stopSound()
        breakFinishedPrompt = nil
        postponedWarningUntil = nil
        remaining = TimeInterval(duration.rawValue * 60)
        run()
    }

    /// Stops the item completely, with no paused state to come back to.
    func stop() {
        guard let item = current else { return }
        let note = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if isRunning { updateClock() }
        if isRunning { logEntry(for: item, note: phase == .focus ? note : "", isBreak: phase != .focus) }
        item.pausedRemaining = nil
        item.pausedOvertime = nil
        item.pausedElapsed = nil
        item.pausedAt = nil
        lastPaused = nil
        finish(item)
    }

    // MARK: Internals

    private func finish(_ item: WorkItem) {
        halt()
        current = nil
        draftNote = ""
        saveChanges()
    }

    private func run() {
        isRunning = true
        let start = now()
        segmentStart = start
        elapsedAtStart = elapsed
        endsAt = mode == .pomodoro ? start.addingTimeInterval(remaining) : nil
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common) // keeps ticking while the menu is open
        ticker = t
    }

    private func halt() {
        stopSound()
        ticker?.invalidate()
        ticker = nil
        breakWarning = nil
        breakFinishedPrompt = nil
        postponedWarningUntil = nil
        isRunning = false
        endsAt = nil
    }

    func tick() {
        guard isRunning else { return }
        updateClock()
        guard mode == .pomodoro else { return }
        if phase == .focus && endBehavior == .warning {
            guard remaining <= 0 else { return }
            let count = 1 + Int(max(0, -remaining) / warningInterval)
            if let deadline = postponedWarningUntil {
                guard now() >= deadline else { return }
                postponedWarningUntil = nil
                warningCount = count
                warnBreakDue()
                return
            }
            if warningCount == 0 || (repeatWarnings && count > warningCount) {
                warningCount = count
                warnBreakDue()
            }
        } else if remaining <= 0 {
            segmentEnded()
        }
    }

    private func updateClock() {
        if mode == .freestyle, let segmentStart {
            elapsed = elapsedAtStart + max(0, now().timeIntervalSince(segmentStart))
        } else if let endsAt {
            let value = endsAt.timeIntervalSince(now())
            remaining = phase == .focus && endBehavior == .warning ? value : max(0, value)
        }
    }

    private func warnBreakDue() {
        chime(Prefs.reminderSound)
        breakWarning = UUID()
    }

    private func segmentEnded(startBreakImmediately: Bool = false) {
        guard let item = current else { return }
        halt()
        if phase == .focus {
            logEntry(for: item, note: draftNote.trimmingCharacters(in: .whitespacesAndNewlines))
            draftNote = ""
            focusDone += 1
            let long = focusDone % Prefs.longBreakEvery == 0
            phase = long ? .longBreak : .shortBreak
            remaining = phaseLength
            if !startBreakImmediately { chime(Prefs.reminderSound) }
            if startBreakImmediately || Prefs.autoStartBreaks { run() }
        } else {
            logEntry(for: item, note: "", isBreak: true)
            remaining = 0
            breakFinishedPrompt = UUID()
            chime(Prefs.breakFinishedSound)
        }
        saveChanges()
    }

    private func saveChanges() {
        do {
            try context.save()
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }

    private func logEntry(for item: WorkItem, note: String, isBreak: Bool = false) {
        guard let start = segmentStart else { return }
        let end = now()
        segmentStart = nil
        guard end.timeIntervalSince(start) >= 5 else { return }
        let entry = TimeEntry(start: start, end: end, note: note, isBreak: isBreak)
        context.insert(entry)
        entry.item = item
    }

    private func chime(_ sound: TimerSound) {
        guard Prefs.playSound, sound != .none, Prefs.soundVolume > 0 else {
            soundError = nil
            return
        }
        do {
            try playSound(sound, Prefs.soundVolume, Prefs.soundRepetitions)
            soundError = nil
        } catch {
            soundError = error.localizedDescription
        }
    }
}
