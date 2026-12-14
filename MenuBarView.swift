import AppKit
import Observation
import SwiftData
import SwiftUI

@MainActor
@Observable
final class MenuNavigation {
    enum Page { case home, work, settings }
    enum SettingsPage { case list, jira, timer, profile, shortcuts, quickItems, projects, about }
    enum WorkPage { case list, addJira, addLocal, details }

    var page: Page = .home
    var settingsPage: SettingsPage = .list
    var settingsReturnHome = false
    var workPage: WorkPage = .list
    var workSearch = ""
    var jiraInput = ""
    var localTitle = ""
    var selectedProject: Project?
    var newProject = ""
    var selectedItem: WorkItem?
    var jiraToken = ""
    var jiraMessage: String?
    var jiraError: String?
    var jiraBusy = false
    var workError: String?
    var workBusy = false
    var projectTransferStatus: String?
    var projectTransferFailed = false
    var projectTransferBusy = false
    private(set) var displayedTitle: String?

    func updateTitle(_ title: String?) {
        displayedTitle = title
    }
}

struct MenuBarView: View {
    @Environment(TimerEngine.self) private var engine
    @Environment(MenuNavigation.self) private var menu
    @Environment(\.modelContext) private var context
    @State private var quitError: String?
    @State private var quickTimerError: String?
    @State private var quickComment = ""
    @State private var choosingBreak = false
    @AppStorage("timerMode") private var nextMode = TimerMode.pomodoro
    let openReports: () -> Void

