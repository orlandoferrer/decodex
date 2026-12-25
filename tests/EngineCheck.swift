import Foundation

// Invoked only by the Python fixture with an isolated script and mock tccutil.
@main
struct EngineCheck {
    static func main() throws {
        let engine = Engine(script: URL(fileURLWithPath: CommandLine.arguments[1]))
        let catalog = engine.scan(host: CommandLine.arguments[2])
        let plan = catalog.plan
        precondition(catalog.unavailable.isEmpty)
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
