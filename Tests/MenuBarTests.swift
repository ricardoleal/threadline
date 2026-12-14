import AppKit
import SwiftData

@main
struct MenuBarTests {
    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let defaults = UserDefaults.standard
        let settings: [String: Any] = [
            "timerMode": "pomodoro", "pomodoroEndBehavior": "breakTimer",
            "autoStartBreaks": true, "playSound": false
        ]
        let saved = settings.keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self, configurations: configuration)
        var clockOffset: TimeInterval = 0
        let engine = TimerEngine(context: container.mainContext, now: { Date().addingTimeInterval(clockOffset) })
        let controller = ThreadlineAppDelegate.MenuBarController(engine: engine, container: container)
        let properties = Dictionary(uniqueKeysWithValues: Mirror(reflecting: controller).children.compactMap {
            guard let label = $0.label else { return nil as (String, Any)? }
            return (label, $0.value)
        })
        guard let status = properties["statusItem"] as? NSStatusItem,
              let popover = properties["popover"] as? NSPopover,
              let button = status.button else {
            preconditionFailure("Missing native menu-bar controls")
        }
        func wait(_ seconds: TimeInterval = 0.6) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        func warningPopoverCheck(_ props: [String: Any]) -> Bool {
            (props["warningPopover"] as? NSPopover)?.isShown ?? false
        }
        let item = WorkItem(jiraKey: "PULSAR-731", title: "Calibrate the observatory sensor array")
        container.mainContext.insert(item)
        app.activate(ignoringOtherApps: true)
        wait(0.8)
        // Warm up initial WindowServer placement if needed so status item is mapped in menu bar
        if (button.window?.frame.minY ?? -1) < 0 {
            button.performClick(nil)
            wait()
            popover.performClose(nil)
            wait()
        }
        precondition(Brand.statusBarImage().isTemplate)
        precondition(Brand.repositoryURL.absoluteString == "https://github.com/ricardoleal/threadline")
        precondition(button.image?.isTemplate == true)
        // 1. Clicking the idle icon must NOT move the status item on the menu bar.
        let idleWidth = button.frame.width
        let beforeClickScreen = button.window!.frame
        button.performClick(nil)
        wait()
        precondition(popover.isShown)
        precondition(button.window!.frame == beforeClickScreen,
                     "Clicking icon shifted status item from \(beforeClickScreen) to \(button.window!.frame)")
        let window = popover.contentViewController!.view.window!
        let anchorOffsetFromRight = beforeClickScreen.maxX - window.frame.midX

        // 2. Starting an item mutates icon -> countdown expanding left, right edge pinned, bubble anchor unchanged.
        let preStartMaxX = button.window!.frame.maxX
        engine.start(item)
        wait()
        let activeButtonScreen = button.window!.frame
        let textWidth = button.attributedTitle.size().width
        precondition(button.frame.width > idleWidth + 60 && button.frame.width >= ceil(textWidth),
                     "Status item clipped title when started while open: buttonWidth=\(button.frame.width), textWidth=\(textWidth)")
        precondition(activeButtonScreen.maxX >= preStartMaxX - 1,
                     "Status item right edge shifted left: from \(preStartMaxX) to \(activeButtonScreen.maxX)")
        precondition(abs((activeButtonScreen.maxX - window.frame.midX) - anchorOffsetFromRight) <= 1.5,
                     "Popover start point moved relative to right edge on start")

        // 3. Closing and reopening while countdown is running keeps the exact same bubble start point.
        popover.performClose(nil)
        wait()
        button.performClick(nil)
        wait()
        precondition(popover.isShown, "Reopen failed: isShown=\(popover.isShown), warningShown=\(warningPopoverCheck(properties)), active=\(app.isActive), btnFrame=\(button.frame), anchorFrame=\(button.subviews.first?.frame ?? .zero)")
        precondition(abs((button.window!.frame.maxX - window.frame.midX) - anchorOffsetFromRight) <= 1.5,
                     "Reopened running popover changed start point relative to right edge")

        if let homePath = ProcessInfo.processInfo.environment["POPOVER_HOME_PNG"] {
            let root = popover.contentViewController!.view
            root.layoutSubtreeIfNeeded()
            if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: homePath))
            }
        }
        let width = button.frame.width
        let title = button.title
        let frame = window.frame
        wait(1.6)
        precondition(button.title != title && button.title == engine.menuBarTitle)
        precondition(abs(button.frame.width - width) <= 1)
        precondition(window.frame == frame)

        // 4. Switching to a longer label expands further left, right edge & bubble start point stay pinned.
        let preLongerMaxX = button.window!.frame.maxX
        let longerItem = WorkItem(title: "A much longer menu-bar label for another item")
        container.mainContext.insert(longerItem)
        engine.start(longerItem)
        wait()
        let longerTextWidth = button.attributedTitle.size().width
        precondition(button.title == engine.menuBarTitle && button.frame.width >= ceil(longerTextWidth))
        precondition(abs(button.window!.frame.maxX - preLongerMaxX) <= 1,
                     "longerItem button maxX=\(button.window!.frame.maxX), expected \(preLongerMaxX)")
        precondition(abs((button.window!.frame.maxX - window.frame.midX) - anchorOffsetFromRight) <= 1.5,
                     "longerItem bubble offset changed")

        // 5. Stopping returns immediately to the compact icon on the right while keeping bubble start point pinned.
        let expandedWidth = button.frame.width
        let preStopMaxX = button.window!.frame.maxX
        engine.stop()
        wait()
        precondition(button.image != nil && button.title.isEmpty)
        precondition(button.frame.width < expandedWidth)
        precondition(abs(button.window!.frame.maxX - preStopMaxX) <= 1,
                     "stop maxX=\(button.window!.frame.maxX), expected \(preStopMaxX)")
        precondition(abs((button.window!.frame.maxX - window.frame.midX) - anchorOffsetFromRight) <= 1.5,
                     "stop offset=\(button.window!.frame.maxX - window.frame.midX), expected \(anchorOffsetFromRight), btn=\(button.window!.frame), win=\(window.frame), bounds=\(button.bounds)")
        popover.performClose(nil)
        wait()
        precondition(status.length == NSStatusItem.variableLength)
        guard let bubble = properties["warningPopover"] as? NSPopover else {
            preconditionFailure("Missing native break bubble")
        }
        func verifyBubbleLayout(_ bubble: NSPopover, snapshotPath: String? = nil) {
            let vc = bubble.contentViewController!
            let root = vc.view
            root.layoutSubtreeIfNeeded()
            let window = root.window!
            precondition(vc.preferredContentSize.width == 300, "Unexpected width \(vc.preferredContentSize.width)")
            precondition(window.frame.width <= 330)
            let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
            root.cacheDisplay(in: root.bounds, to: rep)
            if let snapshotPath, let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: snapshotPath))
            }
            let scaleX = Double(rep.pixelsWide) / root.bounds.width
            let scaleY = Double(rep.pixelsHigh) / root.bounds.height
            var minX = rep.pixelsWide, maxX = 0, minY = rep.pixelsHigh, maxY = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            let leftInset = Double(minX) / scaleX
            let rightInset = Double(rep.pixelsWide - 1 - maxX) / scaleX
            let topInset = Double(minY) / scaleY
            let bottomInset = Double(rep.pixelsHigh - 1 - maxY) / scaleY
            precondition(leftInset >= 12 && rightInset >= 12 && topInset >= 12 && bottomInset >= 12,
                         "Bubble content clipped border: insets L=\(leftInset) R=\(rightInset) T=\(topInset) B=\(bottomInset)")
        }
        engine.start(item, fresh: true)
        clockOffset += Prefs.focus + 1
        engine.tick()
        precondition(engine.phase == .shortBreak && engine.isRunning)
        clockOffset += Prefs.shortBreak + 1
        engine.tick()
        wait()
        precondition(bubble.isShown && engine.breakFinished)
        verifyBubbleLayout(bubble, snapshotPath: ProcessInfo.processInfo.environment["BUBBLE_FINISHED_PNG"])
        precondition(engine.handleBreakFinished(prompt: engine.breakFinishedPrompt!, extensionMinutes: .five))
        wait()
        precondition(!bubble.isShown && engine.isRunning && engine.phase == .shortBreak)
        clockOffset += 301
        engine.tick()
        wait()
        precondition(bubble.isShown && engine.breakFinished)
        precondition(engine.handleBreakFinished(prompt: engine.breakFinishedPrompt!))
        wait()
        precondition(!bubble.isShown && engine.phase == .focus && engine.isRunning)
        engine.stop()
        defaults.set("warning", forKey: "pomodoroEndBehavior")
        engine.start(item, fresh: true)
        clockOffset += Prefs.focus + 1
        engine.tick()
        wait()
        precondition(bubble.isShown && engine.breakWarning != nil)
        verifyBubbleLayout(bubble, snapshotPath: ProcessInfo.processInfo.environment["BUBBLE_WARNING_PNG"])
        precondition(engine.handleBreakWarning(action: .continueWorking, warning: engine.breakWarning!))
        wait()
        precondition(!bubble.isShown && engine.isRunning)
        // Verify global hotkey actions: toggleTimer pauses, toggleTimer resumes, stopTimer stops
        controller.performHotKey(.toggleTimer)
        precondition(!engine.isRunning && engine.current == nil && item.pausedAt != nil)
        controller.performHotKey(.toggleTimer)
        precondition(engine.isRunning && engine.current === item)
        controller.performHotKey(.stopTimer)
        precondition(!engine.isRunning && engine.current == nil && item.pausedAt == nil)
        // Verify Reports sets full-color app icon on Dock / Command-Tab
        controller.showReports()
        wait(0.3)
        precondition(app.activationPolicy() == .regular)
        precondition(app.applicationIconImage != nil && app.applicationIconImage.size.width >= 128)
        app.windows.first(where: { $0.title == "Reports" })?.close()
        wait(0.3)
        precondition(app.activationPolicy() == .accessory)
        if let menu = properties["menu"] as? MenuNavigation {
            button.performClick(nil)
            wait()
            menu.settingsReturnHome = true
            menu.settingsPage = .about
            menu.page = .settings
            wait()
            if let aboutPath = ProcessInfo.processInfo.environment["ABOUT_PNG"] {
                let root = popover.contentViewController!.view
                root.layoutSubtreeIfNeeded()
                if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                    root.cacheDisplay(in: root.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: aboutPath))
                }
            }
            popover.performClose(nil)
            wait()
        }
        withExtendedLifetime(controller) {}
        print("Live menu-bar countdown and native break-end bubble passed")
    }
}
