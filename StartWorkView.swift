import SwiftData
import SwiftUI

struct StartWorkView: View {
    @Environment(TimerEngine.self) private var engine
    @Environment(MenuNavigation.self) private var menu
    @Environment(\.modelContext) private var context
    @AppStorage("jiraServer") private var server = JiraClient.defaultServer
    @AppStorage("jiraSalesforceField") private var salesforceField = JiraClient.defaultSalesforceField
    @AppStorage("jiraJQL") private var jql = JiraClient.defaultJQL
    @Query(sort: \WorkItem.title) private var items: [WorkItem]
    @Query(sort: \Project.key) private var projects: [Project]
    @State private var hoveredItem: PersistentIdentifier?
    @State private var linkJiraInput = ""
    @State private var confirmDeleteItem = false

    private var visibleItems: [WorkItem] {
        items.filter { item in
            !item.isQuick && (item.jiraKey == nil || !item.jiraResolved)
                && (menu.workSearch.isEmpty || item.label.localizedCaseInsensitiveContains(menu.workSearch)
                    || (item.project?.displayName.localizedCaseInsensitiveContains(menu.workSearch) ?? false))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    if menu.workPage == .list {
                        menu.page = .home
                    } else {
                        menu.workPage = .list
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text(title).fontWeight(.semibold)
                Spacer()
                if menu.workPage == .list {
                    Button { Task { await refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Sync Jira issues")
                    .accessibilityLabel("Sync Jira issues")
                    .disabled(menu.workBusy)
                }
            }
            Divider()
            if let error = menu.workError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Dismiss") { menu.workError = nil }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                .padding(8)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            switch menu.workPage {
            case .list: workList
            case .addJira: addJiraForm
            case .addLocal: addLocalForm
            case .details:
                if let item = menu.selectedItem {
                    itemDetails(item)
                } else {
                    Text("Item no longer available.").foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(height: 500, alignment: .top)
    }

    private var title: String {
        switch menu.workPage {
        case .list: "Start work"
        case .addJira: "Add Jira issue"
        case .addLocal: "Add local item"
        case .details: "Item details"
        }
    }

    private var workList: some View {
        @Bindable var menu = menu
        let paused = visibleItems.filter { $0.pausedAt != nil }
            .sorted { ($0.pausedAt ?? .distantPast) > ($1.pausedAt ?? .distantPast) }
        let jira = visibleItems.filter { $0.jiraKey != nil && $0.pausedAt == nil }
        let local = visibleItems.filter { $0.jiraKey == nil && $0.pausedAt == nil }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Search issues and local items", text: $menu.workSearch)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !paused.isEmpty { itemSection("Paused", items: paused) }
                    if !jira.isEmpty { itemSection("Jira issues", items: jira) }
                    if !local.isEmpty { itemSection("Local items", items: local) }
                    if visibleItems.isEmpty {
                        Text(menu.workSearch.isEmpty ? "Add an issue or local item to start." : "No matching items.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Button("Add Jira issue…") { menu.workPage = .addJira }
                Button("Add local item…") { menu.workPage = .addLocal }
                Spacer()
                if menu.workBusy { ProgressView().controlSize(.small) }
            }
            Text("Jira status is cached. Refresh to check for closed issues.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func itemSection(_ title: String, items: [WorkItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Button {
                        start(item)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label).lineLimit(1)
                                Text(item.project?.displayName ?? "No project")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(rowStatus(item))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.current?.persistentModelID == item.persistentModelID)
                    .accessibilityLabel("\(rowStatus(item) == "Current" ? "Current item" : "Start") \(item.label)")
                    .help(engine.current?.persistentModelID == item.persistentModelID ? "Currently running" : "Start or resume")
                    Button {
                        menu.selectedItem = item
                        menu.workPage = .details
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Item details")
                    .accessibilityLabel("Details for \(item.label)")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(hoveredItem == item.persistentModelID ? Color.primary.opacity(0.07) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .onHover { hovering in
                    hoveredItem = hovering ? item.persistentModelID : nil
                }
            }
        }
    }

    private func rowStatus(_ item: WorkItem) -> String {
        if engine.current?.persistentModelID == item.persistentModelID { return "Current" }
        if item.pausedAt != nil { return "Paused" }
        if item.jiraKey != nil { return item.jiraStatus.isEmpty ? "Cached" : item.jiraStatus }
        return "Local"
    }

    private var addJiraForm: some View {
        @Bindable var menu = menu
        return VStack(alignment: .leading, spacing: 10) {
            Text("Jira key or browse link")
            TextField("ABC-123", text: $menu.jiraInput)
                .textFieldStyle(.roundedBorder)
                .disabled(menu.workBusy)
            Text("Issues are read from Jira and cached on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                if menu.workBusy { ProgressView().controlSize(.small) }
                Button("Add") { Task { await addIssue() } }
                    .disabled(menu.workBusy || menu.jiraInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Spacer()
        }
    }

    private var addLocalForm: some View {
        @Bindable var menu = menu
        return VStack(alignment: .leading, spacing: 10) {
            Text("Title")
            TextField("What are you working on?", text: $menu.localTitle)
                .textFieldStyle(.roundedBorder)
            Picker("Project", selection: $menu.selectedProject) {
                Text("No project").tag(Optional<Project>.none)
                ForEach(projects) { project in Text(project.displayName).tag(Optional(project)) }
            }
            HStack {
                TextField("New project name", text: $menu.newProject)
                    .textFieldStyle(.roundedBorder)
                Button("Create project") { createProject() }
                    .disabled(menu.newProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("New project names must match Salesforce exactly.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Add") { addLocal() }
                    .disabled(menu.localTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Spacer()
        }
    }

    private func itemDetails(_ item: WorkItem) -> some View {
        @Bindable var menu = menu
        let isCurrent = engine.current?.persistentModelID == item.persistentModelID
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(item.label).fontWeight(.semibold)
                if let key = item.jiraKey {
                    HStack {
                        Text(item.jiraStatus.isEmpty ? "Status not refreshed" : item.jiraStatus)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let url = JiraClient.browseURL(key: key, server: server) {
                            Link(destination: url) {
                                Label("Open in Jira", systemImage: "arrow.up.right.square")
                            }
                            .foregroundStyle(Color.accentColor)
                            .help(url.absoluteString)
                        }
                    }
                    .font(.caption)
                }
                Picker("Project", selection: Binding(
                    get: { item.project },
                    set: { project in
                        do {
                            try context.save()
                            item.project = project
                            do { try context.save() } catch {
                                context.rollback()
                                throw error
                            }
                        } catch {
                            menu.workError = error.localizedDescription
                        }
                    }
                )) {
                    Text("No project").tag(Optional<Project>.none)
                    ForEach(projects) { project in Text(project.displayName).tag(Optional(project)) }
                }
                HStack {
                    TextField("New project name", text: $menu.newProject)
                        .textFieldStyle(.roundedBorder)
                    Button("Create project") { createProject(for: item) }
                        .disabled(menu.newProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("Reassigning changes the project shown for this item's past time.")
                    .font(.caption).foregroundStyle(.secondary)
                if item.jiraKey == nil && !item.isQuick {
                    Divider()
                    Text("Link to Jira issue").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack {
                        TextField("ABC-123 or browse link", text: $linkJiraInput)
                            .textFieldStyle(.roundedBorder)
                            .disabled(menu.workBusy)
                        Button("Link") { Task { await linkToJira(item) } }
                            .disabled(menu.workBusy || linkJiraInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCurrent)
                    }
                }
                let destinations = SalesforceLink.destinations(project: item.project, items: [item])
                if !destinations.isEmpty { SalesforceLinks(destinations: destinations) }
                if item.jiraKey != nil, let link = item.salesforceLink, SalesforceLink.projectKey(from: link) == nil,
                   item.project == nil {
                    Text("Assign a project for this Salesforce link.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if confirmDeleteItem {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.entries.isEmpty
                             ? "Remove \(item.label) from Threadline?"
                             : "Delete \(item.label) and its \(item.entries.count) recorded time \(item.entries.count == 1 ? "entry" : "entries")?")
                            .font(.caption)
                        HStack {
                            Button("Cancel") { confirmDeleteItem = false }
                            Button("Delete", role: .destructive) { deleteWorkItem(item) }
                        }
                    }
                } else {
                    HStack {
                        if !item.isQuick {
                            Button("Delete item", role: .destructive) { confirmDeleteItem = true }
                                .disabled(isCurrent)
                        }
                        Spacer()
                        Button("Start") { start(item) }
                            .disabled(isCurrent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: item.persistentModelID, initial: true) { _, _ in
            confirmDeleteItem = false
            linkJiraInput = ""
        }
    }

    private func start(_ item: WorkItem) {
        guard engine.current?.persistentModelID != item.persistentModelID else { return }
        engine.start(item)
        if let error = engine.persistenceError {
            menu.workError = "Could not save the previous timer: \(error)"
            engine.clearPersistenceError()
        } else {
            menu.page = .home
        }
    }

    private func addIssue() async {
        menu.workBusy = true
        defer { menu.workBusy = false }
        do {
            let field = salesforceField
            let issue = try await JiraClient().fetch(menu.jiraInput, server: server, salesforceField: field)
            let item = try JiraCache.save(issue, context: context)
            menu.jiraInput = ""
            var messages: [String] = []
            if item.jiraResolved {
                messages.append("\(item.jiraKey ?? "Issue") is resolved or closed and stays in history.")
            } else if menu.workPage == .addJira {
                menu.workSearch = ""
                menu.workPage = .list
            }
            if !issue.fields.salesforceFieldPresent {
                messages.append(JiraError.missingSalesforceField(field).localizedDescription)
            }
            if !messages.isEmpty { menu.workError = messages.joined(separator: "\n") }
        } catch {
            menu.workError = error.localizedDescription
        }
    }

    private func refresh() async {
        menu.workBusy = true
        menu.workError = nil
        defer { menu.workBusy = false }
        let refreshServer = server
        let refreshField = salesforceField
        let refreshJQL = jql.trimmingCharacters(in: .whitespacesAndNewlines)
        var failures: [String] = []
        var missingFieldKeys: [String] = []
        var syncedKeys = Set<String>()
        let client = JiraClient()

        if !refreshJQL.isEmpty {
            do {
                let found = try await client.search(jql: refreshJQL, server: refreshServer, salesforceField: refreshField)
                for issue in found {
                    _ = try JiraCache.save(issue, context: context)
                    syncedKeys.insert(issue.key)
                    if !issue.fields.salesforceFieldPresent { missingFieldKeys.append(issue.key) }
                }
            } catch {
                failures.append("JQL sync: \(error.localizedDescription)")
            }
        }

        let remainingKeys = items
            .filter { ($0.jiraKey != nil) && (!$0.jiraResolved || $0.pausedAt != nil) }
            .compactMap(\.jiraKey)
            .filter { !syncedKeys.contains($0) }
        for key in remainingKeys {
            do {
                let issue = try await client.fetch(key, server: refreshServer, salesforceField: refreshField)
                _ = try JiraCache.save(issue, context: context)
                if !issue.fields.salesforceFieldPresent { missingFieldKeys.append(key) }
            } catch {
                failures.append("\(key): \(error.localizedDescription)")
            }
        }
        if !missingFieldKeys.isEmpty {
            failures.append("\(missingFieldKeys.joined(separator: ", ")): \(JiraError.missingSalesforceField(refreshField).localizedDescription)")
        }
        if !failures.isEmpty { menu.workError = failures.joined(separator: "\n") }
    }

    private func linkToJira(_ item: WorkItem) async {
        menu.workBusy = true
        menu.workError = nil
        defer { menu.workBusy = false }
        do {
            let field = salesforceField
            let issue = try await JiraClient().fetch(linkJiraInput, server: server, salesforceField: field)
            let linked = try JiraCache.linkLocalItem(item, to: issue, context: context)
            linkJiraInput = ""
            menu.selectedItem = linked
            if !issue.fields.salesforceFieldPresent {
                menu.workError = JiraError.missingSalesforceField(field).localizedDescription
            }
        } catch {
            menu.workError = error.localizedDescription
        }
    }

    private func deleteWorkItem(_ item: WorkItem) {
        guard engine.current?.persistentModelID != item.persistentModelID else { return }
        do {
            try context.save()
            engine.forgetPaused(item)
            context.delete(item)
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
            confirmDeleteItem = false
            menu.selectedItem = nil
            menu.workPage = .list
        } catch {
            menu.workError = error.localizedDescription
        }
    }

    private func addLocal() {
        let title = menu.localTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            try context.save()
            let item = WorkItem(title: title)
            item.project = menu.selectedProject
            context.insert(item)
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
            menu.localTitle = ""
            menu.selectedProject = nil
            menu.workSearch = ""
            menu.workPage = .list
        } catch {
            menu.workError = error.localizedDescription
        }
    }

    private func createProject(for item: WorkItem? = nil) {
        let name = menu.newProject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try context.save()
            let project: Project
            if let existing = projects.first(where: { $0.name == name || $0.key == name }) {
                project = existing
            } else {
                project = Project(key: name, name: name)
                context.insert(project)
            }
            if let item {
                item.project = project
            } else {
                menu.selectedProject = project
            }
            do { try context.save() } catch {
                context.rollback()
                if item == nil { menu.selectedProject = nil }
                throw error
            }
            menu.newProject = ""
        } catch {
            menu.workError = error.localizedDescription
        }
    }
}
