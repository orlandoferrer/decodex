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

private let titles = ["computer-use": "Computer Use", "skydive": "Skydive", "chatgpt": "ChatGPT",
                      "codex": "Codex", "claude-desktop": "Claude Desktop", "host": "Claude Code CLI"]

struct ResetView: View {
    @State private var catalog = Catalog()
    @State private var choices = [String: Set<Permission>]()
    @State private var expanded: Set<String> = ["skydive"]
    @State private var host: String?
    @State private var busy = false
    @State private var review = false
    @State private var details = false
    @State private var report: Report?
    @State private var failure: String?
    private var plan: Plan { catalog.plan.selecting(choices) }
    private var needsReview: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
            && plan.components.contains { $0.services.contains(.accessibility) }
    }
    private var engine: Engine? {
        Bundle.main.url(forResource: "decodex", withExtension: "sh").map { Engine(script: $0) }
    }

    private func scan(keepingChoices: Bool = false) {
        guard !busy else { return }
        guard let engine else { failure = "Missing reset script. Rebuild Decodex."; return }
        busy = true
        failure = nil
        report = nil
        let path = host
        if !keepingChoices { choices = [:] }
        Task {
            let result = await Task.detached { engine.scan(host: path) }.value
            for group in Array(choices.keys) {
                if catalog.plan.components.filter({ $0.group == group }).map(\.path) !=
                    result.plan.components.filter({ $0.group == group }).map(\.path) {
                    choices[group] = nil
                }
            }
            catalog = result
            busy = false
        }
    }

    private func reset() {
        let confirmed = plan
        guard let engine, !busy, confirmed.attempts > 0 else { return }
        busy = true
        Task {
            do {
                report = try await Task.detached { try engine.reset(confirmed) }.value
            } catch {
                report = Report(attempts: [], issue: error.localizedDescription)
            }
            busy = false
        }
    }

    private func chooseHost() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.prompt = "Choose terminal or IDE"
        picker.message = "Choose the app you granted access to for Claude Code. This affects every tool using it."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        choices["host"] = nil
        host = url.path
        expanded.insert("host")
        scan(keepingChoices: true)
    }

    private func binding(_ group: String, _ permission: Permission) -> Binding<Bool> {
        Binding(get: { choices[group]?.contains(permission) == true }, set: { selected in
            if selected { choices[group, default: []].insert(permission) }
            else { choices[group]?.remove(permission) }
        })
    }

    private func agent(_ group: String) -> some View {
        let items = catalog.plan.components.filter { $0.group == group }
        let permissions = items.first?.services ?? []
        let count = choices[group]?.count ?? 0
        let name = group == "host" ? (items.first?.name ?? "Claude Code CLI") : titles[group]!
        let problem = catalog.unavailable[group]
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                if permissions.isEmpty {
                    Toggle(name, isOn: .constant(false)).disabled(true)
                    Spacer()
                    Text(problem != nil ? "Unavailable" : group == "host" ? "Shared host" : "Not found")
                        .foregroundStyle(.secondary)
                } else {
                    Toggle(name, sources: permissions.map { binding(group, $0) }, isOn: \.self)
                        .fontWeight(.medium)
                    Button {
                        if expanded.contains(group) { expanded.remove(group) } else { expanded.insert(group) }
                    } label: {
                        HStack {
                            Spacer()
                            if items.count > 1 { Text("\(items.count) components ·") }
                            Text("\(count) of \(permissions.count) selected")
                            Image(systemName: expanded.contains(group) ? "chevron.down" : "chevron.right").frame(width: 12)
                        }.contentShape(Rectangle()).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("Permissions for \(name)")
                }
                if group == "host" {
                    Button(host == nil ? "Choose App…" : "Change…") { chooseHost() }
                    if host != nil {
                        Button("Remove") { host = nil; choices["host"] = nil; scan(keepingChoices: true) }
                    }
                }
            }
            if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
            if expanded.contains(group) && !permissions.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 9) {
                    ForEach(permissions, id: \.self) { permission in
                        Toggle(permission.title, isOn: binding(group, permission))
                    }
                }.padding(.leading, 24)
            }
            if count > 0 || (group == "host" && host != nil) {
                if group == "host" {
                    Text("Shared app. This affects every tool using \(name), including tools unrelated to Claude Code.").foregroundStyle(.orange)
                } else if group == "claude-desktop" {
                    Text("May affect Quick Entry and Quick Write.").foregroundStyle(.secondary)
                } else if group == "chatgpt" || group == "codex" {
                    Text("May affect screenshots and Work with Apps.").foregroundStyle(.secondary)
                }
            }
        }.toggleStyle(.checkbox).padding(.vertical, 12)
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agents").bold()
                Spacer()
                Button("Select usual resets") {
                    choices = [:]
                    for item in catalog.plan.components where ["computer-use", "skydive"].contains(item.group) {
                        choices[item.group] = Set(item.services)
                    }
                }
                Button("Clear All") { choices = [:] }
            }.buttonStyle(.link)
            VStack(spacing: 0) {
                agent("computer-use")
                Divider()
                agent("skydive")
            }.panel()
            Text("Main apps and shared hosts").bold().padding(.top, 5)
            VStack(spacing: 0) {
                agent("chatgpt")
                Divider()
                agent("codex")
                Divider()
                agent("claude-desktop")
                Divider()
                agent("host")
            }.panel()
            if !catalog.warnings.isEmpty {
                DisclosureGroup("Scan notes") {
                    Text(catalog.warnings.joined(separator: "\n")).textSelection(.enabled)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(report == nil ? "Choose permissions to reset" : "Reset results").font(.title2.bold())
                    Text(report == nil ? "Checkmarks select resets. Current access is unknown. Resetting clears saved approvals and denials." : "Each attempt covers one permission for one component.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }.padding(.horizontal, 24).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let failure { Text(failure).foregroundStyle(.red) }
                    if let report {
                        if let issue = report.issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
                        results(report)
                        Button("Show Details") { details = true }
                    } else {
                        selection
                    }
                    if needsReview {
                        Label(report == nil ? "Decodex can’t verify all System & App Protection Override approvals on macOS 27.3 or later." :
                              "Check System Settings → Privacy & Security → System & App Protection Override for remaining approvals.",
                              systemImage: "exclamationmark.triangle")
                    }
                }.padding(.horizontal, 26).padding(.bottom, 12).disabled(busy)
            }
            Divider()
            HStack {
                Button("Scan Again", systemImage: "arrow.clockwise") { scan() }.labelStyle(.iconOnly).help("Scan again and clear selections")
                if busy { ProgressView().controlSize(.small) }
                else { Text("\(plan.attempts) reset attempt\(plan.attempts == 1 ? "" : "s") · \(plan.components.count) component\(plan.components.count == 1 ? "" : "s")").foregroundStyle(.secondary) }
                Spacer()
                Button(report == nil ? "Cancel" : "Done") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                if report == nil {
                    Button("Review Reset…") { review = true }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction).disabled(plan.attempts == 0)
                }
            }.padding(.horizontal, 22).padding(.vertical, 14).disabled(busy)
        }
        .frame(width: 590, height: 558)
        .task { scan() }
        .sheet(isPresented: $review) {
            Details(plan: plan, report: nil, needsReview: needsReview, confirm: reset)
        }
        .sheet(isPresented: $details) {
            Details(plan: plan, report: report, needsReview: needsReview, confirm: nil)
        }
    }
    private func results(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("\(report.count("success")) succeeded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Divider()
            Label("\(report.count("unknown")) failed because macOS didn’t recognize the bundle ID", systemImage: "questionmark.circle")
            Divider()
            Label("\(report.count("error")) failed for other reasons", systemImage: "exclamationmark.triangle")
            Text("Show Details lists reported results. A successful command can also mean there was no saved decision.").foregroundStyle(.secondary)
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
    let needsReview: Bool
    let confirm: (() -> Void)?
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(confirm == nil ? "Component details" : "Review \(plan.attempts) reset attempt\(plan.attempts == 1 ? "" : "s")").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.components) { item in
                        Text(item.name).bold()
                        Text(item.services.map(\.title).joined(separator: ", ")).foregroundStyle(.blue)
                        Text(item.id).font(.system(.body, design: .monospaced))
                        Text(item.path).foregroundStyle(.secondary)
                        if let report {
                            let missing = item.services.filter { permission in
                                !report.attempts.contains { $0.id == item.id && $0.service == permission.rawValue }
                            }
                            if !missing.isEmpty {
                                Text("No result for " + missing.map(\.title).joined(separator: ", ")).foregroundStyle(.secondary)
                            }
                            ForEach(report.attempts.filter { $0.id == item.id }, id: \.service) { attempt in
                                Text("\(attempt.service) — \(attempt.outcome == "unknown" ? "unrecognized bundle ID" : attempt.outcome)").bold()
                                if !attempt.message.isEmpty { Text(attempt.message).font(.callout) }
                            }
                        }
                        Divider()
                    }

                }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let confirm {
                Text("Finish active sessions first. This clears allow and deny decisions for all copies sharing each bundle ID. macOS may ask again.")
                if plan.components.contains(where: { ["chatgpt", "codex"].contains($0.group) }) {
                    Text("Main app resets may affect screenshots and Work with Apps.")
                }
                if let host = plan.components.first(where: { $0.group == "host" }) {
                    Text("Resetting \(host.name) affects every tool using that app.").bold()
                }
                if plan.components.contains(where: { $0.group == "claude-desktop" }) {
                    Text("Claude Desktop resets may affect Quick Entry and Quick Write.")
                }
                if needsReview { Text("Verify System & App Protection Override in System Settings afterward.") }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Reset Permissions", role: .destructive) { dismiss(); confirm() }
                }
            } else {
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            }
        }.padding(22).frame(width: 550, height: 460)
    }
}
