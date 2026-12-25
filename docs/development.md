# Development and testing

Start with the [build instructions](../README.md#mac-app). Run the following checks from the repository root on macOS as a non-root user. The test suite requires Python 3. Building the app and testing the Swift engine require the Swift compiler.

```bash
bash -n decodex.sh
bash -n build-app.sh
python3 -m unittest discover -s tests -v
```

[The Python suite](../tests/test_decodex.py) creates temporary app bundles and redirects discovery to fixture directories. It replaces the path to `/usr/bin/tccutil` in a temporary script copy with a mock. The production script has no reset command override. When Swift is available, the suite compiles [EngineCheck.swift](../tests/EngineCheck.swift) with the app’s engine and runs it against that same mock.

The tests cover discovery, custom paths, deduplication, missing and malformed bundles, cancellation, service scope, stale confirmations, and mixed results. They do not verify live permission changes or drive the SwiftUI controls.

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
open build/Decodex.app
```

In the GUI, choose **Select usual resets** and then **Review Reset…**. Compare the selected pairs with the first preview. Cancel, select the installed main apps too, and compare with the second preview. Cancel again. Try selecting only Skydive’s Microphone and check that Automation is absent. Confirming in a normal build runs real commands.

## Swift and Bash interface

[Decodex.swift](../macos/Decodex.swift) owns the checkboxes, review sheet and results. [Engine.swift](../macos/Engine.swift) runs the bundled [Bash script](../decodex.sh) off the main thread.

1. Scan groups independently using `--gui --diagnose --select AGENT:all`. Exit 3 indicates a missing agent. Other discovery errors disable the affected row with diagnostics. The terminal host requires an explicit path.
2. Each component record has four NUL-terminated fields in order — group, bundle ID, physical path and space-separated service names. Swift filters the supported services using the selected checkboxes.
3. On confirmation, Swift supplies the selected records on stdin and matching `--select` arguments. Bash rediscovers the selected groups and compares the exact ordered bytes before executing. A changed ID, path, service or helper list stops the run.
4. Each result contains four NUL-terminated fields — bundle ID, service, outcome (`success`, `unknown`, or `error`) and command output. Swift verifies the ordered pairs and exit status. It retains the valid prefix of incomplete responses and leaves unreported attempts unresolved.

Use mocked resets for regression tests. Test live System & App Protection Override behavior separately on macOS 27.3 or later before making any claims about revocation.
