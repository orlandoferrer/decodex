# Decodex

> [!WARNING]
> **macOS 27.3** — Decodex hasn’t been tested with the [new permission settings introduced in macOS 27.3](https://developer.apple.com/news/?id=oqng0zjk). We haven’t verified whether resetting Accessibility also clears per-app approvals under System & App Protection Override.

Decodex clears saved macOS permission decisions for Computer Use, Skydive, and their helpers after a session. Use the [Mac app](#mac-app) for a guided reset or the [command line](#command-line) to specify custom installation paths. Both use the same Bash script and ask once before resetting.

<img src="docs/decodex.png" width="590" alt="Decodex showing six components found, Computer Use and Skydive permissions, and the main apps switch turned off">

## What gets reset

| Component | Included by default | Permissions |
| --- | --- | --- |
| Computer Use and its helpers | Yes | Accessibility, Screen Recording, Automation |
| Skydive and SkydiveHelper | Yes | Accessibility, Screen Recording, Automation, Microphone |
| Main ChatGPT and Codex apps | No | Accessibility, Screen Recording, Automation |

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

1. Make sure any active Computer Use or Skydive sessions have finished. Run Decodex as your normal user, without `sudo`.
2. Open Decodex. It scans automatically. Turn on **Include main ChatGPT and Codex apps** if needed. Changing the switch triggers a fresh scan.
3. Choose **Show Details** to review component names, bundle IDs, paths, and any discovery warnings. The count reflects installed components, regardless of which permissions they hold.
4. Choose **Reset Permissions…** and confirm once. Opening the app, scanning, and canceling leave permissions unchanged.
5. Review [the results](#reading-the-results). **Show Details** now includes the original output for each attempt. Choose **Done** to quit or use the circular arrow to scan again.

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
| `--diagnose` | Preview the selected components without a prompt or reset. |
| `--include-main-apps` | Add main ChatGPT and Codex apps in standard locations. |
| `--app PATH` | Use a specific Computer Use installation. Skydive discovery stays enabled. |
| `--skydive-app PATH` | Use a specific Skydive installation. Computer Use discovery stays enabled. |
| `--main-app PATH` | Add a main app at a custom path. Repeat for multiple paths. Also enables standard main-app discovery. |
| `--verbose` | Show the original command output for each reset in this run. |
| `--help`, `-h` | Show usage and exit. |

Automation is always included. The former `--automation` option has been removed.

### Examples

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

Each attempt covers **one permission for one bundle ID**. For example, four Computer Use components and two Skydive components produce 20 attempts. The number of components varies by installation.

| Result | Meaning |
| --- | --- |
| Succeeded | macOS completed the command. The component may have had no saved decision. |
| Unrecognized bundle ID | macOS reported “No such bundle identifier.” The helper can exist on disk even when macOS cannot resolve its ID. That attempt failed. |
| Other error | The command failed for another reason. Check **Show Details** in the app or use `--verbose` in the CLI. |
| Skipped helper | Decodex could not read a valid bundle ID. No reset was attempted for that helper. |

The CLI reports results by component and prints a summary such as `Reset summary: 3 succeeded, 9 failed (12 attempted).` Both failure categories count toward the total. Any failed attempt produces a nonzero exit status. Successful attempts still stand. **Running the CLI again with `--verbose` repeats the resets** after confirmation.

## Troubleshooting

- **A component is missing.** Either Computer Use or Skydive can run alone. Check [discovery locations](docs/discovery.md) and use the circular arrow to scan again. For custom paths, use the CLI. A `CODEX_HOME` set only in your terminal may be unavailable to an app opened from Finder.
- **The components changed.** The app checks the confirmed list again before the first reset. If it differs, no resets run. Choose **Scan Again**, review the new list, and confirm.
- **Discovery stopped.** Check the app path and bundle metadata in the error. An invalid explicit path, unreadable required bundle ID, unexpected Skydive ID, or failed traversal stops the run before resetting.
- **Results are incomplete.** Some resets may already have run. Review the error before trying again.
- **The app behaves differently after an update.** Rebuild the app and verify that you opened the updated copy.

## Ideas for future releases

These ideas are open for consideration. None are scheduled.

- [ ] **Running app warnings** — Warn before resetting permissions for apps that are still open.
- [ ] **Selective resets** — Let users choose Computer Use and Skydive independently, with both selected by default.
- [ ] **Retry failed resets** — Retry only failed attempts, skipping unrecognized bundle IDs and earlier successes.
- [ ] **Menu bar access** — Open Decodex from the macOS menu bar.
- [ ] **Session reminders** — Investigate whether session endings can be detected reliably before offering an optional reminder to reset permissions.
- [ ] **Local reset history** — Keep an optional record of past attempts and results on the Mac.
- [ ] **Claude Code** — Investigate resetting [Computer Use permissions](https://code.claude.com/docs/en/computer-use) for Claude Desktop and the CLI. Check how resetting Accessibility and Screen Recording would affect other tools that share the same terminal.
- [ ] **Gemini** — Investigate which macOS permissions Gemini Computer Use requires, which apps hold them, and how Decodex could reset them without affecting other tools.
- [ ] **Other AI assistants** — Explore opt-in permission resets for additional AI assistants.

## Development

See [Development and testing](docs/development.md) for build verification, the Swift–Bash interface, and tests that use a mock reset command.

## License

MIT. See [LICENSE](LICENSE).

An independent project, not affiliated with or endorsed by OpenAI.
