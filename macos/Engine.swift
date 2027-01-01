import Foundation

struct Component: Identifiable, Equatable {
    let group: String
    let id: String
    let path: String
    let services: [Permission]
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
}

enum Permission: String, CaseIterable {
    case accessibility = "Accessibility", screen = "ScreenCapture", automation = "AppleEvents", microphone = "Microphone"
    var title: String {
        switch self {
        case .screen: return "Screen Recording"
        case .automation: return "Automation"
        default: return rawValue
        }
    }
    var option: String { title.lowercased().replacingOccurrences(of: " ", with: "-") }
}

struct Plan {
    let components: [Component]
    var attempts: Int { components.reduce(0) { $0 + $1.services.count } }
    var includesCua: Bool { components.contains { $0.group.hasPrefix("cua-") } }
    var usualChoices: [String: Set<Permission>] { allPermissions(for: Catalog.usualGroups) }
    var cuaChoices: [String: Set<Permission>] { allPermissions(for: Catalog.cuaGroups) }

    private func allPermissions(for groups: [String]) -> [String: Set<Permission>] {
        var choices = [String: Set<Permission>]()
        for item in components where groups.contains(item.group) {
            choices[item.group] = Set(item.services)
        }
        return choices
    }

    var data: Data {
        var result = Data()
        for item in components {
            for field in [item.group, item.id, item.path, item.services.map(\.rawValue).joined(separator: " ")] {
                result.append(contentsOf: field.utf8)
                result.append(0)
            }
        }
        return result
    }

    var arguments: [String] {
        var args = [String]()
        var seen = Set<String>()
        for item in components where seen.insert(item.group).inserted {
            if item.group == "host" { args += ["--host-app", item.path] }
            if item.group == "cua-app" { args += ["--cua-app", item.path] }
            for permission in item.services {
                args += ["--select", item.group + ":" + permission.option]
            }
        }
        return args
    }

    func selecting(_ choices: [String: Set<Permission>]) -> Plan {
        Plan(components: components.compactMap { item in
            let services = item.services.filter { choices[item.group]?.contains($0) == true }
            guard !services.isEmpty else { return nil }
            return Component(group: item.group, id: item.id, path: item.path, services: services)
        })
    }
}

struct Catalog {
    // The UI always lists these groups, including those missing from the plan.
    static let usualGroups = ["computer-use", "skydive"]
    static let mainGroups = ["chatgpt", "codex", "claude-desktop"]
    static let cuaGroups = ["cua-driver", "cua-spaces", "cua-spacesd", "cua-cli"]
    static let automaticGroups = usualGroups + mainGroups + cuaGroups

    enum DisabledReason: Equatable {
        case notFound, manualReview, sharedWith(String), unavailable(String)

        var label: String {
            switch self {
            case .notFound: return "Not found"
            case .manualReview: return "Review in System Settings"
            case .sharedWith(let name): return "Included with \(name)"
            case .unavailable: return "Unavailable"
            }
        }
    }

    var plan = Plan(components: [])
    var availableCount: Int { Set(plan.components.map(\.group)).count }
    var warnings = [String]()
    var disabled = [String: DisabledReason]()
    var cuaNotes = [String]()
}

struct Attempt {
    let id, service, outcome, message: String
}

