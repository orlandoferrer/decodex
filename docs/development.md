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

Compare **Show Details** with each preview, switching **Include main ChatGPT and Codex apps** on for the second comparison. Use the same runtime directory for both interfaces. Choose **Reset Permissions…** and then **Cancel** in the confirmation dialog. Confirming the reset in a normal build runs real commands.

## Swift and Bash interface

[Decodex.swift](../macos/Decodex.swift) owns the window, confirmation, and results. [Engine.swift](../macos/Engine.swift) runs the bundled [Bash script](../decodex.sh) on a background task. The internal `--gui` option is for communication between the two. Use the [public CLI options](../README.md#command-line) for terminal sessions.

1. The initial scan uses `--gui --diagnose`. Each record contains a group (`computer`, `skydive`, or `main`), bundle ID, and resolved path. Every field ends with a NUL byte so paths can contain whitespace and newlines.
2. After confirmation, the engine sends the original scan bytes on standard input to a fresh `--gui` invocation. Both calls use the same main-app option. Bash compares the complete ordered records byte for byte before starting any reset. Empty, truncated, extended, or changed input stops the run.
3. Bash returns four NUL-terminated fields per attempt on standard output. These are the bundle ID, service, outcome (`success`, `unknown`, or `error`), and command output. Discovery warnings and diagnostics use standard error.
4. The engine expects one result per service and component. Exit status 0 indicates all attempts succeeded. Status 1 with a complete mixed or failed report still produces a results screen. Missing or incomplete results require review because some commands may already have run.

When changing permission scope, keep the Bash service list, Swift attempt count, displayed labels, [discovery guide](discovery.md), and regression tests in sync.
