import SwiftUI

@main
struct Decodex: App {
    var body: some Scene {
        Window("Decodex", id: "main") {
            ResetView()
        }
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

struct ResetView: View {
    @State private var includeMain = false
    @State private var plan: Plan?
    @State private var report: Report?
    @State private var failure: String?
    @State private var busy = false
    @State private var details = false
    @State private var confirming = false

    private func run(_ confirmed: Plan? = nil) {
        guard !busy else { return }
        busy = true
        failure = nil
        report = nil
        if confirmed == nil { plan = nil }
        let main = includeMain
        Task {
            defer { busy = false }
            do {
                guard let script = Bundle.main.url(forResource: "decodex", withExtension: "sh") else {
                    throw EngineError(message: "The bundled script is missing. Rebuild Decodex.")
                }
                let engine = Engine(script: script)
                if let confirmed {
                    report = try await Task.detached { try engine.reset(confirmed) }.value
                } else {
                    plan = try await Task.detached { try engine.scan(includeMain: main) }.value
                }
            } catch {
                plan = nil
                failure = error.localizedDescription
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable().frame(width: 76, height: 76)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(report == nil ? "Reset permissions" : "Reset results").font(.system(size: 24, weight: .bold))
                        Text(report == nil ? "Clear saved macOS permission decisions after your session."
                             : "Each attempt covers one permission for one component.")
                            .foregroundStyle(.secondary)
                    }
                }
                if failure == nil {
                    HStack {
                        if let plan {
                            Text(plan.components.count == 1 ? "1 component found" : "\(plan.components.count) components found").bold()
                        } else {
                            Text("Finding components…").bold()
                        }
                        Spacer()
                        Button("Show Details") { details = true }.buttonStyle(.link).disabled(busy)
                    }
                }
                if let report {
                    results(report)
                } else {
                    VStack(spacing: 0) {
                        row("computer", "Computer Use", "desktopcomputer", .blue)
                        Divider()
                        row("skydive", "Skydive", "paperplane.fill", .purple)
                        Divider()
                        Toggle(isOn: $includeMain) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Include main ChatGPT and Codex apps").bold()
                                Text("Accessibility, Screen Recording, Automation").foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch).disabled(busy).padding(.vertical, 14)
                        .onChange(of: includeMain) { run() }
                    }.panel()
                    if let failure {
                        ScrollView {
                            Text(failure).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 82)
                    } else if busy {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(plan == nil ? "Checking installed apps…" : "Resetting permissions…")
                        }
                    } else if let plan {
                        if includeMain && !plan.components.contains(where: { $0.group == "main" }) {
                            Label("No main apps found.", systemImage: "info.circle")
                        }
                        if plan.warnings.contains("Skipped helper") {
                            Label("Some helpers were skipped. See details.", systemImage: "exclamationmark.triangle")
                        }
                        Text("Includes helpers. Some components may have no saved permissions. macOS may ask for access again the next time you use these apps.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 22)
            Divider()
            HStack(spacing: 10) {
                if plan != nil {
                    Button("Scan Again", systemImage: "arrow.clockwise") { run() }.labelStyle(.iconOnly).help("Scan Again")
                }
                Spacer()
                Button(report == nil ? "Cancel" : "Done") { NSApp.terminate(nil) }
                    .keyboardShortcut(report == nil ? .cancelAction : .defaultAction)
                if report == nil {
                    if failure != nil {
                        Button("Scan Again") { run() }.keyboardShortcut(.defaultAction)
                    } else {
                        Button("Reset Permissions…") { confirming = true }
                            .buttonStyle(.borderedProminent).tint(.blue)
                            .keyboardShortcut(.defaultAction).disabled(plan == nil)
                    }
                }
            }.controlSize(.large).padding(.horizontal, 28).padding(.vertical, 15).disabled(busy)
        }
        .frame(width: 590)
        .onAppear { if plan == nil && !busy { run() } }
        .sheet(isPresented: $details) {
            if let plan { Details(plan: plan, report: report) }
        }
        .alert("Reset the listed permissions?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Permissions", role: .destructive) { if let plan { run(plan) } }
        } message: {
            Text("Make sure any active Computer Use or Skydive sessions have finished. macOS may ask for permission again the next time you use them."
                + (plan?.components.contains(where: { $0.group == "main" }) == true ? " Main app resets may also affect screenshots and Work with Apps." : ""))
        }
    }

    private func row(_ group: String, _ title: String, _ symbol: String, _ tint: Color) -> some View {
        let found = plan?.components.contains { $0.group == group } ?? false
        return HStack(spacing: 13) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
                .frame(width: 38, height: 38).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).bold()
                Text(found ? "Accessibility, Screen Recording, Automation" + (group == "skydive" ? ", Microphone" : "") : (plan == nil ? "—" : "Not found · skipped"))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.vertical, 14).opacity(found ? 1 : 0.65)
    }

    private func results(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("\(report.count("success")) succeeded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Divider()
            Label("\(report.count("unknown")) failed because macOS didn’t recognize the bundle ID", systemImage: "questionmark.circle")
            Divider()
            Label("\(report.count("error")) failed for other reasons", systemImage: "exclamationmark.triangle")
            Text("Show Details lists the result for each permission. A successful reset can also mean there was no saved decision.").foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 16).panel()
    }
}

extension View {
    func panel() -> some View {
        padding(.horizontal, 16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.quaternary))
    }
}

struct Details: View {
    let plan: Plan
    let report: Report?
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Component details").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.components) { item in
                        Text(item.name).bold()
                        Text(item.id).font(.system(.body, design: .monospaced))
                        Text(item.path).foregroundStyle(.secondary)
                        if let report {
                            ForEach(report.attempts.filter { $0.id == item.id }, id: \.service) { attempt in
                                Text("\(attempt.service) — \(attempt.outcome == "unknown" ? "unrecognized bundle ID" : attempt.outcome)").bold()
                                if !attempt.message.isEmpty { Text(attempt.message).font(.callout) }
                            }
                        }
                        Divider()
                    }
                    if !plan.warnings.isEmpty { Text(plan.warnings).foregroundStyle(.secondary) }
                }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 550, height: 460)
    }
}
