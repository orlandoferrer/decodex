# Decodex

> [!WARNING]
> **macOS 27.3 and later** — Live resets haven’t been tested with the [new permission settings introduced in macOS 27.3](https://developer.apple.com/news/?id=oqng0zjk). When you select Accessibility, the app and CLI show a warning before resetting and a reminder afterward. The reset commands stay the same across versions.
>
> Even if every command succeeds, review **System Settings → Privacy & Security → System & App Protection Override**. Decodex cannot verify whether the Accessibility reset cleared per-app approvals. See [Apple’s instructions for reviewing or removing access](https://support.apple.com/en-us/149699).

Decodex clears saved macOS permission decisions for the apps and permissions you choose after a session. Use the [Mac app](#mac-app) for a guided reset or the [command line](#command-line) to specify custom installation paths. Both use the same Bash script and ask once before resetting.

<img src="docs/decodex.png" width="590" alt="Accessibility and Screen Recording selected for Computer Use and Skydive only">

## What gets reset

| Component | Usual CLI reset | Selectable permissions |
| --- | --- | --- |
| Computer Use and its helpers | Yes | Accessibility, Screen Recording, Automation |
| Skydive and SkydiveHelper | Yes | Accessibility, Screen Recording, Automation, Microphone |
| Main ChatGPT and Codex apps | No | Accessibility, Screen Recording, Automation |
| Claude Desktop | No | Accessibility, Screen Recording |
| Cua Driver | No | Accessibility, Screen Recording, Automation |
| Cua Spaces, including its bundled driver and CLI | No | Accessibility, Screen Recording, Automation |
| Standalone Cua Spacesd | No | Accessibility, Screen Recording |
| Other Cua app (explicit choice) | No | Accessibility, Screen Recording, Automation where supported |
| Shared CLI host for Claude Code or Cua (explicit choice) | No | Accessibility, Screen Recording |

**A reset clears both allow and deny decisions.** macOS may ask again the next time an app requests access. Decodex cannot permanently block requests. It uses macOS `tccutil reset` for each permission and bundle ID without editing the privacy database directly.

Finding a helper inside ChatGPT leaves the parent app out of the reset by default. Including the main apps can affect screenshots and Work with Apps. Their microphone decisions stay unchanged.

## Mac app

### Build and open

Use macOS 14 or later with Xcode or the Xcode Command Line Tools and a macOS 14 or newer SDK. If you already have the repository, run the last two commands from its root.

```bash
git clone https://github.com/orlandoferrer/decodex.git
cd decodex
./build-app.sh
open build/Decodex.app
```

For subsequent launches, double-click `build/Decodex.app` in Finder or copy it to Applications. The build script signs the app locally for your Mac’s architecture. It bundles a copy of [decodex.sh](decodex.sh). After updating the source, quit Decodex, rerun `./build-app.sh`, and replace any copy you moved to Applications.

### Reset after a session

1. Finish active sessions and open Decodex as your normal user. It runs a read-only `--diagnose` scan for each supported app at launch. **Scan complete** shows how many options are available. Nothing is selected or reset. The scan finds installed components and cannot tell which permissions are granted or denied.
2. Missing apps stay visible with a gray checkbox and **Not found**. **Unavailable** means Decodex couldn’t verify the app. Check an available agent to select all its supported permissions, or expand the row to choose individual permissions. A dash means some permissions are selected. Each selection covers all listed helpers for that agent.
3. **Select usual resets** selects only Computer Use and Skydive. **Select Cua only** selects only automatically discovered Cua apps. Both shortcuts stay visible and are disabled when there are no matching apps. A manual Cua app or shared host requires an individual selection. **Clear All** starts over. The circular arrow clears the selection and rescans after you install or remove an app.
4. Choose **Review Reset…** to inspect the exact components, paths, and permissions. Choose **Cancel** to edit your selections or **Reset Permissions** to confirm once. Scanning and reviewing leave permissions unchanged.
5. Review [the results](#reading-the-results). **Show Details** includes reported outcomes. A missing result after an interruption means the attempt may already have run.

### Claude and shared hosts

**Claude Desktop** targets the main app only. Resetting its permissions can affect Quick Entry and Quick Write. For **Claude Code CLI** or **Cua**, use **Shared CLI host → Choose App…** only if macOS lists your terminal or IDE as the permission owner. Decodex never guesses the host. **This resets the selected permissions for every tool sharing that app.** See [Anthropic’s CLI guidance](https://code.claude.com/docs/en/computer-use).

### Cua Driver and the cua CLI

The **Cua** section opens expanded even when no Cua apps are found. For the usual `cua-driver` install, select **Cua Driver**. Close clients using the driver and stop its daemon with `cua-driver stop` before resetting, as described in [Cua’s reset instructions](https://cua.ai/docs/cua-driver/guides/troubleshoot). Decodex never starts or stops Cua. All clients sharing that driver are affected.

The separate [`cua` CLI](https://cua.ai/docs/cua-cli/quickstart) can use different backends. Check **System Settings → Privacy & Security** to see which app macOS lists.

- **Cua Spaces** covers the [driver](https://github.com/trycua/cua/blob/main/apps/cua-spaces-macos/Sources/CuaSpacesMac/DriverLauncher.swift) and [host service](https://github.com/trycua/cua/blob/main/apps/cua-spaces-macos/Sources/CuaSpacesMac/ServiceLauncher.swift) it launches. When the CLI row says **Included with Cua Spaces**, select permissions on the Cua Spaces row.
- **Standalone Cua Spacesd** covers a separately installed service app. Use **Other Cua app → Choose App…** for a moved installation or another Cua app with a `com.trycua.*` bundle ID.
- **Review in System Settings** means Decodex found a command without a verified app for a [bundle-specific reset](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos). If macOS lists only the executable, review that entry manually. Decodex does not change permissions inside remote computers or virtual machines, sign you out of Cua, or stop running sessions.

**Local Network** is separate. If Cua Spaces has access, review **System Settings → Privacy & Security → Local Network**. On macOS 27.2 or later, [Apple documents removing the entry with the minus button](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy). Decodex leaves this setting unchanged.

## Command line

The CLI runs with the Bash 3.2 and utilities included with macOS. It requires no Swift build or extra packages. From the repository directory, preview the targets without changing permissions.

```bash
bash decodex.sh --diagnose
```

Once your Computer Use or Skydive session has finished, run the following in an interactive terminal as your normal user.

```bash
bash decodex.sh
```

Review the list, then enter `y` or `yes` to proceed. Press Enter to cancel. Running without arguments also prints an options reminder.

| Option | Effect |
| --- | --- |
| `--select AGENT:PERMISSION` | Replace the defaults with exactly the requested selections. Repeat to combine choices. |
| `--host-app PATH` | Supply one shared terminal or IDE app for `--select host:…`. |
| `--cua-app PATH` | Supply one Cua app for `--select cua-app:…`. |
| `--diagnose` | Preview the selected components without a prompt or reset. |
| `--include-main-apps` | Add main ChatGPT and Codex apps in standard locations. |
| `--app PATH` | Use a specific Computer Use installation. Skydive discovery stays enabled. |
| `--skydive-app PATH` | Use a specific Skydive installation. Computer Use discovery stays enabled. |
| `--main-app PATH` | Add a main app at a custom path. Repeat for multiple paths. Also enables standard main-app discovery. |
| `--verbose` | Show the original command output for each reset in this run. |
| `--help`, `-h` | Show usage and exit. |

### Select individual permissions

Agents are `computer-use`, `skydive`, `chatgpt`, `codex`, `claude-desktop`, `cua-driver`, `cua-spaces`, `cua-spacesd`, `cua-cli`, `cua-app`, and `host`. Use `accessibility`, `screen-recording`, `automation`, `microphone`, or `all` (all supported permissions for that agent). See the [scope table](#what-gets-reset) for valid combinations.

```bash
bash decodex.sh --select skydive:microphone
bash decodex.sh --select computer-use:accessibility --select skydive:screen-recording
bash decodex.sh --select claude-desktop:all --diagnose
bash decodex.sh --select host:accessibility --host-app /System/Applications/Utilities/Terminal.app --diagnose
```

Add `--diagnose` to preview any selection. Missing explicit agents, unsupported combinations, or mixing `--select` with `--app`, `--main-app`, `--skydive-app`, or `--include-main-apps` stops the run. Without `--select`, the CLI still includes Automation and defaults to Computer Use and Skydive.

### Reset Cua permissions

Use `cua:all` to select the installed Cua Driver, Cua Spaces, standalone Spacesd and supported app containing `cua`. Missing optional components are skipped. This shortcut never selects a shared host or sweeps up unrelated apps. The first command previews, and the second asks for confirmation.

```bash
bash decodex.sh --select cua:all --diagnose
bash decodex.sh --select cua:all
```

For a narrower scope, pick the matching command. Remove `--diagnose` when ready.

```bash
bash decodex.sh --select cua-driver:all --diagnose
bash decodex.sh --select cua-driver:accessibility --select cua-spaces:screen-recording --diagnose
bash decodex.sh --select cua-cli:all --diagnose
bash decodex.sh --select cua-spacesd:all --diagnose
bash decodex.sh --select cua-app:all --cua-app "/path/to/CuaDriver.app" --diagnose
```

`cua-cli` selects the enclosing Cua app, so the chosen permissions apply to the whole app. A standalone `cua` command alone cannot satisfy this selection. See [Cua Driver and the cua CLI](#cua-driver-and-the-cua-cli) for other permission owners.

### Existing CLI options

Preview the wider scope before including the main apps in a reset.

```bash
bash decodex.sh --diagnose --include-main-apps
bash decodex.sh --include-main-apps --verbose
```

Preview custom locations by replacing the example paths with your own. Omit any path option you want Decodex to discover automatically.

```bash
bash decodex.sh --diagnose \
  --app "/path/to/Codex Computer Use.app" \
  --skydive-app "/path/to/Skydive.app" \
  --main-app "/path/to/ChatGPT.app"
```

## Reading the results

Each attempt covers **one permission for one bundle ID**. For example, selecting only Accessibility and Screen Recording for four Computer Use components and two Skydive components produces 12 attempts. Selecting all supported permissions for the same components produces 20. The number of components varies by installation.

| Result | Meaning |
| --- | --- |
| Succeeded | macOS completed the command. The component may have had no saved decision. |
| Unrecognized bundle ID | macOS reported “No such bundle identifier.” The helper can exist on disk even when macOS cannot resolve its ID. That attempt failed. |
| Other error | The command failed for another reason. Check **Show Details** in the app or use `--verbose` in the CLI. |
| Skipped helper | Decodex could not read a valid bundle ID. No reset was attempted for that helper. |

The CLI reports results by component and prints a summary such as `Reset summary: 3 succeeded, 9 failed (12 attempted).` Both failure categories count toward the total. Any failed attempt produces a nonzero exit status. Successful attempts still stand. **Running the CLI again with `--verbose` repeats the resets** after confirmation.

## Troubleshooting

- **A component is missing.** Either Computer Use or Skydive can run alone. Check [discovery locations](docs/discovery.md) and use the circular arrow to scan again. For custom paths, use the CLI. A `CODEX_HOME` set only in your terminal may be unavailable to an app opened from Finder.
- **The components changed.** The app checks the confirmed list again before the first reset. If it differs, no resets run. Use the circular arrow, review the new list, and confirm.
- **Discovery stopped.** Check the app path and bundle metadata in the error. An invalid explicit path, unreadable required bundle ID, unexpected Skydive ID, or failed traversal stops the run before resetting.
- **Results are incomplete.** Some resets may already have run. Review the error before trying again.
- **The app behaves differently after an update.** Rebuild the app and verify that you opened the updated copy.

## Ideas for future releases

These ideas are open for consideration. None are scheduled.

- [ ] **Running app warnings** — Warn before resetting permissions for apps that are still open.
- [ ] **Retry failed resets** — Retry only failed attempts, skipping unrecognized bundle IDs and earlier successes.
- [ ] **Menu bar access** — Open Decodex from the macOS menu bar.
- [ ] **Session reminders** — Investigate whether session endings can be detected reliably before offering an optional reminder to reset permissions.
- [ ] **Local reset history** — Keep an optional record of past attempts and results on the Mac.
- [ ] **Gemini** — Investigate which macOS permissions Gemini Computer Use requires, which apps hold them, and how Decodex could reset them without affecting other tools.
- [ ] **Other AI assistants** — Explore opt-in permission resets for additional AI assistants.

## Development

See [Development and testing](docs/development.md) for build verification, the Swift–Bash interface, and tests that use a mock reset command.

## License

MIT. See [LICENSE](LICENSE).

An independent project, not affiliated with or endorsed by OpenAI.
