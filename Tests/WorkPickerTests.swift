import AppKit
import Foundation
import PDFKit
import SwiftData

@main
struct WorkPickerTests {
    @MainActor
    static func main() async throws {
        let fixtureServer = try JiraClient.serverURL("https://jira.orbit-lab.example")
        let normalizedFixtureKey = try JiraClient.issueKey("nebula-8462", server: fixtureServer)
        let parsedFixtureKey = try JiraClient.issueKey("https://jira.orbit-lab.example/browse/NEBULA-8462", server: fixtureServer)
        precondition(normalizedFixtureKey == "NEBULA-8462" && parsedFixtureKey == normalizedFixtureKey)
        do {
            _ = try JiraClient.issueKey("https://untrusted.example/browse/NEBULA-8462", server: fixtureServer)
            preconditionFailure("Accepted an issue link from another server")
        } catch JiraError.invalidKey {}
        do {
            _ = try JiraClient.serverURL("http://jira.orbit-lab.example")
            preconditionFailure("Accepted an insecure server")
        } catch JiraError.invalidServer {}
        do {
            _ = try JiraClient.serverURL(JiraClient.defaultServer)
            preconditionFailure("Accepted an unconfigured Jira server")
        } catch JiraError.invalidServer {}
        // Nothing deployment-specific may ship as default: server, field, and
        // query are per-user settings.
        precondition(JiraClient.defaultServer.isEmpty,
                     "Jira server must not ship with a default value")
        precondition(JiraClient.defaultSalesforceField.isEmpty,
                     "Salesforce field must not ship with a default value")
        do {
            _ = try JiraClient.issueFieldsQuery(salesforceField: JiraClient.defaultSalesforceField)
            preconditionFailure("Accepted an unconfigured Salesforce field")
        } catch JiraError.invalidSalesforceField {}
        let fieldQuery = try JiraClient.issueFieldsQuery(salesforceField: " customfield_67382 ")
        precondition(fieldQuery.name == "fields" && fieldQuery.value == "summary,status,resolution,customfield_67382")
        for invalidField in ["", "67382", "customfield_", "customfield_8,summary"] {
            do {
                _ = try JiraClient.issueFieldsQuery(salesforceField: invalidField)
                preconditionFailure("Accepted an invalid Jira custom field")
            } catch JiraError.invalidSalesforceField {}
        }

        let fixtureProjectID = "a0B7x000009QrStEAK"
        let fixtureProjectURL = "https://orbit-fixture.lightning.force.com/lightning/r/pse__Proj__c/\(fixtureProjectID)/view"
        let fixtureMilestoneURL = "https://orbit-fixture.lightning.force.com/lightning/r/pse__Milestone__c/a0C7x000009UvWxEAK/view"
        let fixtureListURL = "https://orbit-fixture.lightning.force.com/lightning/o/pse__Proj__c/list?filterName=Recent"
        let csv = CSV.encode([["Project", "Notes"], ["A, \"B\"", "line one\nline two"]])
        precondition(csv == "\"Project\",\"Notes\"\r\n\"A, \"\"B\"\"\",\"line one\nline two\"\r\n")
        precondition(CSV.spreadsheetText("  =1+1") == "'  =1+1")
        precondition(CSV.spreadsheetText("Normal") == "Normal")
        let timesheet = ReportCSV.timesheet([
            .init(name: "Cobalt Observatory", hours: [1.5, 0, 0.25, 0, 0, 0.5, 0], notes: "Sat Calibrate"),
            .init(name: "Juniper Relay", hours: [0.5, 2, 0, 0, 0, 0, 5.0 / 3600], notes: "Sun Verify")
        ])
        precondition(timesheet == """
        "Project","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday","Total","Notes"\r
        "Cobalt Observatory","1.500","0.000","0.250","0.000","0.000","0.500","0.000","2.250","Sat Calibrate"\r
        "Juniper Relay","0.500","2.000","0.000","0.000","0.000","0.000","0.001","2.501","Sun Verify"\r
        "Total","2.000","2.000","0.250","0.000","0.000","0.500","0.001","4.751",""\r

        """)
        precondition(ReportWeek.displayHours(5.0 / 3600) != ReportWeek.displayHours(0))
        precondition(SalesforceLink.projectKey(from: fixtureProjectURL) == fixtureProjectID)
        precondition(SalesforceLink.projectKey(from: fixtureMilestoneURL) == nil)
        precondition(SalesforceLink.projectKey(from: fixtureListURL) == nil)
        precondition(SalesforceLink.projectKey(from: "https://untrusted.example/lightning/r/pse__Proj__c/\(fixtureProjectID)/view") == nil)

        let mappingRecords: [ProjectMapping.Record] = [
            .init(key: "fixture-kestrel", name: "Kestrel, \"West\"\r\nResearch"),
            .init(key: " =key", name: "+project"),
            .init(key: "id-2", name: "'=literal"),
            .init(key: "id-3", name: ""),
            .init(key: fixtureProjectID, name: "Cobalt Observatory", link: fixtureProjectURL)
        ]
        let mappingCSV = try ProjectMapping.export(mappingRecords)
        let mappingFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("Threadline-project-mapping-\(UUID().uuidString).csv")
        try mappingCSV.write(to: mappingFile, atomically: true, encoding: .utf8)
        let parsedMapping = try ProjectMapping.parse(Data(contentsOf: mappingFile))
        try FileManager.default.removeItem(at: mappingFile)
        precondition(parsedMapping == mappingRecords)
        let mappingCells = try CSV.decode(mappingCSV)
        precondition(mappingCells[2] == ["' =key", "'+project", "key;name", ""])
        let plainCSV = "Project key,Project name\none,Plain\n"
        let plainMapping = try ProjectMapping.parse(Data(plainCSV.utf8))
        precondition(plainMapping == [.init(key: "one", name: "Plain")])
        let bomMapping = try ProjectMapping.parse(Data(("\u{FEFF}" + plainCSV).utf8))
        precondition(bomMapping == plainMapping)
        let legacyCSV = "Project key,Project name,Escaped fields\n'=key,'+name,key;name\n"
        let legacyMapping = try ProjectMapping.parse(Data(legacyCSV.utf8))
        precondition(legacyMapping == [.init(key: "=key", name: "+name")])
        let simpleLinkCSV = "Project key,Project name,Salesforce link\n\(fixtureProjectID),Cobalt Observatory,\(fixtureProjectURL)\n"
        let simpleLinkMapping = try ProjectMapping.parse(Data(simpleLinkCSV.utf8))
        precondition(simpleLinkMapping == [.init(key: fixtureProjectID, name: "Cobalt Observatory", link: fixtureProjectURL)])
        for invalid in [
            "Project key,Project name\none,First\none,Second\n",
            "Project key,Project name\none,\"unterminated",
            "Project key,Project name,Escaped fields\none,Name,name\n",
            "Project key,Project name\n ,Name\n",
            "Project key,Project name,Salesforce link\nwrong,Name,\(fixtureProjectURL)\n",
            "Project key,Project name,Salesforce link\n\(fixtureProjectID),Name,https://untrusted.example/\n"
        ] {
            do {
                _ = try ProjectMapping.parse(Data(invalid.utf8))
                preconditionFailure("Accepted an invalid project mapping")
            } catch is ProjectMappingError {}
        }

        let mappingConfiguration = ModelConfiguration(isStoredInMemoryOnly: true)
        let mappingContainer = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self, configurations: mappingConfiguration)
        let mappingContext = mappingContainer.mainContext
        let existingProject = Project(key: "existing", name: "Original", link: fixtureProjectURL)
        let unnamedProject = Project(key: "unnamed")
        let linkedItem = WorkItem(title: "Linked")
        linkedItem.project = existingProject
        let linkedEntry = TimeEntry(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60), note: "Preserved")
        linkedEntry.item = linkedItem
        mappingContext.insert(linkedItem)
        mappingContext.insert(linkedEntry)
        mappingContext.insert(unnamedProject)
        try mappingContext.save()
        let toImport: [ProjectMapping.Record] = [
            .init(key: "existing", name: "Different"),
            .init(key: "unnamed", name: "Named"),
            .init(key: "new", name: "Created")
        ]
        let importCSV = try ProjectMapping.export(toImport)
        let importResult = try ProjectMapping.importRecords(
            ProjectMapping.parse(Data(importCSV.utf8)), in: mappingContext
        )
        precondition(importResult.created == 1 && importResult.named == 1 && importResult.unchanged == 1)
        precondition(existingProject.name == "Original" && existingProject.link == fixtureProjectURL)
        precondition(unnamedProject.name == "Named")
        precondition(linkedEntry.item === linkedItem && linkedItem.project === existingProject)
        let repeatResult = try ProjectMapping.importRecords(toImport, in: mappingContext)
        precondition(repeatResult.created == 0 && repeatResult.named == 0 && repeatResult.unchanged == 3)
        let persisted = try ModelContext(mappingContainer).fetch(FetchDescriptor<Project>())
        precondition(persisted.count == 3 && persisted.contains { $0.key == "new" && $0.name == "Created" })

        let secondKey = "a0B7x000009QrSuEAK"
        let secondLink = "https://orbit-fixture.lightning.force.com/lightning/r/pse__Proj__c/\(secondKey)/view"
        let thirdKey = "a0B7x000009QrSvEAK"
        let thirdLink = "https://orbit-fixture.lightning.force.com/lightning/r/pse__Proj__c/\(thirdKey)/view"
        let conflictLink = "https://alternate-fixture.salesforce.com/lightning/r/pse__Proj__c/\(fixtureProjectID)/view"
        let projectWithLink = Project(key: fixtureProjectID, name: "Existing", link: fixtureProjectURL)
        let projectWithoutLink = Project(key: secondKey, name: "Already named")
        let sourceItem = WorkItem(jiraKey: "QUASAR-592", title: "Probe calibration")
        sourceItem.salesforceLink = secondLink
        sourceItem.project = projectWithoutLink
        mappingContext.insert(projectWithLink)
        mappingContext.insert(sourceItem)
        try mappingContext.save()
        precondition(ProjectMapping.Record(project: projectWithoutLink).link == secondLink)
        sourceItem.salesforceLink = fixtureMilestoneURL
        precondition(ProjectMapping.Record(project: projectWithoutLink).link == nil)
        let linkImport: [ProjectMapping.Record] = [
            .init(key: projectWithLink.key, name: "Other", link: conflictLink),
            .init(key: secondKey, name: "Other", link: secondLink),
            .init(key: thirdKey, name: "New", link: thirdLink)
        ]
        let linksCSV = try ProjectMapping.export(linkImport)
        let linkRecords = try ProjectMapping.parse(Data(linksCSV.utf8))
        let linkResult = try ProjectMapping.importRecords(linkRecords, in: mappingContext)
        precondition(linkResult.created == 1 && linkResult.linked == 1 && linkResult.unchanged == 1)
        precondition(projectWithLink.link == fixtureProjectURL && projectWithoutLink.link == secondLink)
        precondition(projectWithoutLink.name == "Already named")
        let savedProjects = try ModelContext(mappingContainer).fetch(FetchDescriptor<Project>())
        precondition(savedProjects.contains { $0.key == thirdKey && $0.link == thirdLink })
        let repeatLinks = try ProjectMapping.importRecords(linkRecords, in: mappingContext)
        precondition(repeatLinks.created == 0 && repeatLinks.linked == 0 && repeatLinks.unchanged == 3)
        do {
            _ = try ProjectMapping.export([.init(key: "wrong", name: "Name", link: fixtureProjectURL)])
            preconditionFailure("Exported a mismatched project link")
        } catch ProjectMappingError.invalidLink {}

        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self, configurations: configuration)
        let context = container.mainContext
        let fixtureSalesforceField = "customfield_67382"
        func issue(_ status: String, _ resolution: String, _ link: String) throws -> JiraIssue {
            let json = """
            {"key":"PULSAR-731","fields":{"summary":"Tune telemetry filters","status":{"name":"\(status)","statusCategory":{"key":"\(status)"}},"resolution":\(resolution),"\(fixtureSalesforceField)":"\(link)"}}
            """
            return try JiraClient.decodeIssue(Data(json.utf8), salesforceField: fixtureSalesforceField)
        }
        let customFieldJSON = """
        {"key":"PULSAR-731","fields":{"summary":"Inspect relay signals","status":{"name":"Open","statusCategory":{"key":"new"}},"resolution":null,"customfield_48216":"ignored","\(fixtureSalesforceField)":"\(secondLink)"}}
        """
        let customIssue = try JiraClient.decodeIssue(Data(customFieldJSON.utf8), salesforceField: fixtureSalesforceField)
        precondition(customIssue.fields.salesforceFieldPresent && customIssue.fields.salesforceLink == secondLink)
        let missingIssue = try JiraClient.decodeIssue(Data(customFieldJSON.utf8), salesforceField: "customfield_81537")
        precondition(!missingIssue.fields.salesforceFieldPresent)
        let nullFieldJSON = """
        {"key":"PULSAR-731","fields":{"summary":"Inspect relay signals","status":{"name":"Open","statusCategory":{"key":"new"}},"resolution":null,"\(fixtureSalesforceField)":null}}
        """
        let nullIssue = try JiraClient.decodeIssue(Data(nullFieldJSON.utf8), salesforceField: fixtureSalesforceField)
        precondition(nullIssue.fields.salesforceFieldPresent && nullIssue.fields.salesforceLink == nil)
        let item = try JiraCache.save(issue("indeterminate", "null", fixtureProjectURL), context: context)
        precondition(!item.jiraResolved && item.project?.key == fixtureProjectID)
        let updatedFieldItem = try JiraCache.save(customIssue, context: context)
        precondition(updatedFieldItem === item && item.salesforceLink == secondLink)
        precondition(item.project?.key == fixtureProjectID)
        _ = try JiraCache.save(missingIssue, context: context)
        precondition(item.salesforceLink == secondLink)
        _ = try JiraCache.save(nullIssue, context: context)
        precondition(item.salesforceLink == nil && item.project?.key == fixtureProjectID)
        let engine = TimerEngine(context: context)
        engine.start(item)
        engine.draftNote = "Check probe alignment"
        let local = WorkItem(title: "Offline orbit analysis")
        context.insert(local)
        engine.start(local)
        precondition(item.pausedAt != nil && item.resumeNote == "Check probe alignment")
        let saved = try JiraCache.save(issue("done", "null", fixtureMilestoneURL), context: context)
        precondition(saved === item && saved.jiraResolved && saved.salesforceLink == fixtureMilestoneURL)
        let itemCount = try context.fetchCount(FetchDescriptor<WorkItem>())
        precondition(itemCount == 2)
        _ = try JiraCache.save(issue("new", "{\"name\":\"Done\"}", fixtureListURL), context: context)
        precondition(item.jiraResolved)
        _ = try JiraCache.save(issue("Closed", "null", fixtureListURL), context: context)
        precondition(item.jiraResolved)
        _ = try JiraCache.save(issue("new", "null", fixtureListURL), context: context)
        precondition(!item.jiraResolved && item.project?.key == fixtureProjectID)
        let project = item.project!
        let historical = TimeEntry(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60), note: "Kept")
        historical.item = item
        context.insert(historical)
        try context.save()
        let destinations = SalesforceLink.destinations(project: project, items: [item, item])
        precondition(destinations.count == 2 && destinations[0].url.absoluteString == fixtureProjectURL)
        precondition(destinations[1].url.absoluteString == fixtureListURL && destinations[1].label == "PULSAR-731")
        precondition(SalesforceLink.url(from: "https://untrusted.example/lightning/r/pse__Proj__c/\(fixtureProjectID)/view") == nil)
        precondition(SalesforceLink.url(from: "http://orbit-fixture.force.com/") == nil)
        do {
            try project.deleteIfUnused(in: context)
            preconditionFailure("Deleted a project with linked items")
        } catch ProjectDeletionError.hasLinkedItems {}
        precondition(item.project?.key == project.key)
        let entries = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(entries.count == 1 && entries[0].item?.project?.key == project.key)
        let unused = Project(key: "unused", name: "Unused")
        context.insert(unused)
        try context.save()
        try unused.deleteIfUnused(in: context)
        let remainingProjects = try context.fetch(FetchDescriptor<Project>())
        precondition(remainingProjects.count == 1 && remainingProjects[0].key == project.key)

        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let monday = calendar.date(from: DateComponents(year: 2031, month: 3, day: 10))!
        let reportItem = WorkItem(title: "Observatory maintenance")
        reportItem.project = Project(key: "fixture-solstice", name: "Solstice Array")
        func reportEntry(day: Int, seconds: TimeInterval, note: String = "", isBreak: Bool = false) -> TimeEntry {
            let start = calendar.date(byAdding: .day, value: day, to: monday)!
            let entry = TimeEntry(start: start, end: start.addingTimeInterval(seconds), note: note, isBreak: isBreak)
            entry.item = reportItem
            return entry
        }
        let weekEntries = [
            reportEntry(day: -1, seconds: 100),
            reportEntry(day: 0, seconds: 3600),
            reportEntry(day: 0, seconds: 900, isBreak: true),
            reportEntry(day: 2, seconds: 600, isBreak: true),
            reportEntry(day: 5, seconds: 60, note: "Align sensors"),
            reportEntry(day: 6, seconds: 5, note: "Verify signal"),
            reportEntry(day: 7, seconds: 100)
        ]
        let reportRowsWithBreaks = ReportWeek.rows(entries: weekEntries, weekStart: monday, calendar: calendar, includeBreaks: true)
        precondition(reportRowsWithBreaks.count == 1)
        precondition(reportRowsWithBreaks[0].hours == [1.25, 0, 600.0 / 3600, 0, 0, 60.0 / 3600, 5.0 / 3600])
        let reportRows = ReportWeek.rows(entries: weekEntries, weekStart: monday, calendar: calendar, includeBreaks: false)
        precondition(reportRows.count == 1)
        precondition(reportRows[0].hours == [1, 0, 0, 0, 0, 60.0 / 3600, 5.0 / 3600])
        precondition(reportRows[0].notes.map(\.text) == ["Align sensors", "Verify signal"])
        let excludedBreaks = ReportWeek.breakHours(entries: weekEntries, weekStart: monday, calendar: calendar)
        precondition(excludedBreaks == [0.25, 0, 600.0 / 3600, 0, 0, 0, 0])
        var secondRow = ReportWeek.Row(id: .unassigned, name: "Orbit planning", project: nil)
        secondRow.hours[0] = 0.5
        secondRow.hours[6] = 0.25
        precondition(ReportWeek.dailyHours(reportRows + [secondRow]) == [1.5, 0, 0, 0, 0, 60.0 / 3600, 0.25 + 5.0 / 3600])
        precondition(secondRow.totalHours == 0.75)
        precondition(ReportWeek.dailyHours([]) == Array(repeating: 0, count: 7))

        // Items with no project get their own rows named after the item, so
        // comment-only quick timers show their comment instead of "Unassigned".
        let quickComment = WorkItem(title: "Email triage")
        let quickMeeting = WorkItem(title: "1:1s", isQuick: true, quickOrder: 0)
        func unassignedEntry(_ item: WorkItem?, day: Int, seconds: TimeInterval) -> TimeEntry {
            let start = calendar.date(byAdding: .day, value: day, to: monday)!
            let entry = TimeEntry(start: start, end: start.addingTimeInterval(seconds), note: "")
            entry.item = item
            return entry
        }
        let unassignedRows = ReportWeek.rows(
            entries: [
                unassignedEntry(quickComment, day: 0, seconds: 1800),
                unassignedEntry(quickComment, day: 1, seconds: 900),
                unassignedEntry(quickMeeting, day: 0, seconds: 600),
                unassignedEntry(nil, day: 2, seconds: 300)
            ],
            weekStart: monday,
            calendar: calendar,
            includeBreaks: false
        )
        precondition(unassignedRows.map(\.name).sorted()
                     == ["1:1s (no project)", "Email triage (no project)", "Unassigned (no project)"])
        let commentRow = unassignedRows.first { $0.name == "Email triage (no project)" }
        precondition(commentRow?.hours[0] == 0.5 && commentRow?.hours[1] == 0.25)
        precondition(unassignedRows.first { $0.name == "Unassigned (no project)" }?.hours[2] == 300.0 / 3600)

        // Unit formatting checks
        precondition(ReportWeek.displayHours(0, format: .hoursMinutes) == "–")
        precondition(ReportWeek.displayHours(0, format: .decimalHours) == "–")
        precondition(ReportWeek.displayHours(15.0 / 3600, format: .hoursMinutes) == "15s")
        precondition(ReportWeek.displayHours(25.0 / 60, format: .hoursMinutes) == "25m")
        precondition(ReportWeek.displayHours(2.0, format: .hoursMinutes) == "2h")
        precondition(ReportWeek.displayHours(1.5, format: .hoursMinutes) == "1h 30m")
        precondition(ReportWeek.displayHours(1.5, format: .decimalHours) == "1.500h")

        // ISO week number, A4 pagination, and clickable Salesforce PDF links
        _ = NSApplication.shared
        let wkNum = ReportWeek.isoWeekNumber(for: monday, calendar: calendar)
        let wkYear = ReportWeek.isoWeekYear(for: monday, calendar: calendar)
        precondition(wkNum == 11 && wkYear == 2031)
        reportItem.project?.link = fixtureProjectURL
        let linkedReportRows = ReportWeek.rows(entries: weekEntries, weekStart: monday, calendar: calendar, includeBreaks: false)
        let pdfData = try ReportPDF.data(
            weekNumber: wkNum,
            weekYear: wkYear,
            weekTitle: "Mar 10 – Mar 16",
            rows: linkedReportRows,
            excludedBreakHours: excludedBreaks,
            timeFormat: .hoursMinutes,
            userName: "Ada Lovelace",
            userEmail: "ada@example.com",
            noteDay: { _ in "Sat" }
        )
        guard let pdfDoc = PDFDocument(data: pdfData), let firstPage = pdfDoc.page(at: 0) else {
            preconditionFailure("Generated invalid PDF data")
        }
        precondition(pdfDoc.pageCount == 1)
        let mediaBox = firstPage.bounds(for: .mediaBox)
        precondition(abs(mediaBox.width - 595.28) < 1 && abs(mediaBox.height - 841.89) < 1,
                     "PDF page is not ISO A4: \(mediaBox)")
        let pdfText = pdfDoc.string ?? ""
        precondition(pdfText.contains("Threadline Weekly Timesheet")
                     && pdfText.contains("Week 11 (2031)")
                     && pdfText.contains("Solstice Array")
                     && pdfText.contains("Align sensors")
                     && pdfText.contains("Ada Lovelace")
                     && pdfText.contains("ada@example.com"),
                     "PDF missing expected text: \(pdfText)")
        precondition(firstPage.annotations.contains { $0.url?.absoluteString == fixtureProjectURL },
                     "PDF missing clickable Salesforce project link annotation")

        // Truncated labels and duplicate project names must retain distinct link destinations.
        let oversizedFixtureName = "Cobalt Observatory - Remote Sensor Calibration " + String(repeating: "orbital telemetry research ", count: 8)
        let lyraFixtureProject = Project(key: "fixture-lyra", name: oversizedFixtureName, link: fixtureProjectURL)
        let dracoFixtureProject = Project(key: "fixture-draco", name: oversizedFixtureName, link: fixtureMilestoneURL)
        var lyraFixtureRow = ReportWeek.Row(id: .project(lyraFixtureProject.key), name: oversizedFixtureName, project: lyraFixtureProject)
        lyraFixtureRow.hours[0] = 1
        var dracoFixtureRow = ReportWeek.Row(id: .project(dracoFixtureProject.key), name: oversizedFixtureName, project: dracoFixtureProject)
        dracoFixtureRow.hours[0] = 2
        let oversizedFixturePDF = try ReportPDF.data(
            weekNumber: wkNum, weekYear: wkYear, weekTitle: "Mar 10 – Mar 16",
            rows: [lyraFixtureRow, dracoFixtureRow], excludedBreakHours: excludedBreaks,
            noteDay: { _ in "Mon" }
        )
        let oversizedFixturePage = PDFDocument(data: oversizedFixturePDF)!.page(at: 0)!
        precondition(!(oversizedFixturePage.string ?? "").contains(oversizedFixtureName), "Regression requires truncated project names")
        for destination in [fixtureProjectURL, fixtureMilestoneURL] {
            let annotations = oversizedFixturePage.annotations.filter { $0.url?.absoluteString == destination }
            precondition(annotations.count >= 2, "Missing chart/table links for truncated project")
            for annotation in annotations {
                precondition(oversizedFixturePage.bounds(for: .mediaBox).contains(annotation.bounds))
                precondition((oversizedFixturePage.selection(for: annotation.bounds)?.string ?? "").contains("Cobalt Observatory"),
                             "Link bounds do not cover rendered project label: \(annotation.bounds)")
                precondition(annotation.action is PDFActionURL)
            }
        }
        let tableLinks = oversizedFixturePage.annotations.filter { $0.bounds.width > 0 && $0.bounds.minX < 40 }
        precondition(tableLinks.count == 2 && !tableLinks[0].bounds.intersects(tableLinks[1].bounds),
                     "Duplicate project names produced overlapping table link destinations")

        // Multi-page A4 overflow check (30 notes paginate cleanly into multiple exact-A4 pages)
        var manyNotesRow = linkedReportRows[0]
        manyNotesRow.notes = (1...30).map { i in
            ReportWeek.Note(date: monday, item: "COMET-\(i + 487)", text: "Telemetry checkpoint \(i)")
        }
        let multiPDFData = try ReportPDF.data(
            weekNumber: wkNum,
            weekYear: wkYear,
            weekTitle: "Mar 10 – Mar 16",
            rows: [manyNotesRow],
            excludedBreakHours: excludedBreaks,
            timeFormat: .hoursMinutes,
            noteDay: { _ in "Mon" }
        )
        guard let multiDoc = PDFDocument(data: multiPDFData) else {
            preconditionFailure("Generated invalid multi-page PDF")
        }
        precondition(multiDoc.pageCount == 2, "Expected 2 A4 pages, got \(multiDoc.pageCount)")
        for p in 0..<multiDoc.pageCount {
            let page = multiDoc.page(at: p)!
            let box = page.bounds(for: .mediaBox)
            precondition(abs(box.width - 595.28) < 1 && abs(box.height - 841.89) < 1)
            precondition(page.annotations.contains { $0.url?.absoluteString == fixtureProjectURL },
                         "Missing Salesforce link on continuation page")
        }
        precondition((multiDoc.string ?? "").contains("Page 2 of 2"))

        // Demo seed-data gating checks
        precondition(!SeedData.shouldInsertDemoData(arguments: ["/Applications/Threadline.app/Contents/MacOS/Threadline"], environment: [:]))
        precondition(SeedData.shouldInsertDemoData(arguments: ["Threadline", "--demo-data"], environment: [:]))
        precondition(SeedData.shouldInsertDemoData(arguments: ["Threadline"], environment: ["THREADLINE_DEMO_DATA": "1"]))
        precondition(SeedData.shouldInsertDemoData(arguments: ["Threadline", "-NSDocumentRevisionsDebugMode", "YES"], environment: [:]))
        precondition(SeedData.shouldInsertDemoData(arguments: ["Threadline"], environment: ["__XCODE_BUILT_PRODUCTS_DIR_PATHS": "/tmp"]))

        let prodSeedContainer = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self,
                                                   configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        SeedData.insertIfEmpty(prodSeedContainer.mainContext, allowDemo: false)
        let prodSeedItems = try prodSeedContainer.mainContext.fetch(FetchDescriptor<WorkItem>())
        let prodSeedProjects = try prodSeedContainer.mainContext.fetch(FetchDescriptor<Project>())
        precondition(prodSeedProjects.isEmpty && prodSeedItems.count == 4 && prodSeedItems.allSatisfy(\.isQuick))

        let demoSeedContainer = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self,
                                                   configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        SeedData.insertIfEmpty(demoSeedContainer.mainContext, allowDemo: true)
        let demoSeedProjects = try demoSeedContainer.mainContext.fetch(FetchDescriptor<Project>())
        let demoSeedItems = try demoSeedContainer.mainContext.fetch(FetchDescriptor<WorkItem>())
        precondition(demoSeedProjects.count == 3 && demoSeedItems.count == 8)

        // Jira browse URL, JQL search decoding, and local-item linking checks
        precondition(JiraClient.browseURL(key: "nebula-8462", server: "https://jira.orbit-lab.example")?.absoluteString == "https://jira.orbit-lab.example/browse/NEBULA-8462")
        let searchJSON = """
        {"issues":[
            {"key":"METEOR-264","fields":{"summary":"Calibrate optical array","status":{"name":"In Progress","statusCategory":{"key":"indeterminate"}},"resolution":null,"\(fixtureSalesforceField)":"\(fixtureProjectURL)"}},
            {"key":"METEOR-839","fields":{"summary":"Inspect antenna mounts","status":{"name":"Open","statusCategory":{"key":"new"}},"resolution":null,"\(fixtureSalesforceField)":null}}
        ]}
        """
        let searched = try JiraClient.decodeSearchResult(Data(searchJSON.utf8), salesforceField: fixtureSalesforceField)
        precondition(searched.map(\.key) == ["METEOR-264", "METEOR-839"])

        let linkContainer = try ModelContainer(for: Project.self, WorkItem.self, TimeEntry.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let linkCtx = linkContainer.mainContext
        let unlinkedLocal = WorkItem(title: "Prototype beacon decoder")
        let beaconFixtureEntry = TimeEntry(start: Date(timeIntervalSince1970: 100), end: Date(timeIntervalSince1970: 700), note: "Evaluate beacon framing")
        beaconFixtureEntry.item = unlinkedLocal
        linkCtx.insert(unlinkedLocal)
        linkCtx.insert(beaconFixtureEntry)
        try linkCtx.save()
        let linked = try JiraCache.linkLocalItem(unlinkedLocal, to: searched[0], context: linkCtx)
        precondition(linked === unlinkedLocal && linked.jiraKey == "METEOR-264" && linked.entries.count == 1)

        // Linking a second local item to an already-cached Jira key merges entries cleanly
        let duplicateLocal = WorkItem(title: "Review beacon decoder")
        let secondEntry = TimeEntry(start: Date(timeIntervalSince1970: 800), end: Date(timeIntervalSince1970: 1400), note: "Compare decoding samples")
        secondEntry.item = duplicateLocal
        linkCtx.insert(duplicateLocal)
        linkCtx.insert(secondEntry)
        try linkCtx.save()
        let merged = try JiraCache.linkLocalItem(duplicateLocal, to: searched[0], context: linkCtx)
        precondition(merged === linked && merged.entries.count == 2)
        let remainingLinkedItems = try linkCtx.fetch(FetchDescriptor<WorkItem>())
        precondition(remainingLinkedItems.count == 1)

        // Global hotkey defaults, recording validation, conflict detection, and Carbon registration
        precondition(HotKeyBinding.defaultToggle.displayString == "⌃⌥⌘T")
        precondition(HotKeyBinding.defaultStop.displayString == "⌃⌥⌘S")
        precondition(HotKeyBinding.defaultOpen.displayString == "⌃⌥⌘L")

        let suiteName = "local.threadline.hotkey-tests.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        precondition(HotKeyPrefs.binding(for: .toggleTimer, defaults: testDefaults) == .defaultToggle)
        do {
            try HotKeyPrefs.setBinding(.defaultStop, for: .toggleTimer, defaults: testDefaults)
            preconditionFailure("Allowed duplicate hotkey assignment")
        } catch is DuplicateHotKeyError {}
        try HotKeyPrefs.setBinding(nil, for: .openPopover, defaults: testDefaults)
        precondition(HotKeyPrefs.binding(for: .openPopover, defaults: testDefaults) == nil)
        HotKeyPrefs.resetDefaults(defaults: testDefaults)
        precondition(HotKeyPrefs.binding(for: .openPopover, defaults: testDefaults) == .defaultOpen)

        if let bareKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                          timestamp: 0, windowNumber: 0, context: nil,
                                          characters: "t", charactersIgnoringModifiers: "t",
                                          isARepeat: false, keyCode: 17) {
            precondition(HotKeyBinding.from(event: bareKey) == .failure(.needsModifier))
        }
        if let escKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                         isARepeat: false, keyCode: 53) {
            precondition(HotKeyBinding.from(event: escKey) == .failure(.cancelled))
        }
        if let delKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}",
                                         isARepeat: false, keyCode: 51) {
            precondition(HotKeyBinding.from(event: delKey) == .success(nil))
        }
        if let validChord = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                             modifierFlags: [.control, .option, .command],
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             characters: "p", charactersIgnoringModifiers: "p",
                                             isARepeat: false, keyCode: 35) {
            if case .success(let recorded?) = HotKeyBinding.from(event: validChord) {
                precondition(recorded.displayString == "⌃⌥⌘P")
            } else {
                preconditionFailure("Failed to record valid chord")
            }
        }
        GlobalHotKeyManager.shared.reload(defaults: testDefaults)
        precondition(GlobalHotKeyManager.shared.registeredActions == Set(HotKeyAction.allCases))
        GlobalHotKeyManager.shared.setSuspended(true)
        precondition(GlobalHotKeyManager.shared.registeredActions.isEmpty)
        GlobalHotKeyManager.shared.setSuspended(false)
        let appDelegate = ThreadlineAppDelegate()
        appDelegate.engine = engine
        try await Task.sleep(nanoseconds: 5_100_000_000)
        precondition(appDelegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        precondition(!engine.isRunning && engine.current == nil && local.pausedAt != nil)
        let quitEntries = try context.fetch(FetchDescriptor<TimeEntry>())
        precondition(quitEntries.contains { $0.item?.persistentModelID == local.persistentModelID && $0.seconds >= 5 })
        if CommandLine.arguments.contains("--live") {
            let client = JiraClient { ProcessInfo.processInfo.environment["THREADLINE_JIRA_TOKEN"] }
            guard let server = ProcessInfo.processInfo.environment["THREADLINE_JIRA_SERVER"] else {
                throw JiraError.invalidServer
            }
            guard let field = ProcessInfo.processInfo.environment["THREADLINE_JIRA_SALESFORCE_FIELD"] else {
                throw JiraError.invalidSalesforceField
            }
            guard let issueKey = ProcessInfo.processInfo.environment["THREADLINE_TEST_JIRA_ISSUE"] else {
                throw JiraError.invalidKey
            }
            let live = try await client.fetch(issueKey, server: server, salesforceField: field)
            precondition(live.key == issueKey.uppercased())
            try await client.testConnection(server: server)
            print("Live Jira read-only test passed")
        }
        print("Work picker tests passed")
    }
}
