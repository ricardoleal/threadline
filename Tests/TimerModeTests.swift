import AppKit
import Foundation
import SwiftData

@main
struct TimerModeTests {
    @MainActor
    static func main() async throws {
        let defaults = UserDefaults.standard
        let keys = ["timerMode", "pomodoroEndBehavior", "repeatBreakWarnings", "focusMinutes",
                    "resumeWithRemaining", "autoStartBreaks", "playSound",
                    "reminderSound", "breakFinishedSound", "soundVolume", "allowBreakReminderPostpone", "soundRepetitions"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(1, forKey: "focusMinutes")
        defaults.set(true, forKey: "resumeWithRemaining")
        defaults.set(false, forKey: "autoStartBreaks")
        defaults.set(false, forKey: "playSound")
        defaults.set(TimerMode.freestyle.rawValue, forKey: "timerMode")

        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self, configurations: configuration)
        let context = container.mainContext
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let engine = TimerEngine(context: context, now: { clock })
        let item = WorkItem(title: "Mode test")
        context.insert(item)

        engine.start(item)
        clock.addTimeInterval(3661)
        engine.tick()
        precondition(engine.mode == .freestyle && engine.timeString == "1:01:01")
        defaults.set(TimerMode.pomodoro.rawValue, forKey: "timerMode")
        engine.tick()
        precondition(engine.mode == .freestyle)
        engine.pause()
        precondition(item.pausedElapsed == 3661)

        engine.start(item)
        precondition(engine.mode == .pomodoro && engine.remaining == 60)
        clock.addTimeInterval(10)
        engine.pause()
        precondition(item.pausedRemaining == 50 && item.pausedElapsed == 3661)
        defaults.set(TimerMode.freestyle.rawValue, forKey: "timerMode")
        defaults.set(false, forKey: "resumeWithRemaining")
        engine.start(item)
        precondition(engine.elapsed == 3661)
        clock.addTimeInterval(10)
        engine.pause()
        precondition(item.pausedElapsed == 3671 && item.pausedRemaining == 50)

        let reopened = ModelContext(container)
        let persisted = try reopened.fetch(FetchDescriptor<WorkItem>()).first!
        precondition(persisted.pausedElapsed == 3671 && persisted.pausedRemaining == 50)
        let recorded = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(recorded.map(\.seconds).reduce(0, +) == 3681)

        defaults.set(TimerMode.pomodoro.rawValue, forKey: "timerMode")
        defaults.set(PomodoroEndBehavior.warning.rawValue, forKey: "pomodoroEndBehavior")
        defaults.set(false, forKey: "repeatBreakWarnings")
        let warningItem = WorkItem(title: "Warning test")
        context.insert(warningItem)
        engine.start(warningItem)
        clock.addTimeInterval(60)
        engine.tick()
        await Task.yield()
        precondition(engine.breakWarning != nil && engine.breakDue && engine.isRunning && engine.phase == .focus)
        let firstWarning = engine.breakWarning!
        precondition(engine.handleBreakWarning(action: .continueWorking, warning: firstWarning))
        precondition(engine.breakWarning == nil)
        precondition(engine.isRunning && engine.phase == .focus)
        precondition(!engine.handleBreakWarning(action: .startBreak, warning: UUID()))
        clock.addTimeInterval(135)
        engine.tick()
        await Task.yield()
        precondition(engine.breakWarning == nil && engine.timeString == "+2:15")
        engine.pause()
        precondition(!engine.handleBreakWarning(action: .startBreak, warning: firstWarning))
        precondition(warningItem.pausedRemaining == 0 && warningItem.pausedOvertime == 135)
        let focusEntries = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(focusEntries.contains { $0.item?.title == "Warning test" && $0.seconds == 195 })

        defaults.set(true, forKey: "resumeWithRemaining")
        defaults.set(true, forKey: "repeatBreakWarnings")
        engine.start(warningItem)
        precondition(engine.breakDue && engine.timeString == "+2:15")
        clock.addTimeInterval(45)
        engine.tick()
        await Task.yield()
        let secondWarning = engine.breakWarning!
        engine.dismissBreakWarning(UUID())
        precondition(engine.breakWarning == secondWarning)
        engine.dismissBreakWarning(secondWarning)
        precondition(engine.breakWarning == nil && engine.isRunning)
        clock.addTimeInterval(120)
        engine.tick()
        await Task.yield()
        precondition(engine.breakWarning != nil && engine.breakWarning != secondWarning)
        precondition(!engine.handleBreakWarning(action: .startBreak, warning: firstWarning))
        precondition(engine.handleBreakWarning(action: .startBreak, warning: engine.breakWarning!))
        precondition(engine.phase == .shortBreak && engine.isRunning)
        precondition(engine.breakWarning == nil)
        let beforeManualBreak = try context.fetchCount(FetchDescriptor<TimeEntry>())
        clock.addTimeInterval(Prefs.shortBreak)
        engine.tick()
        precondition(engine.phase == .shortBreak && engine.breakFinished && !engine.isRunning)
        let afterManualBreak = try context.fetchCount(FetchDescriptor<TimeEntry>())
        precondition(afterManualBreak == beforeManualBreak + 1)
        let finishedPrompt = engine.breakFinishedPrompt!
        precondition(!engine.handleBreakFinished(prompt: UUID(), extensionMinutes: .five))
        for duration in TimerEngine.BreakExtension.allCases {
            let prompt = engine.breakFinishedPrompt!
            precondition(engine.handleBreakFinished(prompt: prompt, extensionMinutes: duration))
            precondition(engine.isRunning && engine.phase == .shortBreak && engine.remaining == Double(duration.rawValue * 60))
            precondition(engine.breakFinishedPrompt == nil)
            precondition(!engine.handleBreakFinished(prompt: prompt))
            clock.addTimeInterval(Double(duration.rawValue * 60))
            engine.tick()
            precondition(engine.breakFinished && engine.breakFinishedPrompt != nil && engine.breakFinishedPrompt != prompt)
        }
        let entriesAfterExtensions = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(entriesAfterExtensions.count == beforeManualBreak + 1 + TimerEngine.BreakExtension.allCases.count)
        let breakSeconds = entriesAfterExtensions.filter(\.isBreak).map(\.seconds).reduce(0, +)
        precondition(breakSeconds == Prefs.shortBreak + Double((5 + 10 + 15) * 60))
        precondition(!engine.handleBreakFinished(prompt: finishedPrompt))
        precondition(engine.handleBreakFinished(prompt: engine.breakFinishedPrompt!))
        precondition(engine.phase == .focus && engine.isRunning && engine.remaining == 60 && engine.breakFinishedPrompt == nil)
        clock.addTimeInterval(60)
        engine.tick()
        await Task.yield()
        precondition(engine.breakWarning != nil && engine.breakDue)
        engine.stop()
        precondition(engine.breakWarning == nil)
        precondition(warningItem.pausedRemaining == nil && warningItem.pausedOvertime == nil)

        defaults.set(PomodoroEndBehavior.breakTimer.rawValue, forKey: "pomodoroEndBehavior")
        engine.start(warningItem)
        clock.addTimeInterval(60)
        engine.tick()
        precondition(engine.phase == .shortBreak && !engine.isRunning)
        let entriesBeforeBreak = try context.fetchCount(FetchDescriptor<TimeEntry>())
        engine.resumeCurrent()
        engine.draftNote = "Resume note only"
        clock.addTimeInterval(30)
        engine.pause()
        let pausedBreakEntries = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(pausedBreakEntries.count == entriesBeforeBreak + 1)
        let pausedBreak = pausedBreakEntries.first { $0.isBreak && $0.seconds == 30 }
        precondition(pausedBreak != nil && pausedBreak?.note.isEmpty == true && warningItem.resumeNote == "Resume note only")

        defaults.set(PomodoroEndBehavior.warning.rawValue, forKey: "pomodoroEndBehavior")
        defaults.set(false, forKey: "repeatBreakWarnings")
        defaults.set(true, forKey: "allowBreakReminderPostpone")
        let snoozeItem = WorkItem(title: "Postponed reminder")
        context.insert(snoozeItem)
        engine.start(snoozeItem, fresh: true)
        clock.addTimeInterval(60)
        engine.tick()
        for duration in TimerEngine.BreakExtension.allCases {
            let prompt = engine.breakWarning!
            let remainingBefore = engine.remaining
            precondition(engine.handleBreakWarning(action: .postpone(duration), warning: prompt))
            precondition(engine.isRunning && engine.phase == .focus && engine.breakWarning == nil)
            precondition(engine.remaining == remainingBefore)
            precondition(!engine.handleBreakWarning(action: .postpone(duration), warning: prompt))
            clock.addTimeInterval(Double(duration.rawValue * 60 - 1))
            engine.tick()
            precondition(engine.breakWarning == nil)
            clock.addTimeInterval(1)
            engine.tick()
            precondition(engine.breakWarning != nil && engine.breakWarning != prompt)
        }
        let disabledPrompt = engine.breakWarning!
        defaults.set(false, forKey: "allowBreakReminderPostpone")
        precondition(!engine.handleBreakWarning(action: .postpone(.five), warning: disabledPrompt))
        precondition(engine.breakWarning == disabledPrompt)
        defaults.set(true, forKey: "allowBreakReminderPostpone")
        precondition(engine.handleBreakWarning(action: .postpone(.fifteen), warning: disabledPrompt))
        engine.pause()
        let snoozeEntries = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(snoozeEntries.contains { $0.item?.title == "Postponed reminder" && $0.seconds == 1860 })
        engine.start(snoozeItem, fresh: true)
        clock.addTimeInterval(60)
        engine.tick()
        precondition(engine.breakWarning != nil)
        engine.stop()
        defaults.set(true, forKey: "repeatBreakWarnings")
        engine.start(snoozeItem, fresh: true)
        clock.addTimeInterval(60)
        engine.tick()
        precondition(engine.handleBreakWarning(action: .postpone(.five), warning: engine.breakWarning!))
        clock.addTimeInterval(299)
        engine.tick()
        precondition(engine.breakWarning == nil)
        clock.addTimeInterval(1)
        engine.tick()
        precondition(engine.breakWarning != nil)
        engine.stop()

        defaults.set(true, forKey: "playSound")
        defaults.set("Bottle", forKey: "reminderSound")
        defaults.set("Tink", forKey: "breakFinishedSound")
        defaults.set(0.35, forKey: "soundVolume")
        defaults.set(3, forKey: "soundRepetitions")
        var played: [(TimerSound, Float, Int)] = []
        var stops = 0
        let soundEngine = TimerEngine(context: context, now: { clock },
                                      playSound: { played.append(($0, $1, $2)) },
                                      stopSound: { stops += 1 })
        soundEngine.start(warningItem)
        clock.addTimeInterval(60)
        soundEngine.tick()
        precondition(played.count == 1 && played[0].0 == .bottle && played[0].1 == 0.35 && played[0].2 == 3)
        let stopsBeforeStartBreak = stops
        precondition(soundEngine.handleBreakWarning(action: .startBreak, warning: soundEngine.breakWarning!))
        // Confirming "Start break" must stop repeating reminder audio and must NOT re-play the reminder sound.
        precondition(stops > stopsBeforeStartBreak && played.count == 1)
        clock.addTimeInterval(Prefs.shortBreak)
        soundEngine.tick()
        precondition(played.count == 2 && played.last?.0 == .tink)
        let stopsBeforeExtend = stops
        precondition(soundEngine.handleBreakFinished(prompt: soundEngine.breakFinishedPrompt!, extensionMinutes: .five))
        precondition(stops > stopsBeforeExtend && played.count == 2)
        clock.addTimeInterval(300)
        soundEngine.tick()
        precondition(played.count == 3 && played.last?.0 == .tink)
        let dismissed = soundEngine.breakFinishedPrompt!
        let stopsBeforeDismiss = stops
        soundEngine.dismissBreakFinishedPrompt(dismissed)
        precondition(stops > stopsBeforeDismiss)
        precondition(soundEngine.breakFinishedPrompt == nil && soundEngine.breakFinished && !soundEngine.isRunning)
        precondition(!soundEngine.handleBreakFinished(prompt: dismissed))
        let countAfterBreak = played.count
        defaults.set("None", forKey: "reminderSound")
        soundEngine.resumeCurrent()
        clock.addTimeInterval(60)
        soundEngine.tick()
        precondition(played.count == countAfterBreak && soundEngine.breakWarning != nil)
        soundEngine.stop()
        defaults.set("Glass", forKey: "reminderSound")
        defaults.set(false, forKey: "playSound")
        soundEngine.start(warningItem)
        clock.addTimeInterval(60)
        soundEngine.tick()
        precondition(played.count == countAfterBreak)
        soundEngine.stop()
        defaults.set(true, forKey: "playSound")
        defaults.set(0, forKey: "soundVolume")
        soundEngine.start(warningItem)
        clock.addTimeInterval(60)
        soundEngine.tick()
        precondition(played.count == countAfterBreak)
        soundEngine.stop()

        defaults.set(1, forKey: "soundVolume")
        let failureEngine = TimerEngine(context: context, now: { clock }, playSound: { sound, _, _ in
            throw TimerSoundPlayer.SoundError.playback(sound.rawValue)
        })
        failureEngine.start(warningItem)
        clock.addTimeInterval(60)
        failureEngine.tick()
        precondition(failureEngine.soundError != nil && failureEngine.breakWarning != nil && failureEngine.isRunning)
        failureEngine.stop()

        for choice in TimerSound.allCases where choice != .none {
            precondition(NSSound(named: NSSound.Name(choice.rawValue)) != nil,
                         "Missing native sound \(choice.rawValue)")
        }
        try TimerSoundPlayer.play(.none, volume: 1)
        try TimerSoundPlayer.play(.glass, volume: 0)
        print("Timer mode and sound tests passed")
    }
}