    @Query(filter: #Predicate<WorkItem> { $0.isQuick }, sort: \WorkItem.quickOrder)
    private var quickItems: [WorkItem]
    @Query(filter: #Predicate<WorkItem> { $0.pausedAt != nil })
    private var pausedItems: [WorkItem]

    var body: some View {
        VStack(spacing: 0) {
            if let error = quickTimerError ?? quitError ?? engine.persistenceError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Dismiss") {
                        quickTimerError = nil
                        quitError = nil
                        engine.clearPersistenceError()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
            }
            switch menu.page {
            case .home: home
            case .work: StartWorkView()
            case .settings: SettingsView()
            }
        }
        .frame(width: 380)
        .onChange(of: engine.current?.persistentModelID) { _, _ in choosingBreak = false }
        .onDisappear { choosingBreak = false }
    }

    private var home: some View {
        @Bindable var engine = engine

        return VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 4) {
                Picker("Timer mode", selection: $nextMode) {
                    Text("Pomodoro").tag(TimerMode.pomodoro)
                    Text("Freestyle").tag(TimerMode.freestyle)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 200)
                .accessibilityLabel("Timer mode")

                if engine.current != nil && nextMode != engine.mode {
                    Text("Switches to \(nextMode == .pomodoro ? "Pomodoro" : "Freestyle") on next item")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 8) {
                Button(action: toggleTimer) {
                    ZStack {
                        ProgressRing(
                            progress: engine.current == nil ? 0 : engine.progress,
                            breakDue: engine.breakDue,
                            active: engine.current != nil && engine.mode == .pomodoro
                        )
                        VStack(spacing: 2) {
                            Text(engine.current == nil ? (resumableTimer == nil ? "Ready" : "Paused") : engine.phaseName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if engine.current != nil {
                                Text(engine.timeString)
                                    .font(.system(size: 30, weight: .light))
                                    .monospacedDigit()
                            } else if resumableTimer != nil {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 26, weight: .light))
                                    .foregroundStyle(.secondary)
                            } else {
                                Image(nsImage: Brand.statusBarImage())
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 28, height: 28)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 112, height: 112)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(timerActionLabel)
                .help(timerActionLabel)
                .background {
                    if engine.current == nil && resumableTimer != nil {
                        Button("") { toggleTimer() }
                            .keyboardShortcut(.return, modifiers: .command)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                }

                if let item = engine.current {
                    Text(item.label)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Text(item.project?.displayName ?? "No project")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let item = resumableTimer {
                    Text(item.label)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Text("Click to resume")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Choose an item to start")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)

            if engine.current != nil {
                HStack(spacing: 8) {
                    if engine.isRunning {
                        Button("Pause") { requestPause() }
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("Pause timer (⌘↩)")
                    } else {
                        Button(engine.breakFinished ? "Start new block" : "Start") { engine.resumeCurrent() }
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("Start timer (⌘↩)")
                    }
                    Button("Stop") { engine.stop() }
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop timer (⌘.)")
                }
                .frame(maxWidth: .infinity)
                if engine.breakFinished {
                    HStack {
                        ForEach(TimerEngine.BreakExtension.allCases, id: \.self) { duration in
                            Button("+\(duration.rawValue) min") { engine.extendBreak(duration) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                TextField("Note for later", text: $engine.draftNote)
                    .textFieldStyle(.roundedBorder)
                if choosingBreak && engine.breakDue {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Start a break or just pause?")
                        HStack {
                            Button("Start break") {
                                choosingBreak = false
                                engine.startBreak()
                            }
                            Button("Just pause") {
                                choosingBreak = false
                                engine.pause()
                            }
                            Button("Cancel") { choosingBreak = false }
                        }
                    }
                    .font(.caption)
                }
            }
            Divider()
            if let error = engine.soundError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Text("Quick start").font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Array(quickItems.enumerated()), id: \.element.persistentModelID) { index, item in
                    MenuRow(shortcut: KeyEquivalent(Character("\(index + 1)"))) {
                        engine.start(item)
                    } content: {
                        Text(item.title)
                        Spacer()
                        Text(item.project?.displayName ?? "No project").opacity(0.7)
                        Text("⌘\(index + 1)").opacity(0.7)
                    }
                }
            }
            .padding(.horizontal, -8)

            Divider()
            Text("Quick timer").font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("Just a comment — no project", text: $quickComment)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { startQuickTimer() }
                    .help("Starts a timer with a comment instead of a Jira issue or project")
                Button("Start") { startQuickTimer() }
                    .disabled(QuickTimer.comment(from: quickComment).isEmpty)
            }

            if !sortedPaused.isEmpty {
                Divider()
                Text("Paused").font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(sortedPaused, id: \.persistentModelID) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label).lineLimit(1)
                                    Text(item.resumeNote.isEmpty ? timeLeft(item) : "Next: \(item.resumeNote)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button("Resume") { engine.start(item) }
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(sortedPaused.count) * 40, 160))
            }

            Divider()
            VStack(spacing: 0) {
                MenuRow(shortcut: "n") {
                    menu.workPage = .list
                    menu.page = .work
                } content: {
                    Text("Start Work…")
                    Spacer()
                    Text("⌘N").opacity(0.7)
                }
                MenuRow(shortcut: "r") {
                    openReports()
                } content: {
                    Text("Reports…")
                    Spacer()
                    Text("⌘R").opacity(0.7)
                }
                MenuRow(shortcut: ",") {
                    menu.settingsReturnHome = false
                    menu.settingsPage = .list
                    menu.page = .settings
                } content: {
                    Text("Settings…")
                    Spacer()
                    Text("⌘,").opacity(0.7)
                }
                MenuRow {
                    menu.settingsReturnHome = true
                    menu.settingsPage = .about
                    menu.page = .settings
                } content: {
                    Text("About Threadline…")
                    Spacer()
                }
            }
            .padding(.horizontal, -8)

            Divider()
            HStack {
                Button {
                    do {
                        try engine.prepareToQuit()
                        NSApp.terminate(nil)
                    } catch {
                        quitError = error.localizedDescription
                    }
                } label: {
                    Label("Quit Threadline", systemImage: "power")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("q", modifiers: .command)
                Spacer()
                Text("⌘Q")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(14)
    }

    private var resumableTimer: WorkItem? {
        guard let item = engine.lastPaused, item.pausedAt != nil,
              item.jiraKey == nil || !item.jiraResolved else { return nil }
        return item
    }

    private var timerActionLabel: String {
        if engine.current != nil { return engine.isRunning ? "Pause timer" : "Start timer" }
        return resumableTimer == nil ? "Choose an item to start" : "Resume timer"
    }

    private func toggleTimer() {
        if engine.current != nil {
            if engine.isRunning {
                requestPause()
            } else {
                engine.resumeCurrent()
            }
        } else if let item = resumableTimer {
            engine.start(item)
        } else {
            menu.workPage = .list
            menu.page = .work
        }
    }

    private func requestPause() {
        if engine.breakDue {
            choosingBreak = true
        } else {
            engine.pause()
        }
    }

    private func startQuickTimer() {
        guard !QuickTimer.comment(from: quickComment).isEmpty else { return }
        do {
            guard let item = try QuickTimer.item(for: quickComment, in: context) else { return }
            guard engine.current?.persistentModelID != item.persistentModelID else {
                quickComment = ""
                return
            }
            engine.start(item)
            quickComment = ""
            if let error = engine.persistenceError {
                quickTimerError = "Could not save the previous timer: \(error)"
                engine.clearPersistenceError()
            } else {
                quickTimerError = nil
            }
        } catch {
            quickTimerError = error.localizedDescription
        }
    }

    private var sortedPaused: [WorkItem] {
        pausedItems.filter { $0.jiraKey == nil || !$0.jiraResolved }
            .sorted { ($0.pausedAt ?? .distantPast) > ($1.pausedAt ?? .distantPast) }
    }

    private func timeLeft(_ item: WorkItem) -> String {
        if nextMode == .freestyle {
            guard let elapsed = item.pausedElapsed else { return "New freestyle session" }
            return "\(Int(elapsed / 60)) min tracked"
        }
        guard let remaining = item.pausedRemaining else { return "New focus session" }
        if remaining <= 0 { return "Break due" }
        return "\(Int(remaining / 60)) min left"
    }
}

struct ProgressRing: View {
    var progress: Double
    var breakDue = false
    var active = false

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size / 2
            let clamped = min(1, max(0, progress))
            let angle = -.pi / 2 + 2 * .pi * clamped
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(breakDue ? Brand.amberBead : Brand.threadBlue,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if active && clamped > 0 && clamped < 1 {
                    Circle()
                        .fill(Brand.amberBead)
                        .frame(width: 8, height: 8)
                        .position(x: radius + radius * cos(angle),
                                  y: radius + radius * sin(angle))
                }
            }
        }
    }
}

/// A row that highlights on hover, like a native menu item.
struct MenuRow<Content: View>: View {
    var shortcut: KeyEquivalent? = nil
    var action: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var hovering = false

    var body: some View {
        let button = Button(action: action) {
            HStack { content() }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovering ? Color.accentColor : .clear)
                .foregroundStyle(hovering ? Color.white : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }

        if let shortcut {
            button.keyboardShortcut(shortcut, modifiers: .command)
        } else {
            button
        }
    }
}
