import Foundation

struct Component: Identifiable {
    let group: String
    let id: String
    let path: String
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
}

struct Plan {
    let data: Data
    let components: [Component]
    let warnings: String
    let includeMain: Bool
    var attempts: Int { components.reduce(0) { $0 + ($1.group == "skydive" ? 4 : 3) } }
}

struct Attempt {
    let id, service, outcome, message: String
}

struct Report {
    let attempts: [Attempt]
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
    private func run(includeMain: Bool, confirmed: Data? = nil) throws -> Output {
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
            + (includeMain ? ["--include-main-apps"] : [])
        let pipe = Pipe()
        process.standardInput = stdin
        process.standardOutput = pipe
        process.standardError = stderr
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let diagnostics = String(decoding: try Data(contentsOf: log), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationReason == .exit, !data.isEmpty else {
            throw EngineError(message: diagnostics.isEmpty ? "Decodex stopped without returning results." : diagnostics)
        }
        return Output(data: data, diagnostics: diagnostics, status: process.terminationStatus)
    }

    func scan(includeMain: Bool) throws -> Plan {
        let output = try run(includeMain: includeMain)
        guard output.status == 0 else { throw EngineError(message: output.diagnostics) }
        let components = try output.records(width: 3).map { Component(group: $0[0], id: $0[1], path: $0[2]) }
        return Plan(data: output.data, components: components, warnings: output.diagnostics, includeMain: includeMain)
    }

    func reset(_ plan: Plan) throws -> Report {
        let output = try run(includeMain: plan.includeMain, confirmed: plan.data)
        let attempts = try output.records(width: 4).map {
            Attempt(id: $0[0], service: $0[1], outcome: $0[2], message: $0[3])
        }
        guard attempts.count == plan.attempts, output.status == (attempts.allSatisfy { $0.outcome == "success" } ? 0 : 1) else {
            throw EngineError(message: "Incomplete results. Some permissions may have been reset.\n" + output.diagnostics)
        }
        return Report(attempts: attempts)
    }
}
