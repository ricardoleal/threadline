import Foundation
import SwiftData

enum CSV {
    private enum FieldState { case start, unquoted, quoted, quotedEnd }

    static func spreadsheetText(_ value: String) -> String {
        let first = value.drop(while: { $0.isWhitespace }).first
        guard let first, "=+-@".contains(first) else { return value }
        return "'" + value
    }

    static func encode(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { value in "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" }
                .joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    static func decode(_ text: String) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var state = FieldState.start

        for character in text {
            if state == .quoted {
                if character == "\"" {
                    state = .quotedEnd
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                switch state {
                case .start: state = .quoted
                case .quotedEnd:
                    field.append("\"")
                    state = .quoted
                default: throw ProjectMappingError.malformedCSV
                }
            } else if character == "," {
                row.append(field)
                field = ""
                state = .start
            } else if character == "\n" || character == "\r" || character == "\r\n" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                state = .start
            } else {
                guard state != .quotedEnd else { throw ProjectMappingError.malformedCSV }
                field.append(character)
                state = .unquoted
            }
        }
        guard state != .quoted else { throw ProjectMappingError.malformedCSV }
        if state != .start || !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

enum ProjectMappingError: LocalizedError {
    case invalidUTF8, malformedCSV, invalidHeader, invalidRow(Int), invalidLink(Int), duplicateKey(Int)

    var errorDescription: String? {
        switch self {
        case .invalidUTF8: "The mapping file must be UTF-8 encoded."
        case .malformedCSV: "The mapping file contains malformed CSV."
        case .invalidHeader: "The mapping file must have Project key and Project name columns."
        case .invalidRow(let row): "Mapping row \(row) is invalid."
        case .invalidLink(let row): "Mapping row \(row) must contain a Salesforce project link matching its project key."
        case .duplicateKey(let row): "Mapping row \(row) contains a duplicate project key."
        }
    }
}

enum ProjectMapping {
    struct Record: Equatable {
        let key: String
        let name: String
        let link: String?

        init(key: String, name: String, link: String? = nil) {
            self.key = key
            self.name = name
            self.link = link
        }

        init(project: Project) {
            key = project.key
            name = project.name
            link = project.link.flatMap { $0.isEmpty ? nil : $0 } ?? project.items.compactMap(\.salesforceLink)
                .filter { SalesforceLink.projectKey(from: $0) == project.key }
                .sorted().first
        }
    }

    struct ImportResult {
        var created = 0
        var named = 0
        var linked = 0
        var unchanged = 0
    }

    private static let header = ["Project key", "Project name", "Escaped fields", "Salesforce link"]

    static func export(_ records: [Record]) throws -> String {
        for (index, record) in records.enumerated() {
            if let link = record.link, !link.isEmpty, SalesforceLink.projectKey(from: link) != record.key {
                throw ProjectMappingError.invalidLink(index + 2)
            }
        }
        let rows = records.map { record in
            let key = CSV.spreadsheetText(record.key)
            let name = CSV.spreadsheetText(record.name)
            let flags = [key != record.key ? "key" : nil, name != record.name ? "name" : nil]
                .compactMap { $0 }.joined(separator: ";")
            return [key, name, flags, record.link ?? ""]
        }
        return CSV.encode([header] + rows)
    }

    static func parse(_ data: Data) throws -> [Record] {
        guard var text = String(data: data, encoding: .utf8) else { throw ProjectMappingError.invalidUTF8 }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let rows = try CSV.decode(text)
        guard let first = rows.first,
              first == header || first == Array(header.prefix(3)) || first == Array(header.prefix(2))
                || first == ["Project key", "Project name", "Salesforce link"] else {
            throw ProjectMappingError.invalidHeader
        }
        let flagsIndex = first.firstIndex(of: "Escaped fields")
        let linkIndex = first.firstIndex(of: "Salesforce link")
        var seen = Set<String>()
        var records: [Record] = []
        for (index, row) in rows.dropFirst().enumerated() {
            let number = index + 2
            guard row.count == first.count else { throw ProjectMappingError.invalidRow(number) }
            let flags = flagsIndex.map { row[$0] } ?? ""
            guard ["", "key", "name", "key;name"].contains(flags) else {
                throw ProjectMappingError.invalidRow(number)
            }
            func value(_ raw: String, escaped: Bool) throws -> String {
                guard escaped else { return raw }
                guard raw.hasPrefix("'") else { throw ProjectMappingError.invalidRow(number) }
                let unescaped = String(raw.dropFirst())
                guard CSV.spreadsheetText(unescaped) == raw else { throw ProjectMappingError.invalidRow(number) }
                return unescaped
            }
            let key = try value(row[0], escaped: flags == "key" || flags == "key;name")
            let name = try value(row[1], escaped: flags == "name" || flags == "key;name")
            guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProjectMappingError.invalidRow(number)
            }
            let link = linkIndex.map { row[$0] }.flatMap { $0.isEmpty ? nil : $0 }
            if let link, SalesforceLink.projectKey(from: link) != key {
                throw ProjectMappingError.invalidLink(number)
            }
            guard seen.insert(key).inserted else { throw ProjectMappingError.duplicateKey(number) }
            records.append(Record(key: key, name: name, link: link))
        }
        return records
    }

    @MainActor
    static func importRecords(_ records: [Record], in context: ModelContext) throws -> ImportResult {
        try context.save()
        let existing = try context.fetch(FetchDescriptor<Project>())
        var byKey = Dictionary(uniqueKeysWithValues: existing.map { ($0.key, $0) })
        var result = ImportResult()
        do {
            for record in records {
                if let project = byKey[record.key] {
                    var changed = false
                    if project.name.isEmpty && !record.name.isEmpty {
                        project.name = record.name
                        result.named += 1
                        changed = true
                    }
                    if (project.link == nil || project.link?.isEmpty == true), let link = record.link {
                        project.link = link
                        result.linked += 1
                        changed = true
                    }
                    if !changed { result.unchanged += 1 }
                } else {
                    let project = Project(key: record.key, name: record.name, link: record.link)
                    context.insert(project)
                    byKey[record.key] = project
                    result.created += 1
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return result
    }
}
