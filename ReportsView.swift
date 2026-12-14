import AppKit
import Charts
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum ReportTimeFormat: String, CaseIterable {
    case hoursMinutes = "hm"
    case decimalHours = "decimal"
}

enum ReportWeek {
    static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static func isoWeekNumber(for date: Date, calendar: Calendar) -> Int {
        calendar.component(.weekOfYear, from: date)
    }

    static func isoWeekYear(for date: Date, calendar: Calendar) -> Int {
        calendar.component(.yearForWeekOfYear, from: date)
    }

    static func displayHours(_ hours: Double, format: ReportTimeFormat = .hoursMinutes) -> String {
        guard hours > 0 else { return "–" }
        switch format {
        case .decimalHours:
            return String(format: "%.3fh", hours)
        case .hoursMinutes:
            let totalSeconds = Int((hours * 3600).rounded())
            if totalSeconds < 60 {
                return "\(max(1, totalSeconds))s"
            }
            let totalMinutes = Int((hours * 60).rounded())
            let h = totalMinutes / 60
            let m = totalMinutes % 60
            if h == 0 { return "\(m)m" }
            if m == 0 { return "\(h)h" }
            return "\(h)h \(m)m"
        }
    }

    enum RowID: Hashable {
        case project(String), item(PersistentIdentifier), unassigned
    }

    struct Row {
        let id: RowID
        let name: String
        let project: Project?
        var items: [WorkItem] = []
        var hours: [Double] = Array(repeating: 0, count: days.count)
        var notes: [Note] = []

        var totalHours: Double { hours.reduce(0, +) }
    }

    struct Note {
        let date: Date
        let item: String
        let text: String
    }

    static func dailyHours(_ rows: [Row]) -> [Double] {
        days.indices.map { day in rows.reduce(0) { $0 + $1.hours[day] } }
    }

    static func rows(entries: [TimeEntry], weekStart: Date, calendar: Calendar, includeBreaks: Bool = true) -> [Row] {
        let end = calendar.date(byAdding: .day, value: days.count, to: weekStart)!
        var byID: [RowID: Row] = [:]
        for e in entries where e.start >= weekStart && e.start < end && (includeBreaks || !e.isBreak) {
            let day = (calendar.component(.weekday, from: e.start) + 5) % 7 // Monday = 0
            let project = e.item?.project
            let id: RowID
            let name: String
            if let project {
                id = .project(project.key)
                name = project.displayName
            } else if let item = e.item {
                id = .item(item.persistentModelID)
                name = "\(item.label) (no project)"
            } else {
                id = .unassigned
                name = "Unassigned (no project)"
            }
            var row = byID[id] ?? Row(id: id, name: name, project: project)
            row.hours[day] += e.seconds / 3600
            if let item = e.item { row.items.append(item) }
            let note = e.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty {
                row.notes.append(Note(date: e.start, item: e.item?.label ?? "Unassigned", text: note))
            }
            byID[id] = row
        }
        return byID.values.sorted {
            $0.name == $1.name ? ($0.project?.key ?? "") < ($1.project?.key ?? "") : $0.name < $1.name
        }
    }

    static func breakHours(entries: [TimeEntry], weekStart: Date, calendar: Calendar) -> [Double] {
        let end = calendar.date(byAdding: .day, value: days.count, to: weekStart)!
        var hours = Array(repeating: 0.0, count: days.count)
        for e in entries where e.isBreak && e.start >= weekStart && e.start < end {
            let day = (calendar.component(.weekday, from: e.start) + 5) % 7
            hours[day] += e.seconds / 3600
        }
        return hours
    }
}

