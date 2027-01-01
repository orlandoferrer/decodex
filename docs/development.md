# Development and testing

Start with the [build instructions](../README.md#mac-app). Run the following checks from the repository root on macOS as a non-root user. The test suite requires Python 3. Building the app and testing the Swift engine require the Swift compiler.

```bash
bash -n decodex.sh
bash -n build-app.sh
python3 -m unittest discover -s tests -v
```

[The Python suite](../tests/test_decodex.py) creates temporary app bundles and redirects discovery to fixture directories. It replaces the path to `/usr/bin/tccutil` in a temporary script copy with a mock. The production script has no reset command override. When Swift is available, the suite compiles [EngineCheck.swift](../tests/EngineCheck.swift) with the app’s engine and runs it against that same mock.

The tests cover discovery, custom paths, deduplication, missing and malformed bundles, cancellation, service scope, stale confirmations, and mixed results. The startup test records every command issued by `Engine.scan()`, checks for `--diagnose` on each one, verifies the row labels as fixtures change, and requires zero reset attempts. Cua fixtures isolate `PATH`, the user’s CLI directory and both Applications directories. A sentinel checks that discovery never executes the mock CLI. The suite also changes a CLI symlink between review and confirmation to ensure the new owner cannot receive the old plan. Tests do not verify live permission changes or drive the SwiftUI controls.

## Verify the app bundle

Quit any running development copy first. [The build script](../build-app.sh) replaces `build/Decodex.app`, including its bundled script. It generates the [icon](../macos/Icon.swift), compiles for the current architecture, and applies an ad hoc signature. The output is a local build without notarization.

```bash
./build-app.sh
codesign --verify --strict --verbose build/Decodex.app
cmp decodex.sh build/Decodex.app/Contents/Resources/decodex.sh
```

For a manual check without changing permissions, run the following commands.

```bash
bash decodex.sh --diagnose
bash decodex.sh --diagnose --include-main-apps
bash decodex.sh --diagnose --select cua:all
open build/Decodex.app
```

On launch, look for **Scan complete** in the footer. Check that missing apps remain visible and disabled, including the Cua CLI, and that nothing is checked. With no Cua apps installed, **Select Cua only** should be disabled and the manual app picker should still work.

In the GUI, choose **Select usual resets** and then **Review Reset…**. Compare the selected pairs with the first preview. Cancel, select the installed main apps too, and compare with the second preview. Cancel again. Try selecting only Skydive’s Microphone and check that Automation is absent. Confirming in a normal build runs real commands.

If Cua is installed, choose **Select Cua only** and compare the discovered Cua rows with the third preview. Check that a CLI bundled in Spaces has a single owner and a standalone CLI never selects a shared host. Select one Cua permission, review and cancel. **Select usual resets** must clear all Cua selections. With no supported Cua installation, the third command should exit 3 without attempting a reset.

## Swift and Bash interface

[Decodex.swift](../macos/Decodex.swift) owns the checkboxes, review sheet and results. [Engine.swift](../macos/Engine.swift) runs the bundled [Bash script](../decodex.sh) off the main thread.

1. On launch and rescan, check each automatic group independently using `--gui --diagnose --select AGENT:all`. Swift renders the same group lists even when the reset plan is empty. Exit 3 means there is no resettable app for the group. For a standalone Cua command, the accompanying diagnostic prompts manual review. Other discovery errors disable the affected row with diagnostics. The shared host and manual Cua app require separate explicit paths. A CLI that shares an app ID points to the existing row and adds no reset attempts.
2. Each component record has four NUL-terminated fields in order — group, bundle ID, physical path and space-separated service names. Swift filters the supported services using the selected checkboxes.
3. On confirmation, Swift supplies the selected records on stdin and matching `--select` arguments. Bash rediscovers the selected groups and compares the exact ordered bytes before executing. A changed ID, path, service or helper list stops the run.
4. Each result contains four NUL-terminated fields — bundle ID, service, outcome (`success`, `unknown`, or `error`) and command output. Swift verifies the ordered pairs and exit status. It retains the valid prefix of incomplete responses and leaves unreported attempts unresolved.

Use mocked resets for regression tests. Test live System & App Protection Override behavior separately on macOS 27.3 or later before making any claims about revocation.
