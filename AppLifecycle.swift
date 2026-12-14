import AppKit
import Observation
import SwiftData
import SwiftUI

/// Gives the SwiftData store an app-specific name instead of the framework
/// default `default.store`, which every unsandboxed SwiftData app would share.
enum StoreLocation {
    static let fileName = "Threadline.store"
    static let legacyFileName = "default.store"
    /// SQLite write-ahead log and shared-memory files accompany the store.
    private static let sidecarSuffixes = ["-wal", "-shm"]

    static let directory = URL.applicationSupportDirectory

    /// Store URL for SwiftData. Migrates a legacy `default.store` once; if that
    /// cannot complete, keeps using the legacy store so no data is lost.
    static func resolvedURL(in directory: URL = directory,
                            fileManager: FileManager = .default) -> URL {
        do {
            return try migrate(in: directory, fileManager: fileManager)
        } catch {
            return directory.appending(path: legacyFileName)
        }
    }

    /// Moves `default.store` and its sidecars to `Threadline.store`. Does
    /// nothing when the destination already exists or there is nothing to move.
    @discardableResult
    static func migrate(in directory: URL = directory,
                        fileManager: FileManager = .default) throws -> URL {
        let destination = directory.appending(path: fileName)
        let legacy = directory.appending(path: legacyFileName)
        guard !fileManager.fileExists(atPath: destination.path(percentEncoded: false)),
              fileManager.fileExists(atPath: legacy.path(percentEncoded: false)) else {
            return destination
        }

        var moved: [(source: URL, target: URL)] = []
        do {
            // Sidecars first: a failure then leaves the legacy store itself intact.
            for suffix in sidecarSuffixes + [""] {
                let source = URL(fileURLWithPath: legacy.path(percentEncoded: false) + suffix)
                guard fileManager.fileExists(atPath: source.path(percentEncoded: false)) else { continue }
                let target = URL(fileURLWithPath: destination.path(percentEncoded: false) + suffix)
                try fileManager.moveItem(at: source, to: target)
                moved.append((source, target))
            }
        } catch {
            for move in moved.reversed() {
                try? fileManager.moveItem(at: move.target, to: move.source)
            }
            throw error
        }
        return destination
    }
}

