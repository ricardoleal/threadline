import Foundation
import SwiftData

/// Seeds default quick items on first launch, and only inserts sample Jira/Salesforce
/// demo data when launched from Xcode or with `--demo-data` / `THREADLINE_DEMO_DATA=1`.
enum SeedData {
    static func shouldInsertDemoData(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        arguments.contains("--demo-data")
            || environment["THREADLINE_DEMO_DATA"] == "1"
            || arguments.contains("-NSDocumentRevisionsDebugMode")
            || environment["__XCODE_BUILT_PRODUCTS_DIR_PATHS"] != nil
            || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    @MainActor
    static func insertIfEmpty(_ ctx: ModelContext, allowDemo: Bool = shouldInsertDemoData()) {
        let count = (try? ctx.fetchCount(FetchDescriptor<WorkItem>())) ?? 0
        guard count == 0 else { return }

        guard allowDemo else {
            for (i, title) in ["Team meetings", "1:1s", "Planning", "Admin"].enumerated() {
                ctx.insert(WorkItem(title: title, isQuick: true, quickOrder: i))
            }
            try? ctx.save()
            return
        }

        let acme = Project(key: "a0X5g00000R1AAA", name: "SF-Acme Migration")
        let billing = Project(key: "a0X5g00000B7CAA", name: "SF-Billing Revamp")
        let unnamed = Project(key: "a0X8d00000K2QAA") // shows its ID until you rename it
        [acme, billing, unnamed].forEach(ctx.insert)

        let issues: [(String, String, Project)] = [
            ("ABC-482", "Fix flow timeout on lead assignment", acme),
            ("ABC-479", "Review Opportunity field mapping", acme),
            ("ABC-471", "Invoice sync failing nightly", billing),
            ("ABC-466", "Permission set cleanup", unnamed),
        ]
        for (key, title, project) in issues {
            let item = WorkItem(jiraKey: key, title: title)
            ctx.insert(item)
            item.project = project
        }

        let quick: [(String, Project?)] = [
            ("Team meetings", acme), ("1:1s", nil), ("Planning", billing), ("Admin", nil),
        ]
        for (i, (title, project)) in quick.enumerated() {
            let item = WorkItem(title: title, isQuick: true, quickOrder: i)
            ctx.insert(item)
            item.project = project
        }
        try? ctx.save()
    }
}
