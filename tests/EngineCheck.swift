import Foundation

// Invoked only by the Python fixture with an isolated script and mock tccutil.
@main
struct EngineCheck {
    static func main() throws {
        let engine = Engine(script: URL(fileURLWithPath: CommandLine.arguments[1]))
        if CommandLine.arguments[2] == "--scan" {
            // Exercise the same no-argument scan used when the window opens.
            let catalog = engine.scan()
            let available = Set(catalog.plan.components.map(\.group))
            precondition(catalog.availableCount == available.count)
            precondition(catalog.plan.selecting([:]).attempts == 0)
            precondition(available.isDisjoint(with: catalog.disabled.keys))
            precondition(available.union(catalog.disabled.keys) == Set(Catalog.automaticGroups))
            for group in Catalog.automaticGroups {
                print("\(group) \(catalog.disabled[group]?.label ?? "Available")")
            }
            return
        }
        let catalog = engine.scan(host: CommandLine.arguments[2], cuaApp: CommandLine.arguments[3])
        let plan = catalog.plan
        precondition(catalog.disabled == ["codex": .notFound, "cua-cli": .sharedWith("Cua Spaces")])
        precondition(catalog.availableCount == 9)
        precondition(catalog.warnings.contains { $0.contains("Skipped helper") })
        precondition(plan.selecting([:]).attempts == 0)
        let partial = plan.selecting(["skydive": [.microphone], "claude-desktop": [.screen],
                                      "host": [.accessibility]])
        precondition(partial.attempts == 4)
        let first = try engine.reset(partial)
        precondition(first.issue == nil && first.count("success") == 4)
        let expanded = plan.selecting(["computer-use": Set(Permission.allCases),
                                       "skydive": Set(Permission.allCases), "chatgpt": Set(Permission.allCases)])
        precondition(expanded.attempts == 20)
        let result = try engine.reset(expanded)
        precondition(result.issue == nil && result.count("success") == 12)
        precondition(result.count("unknown") == 3 && result.count("error") == 5)
        precondition(result.attempts.contains { $0.message.contains("\nAdditional error details") })

        // One Spaces row covers its bundled CLI. Manual picks and shared hosts
        // round-trip paths independently, even in a mixed confirmation.
        precondition(catalog.cuaNotes.contains { $0.contains("host/bin/cua-spacesd") })
        precondition(plan.components.filter { $0.id == "com.trycua.spaces.macos" }.count == 1)
        precondition(plan.components.first { $0.group == "cua-spacesd" }?.services == [.accessibility, .screen])
        precondition(Set(plan.usualChoices.keys) == ["computer-use", "skydive"])
        precondition(Set(plan.cuaChoices.keys) == ["cua-driver", "cua-spaces", "cua-spacesd"])
        precondition(plan.selecting(plan.cuaChoices).attempts == 8)
        let cua = plan.selecting(["cua-driver": [.accessibility, .automation],
                                  "cua-spaces": [.screen], "cua-spacesd": [.accessibility],
                                  "cua-app": [.screen], "host": [.screen]])
        precondition(cua.includesCua && cua.attempts == 6 && !partial.includesCua)
        let cuaReport = try engine.reset(cua)
        precondition(cuaReport.issue == nil && cuaReport.count("success") == 5 && cuaReport.count("error") == 1)
        let duplicate = engine.scan(cuaApp: plan.components.first { $0.group == "cua-driver" }!.path)
        guard case .unavailable = duplicate.disabled["cua-app"] else { preconditionFailure("Repeated Cua bundle") }
        precondition(duplicate.plan.components.filter { $0.id == "com.trycua.driver" }.count == 1)

        let component = partial.components[0]
        let record = Data([component.id, "Microphone", "success", ""].joined(separator: "\0").utf8) + Data([0])
        for status: Int32 in [0, -1] {
            let bad = Engine.validate(partial, data: record + record + record + record, status: status, diagnostics: "")
            precondition(bad.issue != nil && bad.attempts.count == 1)
        }
        let interrupted = Engine.validate(partial, data: record + Data("truncated".utf8), status: -1, diagnostics: "")
        precondition(interrupted.issue != nil && interrupted.attempts.count == 1)
    }
}