@MainActor
final class ThreadlineAppDelegate: NSObject, NSApplicationDelegate {
    weak var engine: TimerEngine?
    private var menuController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = Brand.appIconImage()
        let container = try! ModelContainer(
            for: Project.self, WorkItem.self, TimeEntry.self,
            configurations: ModelConfiguration(url: StoreLocation.resolvedURL())
        )
        SeedData.insertIfEmpty(container.mainContext)
        let engine = TimerEngine(context: container.mainContext)
        self.engine = engine
        menuController = MenuBarController(engine: engine, container: container)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engine else { return .terminateNow }
        do {
            try engine.prepareToQuit()
            return .terminateNow
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Could not save before quitting"
            alert.runModal()
            return .terminateCancel
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @MainActor
    private final class TrailingAnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class MenuBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
        private let engine: TimerEngine
        private let container: ModelContainer
        private let menu = MenuNavigation()
        private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        private let anchorView = TrailingAnchorView()
        private let popover = NSPopover()
        private let warningPopover = NSPopover()
        private var popoverClosing = false
        private var lastStatusWindowFrame: NSRect = .zero
        private var presentedWarning: UUID?
        private var windowObservers: [NSObjectProtocol] = []
        private var reportsWindow: NSWindow?

        init(engine: TimerEngine, container: ModelContainer) {
            self.engine = engine
            self.container = container
            super.init()

            popover.behavior = .transient
            popover.delegate = self
            warningPopover.behavior = .transient
            warningPopover.delegate = self
            let content = MenuBarView(openReports: { [weak self] in self?.showReports() })
                .environment(engine)
                .environment(menu)
                .modelContainer(container)
            let hostingController = NSHostingController(rootView: content)
            hostingController.sizingOptions = [.preferredContentSize]
            popover.contentViewController = hostingController

            if let button = statusItem.button {
                button.target = self
                button.action = #selector(togglePopover)
                anchorView.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(anchorView)
                NSLayoutConstraint.activate([
                    anchorView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                    anchorView.topAnchor.constraint(equalTo: button.topAnchor),
                    anchorView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
                    anchorView.widthAnchor.constraint(equalToConstant: 30)
                ])
                for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                    let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                        MainActor.assumeIsolated {
                            guard let self,
                                  let win = note.object as? NSWindow,
                                  win === self.statusItem.button?.window else { return }
                            self.reanchorShownPopovers()
                        }
                    }
                    windowObservers.append(token)
                }
            }
            observeTitle()
            observeWarning()
            GlobalHotKeyManager.shared.onAction = { [weak self] action in
                self?.performHotKey(action)
            }
            GlobalHotKeyManager.shared.reload()
        }

        deinit {
            for token in windowObservers {
                NotificationCenter.default.removeObserver(token)
            }
        }

        private func observeWarning() {
            let prompts = withObservationTracking {
                (engine.breakWarning, engine.breakFinishedPrompt)
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeWarning() }
            }
            presentWarning(prompts.0, finished: prompts.1)
        }

        private func presentWarning(_ warning: UUID?, finished: UUID?) {
            guard let prompt = warning ?? finished else {
                warningPopover.performClose(nil)
                return
            }
            guard let button = statusItem.button else { return }
            if popover.isShown {
                popoverClosing = true
                popover.performClose(nil)
            }
            presentedWarning = prompt
            if warning != nil {
                let view = BreakWarningView(item: engine.current?.label ?? "", respond: { [weak self] action in
                    _ = self?.engine.handleBreakWarning(action: action, warning: prompt)
                })
                let hosting = NSHostingController(rootView: view)
                hosting.sizingOptions = [.preferredContentSize]
                warningPopover.contentViewController = hosting
            } else {
                let view = BreakFinishedView(item: engine.current?.label ?? "", respond: { [weak self] duration in
                    _ = self?.engine.handleBreakFinished(prompt: prompt, extensionMinutes: duration)
                })
                let hosting = NSHostingController(rootView: view)
                hosting.sizingOptions = [.preferredContentSize]
                warningPopover.contentViewController = hosting
            }
            if !warningPopover.isShown {
                lastStatusWindowFrame = button.window?.frame ?? .zero
                button.layoutSubtreeIfNeeded()
                warningPopover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
            }
        }

        private func observeTitle() {
            withObservationTracking {
                menu.updateTitle(engine.menuBarTitle)
                updateStatusItem()
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeTitle() }
            }
        }

        private func updateStatusItem() {
            guard let button = statusItem.button else { return }
            let title = menu.displayedTitle
            button.image = title == nil ? Brand.statusBarImage() : nil
            button.attributedTitle = NSAttributedString(
                string: title ?? "",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)]
            )
            button.toolTip = title ?? "Threadline"
            button.setAccessibilityLabel(title ?? "Threadline")
        }

        private func reanchorShownPopovers() {
            guard let button = statusItem.button, let win = button.window else { return }
            guard win.frame != lastStatusWindowFrame else { return }
            lastStatusWindowFrame = win.frame
            button.layoutSubtreeIfNeeded()
            if popover.isShown && !popoverClosing {
                popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
            }
            if warningPopover.isShown && (engine.breakWarning != nil || engine.breakFinishedPrompt != nil) {
                warningPopover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
            }
        }

        @objc private func togglePopover() {
            if warningPopover.isShown {
                warningPopover.performClose(nil)
            } else if popover.isShown {
                popoverClosing = true
                popover.performClose(nil)
            } else if let button = statusItem.button {
                popoverClosing = false
                lastStatusWindowFrame = button.window?.frame ?? .zero
                NSApp.activate(ignoringOtherApps: true)
                button.layoutSubtreeIfNeeded()
                popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKey()
            }
        }

        func popoverDidClose(_ notification: Notification) {
            if notification.object as? NSPopover === popover {
                popoverClosing = false
            }
            if notification.object as? NSPopover === warningPopover, let warning = presentedWarning {
                presentedWarning = nil
                engine.dismissBreakWarning(warning)
                engine.dismissBreakFinishedPrompt(warning)
            }
            menu.updateTitle(engine.menuBarTitle)
            updateStatusItem()
        }

        func showReports() {
            warningPopover.performClose(nil)
            if reportsWindow == nil {
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.title = "Reports"
                window.contentViewController = NSHostingController(rootView: ReportsView().modelContainer(container))
                window.minSize = NSSize(width: 640, height: 320)
                window.isReleasedWhenClosed = false
                window.delegate = self
                window.center()
                reportsWindow = window
            }
            popover.performClose(nil)
            popoverClosing = true
            NSApp.setActivationPolicy(.regular)
            NSApp.applicationIconImage = Brand.appIconImage()
            NSApp.dockTile.display()
            reportsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        func performHotKey(_ action: HotKeyAction) {
            switch action {
            case .openPopover:
                togglePopover()
            case .stopTimer:
                engine.stop()
            case .toggleTimer:
                if engine.current != nil {
                    if engine.isRunning {
                        engine.pause()
                    } else {
                        engine.resumeCurrent()
                    }
                } else if let item = nextResumableItem() {
                    engine.start(item)
                } else {
                    menu.workPage = .list
                    menu.page = .work
                    if !popover.isShown { togglePopover() }
                }
            }
        }

        private func nextResumableItem() -> WorkItem? {
            if let last = engine.lastPaused, last.pausedAt != nil,
               last.jiraKey == nil || !last.jiraResolved {
                return last
            }
            let descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.pausedAt != nil })
            let candidates = (try? container.mainContext.fetch(descriptor)) ?? []
            return candidates
                .filter { $0.jiraKey == nil || !$0.jiraResolved }
                .max { ($0.pausedAt ?? .distantPast) < ($1.pausedAt ?? .distantPast) }
        }

        func windowWillClose(_ notification: Notification) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private struct BreakWarningView: View {
        let item: String
        let respond: (TimerEngine.BreakWarningAction) -> Void
        @AppStorage("allowBreakReminderPostpone") private var allowPostpone = true

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Label("Time for a break", systemImage: "cup.and.saucer")
                    .font(.headline)
                Text(item)
                    .lineLimit(2)
                    .help(item)
                    .frame(width: 268, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Focus time is still being tracked.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Continue working") { respond(.continueWorking) }
                    Button("Start break") { respond(.startBreak) }
                }
                if allowPostpone {
                    HStack(spacing: 8) {
                        ForEach(TimerEngine.BreakExtension.allCases, id: \.self) { duration in
                            Button("+\(duration.rawValue) min") { respond(.postpone(duration)) }
                        }
                    }
                }
            }
            .frame(width: 268, alignment: .leading)
            .padding(16)
            .fixedSize()
        }
    }

    private struct BreakFinishedView: View {
        let item: String
        let respond: (TimerEngine.BreakExtension?) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Label("Break finished", systemImage: "timer")
                    .font(.headline)
                Text(item)
                    .lineLimit(2)
                    .help(item)
                    .frame(width: 268, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Start a new block or take a little longer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Start new block") { respond(nil) }
                HStack(spacing: 8) {
                    ForEach(TimerEngine.BreakExtension.allCases, id: \.self) { duration in
                        Button("+\(duration.rawValue) min") { respond(duration) }
                    }
                }
            }
            .frame(width: 268, alignment: .leading)
            .padding(16)
            .fixedSize()
        }
    }
}
