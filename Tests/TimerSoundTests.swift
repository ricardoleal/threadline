import AppKit
import SwiftData

@MainActor
private final class CompletionRecorder: NSObject, NSSoundDelegate {
    let forwarding: NSSoundDelegate?
    var completions = 0

    init(forwarding: NSSoundDelegate?) { self.forwarding = forwarding }

    nonisolated func sound(_ sound: NSSound, didFinishPlaying successfully: Bool) {
        Task { @MainActor in
            if successfully { completions += 1 }
            forwarding?.sound?(sound, didFinishPlaying: successfully)
        }
    }
}

@main
struct TimerSoundTests {
    @MainActor
    static func main() throws {
        func wait(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        func sound() -> NSSound {
            NSSound(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/Glass.aiff"), byReference: true)!
        }
        for count in [1, 3, 5] {
            let clip = sound()
            let duration = clip.duration
            precondition(duration > 0)
            try TimerSoundPlayer.play(clip, volume: 0.001, repetitions: count)
            let recorder = CompletionRecorder(forwarding: clip.delegate)
            clip.delegate = recorder
            let deadline = Date().addingTimeInterval(30)
            while recorder.completions < count && Date() < deadline { wait(0.1) }
            precondition(recorder.completions == count, "Did not complete \(count) plays")
            wait(duration + 0.5)
            precondition(recorder.completions == count && !clip.isPlaying, "Exceeded \(count) plays")
        }
        let cancelled = sound()
        try TimerSoundPlayer.play(cancelled, volume: 0.001, repetitions: 5)
        TimerSoundPlayer.stop()
        wait(cancelled.duration + 0.5)
        precondition(!cancelled.isPlaying)
        let previous = sound()
        let replacement = sound()
        try TimerSoundPlayer.play(previous, volume: 0.001, repetitions: 5)
        try TimerSoundPlayer.play(replacement, volume: 0.001, repetitions: 1)
        wait(replacement.duration + 0.5)
        precondition(!previous.isPlaying && !replacement.isPlaying)
        TimerSoundPlayer.stop()

        let defaults = UserDefaults.standard
        let keys = ["timerMode", "pomodoroEndBehavior", "focusMinutes", "playSound",
                    "reminderSound", "soundVolume", "soundRepetitions"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (k, v) in saved {
                if let v { defaults.set(v, forKey: k) } else { defaults.removeObject(forKey: k) }
            }
        }
        defaults.set("pomodoro", forKey: "timerMode")
        defaults.set("warning", forKey: "pomodoroEndBehavior")
        defaults.set(1, forKey: "focusMinutes")
        defaults.set(true, forKey: "playSound")
        defaults.set("Glass", forKey: "reminderSound")
        defaults.set(0.001, forKey: "soundVolume")
        defaults.set(5, forKey: "soundRepetitions")
        let container = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var clock = Date()
        var activeClip: NSSound?
        let engine = TimerEngine(context: container.mainContext, now: { clock }, playSound: { _, volume, reps in
            let clip = sound()
            activeClip = clip
            try TimerSoundPlayer.play(clip, volume: volume, repetitions: reps)
        })
        let item = WorkItem(title: "Live stop test")
        container.mainContext.insert(item)
        engine.start(item)
        clock.addTimeInterval(60)
        engine.tick()
        precondition(activeClip?.isPlaying == true)
        precondition(engine.handleBreakWarning(action: .startBreak, warning: engine.breakWarning!))
        wait(0.2)
        precondition(activeClip?.isPlaying == false, "Sound kept playing after confirming break")
        engine.stop()
        print("Sound repeat counts and cancellation passed")
    }
}
