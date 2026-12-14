import Foundation
import SwiftData

/// A Salesforce project. `key` is the record ID read from the link in Jira.
/// `name` stays empty until you rename it in Settings > Projects.
@Model
final class Project {
    @Attribute(.unique) var key: String
    var name: String
    var link: String?
    @Relationship(deleteRule: .nullify, inverse: \WorkItem.project)
    var items: [WorkItem] = []

    init(key: String, name: String = "", link: String? = nil) {
        self.key = key
        self.name = name
        self.link = link
    }

    var displayName: String { name.isEmpty ? shortKey : name }
    var shortKey: String { key.count > 10 ? "\(key.prefix(5))…\(key.suffix(3))" : key }

    @MainActor
    func deleteIfUnused(in context: ModelContext) throws {
        guard items.isEmpty else { throw ProjectDeletionError.hasLinkedItems }
        try context.save()
        guard items.isEmpty else { throw ProjectDeletionError.hasLinkedItems }
        context.delete(self)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

enum ProjectDeletionError: LocalizedError {
    case hasLinkedItems

    var errorDescription: String? {
        "Reassign all linked items before deleting this project. Reassigning changes the project shown for their past time."
    }
}

/// Something you can track time on: a Jira issue, a local item, or a quick item (meetings, admin...).
@Model
final class WorkItem {
    var jiraKey: String?
    var title: String
    var isQuick: Bool
    var quickOrder: Int
    var project: Project?
    /// Seconds left in the pomodoro when the item was paused.
    var pausedRemaining: Double?
    var pausedOvertime: Double?
    var pausedElapsed: Double?
    var pausedAt: Date?
    var resumeNote: String
    var jiraResolved: Bool = false
    var jiraStatus: String = ""
    var salesforceLink: String?
    @Relationship(deleteRule: .cascade, inverse: \TimeEntry.item)
    var entries: [TimeEntry] = []

    init(jiraKey: String? = nil, title: String, isQuick: Bool = false, quickOrder: Int = 0) {
        self.jiraKey = jiraKey
        self.title = title
        self.isQuick = isQuick
        self.quickOrder = quickOrder
        self.resumeNote = ""
    }

    var label: String { jiraKey.map { "\($0) \(title)" } ?? title }
}

/// A comment-only timer for work with no Jira issue and no project. The comment
/// becomes the item title so it shows in the menu bar and in reports.
enum QuickTimer {
    /// Trims surrounding whitespace; an empty result means nothing to start.
    static func comment(from text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds the local item for a comment, creating one when needed. Reusing the
    /// same item keeps repeated comments together instead of piling up copies.
    @MainActor
    static func item(for text: String, in context: ModelContext) throws -> WorkItem? {
        let title = comment(from: text)
        guard !title.isEmpty else { return nil }
        let candidates = try context.fetch(FetchDescriptor<WorkItem>())
        if let existing = candidates.first(where: {
            $0.jiraKey == nil && !$0.isQuick && $0.project == nil
                && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame
        }) {
            return existing
        }
        try context.save()
        let item = WorkItem(title: title)
        context.insert(item)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return item
    }
}

/// One block of tracked time (focus or break). Stored locally; Reports sums these up.
@Model
final class TimeEntry {
    var start: Date
    var end: Date
    var note: String
    var isBreak: Bool = false
    var item: WorkItem?

    init(start: Date, end: Date, note: String, isBreak: Bool = false) {
        self.start = start
        self.end = end
        self.note = note
        self.isBreak = isBreak
    }

    var seconds: TimeInterval { end.timeIntervalSince(start) }
}

enum SalesforceLink {
    struct Destination: Identifiable {
        let url: URL
        let label: String
        var id: String { url.absoluteString }
    }

    static func url(from link: String) -> URL? {
        guard let components = URLComponents(string: link),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              host == "salesforce.com" || host.hasSuffix(".salesforce.com")
                  || host == "force.com" || host.hasSuffix(".force.com")
        else { return nil }
        return components.url
    }

    static func destinations(project: Project?, items: [WorkItem]) -> [Destination] {
        var seen = Set<String>()
        var result: [Destination] = []
        func append(_ link: String?, label: String) {
            guard let link, let url = url(from: link),
                  seen.insert(url.absoluteString).inserted else { return }
            result.append(Destination(url: url, label: label))
        }
        append(project?.link, label: "Project")
        let combined = items + (project?.items ?? [])
        var seenItems = Set<PersistentIdentifier>()
        let uniqueItems = combined.filter { seenItems.insert($0.persistentModelID).inserted }
        for item in uniqueItems.sorted(by: { $0.label < $1.label }) {
            append(item.salesforceLink, label: item.jiraKey ?? item.title)
        }
        return result
    }

    static func projectKey(from link: String) -> String? {
        guard let validURL = url(from: link),
              let url = URLComponents(url: validURL, resolvingAgainstBaseURL: false) else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 4, parts[0] == "lightning", parts[1] == "r",
              parts[2] == "pse__Proj__c" else { return nil }
        let key = String(parts[3])
        guard (key.count == 15 || key.count == 18),
              key.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return key
    }
}
