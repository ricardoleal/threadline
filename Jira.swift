import Foundation
import Security
import SwiftData

enum JiraError: LocalizedError {
    case invalidServer, invalidKey, missingToken, keychain(OSStatus), http(Int), invalidResponse
    case invalidSalesforceField, missingSalesforceField(String)

    var errorDescription: String? {
        switch self {
        case .invalidServer: "Enter a valid HTTPS Jira server URL in Settings."
        case .invalidKey: "Enter a Jira issue key or a browse link from the configured server."
        case .missingToken: "Save a Jira access token in Settings first."
        case .keychain(let status): "Keychain error: \(SecCopyErrorMessageString(status, nil) as String? ?? String(status))"
        case .http(let status): "Jira returned HTTP \(status)."
        case .invalidResponse: "Jira returned an unexpected response."
        case .invalidSalesforceField: "Enter a Jira custom field ID such as customfield_12345 in Settings."
        case .missingSalesforceField(let field): "Jira did not return \(field). It may not apply to this issue, or the field ID or access may need checking. Existing links were kept."
        }
    }
}

enum JiraToken {
    private static let service = "local.threadline.jira"
    private static let account = "access-token"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() throws -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw JiraError.keychain(status) }
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
            throw JiraError.invalidResponse
        }
        return token
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw JiraError.keychain(addStatus) }
        } else if status != errSecSuccess {
            throw JiraError.keychain(status)
        }
    }
}

struct JiraIssue: Decodable {
    struct Fields: Decodable {
        struct Status: Decodable {
            struct Category: Decodable { let key: String }
            let name: String
            let statusCategory: Category
        }
        struct Resolution: Decodable {}
        let summary: String
        let status: Status
        let resolution: Resolution?
        let salesforceLink: String?
        let salesforceFieldPresent: Bool

        private struct FieldKey: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: FieldKey.self)
            summary = try container.decode(String.self, forKey: FieldKey(stringValue: "summary"))
            status = try container.decode(Status.self, forKey: FieldKey(stringValue: "status"))
            resolution = try container.decodeIfPresent(Resolution.self, forKey: FieldKey(stringValue: "resolution"))
            guard let field = decoder.userInfo[.salesforceField] as? String else {
                throw JiraError.invalidResponse
            }
            let key = FieldKey(stringValue: field)
            salesforceFieldPresent = container.contains(key)
            salesforceLink = try container.decodeIfPresent(String.self, forKey: key)
        }
    }
    let key: String
    let fields: Fields
}

private extension CodingUserInfoKey {
    static let salesforceField = CodingUserInfoKey(rawValue: "salesforceField")!
}

final class JiraClient: NSObject, URLSessionTaskDelegate {
    static let defaultServer = ""
    static let defaultSalesforceField = ""
    static let defaultJQL = "assignee = currentUser() AND resolution = Unresolved ORDER BY updated DESC"
    private let tokenProvider: () throws -> String?

    init(tokenProvider: @escaping () throws -> String? = JiraToken.read) {
        self.tokenProvider = tokenProvider
        super.init()
    }

    static func serverURL(_ server: String) throws -> URL {
        guard let components = URLComponents(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.host != nil, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              let url = components.url else { throw JiraError.invalidServer }
        return url
    }

    static func issueKey(_ input: String, server: URL) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: String
        if let url = URLComponents(string: text), url.scheme != nil {
            guard url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == server.host?.lowercased(),
                  url.port == URLComponents(url: server, resolvingAgainstBaseURL: false)?.port,
                  url.user == nil, url.password == nil else { throw JiraError.invalidKey }
            let parts = url.path.split(separator: "/")
            guard parts.count >= 2, parts[parts.count - 2] == "browse" else { throw JiraError.invalidKey }
            key = String(parts.last!)
        } else {
            key = text
        }
        let upper = key.uppercased()
        guard upper.range(of: "^[A-Z][A-Z0-9_]*-[0-9]+$", options: .regularExpression) != nil
        else { throw JiraError.invalidKey }
        return upper
    }

    static func browseURL(key: String, server: String) -> URL? {
        guard let base = try? serverURL(server),
              let validKey = try? issueKey(key, server: base) else { return nil }
        return base.appendingPathComponent("browse").appendingPathComponent(validKey)
    }

    static func salesforceFieldID(_ input: String) throws -> String {
        let field = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard field.range(of: "^customfield_[0-9]+$", options: .regularExpression) != nil else {
            throw JiraError.invalidSalesforceField
        }
        return field
    }

    static func issueFieldsQuery(salesforceField: String) throws -> URLQueryItem {
        let field = try salesforceFieldID(salesforceField)
        return URLQueryItem(name: "fields", value: "summary,status,resolution,\(field)")
    }

    static func decodeIssue(_ data: Data, salesforceField: String) throws -> JiraIssue {
        let decoder = JSONDecoder()
        decoder.userInfo[.salesforceField] = try salesforceFieldID(salesforceField)
        return try decoder.decode(JiraIssue.self, from: data)
    }

