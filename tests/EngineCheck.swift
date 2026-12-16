import Foundation

// Invoked by the Python fixture with its isolated script and mock tccutil.
@main
struct EngineCheck {
    static func main() throws {
        let script = URL(fileURLWithPath: CommandLine.arguments[1])
        let engine = Engine(script: script)
        let plan = try engine.scan(includeMain: false)
        precondition(plan.components.count == 5 && plan.attempts == 17)
        precondition(plan.warnings.contains("Skipped helper"))
        let expanded = try engine.scan(includeMain: true)
        precondition(expanded.components.last?.group == "main" && expanded.attempts == 20)
        let result = try engine.reset(expanded)
        precondition(result.count("success") == 12)
        precondition(result.count("unknown") == 3)
        precondition(result.count("error") == 5)
        precondition(result.attempts.contains { $0.message.contains("\nAdditional error details") })
    }
}
