import Foundation
import SwiftData

@main
struct QuickTimerTests {
    @MainActor
    static func main() throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self, configurations: configuration)
        let context = container.mainContext

        // Blank input starts nothing and creates nothing.
        precondition(QuickTimer.comment(from: "  \n ") == "")
        let blankItem = try QuickTimer.item(for: "  \n ", in: context)
        let blankCount = try context.fetchCount(FetchDescriptor<WorkItem>())
        precondition(blankItem == nil)
        precondition(blankCount == 0)
        print("ok: blank comments are ignored")

        // The comment becomes a local item with no project and no Jira key.
        let first = try QuickTimer.item(for: "  Email triage \n", in: context)
        let firstCount = try context.fetchCount(FetchDescriptor<WorkItem>())
        precondition(first?.title == "Email triage")
        precondition(first?.project == nil && first?.jiraKey == nil && first?.isQuick == false)
        precondition(firstCount == 1)
        print("ok: a comment starts a local item with no project")

        // Repeating the comment, in any casing, reuses the same item.
        let again = try QuickTimer.item(for: "email TRIAGE", in: context)
        let againCount = try context.fetchCount(FetchDescriptor<WorkItem>())
        precondition(again?.persistentModelID == first?.persistentModelID)
        precondition(againCount == 1)
        print("ok: repeating a comment reuses the item")

        // Items that already belong to a project, a Jira issue, or a shortcut
        // keep their identity; the quick timer gets its own project-less item.
        let project = Project(key: "a0X5g00000R1AAA", name: "SF-Acme Migration")
        context.insert(project)
        let assigned = WorkItem(title: "standup")
        context.insert(assigned)
        assigned.project = project
        let jira = WorkItem(jiraKey: "ABC-482", title: "Review")
        context.insert(jira)
        let shortcut = WorkItem(title: "Admin", isQuick: true, quickOrder: 0)
        context.insert(shortcut)
        try context.save()

        let quickStandup = try QuickTimer.item(for: "standup", in: context)
        precondition(quickStandup?.persistentModelID != assigned.persistentModelID)
        precondition(quickStandup?.project == nil)
        let quickReview = try QuickTimer.item(for: "Review", in: context)
        precondition(quickReview?.persistentModelID != jira.persistentModelID)
        let quickAdmin = try QuickTimer.item(for: "admin", in: context)
        precondition(quickAdmin?.persistentModelID != shortcut.persistentModelID)
        print("ok: project, Jira, and quick-start items keep their identity")

        // Starting the timer puts the comment in the menu bar; stopping records
        // the time on the item, so it shows up in reports with no project.
        var clock = Date()
        let engine = TimerEngine(context: context, now: { clock })
        guard let item = try QuickTimer.item(for: "Deploy hotfix", in: context) else {
            preconditionFailure("Expected a quick timer item")
        }
        engine.start(item, fresh: true)
        precondition(engine.current?.persistentModelID == item.persistentModelID)
        precondition(engine.menuBarTitle?.contains("Deploy hotfix") == true)
        clock = clock.addingTimeInterval(90)
        engine.stop()
        precondition(engine.current == nil)
        precondition(item.entries.count == 1)
        precondition(item.entries[0].note.isEmpty)
        print("ok: the comment shows in the menu bar and the time is recorded")

        print("QuickTimerTests passed")
    }
}