    static func decodeSearchResult(_ data: Data, salesforceField: String) throws -> [JiraIssue] {
        struct SearchResponse: Decodable { let issues: [JiraIssue] }
        let decoder = JSONDecoder()
        decoder.userInfo[.salesforceField] = try salesforceFieldID(salesforceField)
        return try decoder.decode(SearchResponse.self, from: data).issues
    }

    func fetch(_ input: String, server: String, salesforceField: String = JiraClient.defaultSalesforceField) async throws -> JiraIssue {
        let base = try Self.serverURL(server)
        let key = try Self.issueKey(input, server: base)
        let data = try await request(path: "rest/api/2/issue/\(key)", server: base,
                                     query: [try Self.issueFieldsQuery(salesforceField: salesforceField)])
        return try Self.decodeIssue(data, salesforceField: salesforceField)
    }

    func search(jql: String, server: String, salesforceField: String = JiraClient.defaultSalesforceField, maxResults: Int = 50) async throws -> [JiraIssue] {
        let trimmed = jql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let base = try Self.serverURL(server)
        let query = [
            URLQueryItem(name: "jql", value: trimmed),
            URLQueryItem(name: "maxResults", value: String(max(1, min(100, maxResults)))),
            try Self.issueFieldsQuery(salesforceField: salesforceField)
        ]
        let data = try await request(path: "rest/api/2/search", server: base, query: query)
        return try Self.decodeSearchResult(data, salesforceField: salesforceField)
    }

    func testConnection(server: String) async throws {
        struct CurrentUser: Decodable { let name: String }
        let base = try Self.serverURL(server)
        let data = try await request(path: "rest/api/2/myself", server: base, query: [])
        let user = try JSONDecoder().decode(CurrentUser.self, from: data)
        guard !user.name.isEmpty else { throw JiraError.invalidResponse }
    }

    private func request(path: String, server: URL, query: [URLQueryItem]) async throws -> Data {
        guard let token = try tokenProvider(), !token.isEmpty else { throw JiraError.missingToken }
        var components = URLComponents(url: server.appendingPathComponent(path),
                                       resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw JiraError.invalidServer }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw JiraError.invalidResponse }
        guard (200...299).contains(response.statusCode) else { throw JiraError.http(response.statusCode) }
        return data
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
enum JiraCache {
    static func save(_ issue: JiraIssue, context: ModelContext) throws -> WorkItem {
        try context.save()
        do {
            return try update(issue, context: context)
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func update(_ issue: JiraIssue, context: ModelContext) throws -> WorkItem {
        let key = issue.key
        let descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.jiraKey == key })
        let item: WorkItem
        if let existing = try context.fetch(descriptor).first {
            item = existing
        } else {
            item = WorkItem(jiraKey: key, title: issue.fields.summary)
            context.insert(item)
        }
        try apply(issue, to: item, context: context)
        try context.save()
        return item
    }

    static func linkLocalItem(_ local: WorkItem, to issue: JiraIssue, context: ModelContext) throws -> WorkItem {
        try context.save()
        do {
            let key = issue.key
            let descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.jiraKey == key })
            let target: WorkItem
            if let existing = try context.fetch(descriptor).first, existing.persistentModelID != local.persistentModelID {
                for entry in Array(local.entries) { entry.item = existing }
                if existing.project == nil { existing.project = local.project }
                if existing.resumeNote.isEmpty { existing.resumeNote = local.resumeNote }
                if existing.pausedAt == nil, local.pausedAt != nil {
                    existing.pausedAt = local.pausedAt
                    existing.pausedRemaining = local.pausedRemaining
                    existing.pausedOvertime = local.pausedOvertime
                    existing.pausedElapsed = local.pausedElapsed
                }
                context.delete(local)
                target = existing
            } else {
                local.jiraKey = key
                target = local
            }
            try apply(issue, to: target, context: context)
            try context.save()
            return target
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func apply(_ issue: JiraIssue, to item: WorkItem, context: ModelContext) throws {
        item.title = issue.fields.summary
        item.jiraStatus = issue.fields.status.name
        let statusName = issue.fields.status.name.lowercased()
        item.jiraResolved = issue.fields.resolution != nil || issue.fields.status.statusCategory.key == "done"
            || statusName == "closed" || statusName == "resolved"
        if issue.fields.salesforceFieldPresent {
            item.salesforceLink = issue.fields.salesforceLink
        }
        if issue.fields.salesforceFieldPresent, item.project == nil,
           let link = item.salesforceLink, let projectKey = SalesforceLink.projectKey(from: link) {
            let projects = FetchDescriptor<Project>(predicate: #Predicate { $0.key == projectKey })
            if let existing = try context.fetch(projects).first {
                item.project = existing
            } else {
                let project = Project(key: projectKey, link: link)
                context.insert(project)
                item.project = project
            }
        }
    }
}