struct Report {
    let attempts: [Attempt]
    let issue: String?
    func count(_ outcome: String) -> Int { attempts.filter { $0.outcome == outcome }.count }
}

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct Engine {
    let script: URL

    private struct Output {
        let data: Data
        let diagnostics: String
        let status: Int32

        func records(width: Int) throws -> [[String]] {
            guard data.last == 0 else { throw EngineError(message: "Incomplete response from Decodex.") }
            let fields = data.dropLast().split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count % width == 0 else { throw EngineError(message: "Invalid response from Decodex.") }
            return stride(from: 0, to: fields.count, by: width).map { i in
                fields[i..<(i + width)].map { String(decoding: $0, as: UTF8.self) }
            }
        }
    }

    // Use private, short-lived files for stdin and stderr so neither can
    // block while we drain a large discovery or reset response on stdout.
    private func run(_ arguments: [String], confirmed: Data? = nil) throws -> Output {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let input = dir.appendingPathComponent("plan")
        let log = dir.appendingPathComponent("diagnostics")
        try (confirmed ?? Data()).write(to: input)
        try Data().write(to: log)
        let stdin = try FileHandle(forReadingFrom: input)
        let stderr = try FileHandle(forWritingTo: log)
        defer { try? stdin.close(); try? stderr.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, "--gui"] + (confirmed == nil ? ["--diagnose"] : [])
            + arguments
        let pipe = Pipe()
        process.standardInput = stdin
        process.standardOutput = pipe
        process.standardError = stderr
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let diagnostics = String(decoding: try Data(contentsOf: log), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let status = process.terminationReason == .exit ? process.terminationStatus : -1
        return Output(data: data, diagnostics: diagnostics, status: status)
    }

    // Scan separately so one missing or invalid installation cannot block the others.
    func scan(host: String? = nil, cuaApp: String? = nil) -> Catalog {
        var catalog = Catalog()
        var components = [Component]()
        // Keep the order of Bash discovery for the exact confirmation check.
        for group in Catalog.automaticGroups + ["cua-app", "host"] {
            var args = ["--select", group + ":all"]
            if group == "host" {
                guard let host else { continue }
                args += ["--host-app", host]
            }
            if group == "cua-app" {
                guard let cuaApp else { continue }
                args += ["--cua-app", cuaApp]
            }
            do {
                let output = try run(args)
                if (output.status == 0 || output.status == 3), !output.diagnostics.isEmpty {
                    if group.hasPrefix("cua-") { catalog.cuaNotes.append(output.diagnostics) }
                    else if output.status == 0 { catalog.warnings.append(output.diagnostics) }
                }
                if output.status == 3 {
                    // A bare Cua command can be present without a resettable app.
                    let standalone = group.hasPrefix("cua-") && !output.diagnostics.isEmpty
                    catalog.disabled[group] = standalone ? .manualReview : .notFound
                    continue
                }
                guard output.status == 0 else { throw EngineError(message: output.diagnostics) }
                let items = try output.records(width: 4).map { row -> Component in
                    let tokens = row[3].split(separator: " ")
                    let services = tokens.compactMap { Permission(rawValue: String($0)) }
                    guard row[0] == group, !row[1].isEmpty, row[2].hasPrefix("/"),
                          !services.isEmpty, services.count == tokens.count,
                          Set(services).count == services.count else {
                        throw EngineError(message: "Invalid component or permission list.")
                    }
                    return Component(group: group, id: row[1], path: row[2], services: services)
                }
                // The bundled CLI can point to the same app as the Spaces row.
                // Show one set of controls per identity, including manual picks.
                if (group == "cua-cli" || group == "cua-app"),
                   let owner = components.first(where: { $0.id == items.first?.id }) {
                    if group == "cua-cli" {
                        catalog.disabled[group] = .sharedWith(owner.name)
                    } else {
                        catalog.disabled[group] = .unavailable("\(owner.name) already covers this bundle ID. Use its permissions above.")
                    }
                    continue
                }
                components += items
            } catch {
                catalog.disabled[group] = .unavailable(error.localizedDescription)
            }
        }
        catalog.plan = Plan(components: components)
        return catalog
    }

    func reset(_ plan: Plan) throws -> Report {
        guard plan.attempts > 0, Set(plan.components.map(\.id)).count == plan.components.count else {
            throw EngineError(message: "Select distinct components before resetting.")
        }
        let output = try run(plan.arguments, confirmed: plan.data)
        return Self.validate(plan, data: output.data, status: output.status, diagnostics: output.diagnostics)
    }

    // Keep only the verified prefix after an interruption. Unreported attempts
    // may have run, so they must never be counted as successes or retried.
    static func validate(_ plan: Plan, data: Data, status: Int32, diagnostics: String) -> Report {
        let expected = plan.components.flatMap { item in item.services.map { (item.id, $0.rawValue) } }
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).dropLast()
        var attempts = [Attempt]()
        for (id, service) in expected {
            let i = attempts.count * 4
            guard fields.count >= i + 4 else { break }
            let row = fields[i..<(i+4)].map { String(decoding: $0, as: UTF8.self) }
            guard row[0] == id, row[1] == service, ["success", "unknown", "error"].contains(row[2]) else { break }
            attempts.append(Attempt(id: id, service: service, outcome: row[2], message: row[3]))
        }
        let complete = attempts.count == expected.count && fields.count == expected.count * 4
            && data.last == 0 && status == (attempts.allSatisfy { $0.outcome == "success" } ? 0 : 1)
        let message = data.isEmpty && status > 0 && !diagnostics.isEmpty ? diagnostics :
            "Incomplete results. Received \(attempts.count) of \(expected.count) results. Other resets may have run. Review before retrying.\n" + diagnostics
        return Report(attempts: attempts, issue: complete ? nil : message)
    }
}
