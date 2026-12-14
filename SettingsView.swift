import AppKit
import ServiceManagement
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(MenuNavigation.self) private var menu

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    if menu.settingsPage == .list || menu.settingsReturnHome {
                        menu.settingsReturnHome = false
                        menu.page = .home
                    } else {
                        menu.settingsPage = .list
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text(title).fontWeight(.semibold)
                Spacer()
            }
            .padding(14)
            Divider()
            switch menu.settingsPage {
            case .list: settingsList
            case .jira: JiraSettings()
            case .timer: TimerSettings()
            case .profile: ProfileSettings()
            case .shortcuts: ShortcutsSettings()
            case .quickItems: QuickItemsSettings()
            case .projects: ProjectsSettings()
            case .about: AboutSettings()
            }
        }
        .frame(height: 480, alignment: .top)
    }

    private var title: String {
        switch menu.settingsPage {
        case .list: "Settings"
        case .jira: "Jira"
        case .timer: "Timer"
        case .profile: "Profile"
        case .shortcuts: "Shortcuts"
        case .quickItems: "Quick Items"
        case .projects: "Projects"
        case .about: "About"
        }
    }

    private var settingsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsRow("Jira", symbol: "link", page: .jira)
            settingsRow("Timer", symbol: "timer", page: .timer)
            settingsRow("Profile", symbol: "person.crop.circle", page: .profile)
            settingsRow("Shortcuts", symbol: "command", page: .shortcuts)
            settingsRow("Quick Items", symbol: "bolt", page: .quickItems)
            settingsRow("Projects", symbol: "folder", page: .projects)
            Divider().padding(.vertical, 6)
            settingsRow("About", symbol: "info.circle", page: .about)
            Divider().padding(.vertical, 8)
            LaunchAtLoginToggle()
                .padding(.horizontal, 8)
            Spacer()
        }
        .padding(14)
    }

    private func settingsRow(_ title: String, symbol: String, page: MenuNavigation.SettingsPage) -> some View {
        MenuRow {
            menu.settingsReturnHome = false
            menu.settingsPage = page
        } content: {
            Label(title, systemImage: symbol)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
    }
}

struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Launch Threadline at login", isOn: Binding(
                get: { enabled },
                set: { newValue in
                    do {
                        if newValue {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                        enabled = SMAppService.mainApp.status == .enabled
                        error = nil
                    } catch {
                        enabled = SMAppService.mainApp.status == .enabled
                        self.error = error.localizedDescription
                    }
                }
            ))
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear { enabled = SMAppService.mainApp.status == .enabled }
    }
}

struct JiraSettings: View {
    @Environment(MenuNavigation.self) private var menu
    @AppStorage("jiraServer") private var server = JiraClient.defaultServer
    @AppStorage("jiraSalesforceField") private var salesforceField = JiraClient.defaultSalesforceField
    @AppStorage("jiraJQL") private var jql = JiraClient.defaultJQL

