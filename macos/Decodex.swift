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
                      "codex": "Codex", "claude-desktop": "Claude Desktop", "host": "Shared CLI host",
                      "cua-driver": "Cua Driver", "cua-spaces": "Cua Spaces", "cua-spacesd": "Standalone Cua Spacesd",
                      "cua-cli": "Cua CLI", "cua-app": "Other Cua app"]

struct ResetView: View {
    private enum Activity { case starting, scanning, ready, resetting }

    @State private var catalog = Catalog()
    @State private var choices = [String: Set<Permission>]()
    @State private var expanded: Set<String> = ["skydive"]
    @State private var host: String?
    @State private var cuaApp: String?
    @State private var showCua = true
    @State private var activity = Activity.starting
    @State private var review = false
    @State private var details = false
    @State private var report: Report?
    @State private var failure: String?
    private var busy: Bool { activity != .ready }
    private var plan: Plan { catalog.plan.selecting(choices) }
    private var needsReview: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
            && plan.components.contains { $0.services.contains(.accessibility) }
    }
    private var engine: Engine? {
        Bundle.main.url(forResource: "decodex", withExtension: "sh").map { Engine(script: $0) }
    }

    private func scan(keepingChoices: Bool = false) {
        guard activity == .starting || activity == .ready else { return }
        guard let engine else {
            failure = "Missing reset script. Rebuild Decodex."
            activity = .ready
            return
        }
        activity = .scanning
        failure = nil
        report = nil
        let path = host, cuaPath = cuaApp
        if !keepingChoices {
            choices = [:]
            showCua = true
        }
        Task {
            let result = await Task.detached { engine.scan(host: path, cuaApp: cuaPath) }.value
            for group in Array(choices.keys) {
                if catalog.plan.components.filter({ $0.group == group }) !=
                    result.plan.components.filter({ $0.group == group }) {
                    choices[group] = nil
                }
            }
            catalog = result
            activity = .ready
        }
    }

    private func reset() {
        let confirmed = plan
        guard let engine, !busy, confirmed.attempts > 0 else { return }
        activity = .resetting
        Task {
            do {
                report = try await Task.detached { try engine.reset(confirmed) }.value
            } catch {
                report = Report(attempts: [], issue: error.localizedDescription)
            }
            activity = .ready
        }
    }

    private func chooseApp(for group: String) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.prompt = "Choose App"
        picker.message = group == "host" ?
            "Choose the terminal or IDE that macOS lists for Claude Code or Cua. This affects every tool using it." :
            "Choose a Cua app with a com.trycua.* bundle ID. Only the selected app’s permissions will be listed."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        choices[group] = nil
        if group == "host" { host = url.path } else { cuaApp = url.path }
        expanded.insert(group)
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
        let manual = group == "host" || group == "cua-app"
        let path = group == "host" ? host : cuaApp
        let name = (manual ? items.first?.name : nil) ?? titles[group]!
        let reason = catalog.disabled[group]
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                if permissions.isEmpty {
                    Toggle(name, isOn: .constant(false))
                        .foregroundStyle(.secondary).disabled(true)
                    Spacer()
                    if let reason { Text(reason.label).foregroundStyle(.secondary) }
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
                if manual {
                    Button(path == nil ? "Choose App…" : "Change…") { chooseApp(for: group) }
                    if path != nil {
                        Button("Remove") {
                            if group == "host" { host = nil } else { cuaApp = nil }
                            choices[group] = nil
                            scan(keepingChoices: true)
                        }
                    }
                }
            }
            if case .unavailable(let problem) = reason {
                Text(problem).foregroundStyle(.red).textSelection(.enabled)
            }
            if expanded.contains(group) && !permissions.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 9) {
                    ForEach(permissions, id: \.self) { permission in
                        Toggle(permission.title, isOn: binding(group, permission))
                    }
                }.padding(.leading, 24)
            }
            if count > 0 || (group == "host" && host != nil) {
                if group == "host" {
                    Text("This affects every tool using \(name).").foregroundStyle(.orange)
                } else if group == "claude-desktop" {
                    Text("May affect Quick Entry and Quick Write.").foregroundStyle(.secondary)
                } else if group == "chatgpt" || group == "codex" {
                    Text("May affect screenshots and Work with Apps.").foregroundStyle(.secondary)
                } else if group == "cua-spaces" {
                    Text("Review Local Network separately in Privacy & Security.").foregroundStyle(.secondary)
                }
            }
        }.toggleStyle(.checkbox).padding(.vertical, 12)
    }

    private func agentRows(_ groups: [String]) -> some View {
        ForEach(groups, id: \.self) { group in
            if group != groups.first { Divider() }
            agent(group)
        }
    }

    private var cuaSection: some View {
        let cliOwner = catalog.plan.components.first { $0.group == "cua-cli" }
        let selected = plan.components.filter { $0.group.hasPrefix("cua-") }.count
        return DisclosureGroup(isExpanded: $showCua) {
            VStack(alignment: .leading, spacing: 0) {
                agentRows(Catalog.cuaGroups + ["cua-app"])
                if !catalog.cuaNotes.isEmpty {
                    Text(catalog.cuaNotes.joined(separator: "\n")).textSelection(.enabled)
                        .font(.callout).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
                Text(cliOwner.map { "The cua CLI selection applies to the whole \($0.name) app." } ??
                     "For the cua CLI, choose the app listed in Privacy & Security. Use Shared CLI host below for a terminal or IDE.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }.panel().padding(.top, 5)
        } label: {
            HStack {
                Text("Cua").bold()
                if selected > 0 { Text("· \(selected) selected").foregroundStyle(.secondary) }
            }
        }.padding(.top, 5)
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agents").bold()
                Spacer()
                Button("Select usual resets") { choices = catalog.plan.usualChoices }
                    .disabled(catalog.plan.usualChoices.isEmpty)
                Button("Select Cua only") {
                    choices = catalog.plan.cuaChoices
                    showCua = true
                }.disabled(catalog.plan.cuaChoices.isEmpty)
                Button("Clear All") { choices = [:] }.disabled(plan.attempts == 0)
            }.buttonStyle(.link)
            VStack(spacing: 0) {
                agentRows(Catalog.usualGroups)
            }.panel()
            cuaSection
            Text("Main apps and shared hosts").bold().padding(.top, 5)
            VStack(spacing: 0) {
                agentRows(Catalog.mainGroups + ["host"])
                Text("For Claude Code or Cua, choose a terminal or IDE only if macOS lists it as the permission owner.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }.panel()
            if !catalog.warnings.isEmpty {
                DisclosureGroup("Scan notes") {
                    Text(catalog.warnings.joined(separator: "\n")).textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch activity {
        case .starting, .scanning:
            ProgressView().controlSize(.small)
            Text("Scanning for installed apps…")
        case .resetting:
            ProgressView().controlSize(.small)
            Text("Resetting permissions…")
        case .ready:
            if failure != nil {
                Text("Scan failed")
            } else if plan.attempts == 0 {
                let count = catalog.availableCount
                Text("Scan complete · \(count) option\(count == 1 ? "" : "s") available")
            } else {
                Text("\(plan.attempts) reset attempt\(plan.attempts == 1 ? "" : "s") · \(plan.components.count) component\(plan.components.count == 1 ? "" : "s")")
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
                status.foregroundStyle(.secondary)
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
                if plan.includesCua {
                    Text("Stop Cua services first. This affects every client sharing the selected Cua apps.")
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