/// Weekly timesheet grid: Salesforce projects as rows, Monday to Sunday as columns.
struct ReportsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TimeEntry.start, order: .reverse) private var entries: [TimeEntry]
    @AppStorage("countBreaksInProject") private var countBreaksInProject = true
    @AppStorage("reportTimeFormat") private var timeFormat = ReportTimeFormat.hoursMinutes
    @State private var weekStart: Date = ReportsView.startOfWeek(for: .now)
    @State private var exportError: String?
    @State private var namingProjectKey: String?
    @State private var draftProjectName = ""
    @State private var linkingProjectKey: String?
    @State private var draftProjectLink = ""
    @State private var showEntries = false
    @State private var pdfPreview: PDFPreview?
    @State private var pendingPDFSave: PDFPreview?

    private static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601) // weeks start on Monday
        c.timeZone = .current
        return c
    }

    private static func startOfWeek(for date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }

    private var isCurrentWeek: Bool {
        Self.calendar.isDate(weekStart, inSameDayAs: Self.startOfWeek(for: .now))
    }

    private var weekEntries: [TimeEntry] {
        let end = Self.calendar.date(byAdding: .day, value: ReportWeek.days.count, to: weekStart)!
        return entries.filter { $0.start >= weekStart && $0.start < end }
    }

    private var rows: [ReportWeek.Row] {
        ReportWeek.rows(entries: entries, weekStart: weekStart, calendar: Self.calendar, includeBreaks: countBreaksInProject)
    }

    private var excludedBreakHours: [Double] {
        countBreaksInProject ? Array(repeating: 0, count: ReportWeek.days.count)
            : ReportWeek.breakHours(entries: entries, weekStart: weekStart, calendar: Self.calendar)
    }

    private var totalExcludedBreakHours: Double {
        excludedBreakHours.reduce(0, +)
    }

    private func formatHours(_ hours: Double) -> String {
        ReportWeek.displayHours(hours, format: timeFormat)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { shift(-7) } label: { Image(systemName: "chevron.left") }
                    .help("Previous week")
                HStack(spacing: 6) {
                    Text(String(format: "W%02d", weekNumber))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Brand.threadBlue.opacity(0.16))
                        .foregroundStyle(Brand.threadBlue)
                        .clipShape(Capsule())
                    Text(weekTitle).font(.headline)
                }
                Button { shift(7) } label: { Image(systemName: "chevron.right") }
                    .help("Next week")
                Button("Today") { weekStart = Self.startOfWeek(for: .now) }
                    .disabled(isCurrentWeek)
                Spacer()
                Picker("Units", selection: $timeFormat) {
                    Text("1h 30m").tag(ReportTimeFormat.hoursMinutes)
                    Text("1.500h").tag(ReportTimeFormat.decimalHours)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 136)
                .help("Switch between hours/minutes and decimal hours")
                Toggle("Count breaks toward projects", isOn: $countBreaksInProject)
                    .toggleStyle(.checkbox)
                Button("Export PDF…") { exportPDF() }
                Button("Export CSV…") { exportCSV() }
            }
            if let exportError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(exportError).font(.caption)
                    Spacer()
                    Button("Dismiss") { self.exportError = nil }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                .padding(8)
                .background(Color.red.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            GeometryReader { viewport in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 16) {
                        if !rows.isEmpty {
                            ReportCharts(rows: rows, timeFormat: timeFormat, height: max(130, viewport.size.height * 0.4))
                            Divider()
                        }
                        Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 8) {
                            GridRow {
                                Text("Salesforce project").gridColumnAlignment(.leading)
                                ForEach(ReportWeek.days, id: \.self) { Text($0) }
                                Text("Total")
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            Divider()
                            ForEach(rows, id: \.id) { row in
                                GridRow {
                                    projectCell(for: row)
                                        .gridColumnAlignment(.leading)
                                    ForEach(ReportWeek.days.indices, id: \.self) { Text(formatHours(row.hours[$0])) }
                                    Text(formatHours(row.totalHours)).fontWeight(.semibold)
                                }
                            }
                            if !rows.isEmpty {
                                Divider()
                                GridRow {
                                    Text("Total").fontWeight(.semibold).gridColumnAlignment(.leading)
                                    ForEach(ReportWeek.days.indices, id: \.self) { day in
                                        Text(formatHours(rows.reduce(0) { $0 + $1.hours[day] })).fontWeight(.semibold)
                                    }
                                    Text(formatHours(rows.reduce(0) { $0 + $1.totalHours }))
                                        .fontWeight(.semibold)
                                }
                            }
                            if !countBreaksInProject && totalExcludedBreakHours > 0 {
                                Divider()
                                GridRow {
                                    Text("Breaks (excluded)").foregroundStyle(.secondary).gridColumnAlignment(.leading)
                                    ForEach(ReportWeek.days.indices, id: \.self) { day in
                                        Text(formatHours(excludedBreakHours[day])).foregroundStyle(.secondary)
                                    }
                                    Text(formatHours(totalExcludedBreakHours))
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .monospacedDigit()
                        if rows.isEmpty && totalExcludedBreakHours == 0 {
                            Text("No time logged this week yet.").foregroundStyle(.secondary)
                        }
                        if rows.contains(where: { !$0.notes.isEmpty }) {
                            Divider()
                            Text("Notes by project").font(.headline)
                            ForEach(rows, id: \.id) { row in
                                if !row.notes.isEmpty {
                                    let destinations = SalesforceLink.destinations(project: row.project, items: row.items)
                                    VStack(alignment: .leading, spacing: 5) {
                                        if let primary = destinations.first {
                                            Link(destination: primary.url) {
                                                HStack(spacing: 4) {
                                                    Text(row.name).fontWeight(.semibold)
                                                    Image(systemName: "arrow.up.right.square").font(.caption)
                                                }
                                            }
                                            .foregroundStyle(Color.accentColor)
                                            .help(primary.url.absoluteString)
                                        } else {
                                            Text(row.name).fontWeight(.semibold)
                                        }
                                        ForEach(Array(row.notes.sorted { $0.date < $1.date }.enumerated()), id: \.offset) { _, note in
                                            HStack(alignment: .top) {
                                                Text(noteDay(note.date)).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                                                Text("\(note.item): \(note.text)")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if !weekEntries.isEmpty {
                            Divider()
                            DisclosureGroup(isExpanded: $showEntries) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(weekEntries) { entry in
                                        ReportEntryRow(entry: entry, timeFormat: timeFormat) { message in
                                            exportError = message
                                        }
                                    }
                                }
                                .padding(.top, 6)
                            } label: {
                                Text("Time entries (\(weekEntries.count))")
                                    .font(.headline)
                            }
                        }
                    }
                    .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 720, minHeight: 360)
        .sheet(item: $pdfPreview, onDismiss: savePendingPDF) { preview in
            PDFPreviewSheet(preview: preview) {
                pendingPDFSave = preview
                pdfPreview = nil
            }
        }
    }

    @ViewBuilder
    private func projectCell(for row: ReportWeek.Row) -> some View {
        let destinations = SalesforceLink.destinations(project: row.project, items: row.items)
        if let project = row.project, namingProjectKey == project.key {
            HStack(spacing: 6) {
                TextField("Project name", text: $draftProjectName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                Button("Save") {
                    let trimmed = draftProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        project.name = trimmed
                        try? context.save()
                    }
                    namingProjectKey = nil
                }
                .disabled(draftProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { namingProjectKey = nil }
            }
        } else if let project = row.project, linkingProjectKey == project.key {
            HStack(spacing: 6) {
                TextField("https://…salesforce.com/…", text: $draftProjectLink)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                Button("Save") {
                    let trimmed = draftProjectLink.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard SalesforceLink.url(from: trimmed) != nil else {
                        exportError = "Enter a valid HTTPS Salesforce or Force.com URL."
                        return
                    }
                    project.link = trimmed
                    try? context.save()
                    linkingProjectKey = nil
                }
                .disabled(draftProjectLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { linkingProjectKey = nil }
            }
        } else {
            HStack(spacing: 6) {
                if let primary = destinations.first {
                    Link(destination: primary.url) {
                        HStack(spacing: 4) {
                            Text(row.name)
                            Image(systemName: "arrow.up.right.square")
                                .font(.caption)
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    .help(primary.url.absoluteString)
                } else {
                    Text(row.name)
                }
                if let project = row.project, project.name.isEmpty {
                    Button("Name it") {
                        linkingProjectKey = nil
                        draftProjectName = ""
                        namingProjectKey = project.key
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                }
                if destinations.count > 1 {
                    Menu {
                        ForEach(destinations) { destination in
                            Link(destination.label, destination: destination.url)
                        }
                    } label: {
                        Text("+\(destinations.count - 1)")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    .menuStyle(.borderlessButton)
                    .help("All Salesforce links for \(row.name)")
                } else if let project = row.project, destinations.isEmpty {
                    Button("Add SF link") {
                        namingProjectKey = nil
                        draftProjectLink = project.link ?? ""
                        linkingProjectKey = project.key
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Attach a Salesforce project URL")
                }
            }
        }
    }

    private var weekNumber: Int {
        ReportWeek.isoWeekNumber(for: weekStart, calendar: Self.calendar)
    }

    private var weekYear: Int {
        ReportWeek.isoWeekYear(for: weekStart, calendar: Self.calendar)
    }

    private var weekTitle: String {
        let end = Self.calendar.date(byAdding: .day, value: ReportWeek.days.count - 1, to: weekStart)!
        let f = DateFormatter(); f.dateFormat = "MMM d"
        return "\(f.string(from: weekStart)) – \(f.string(from: end))"
    }

    private var exportBaseFilename: String {
        let formatter = DateFormatter()
        formatter.calendar = Self.calendar
        formatter.dateFormat = "yyyy-MM-dd"
        return String(format: "Threadline-%04d-W%02d-%@", weekYear, weekNumber, formatter.string(from: weekStart))
    }

    private func shift(_ days: Int) {
        weekStart = Self.calendar.date(byAdding: .day, value: days, to: weekStart)!
    }

    private func noteDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    private func exportCSV() {
        exportError = nil
        let currentRows = rows.map { row in
            let notes = row.notes.sorted { $0.date < $1.date }
                .map { "\(noteDay($0.date)) \($0.item): \($0.text)" }.joined(separator: "\n")
            return ReportCSV.Row(name: row.name, hours: row.hours, notes: notes)
        }
        let csv = ReportCSV.timesheet(currentRows)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(exportBaseFilename).csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    private func exportPDF() {
        exportError = nil
        do {
            let pdfData = try ReportPDF.data(
                weekNumber: weekNumber,
                weekYear: weekYear,
                weekTitle: weekTitle,
                rows: rows,
                excludedBreakHours: excludedBreakHours,
                timeFormat: timeFormat,
                userName: Prefs.profileName,
                userEmail: Prefs.profileEmail,
                noteDay: noteDay
            )
            pdfPreview = PDFPreview(data: pdfData, filename: "\(exportBaseFilename).pdf")
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func savePendingPDF() {
        guard let preview = pendingPDFSave else { return }
        pendingPDFSave = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = preview.filename
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try preview.data.write(to: url, options: .atomic)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}

/// Generated PDF waiting to be previewed and saved.
private struct PDFPreview: Identifiable {
    let id = UUID()
    let data: Data
    let filename: String
}

private struct PDFPreviewSheet: View {
    let preview: PDFPreview
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            PDFKitView(data: preview.data)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("PDF preview")
            Divider()
            HStack(spacing: 10) {
                Text(preview.filename)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save…") { onSave() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 600, idealWidth: 700, minHeight: 500, idealHeight: 640)
    }
}

private struct PDFKitView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .windowBackgroundColor
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

private struct ReportEntryRow: View {
    @Environment(\.modelContext) private var context
    @Bindable var entry: TimeEntry
    let timeFormat: ReportTimeFormat
    let onError: (String) -> Void

    @State private var editing = false
    @State private var confirmDelete = false
    @State private var draftMinutes = 25
    @State private var draftNote = ""

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(Self.timeFormatter.string(from: entry.start))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 72, alignment: .leading)
                Text(entry.item?.label ?? "Unassigned")
                    .lineLimit(1)
                if entry.isBreak {
                    Text("Break")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }
                if !entry.note.isEmpty {
                    Text("— \(entry.note)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(ReportWeek.displayHours(entry.seconds / 3600, format: timeFormat))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                Button {
                    confirmDelete = false
                    draftMinutes = max(1, Int((entry.seconds / 60).rounded()))
                    draftNote = entry.note
                    editing.toggle()
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help("Edit entry")
                Button {
                    editing = false
                    confirmDelete.toggle()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete entry")
            }
            if editing {
                HStack(spacing: 8) {
                    Stepper("Duration: \(draftMinutes)m", value: $draftMinutes, in: 1...720)
                        .monospacedDigit()
                    TextField("Note", text: $draftNote)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        do {
                            try context.save()
                            entry.end = entry.start.addingTimeInterval(Double(draftMinutes) * 60)
                            entry.note = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
                            do { try context.save() } catch {
                                context.rollback()
                                throw error
                            }
                            editing = false
                        } catch {
                            onError(error.localizedDescription)
                        }
                    }
                    Button("Cancel") { editing = false }
                }
                .font(.caption)
                .padding(.leading, 82)
            }
            if confirmDelete {
                HStack(spacing: 8) {
                    Text("Delete this time entry?")
                        .foregroundStyle(.secondary)
                    Button("Cancel") { confirmDelete = false }
                    Button("Delete", role: .destructive) {
                        do {
                            try context.save()
                            context.delete(entry)
                            do { try context.save() } catch {
                                context.rollback()
                                throw error
                            }
                            confirmDelete = false
                        } catch {
                            onError(error.localizedDescription)
                        }
                    }
                }
                .font(.caption)
                .padding(.leading, 82)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct ReportCharts: View {
    let rows: [ReportWeek.Row]
    let timeFormat: ReportTimeFormat
    let height: CGFloat

    var body: some View {
        let dailyHours = ReportWeek.dailyHours(rows)
        let maxProjectHours = rows.map(\.totalHours).max() ?? 0
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Hours by day").font(.headline)
                Chart(ReportWeek.days.indices, id: \.self) { day in
                    BarMark(
                        x: .value("Day", ReportWeek.days[day]),
                        y: .value("Hours", dailyHours[day])
                    )
                    .foregroundStyle(Brand.threadBlue)
                }
                .chartXScale(domain: ReportWeek.days)
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisTick()
                        if let h = value.as(Double.self) {
                            AxisValueLabel(String(format: "%.1fh", h))
                        }
                    }
                }
                .frame(height: height)
                .accessibilityLabel("Hours by day")
            }
            .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                Text("Hours by project").font(.headline)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows, id: \.id) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.name).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(ReportWeek.displayHours(row.totalHours, format: timeFormat)).monospacedDigit()
                                }
                                .font(.caption)
                                if maxProjectHours > 0 {
                                    ProgressView(value: row.totalHours, total: maxProjectHours)
                                        .progressViewStyle(.linear)
                                        .tint(Brand.threadBlue)
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(row.name), \(ReportWeek.displayHours(row.totalHours, format: timeFormat))")
                        }
                    }
                }
                .frame(height: height)
            }
            .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 552)
    }
}

enum ReportPDFError: LocalizedError {
    case renderFailed

    var errorDescription: String? { "Could not generate the PDF timesheet." }
}

@MainActor
enum ReportPDF {
    /// Standard ISO A4 Portrait in PostScript points (210 mm × 297 mm).
    static let a4Size = CGSize(width: 595.28, height: 841.89)

    fileprivate struct NoteLine: Identifiable {
        let id = UUID()
        let projectID: ReportWeek.RowID
        let projectName: String
        let showProjectHeading: Bool
        let hasLink: Bool
        let day: String
        let text: String
    }

    fileprivate struct PageSpec {
        let isFirstPage: Bool
        let tableRows: [ReportWeek.Row]
        let showTotals: Bool
        let notesTitle: String?
        let noteLines: [NoteLine]
    }

    static func data(
        weekNumber: Int,
        weekYear: Int,
        weekTitle: String,
        rows: [ReportWeek.Row],
        excludedBreakHours: [Double],
        timeFormat: ReportTimeFormat = .hoursMinutes,
        userName: String = "",
        userEmail: String = "",
        noteDay: @escaping (Date) -> String
    ) throws -> Data {
        let projectLinks: [ReportWeek.RowID: URL] = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            guard let url = SalesforceLink.destinations(project: row.project, items: row.items).first?.url else {
                return nil
            }
            return (row.id, url)
        })

        var allNotes: [NoteLine] = []
        for row in rows where !row.notes.isEmpty {
            let sorted = row.notes.sorted { $0.date < $1.date }
            for (idx, note) in sorted.enumerated() {
                allNotes.append(NoteLine(
                    projectID: row.id,
                    projectName: row.name,
                    showProjectHeading: idx == 0,
                    hasLink: projectLinks[row.id] != nil,
                    day: noteDay(note.date),
                    text: "\(note.item): \(note.text)"
                ))
            }
        }

        let pages = paginate(rows: rows, notes: allNotes)
        let dailyTotals = ReportWeek.dailyHours(rows)
        let totalHours = rows.reduce(0) { $0 + $1.totalHours }

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            throw ReportPDFError.renderFailed
        }
        var mediaBox = CGRect(origin: .zero, size: a4Size)
        guard let pdf = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ReportPDFError.renderFailed
        }

        var pageLinks: [[(url: URL, bounds: CGRect)]] = []
        for (index, spec) in pages.enumerated() {
            var links: [(url: URL, bounds: CGRect)] = []
            let pageView = ReportPDFPageView(
                weekNumber: weekNumber,
                weekYear: weekYear,
                weekTitle: weekTitle,
                allRows: rows,
                dailyTotals: dailyTotals,
                totalHours: totalHours,
                excludedBreakHours: excludedBreakHours,
                projectLinks: projectLinks,
                timeFormat: timeFormat,
                userName: userName,
                userEmail: userEmail,
                spec: spec,
                pageNumber: index + 1,
                totalPages: pages.count,
                recordLink: { url, bounds in links.append((url, bounds)) }
            )
            .environment(\.colorScheme, .light)

            let renderer = ImageRenderer(content: pageView)
            pdf.beginPDFPage(nil)
            renderer.render { _, draw in
                draw(pdf)
            }
            pdf.endPDFPage()
            pageLinks.append(links)
        }
        pdf.closePDF()

        guard pdfData.length > 0 else { throw ReportPDFError.renderFailed }

        guard let doc = PDFDocument(data: pdfData as Data) else {
            throw ReportPDFError.renderFailed
        }
        for (index, links) in pageLinks.enumerated() {
            guard let page = doc.page(at: index) else { throw ReportPDFError.renderFailed }
            for region in links where !region.bounds.isEmpty {
                // SwiftUI uses a top-left origin; PDF annotations use a bottom-left origin.
                let bounds = CGRect(
                    x: region.bounds.minX,
                    y: a4Size.height - region.bounds.maxY,
                    width: region.bounds.width,
                    height: region.bounds.height
                )
                let link = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
                link.action = PDFActionURL(url: region.url)
                page.addAnnotation(link)
            }
        }
        guard let annotated = doc.dataRepresentation() else { throw ReportPDFError.renderFailed }
        return annotated
    }

    private static func paginate(rows: [ReportWeek.Row], notes: [NoteLine]) -> [PageSpec] {
        var specs: [PageSpec] = []
        let firstPageMaxRows = 12
        let continuationMaxRows = 22
        let notesPerDedicatedPage = 24

        if rows.count <= firstPageMaxRows {
            let maxInlineNotes = max(0, 12 - rows.count)
            let inlineCount = min(notes.count, maxInlineNotes)
            let inlineNotes = Array(notes.prefix(inlineCount))
            specs.append(PageSpec(
                isFirstPage: true,
                tableRows: rows,
                showTotals: true,
                notesTitle: inlineNotes.isEmpty ? nil : "Notes by project",
                noteLines: inlineNotes
            ))
            var remainingNotes = Array(notes.dropFirst(inlineCount))
            var continued = !inlineNotes.isEmpty
            while !remainingNotes.isEmpty {
                var chunk = Array(remainingNotes.prefix(notesPerDedicatedPage))
                if let first = chunk.first, !first.showProjectHeading {
                    chunk[0] = NoteLine(
                        projectID: first.projectID,
                        projectName: first.projectName,
                        showProjectHeading: true,
                        hasLink: first.hasLink,
                        day: first.day,
                        text: first.text
                    )
                }
                specs.append(PageSpec(
                    isFirstPage: false,
                    tableRows: [],
                    showTotals: false,
                    notesTitle: continued ? "Notes by project (continued)" : "Notes by project",
                    noteLines: chunk
                ))
                remainingNotes.removeFirst(chunk.count)
                continued = true
            }
        } else {
            specs.append(PageSpec(
                isFirstPage: true,
                tableRows: Array(rows.prefix(firstPageMaxRows)),
                showTotals: false,
                notesTitle: nil,
                noteLines: []
            ))
            var remainingRows = Array(rows.dropFirst(firstPageMaxRows))
            while !remainingRows.isEmpty {
                let chunk = Array(remainingRows.prefix(continuationMaxRows))
                remainingRows.removeFirst(chunk.count)
                specs.append(PageSpec(
                    isFirstPage: false,
                    tableRows: chunk,
                    showTotals: remainingRows.isEmpty,
                    notesTitle: nil,
                    noteLines: []
                ))
            }
            var remainingNotes = notes
            var continued = false
            while !remainingNotes.isEmpty {
                var chunk = Array(remainingNotes.prefix(notesPerDedicatedPage))
                if let first = chunk.first, !first.showProjectHeading {
                    chunk[0] = NoteLine(
                        projectID: first.projectID,
                        projectName: first.projectName,
                        showProjectHeading: true,
                        hasLink: first.hasLink,
                        day: first.day,
                        text: first.text
                    )
                }
                specs.append(PageSpec(
                    isFirstPage: false,
                    tableRows: [],
                    showTotals: false,
                    notesTitle: continued ? "Notes by project (continued)" : "Notes by project",
                    noteLines: chunk
                ))
                remainingNotes.removeFirst(chunk.count)
                continued = true
            }
        }
        return specs
    }
}

private struct ReportPDFPageView: View {
    let weekNumber: Int
    let weekYear: Int
    let weekTitle: String
    let allRows: [ReportWeek.Row]
    let dailyTotals: [Double]
    let totalHours: Double
    let excludedBreakHours: [Double]
    let projectLinks: [ReportWeek.RowID: URL]
    let timeFormat: ReportTimeFormat
    let userName: String
    let userEmail: String
    let spec: ReportPDF.PageSpec
    let pageNumber: Int
    let totalPages: Int
    let recordLink: (URL, CGRect) -> Void

    private var totalExcludedBreaks: Double { excludedBreakHours.reduce(0, +) }
    private var weekBadge: String { String(format: "Week %02d (%04d) · %@", weekNumber, weekYear, weekTitle) }
    private var identity: String {
        [userName, userEmail]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func cellText(_ hours: Double) -> String {
        ReportWeek.displayHours(hours, format: timeFormat)
    }

    var body: some View {
        let ink = Color(red: 0.06, green: 0.09, blue: 0.16)
        let muted = Color(red: 0.39, green: 0.45, blue: 0.55)
        let rule = Color(red: 0.88, green: 0.91, blue: 0.94)
        let surface = Color(red: 0.97, green: 0.98, blue: 0.99)
        let linkBlue = Color(red: 0.11, green: 0.42, blue: 0.86)

        VStack(alignment: .leading, spacing: 14) {
            if spec.isFirstPage {
                HStack(spacing: 10) {
                    ThreadlineLogoView(size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Threadline Weekly Timesheet")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(ink)
                        Text(weekBadge)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(muted)
                        if !identity.isEmpty {
                            Text(identity)
                                .font(.system(size: 9.5))
                                .foregroundStyle(muted)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ReportWeek.displayHours(totalHours, format: .hoursMinutes))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(ink)
                        Text(String(format: "%.3fh total", totalHours))
                            .font(.system(size: 10))
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(surface)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(rule, lineWidth: 1))
                }

                if !allRows.isEmpty {
                    let maxDay = max(dailyTotals.max() ?? 0, 0.001)
                    let maxProj = max(allRows.map(\.totalHours).max() ?? 0, 0.001)
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Daily hours")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ink)
                            HStack(alignment: .bottom, spacing: 7) {
                                ForEach(ReportWeek.days.indices, id: \.self) { day in
                                    VStack(spacing: 3) {
                                        Text(dailyTotals[day] > 0 ? cellText(dailyTotals[day]) : "")
                                            .font(.system(size: 7.5))
                                            .foregroundStyle(muted)
                                            .lineLimit(1)
                                        RoundedRectangle(cornerRadius: 2.5)
                                            .fill(Brand.threadBlue)
                                            .frame(width: 22, height: max(2, CGFloat(dailyTotals[day] / maxDay) * 52))
                                        Text(ReportWeek.days[day])
                                            .font(.system(size: 8.5, weight: .medium))
                                            .foregroundStyle(muted)
                                    }
                                }
                            }
                            .frame(height: 80, alignment: .bottom)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(surface)
                        .clipShape(RoundedRectangle(cornerRadius: 7))

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Project breakdown")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ink)
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(allRows.prefix(5), id: \.id) { row in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            Text(row.name)
                                                .foregroundStyle(projectLinks[row.id] != nil ? linkBlue : ink)
                                                .lineLimit(1)
                                                .reportPDFLink(projectLinks[row.id], record: recordLink)
                                            Spacer(minLength: 4)
                                            Text(String(format: "%.2fh", row.totalHours))
                                                .monospacedDigit()
                                                .foregroundStyle(muted)
                                        }
                                        .font(.system(size: 9))
                                        GeometryReader { barGeo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(rule).frame(height: 4)
                                                Capsule().fill(Brand.threadBlue)
                                                    .frame(width: barGeo.size.width * CGFloat(row.totalHours / maxProj), height: 4)
                                            }
                                        }
                                        .frame(height: 4)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(surface)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            } else {
                HStack {
                    Text("Threadline Weekly Timesheet")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ink)
                    Spacer()
                    Text(weekBadge)
                        .font(.system(size: 10))
                        .foregroundStyle(muted)
                }
                Rectangle().fill(rule).frame(height: 1)
            }

            if !spec.tableRows.isEmpty || (spec.isFirstPage && allRows.isEmpty) {
                Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("Salesforce project").gridColumnAlignment(.leading)
                        ForEach(ReportWeek.days, id: \.self) { Text($0) }
                        Text("Total")
                        if timeFormat == .hoursMinutes {
                            Text("Dec")
                        }
                    }
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(muted)
                    Rectangle().fill(rule).frame(height: 1)
                    ForEach(spec.tableRows, id: \.id) { row in
                        let hasSF = projectLinks[row.id] != nil
                        GridRow {
                            HStack(spacing: 3) {
                                Text(row.name)
                                    .foregroundStyle(hasSF ? linkBlue : ink)
                                    .lineLimit(1)
                                if hasSF {
                                    Text("↗")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundStyle(linkBlue)
                                }
                            }
                            .reportPDFLink(projectLinks[row.id], record: recordLink)
                            .gridColumnAlignment(.leading)
                            ForEach(ReportWeek.days.indices, id: \.self) { Text(cellText(row.hours[$0])) }
                            Text(cellText(row.totalHours)).fontWeight(.semibold)
                            if timeFormat == .hoursMinutes {
                                Text(String(format: "%.2fh", row.totalHours)).foregroundStyle(muted)
                            }
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(ink)
                    }
                    if spec.showTotals && !allRows.isEmpty {
                        Rectangle().fill(rule).frame(height: 1)
                        GridRow {
                            Text("Total").fontWeight(.bold).gridColumnAlignment(.leading)
                            ForEach(ReportWeek.days.indices, id: \.self) { day in
                                Text(cellText(dailyTotals[day])).fontWeight(.bold)
                            }
                            Text(cellText(totalHours)).fontWeight(.bold)
                            if timeFormat == .hoursMinutes {
                                Text(String(format: "%.2fh", totalHours)).fontWeight(.semibold).foregroundStyle(muted)
                            }
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(ink)
                    }
                    if spec.showTotals && totalExcludedBreaks > 0 {
                        Rectangle().fill(rule).frame(height: 1)
                        GridRow {
                            Text("Breaks (excluded)").gridColumnAlignment(.leading)
                            ForEach(ReportWeek.days.indices, id: \.self) { day in
                                Text(cellText(excludedBreakHours[day]))
                            }
                            Text(cellText(totalExcludedBreaks)).fontWeight(.semibold)
                            if timeFormat == .hoursMinutes {
                                Text(String(format: "%.2fh", totalExcludedBreaks))
                            }
                        }
                        .font(.system(size: 9))
                        .foregroundStyle(muted)
                    }
                }
                .monospacedDigit()

                if spec.isFirstPage && allRows.isEmpty && totalExcludedBreaks == 0 {
                    Text("No time logged this week.")
                        .font(.system(size: 11))
                        .foregroundStyle(muted)
                }
            }

            if let notesTitle = spec.notesTitle, !spec.noteLines.isEmpty {
                if !spec.tableRows.isEmpty {
                    Rectangle().fill(rule).frame(height: 1)
                }
                Text(notesTitle)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(ink)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(spec.noteLines) { line in
                        if line.showProjectHeading {
                            HStack(spacing: 3) {
                                Text(line.projectName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(line.hasLink ? linkBlue : ink)
                                if line.hasLink {
                                    Text("↗")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(linkBlue)
                                }
                            }
                            .reportPDFLink(projectLinks[line.projectID], record: recordLink)
                            .padding(.top, 3)
                        }
                        HStack(alignment: .top, spacing: 6) {
                            Text(line.day)
                                .foregroundStyle(muted)
                                .frame(width: 26, alignment: .leading)
                            Text(line.text)
                                .foregroundStyle(ink)
                                .lineLimit(2)
                        }
                        .font(.system(size: 9.5))
                    }
                }
            }

            Spacer(minLength: 0)
            Rectangle().fill(rule).frame(height: 1)
            HStack {
                Text("Generated by Threadline · \(Brand.repositoryLabel)")
                Spacer()
                Text("Page \(pageNumber) of \(totalPages)")
                    .monospacedDigit()
            }
            .font(.system(size: 8.5))
            .foregroundStyle(muted)
        }
        .padding(28)
        .frame(width: ReportPDF.a4Size.width, height: ReportPDF.a4Size.height, alignment: .topLeading)
        .background(Color.white)
        .coordinateSpace(name: "reportPDFPage")
    }
}

private extension View {
    func reportPDFLink(_ url: URL?, record: @escaping (URL, CGRect) -> Void) -> some View {
        background {
            if let url {
                GeometryReader { geometry in
                    Canvas { _, _ in
                        record(url, geometry.frame(in: .named("reportPDFPage")))
                    }
                }
            }
        }
    }
}

enum ReportCSV {
    struct Row {
        let name: String
        let hours: [Double]
        let notes: String
    }

    static func timesheet(_ rows: [Row]) -> String {
        precondition(rows.allSatisfy { $0.hours.count == ReportWeek.days.count })
        let header = ["Project", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Total", "Notes"]
        func number(_ value: Double) -> String {
            String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        let data = rows.map { row in
            [CSV.spreadsheetText(row.name)] + row.hours.map(number)
                + [number(row.hours.reduce(0, +)), CSV.spreadsheetText(row.notes)]
        }
        let dailyTotals = ReportWeek.days.indices.map { day in rows.reduce(0) { $0 + $1.hours[day] } }
        let total = ["Total"] + dailyTotals.map(number) + [number(dailyTotals.reduce(0, +)), ""]
        return CSV.encode([header] + data + [total])
    }
}