    var body: some View {
        @Bindable var menu = menu
        Form {
            Section {
                TextField("Server URL (https://…)", text: $server)
                    .disabled(menu.jiraBusy)
                    .onChange(of: server) { _, _ in menu.jiraMessage = nil }
                TextField("Salesforce field ID (customfield_12345)", text: $salesforceField)
                    .disabled(menu.jiraBusy)
                if !salesforceField.isEmpty && (try? JiraClient.salesforceFieldID(salesforceField)) == nil {
                    Text("Enter a field ID such as customfield_12345.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                TextField("Sync JQL", text: $jql)
                    .disabled(menu.jiraBusy)
                SecureField("Access token", text: $menu.jiraToken)
                    .disabled(menu.jiraBusy)
                HStack {
                    Button("Save token") {
                        menu.jiraError = nil
                        do {
                            let value = menu.jiraToken.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !value.isEmpty else { throw JiraError.missingToken }
                            try JiraToken.save(value)
                            menu.jiraToken = ""
                            menu.jiraMessage = "Token saved in Keychain."
                        } catch {
                            menu.jiraError = error.localizedDescription
                        }
                    }
                    .disabled(menu.jiraBusy)
                    Button("Test connection") { Task { await testConnection() } }
                        .disabled(menu.jiraBusy || !menu.jiraToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if menu.jiraBusy { ProgressView().controlSize(.small) }
                }
                if let message = menu.jiraMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                if let error = menu.jiraError {
                    HStack {
                        Text(error).font(.caption).foregroundStyle(.red)
                        Spacer()
                        Button("Dismiss") { menu.jiraError = nil }
                            .font(.caption)
                            .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("Enter your Jira server and Salesforce custom field ID. Jira is read-only. Sync JQL pulls issues when you click Refresh; leave it empty to only refresh manually added issues.")
            }
        }
        .formStyle(.grouped)
    }

    private func testConnection() async {
        menu.jiraBusy = true
        menu.jiraMessage = nil
        menu.jiraError = nil
        defer { menu.jiraBusy = false }
        do {
            try await JiraClient().testConnection(server: server)
            menu.jiraMessage = "Connection successful."
        } catch {
            menu.jiraError = error.localizedDescription
        }
    }
}

struct ProfileSettings: View {
    @AppStorage("profileName") private var name = ""
    @AppStorage("profileEmail") private var email = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Email", text: $email)
            } footer: {
                Text("Shown in the header of exported PDF timesheets. Stored only on this Mac.")
            }
        }
        .formStyle(.grouped)
    }
}

struct TimerSettings: View {
    @AppStorage("focusMinutes") private var focus = 25
    @AppStorage("shortBreakMinutes") private var shortBreak = 5
    @AppStorage("longBreakMinutes") private var longBreak = 15
    @AppStorage("longBreakEvery") private var longEvery = 4
    @AppStorage("resumeWithRemaining") private var resumeWithRemaining = true
    @AppStorage("autoStartBreaks") private var autoStartBreaks = true
    @AppStorage("countBreaksInProject") private var countBreaksInProject = true
    @AppStorage("playSound") private var playSound = true
    @AppStorage("pomodoroEndBehavior") private var endBehavior = PomodoroEndBehavior.breakTimer
    @AppStorage("repeatBreakWarnings") private var repeatBreakWarnings = false
    @AppStorage("allowBreakReminderPostpone") private var allowBreakReminderPostpone = true
    @AppStorage("reminderSound") private var reminderSound = TimerSound.glass
    @AppStorage("breakFinishedSound") private var breakFinishedSound = TimerSound.ping
    @AppStorage("soundVolume") private var soundVolume = 1.0
    @AppStorage("soundRepetitions") private var soundRepetitions = 1
    @State private var soundError: String?

    var body: some View {
        Form {
            Section {
                Stepper("Focus: \(focus) min", value: $focus, in: 1...90)
                Stepper("Short break: \(shortBreak) min", value: $shortBreak, in: 1...30)
                Stepper("Long break: \(longBreak) min", value: $longBreak, in: 1...60)
                Stepper("Long break after \(longEvery) sessions", value: $longEvery, in: 2...10)
            }
            Section {
                Picker("Pomodoro ends", selection: $endBehavior) {
                    Text("Switch to a break").tag(PomodoroEndBehavior.breakTimer)
                    Text("Warn and keep tracking").tag(PomodoroEndBehavior.warning)
                }
                Toggle("Repeat warnings each focus interval", isOn: $repeatBreakWarnings)
                    .disabled(endBehavior != .warning)
                Toggle("Allow postponing break reminders", isOn: $allowBreakReminderPostpone)
                    .disabled(endBehavior != .warning)
                Picker("Resume Pomodoro with", selection: $resumeWithRemaining) {
                    Text("Remaining time").tag(true)
                    Text("New session").tag(false)
                }
                Toggle("Start breaks automatically", isOn: $autoStartBreaks)
                    .disabled(endBehavior != .breakTimer)
                Toggle("Count breaks toward project", isOn: $countBreaksInProject)
            } footer: {
                Text("Warnings open a bubble from the menu bar. Changes apply to the next started or resumed item.")
            }
            Section {
                Toggle("Play sounds for timers and warnings", isOn: $playSound)
                    .onChange(of: playSound) { _, enabled in
                        if !enabled { TimerSoundPlayer.stop() }
                    }
                soundPicker("Break reminder", selection: $reminderSound)
                soundPicker("Break finished", selection: $breakFinishedSound)
                Stepper("Plays per alert: \(soundRepetitions)", value: $soundRepetitions, in: 1...5)
                    .disabled(!playSound)
                HStack {
                    Text("Volume")
                    Slider(value: $soundVolume, in: 0...1)
                        .accessibilityLabel("Timer sound volume")
                        .onChange(of: soundVolume) { _, volume in
                            if volume == 0 { TimerSoundPlayer.stop() }
                        }
                    Text("\(Int(soundVolume * 100))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
                .disabled(!playSound)
                if let soundError {
                    Text(soundError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Sounds")
            } footer: {
                Text("Uses built-in macOS sounds. Sound changes apply immediately; volume is relative to system volume.")
            }
        }
        .formStyle(.grouped)
    }

    private func soundPicker(_ title: String, selection: Binding<TimerSound>) -> some View {
        HStack {
            Picker(title, selection: selection) {
                ForEach(TimerSound.allCases, id: \.self) { sound in
                    Text(sound.rawValue).tag(sound)
                }
            }
            Button {
                do {
                    try TimerSoundPlayer.play(selection.wrappedValue, volume: Prefs.soundVolume,
                                              repetitions: Prefs.soundRepetitions)
                    soundError = nil
                } catch {
                    soundError = error.localizedDescription
                }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .help("Preview \(title.lowercased()) sound")
            .accessibilityLabel("Preview \(title.lowercased()) sound")
            .disabled(selection.wrappedValue == .none)
        }
        .disabled(!playSound)
    }
}

struct ShortcutsSettings: View {
    @AppStorage(HotKeyPrefs.enabledKey) private var enabled = true
    @State private var recordingAction: HotKeyAction?
    @State private var monitor: Any?
    @State private var error: String?
    @State private var refreshToken = UUID()

    var body: some View {
        Form {
            Section {
                Toggle("Enable global shortcuts", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in
                        stopRecording()
                        GlobalHotKeyManager.shared.reload()
                    }
                ForEach(HotKeyAction.allCases, id: \.rawValue) { action in
                    let current = HotKeyPrefs.binding(for: action)
                    let isRecording = recordingAction == action
                    HStack(spacing: 8) {
                        Text(action.title)
                        Spacer()
                        if isRecording {
                            Text("Press keys…")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                            Button("Cancel") { stopRecording() }
                                .controlSize(.small)
                        } else {
                            Text(current?.displayString ?? "None")
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .id("\(action.rawValue)-\(refreshToken)")
                            Button("Record") { startRecording(action) }
                                .controlSize(.small)
                                .disabled(!enabled)
                            if current != nil {
                                Button {
                                    clearBinding(for: action)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("Clear shortcut")
                                .disabled(!enabled)
                            }
                        }
                    }
                }
                Button("Reset to defaults") {
                    stopRecording()
                    error = nil
                    HotKeyPrefs.resetDefaults()
                    refreshToken = UUID()
                    GlobalHotKeyManager.shared.reload()
                }
                if let error {
                    HStack {
                        Text(error).font(.caption).foregroundStyle(.red)
                        Spacer()
                        Button("Dismiss") { self.error = nil }
                            .font(.caption)
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Global (anywhere on macOS)")
            } footer: {
                Text("Include ⌘, ⌥, or ⌃ (for example ⌃⌥⌘T). Press Esc to cancel or Delete to clear.")
            }

            Section {
                shortcutReferenceRow("Start / Pause / Resume", keys: "⌘↩")
                shortcutReferenceRow("Stop timer", keys: "⌘.")
                shortcutReferenceRow("Quick items", keys: "⌘1 – ⌘4")
                shortcutReferenceRow("Start Work", keys: "⌘N")
                shortcutReferenceRow("Reports", keys: "⌘R")
                shortcutReferenceRow("Settings", keys: "⌘,")
                shortcutReferenceRow("Quit Threadline", keys: "⌘Q")
            } header: {
                Text("Inside Popover")
            }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
    }

    private func shortcutReferenceRow(_ label: String, keys: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(keys)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func startRecording(_ action: HotKeyAction) {
        stopRecording()
        error = nil
        recordingAction = action
        GlobalHotKeyManager.shared.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch HotKeyBinding.from(event: event) {
            case .failure(.modifierOnly):
                return nil
            case .failure(.cancelled):
                stopRecording()
                return nil
            case .failure(.needsModifier):
                error = "Include at least one of ⌘, ⌥, or ⌃ (or use F1–F12)."
                return nil
            case .success(let newBinding):
                do {
                    try HotKeyPrefs.setBinding(newBinding, for: action)
                    error = nil
                    refreshToken = UUID()
                    stopRecording()
                } catch {
                    self.error = error.localizedDescription
                }
                return nil
            }
        }
    }

    private func clearBinding(for action: HotKeyAction) {
        error = nil
        try? HotKeyPrefs.setBinding(nil, for: action)
        refreshToken = UUID()
        GlobalHotKeyManager.shared.reload()
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if recordingAction != nil {
            recordingAction = nil
            GlobalHotKeyManager.shared.setSuspended(false)
        }
    }
}

struct QuickItemsSettings: View {
    @Environment(TimerEngine.self) private var engine
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<WorkItem> { $0.isQuick }, sort: \WorkItem.quickOrder)
    private var items: [WorkItem]
    @Query(sort: \Project.key) private var projects: [Project]
    @State private var removeItem: WorkItem?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.persistentModelID) { index, item in
                    VStack(alignment: .leading, spacing: 6) {
                        QuickItemRow(item: item, shortcut: index + 1, projects: projects) {
                            error = nil
                            if canRemove(item) {
                                removeItem = item
                            } else {
                                removeItem = nil
                                error = "This item has recorded or paused time, or is currently running. It cannot be deleted."
                            }
                        }
                        if removeItem?.persistentModelID == item.persistentModelID {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Remove \(item.title) from Threadline?")
                                    .font(.caption)
                                HStack {
                                    Button("Cancel") { removeItem = nil }
                                    Button("Delete", role: .destructive) {
                                        removeItem = nil
                                        deleteItem(item)
                                    }
                                }
                            }
                        }
                    }
                }
                Button("Add quick item") {
                    error = nil
                    addItem()
                }
                .disabled(items.count >= 4)
                if let error {
                    HStack {
                        Text(error).font(.caption).foregroundStyle(.red)
                        Spacer()
                        Button("OK") { self.error = nil }
                            .font(.caption)
                            .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("Quick items appear in the menu bar with shortcuts ⌘1 to ⌘4.")
            }
        }
        .formStyle(.grouped)
    }

    private func canRemove(_ item: WorkItem) -> Bool {
        item.entries.isEmpty && item.pausedAt == nil && engine.current?.persistentModelID != item.persistentModelID
    }

    private func addItem() {
        guard items.count < 4 else { return }
        do {
            try context.save()
            let item = WorkItem(title: "New quick item", isQuick: true, quickOrder: (items.map(\.quickOrder).max() ?? -1) + 1)
            context.insert(item)
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func deleteItem(_ item: WorkItem) {
        guard canRemove(item) else {
            error = "This item has recorded or paused time, or is currently running. It cannot be deleted."
            return
        }
        do {
            try context.save()
            context.delete(item)
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct QuickItemRow: View {
    @Bindable var item: WorkItem
    let shortcut: Int
    let projects: [Project]
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                TextField("Name", text: $item.title)
                Text("⌘\(shortcut)").foregroundStyle(.secondary)
                Button(action: remove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete quick item")
            }
            Picker("Project", selection: $item.project) {
                Text("No project").tag(Optional<Project>.none)
                ForEach(projects) { project in Text(project.displayName).tag(Optional(project)) }
            }
        }
    }
}

struct ProjectsSettings: View {
    @Environment(MenuNavigation.self) private var menu
    @Environment(\.modelContext) private var context
    @Query(sort: \Project.key) private var projects: [Project]

    var body: some View {
        Form {
            Section {
                HStack {
                    Button("Import mappings…") { importMappings() }
                    Button("Export mappings…") { exportMappings() }
                }
                .disabled(menu.projectTransferBusy)
                if let status = menu.projectTransferStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(menu.projectTransferFailed ? Color.red : Color.secondary)
                }
            } footer: {
                Text("Mappings contain project keys, names, and Salesforce project links, not item assignments.")
            }
            Section {
                if projects.isEmpty {
                    Text("No projects yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(projects) { ProjectRow(project: $0) }
                }
            } footer: {
                Text("A project name applies to every item linked to it.")
            }
        }
        .formStyle(.grouped)
    }

    private func importMappings() {
        menu.projectTransferStatus = nil
        menu.projectTransferBusy = true
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            defer { menu.projectTransferBusy = false }
            guard response == .OK else { return }
            guard let url = panel.url else {
                setTransferStatus("Could not read the selected file.", failed: true)
                return
            }
            do {
                let records = try ProjectMapping.parse(Data(contentsOf: url))
                let result = try ProjectMapping.importRecords(records, in: context)
                setTransferStatus("Imported: \(result.created) created, \(result.named) named, \(result.linked) linked, \(result.unchanged) unchanged.")
            } catch {
                setTransferStatus("Import failed: \(error.localizedDescription)", failed: true)
            }
        }
    }

    private func exportMappings() {
        menu.projectTransferStatus = nil
        menu.projectTransferBusy = true
        let records = projects.map { ProjectMapping.Record(project: $0) }
        let csv: String
        do {
            csv = try ProjectMapping.export(records)
        } catch {
            menu.projectTransferBusy = false
            setTransferStatus("Export failed: \(error.localizedDescription)", failed: true)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Threadline-projects.csv"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            defer { menu.projectTransferBusy = false }
            guard response == .OK else { return }
            guard let url = panel.url else {
                setTransferStatus("Could not write the selected file.", failed: true)
                return
            }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                setTransferStatus("Exported \(records.count) project mappings.")
            } catch {
                setTransferStatus("Export failed: \(error.localizedDescription)", failed: true)
            }
        }
    }

    private func setTransferStatus(_ message: String, failed: Bool = false) {
        menu.projectTransferStatus = message
        menu.projectTransferFailed = failed
    }
}

struct ProjectRow: View {
    @Environment(\.modelContext) private var context
    @Environment(MenuNavigation.self) private var menu
    @Bindable var project: Project
    @State private var showDetails = false
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                TextField(text: $project.name, prompt: Text("Salesforce project name")) {
                    Text("Project name")
                }
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel("Project name for \(project.shortKey)")
                Button {
                    error = nil
                    if project.items.isEmpty {
                        confirmDelete = true
                    } else {
                        confirmDelete = false
                        error = ProjectDeletionError.hasLinkedItems.localizedDescription
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete project")
                .accessibilityLabel("Delete \(project.displayName)")
            }
            HStack {
                Button {
                    showDetails.toggle()
                } label: {
                    Label(
                        "\(project.items.count) linked \(project.items.count == 1 ? "item" : "items")",
                        systemImage: showDetails ? "chevron.down" : "chevron.right"
                    )
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(showDetails ? "Hide" : "Show") linked items for \(project.displayName)")
                Text(project.shortKey).textSelection(.enabled)
                if project.name.isEmpty {
                    Label("Unnamed", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
                Spacer()
                SalesforceLinks(destinations: SalesforceLink.destinations(project: project, items: project.items))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if showDetails {
                ProjectDetails(project: project)
            }
            if confirmDelete {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Remove \(project.displayName) from Threadline? Jira may add it again on refresh.")
                        .font(.caption)
                    HStack {
                        Button("Cancel") { confirmDelete = false }
                        Button("Delete", role: .destructive) {
                            confirmDelete = false
                            do {
                                let isSelected = menu.selectedProject?.persistentModelID == project.persistentModelID
                                try project.deleteIfUnused(in: context)
                                if isSelected { menu.selectedProject = nil }
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    }
                }
            }
            if let error {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Could not delete project", systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.semibold))
                    Text(error).font(.caption)
                    Button("OK") { self.error = nil }
                }
            }
        }
    }
}

struct ProjectDetails: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @State private var linkDraft = ""
    @State private var linkError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Project key: \(project.key)")
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("https://…salesforce.com/…", text: $linkDraft)
                    .textFieldStyle(.roundedBorder)
                Button("Save link") {
                    let trimmed = linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        project.link = nil
                        linkError = nil
                        try? context.save()
                    } else if SalesforceLink.url(from: trimmed) != nil {
                        project.link = trimmed
                        linkError = nil
                        try? context.save()
                    } else {
                        linkError = "Enter a valid HTTPS Salesforce or Force.com URL."
                    }
                }
            }
            if let linkError {
                Text(linkError).foregroundStyle(.red)
            }
            if project.items.isEmpty {
                Text("No linked items.").foregroundStyle(.secondary)
            } else {
                ForEach(project.items.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }) { item in
                    HStack(alignment: .top, spacing: 5) {
                        if let key = item.jiraKey {
                            Text(key).fontWeight(.semibold)
                        }
                        Text(item.title)
                            .fixedSize(horizontal: false, vertical: true)
                        if item.jiraKey == nil {
                            Text(item.isQuick ? "Quick item" : "Local")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.vertical, 4)
        .onAppear { linkDraft = project.link ?? "" }
    }
}

struct SalesforceLinks: View {
    let destinations: [SalesforceLink.Destination]

    var body: some View {
        if destinations.count == 1, let destination = destinations.first {
            Link(destination: destination.url) {
                Label("Salesforce", systemImage: "arrow.up.right.square")
            }
            .foregroundStyle(Color.accentColor)
            .help("Open Salesforce")
        } else if !destinations.isEmpty {
            Menu {
                ForEach(destinations) { destination in
                    Link(destination.label, destination: destination.url)
                }
            } label: {
                Label {
                    Text("Salesforce").foregroundStyle(Color.accentColor)
                } icon: {
                    Image(systemName: "arrow.up.right.square").foregroundStyle(Color.accentColor)
                }
            }
            .menuStyle(.borderlessButton)
            .tint(.accentColor)
            .foregroundStyle(Color.accentColor)
            .help("Open Salesforce links")
        }
    }
}

struct AboutSettings: View {
    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    ThreadlineLogoView(size: 76)
                    Text(Brand.name)
                        .font(.title2.weight(.bold))
                    Text(Brand.versionString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Brand.tagline)
                        .font(.subheadline.weight(.medium))
                        .padding(.top, 2)
                    Text(Brand.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            Section {
                HStack {
                    Text("GitHub")
                    Spacer()
                    Link(destination: Brand.repositoryURL) {
                        HStack(spacing: 4) {
                            Text(Brand.repositoryLabel)
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    .help(Brand.repositoryURL.absoluteString)
                }
                LabeledContent("Data storage") {
                    Text("Local SwiftData · Keychain")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Platform") {
                    Text("SwiftUI · SwiftData · macOS 14+")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
