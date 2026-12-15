# decodex

Decodex resets macOS permission decisions for Computer Use and Skydive after a session. It includes their helpers by default. Resetting the main ChatGPT/Codex apps requires an explicit option.

This is an early version. Discovery and the interaction flow still need refinement.

## Requirements

- macOS, with its included Bash 3.2 and command-line tools.
- Computer Use, Skydive, or a ChatGPT/Codex app with the main-app option enabled.
- Run as your normal logged-in user, without `sudo`.

No additional packages are required.

## Usage

Clone this repository, enter its directory, and run:

```bash
bash decodex.sh
```

Running without arguments also displays a reminder of optional parameters for a later run, including `--include-main-apps` and `--diagnose`.

By default, decodex checks the following locations.

- **Computer Use** — `${CODEX_HOME:-$HOME/.codex}/computer-use/Codex Computer Use.app` and its nested apps and XPC services. If the managed copy is absent, decodex checks the desktop app’s bundled copy under `Contents/Resources/cua_node/lib/node_modules/@oai/sky/`.
- **Skydive** — `${CODEX_HOME:-$HOME/.codex}/skydive/Skydive.app` and `Contents/Resources/Skydive.app` inside ChatGPT or Codex in `/Applications` or `~/Applications`. The script checks the Skydive app and its nested `Contents/SharedSupport/SkydiveHelper.app` against the IDs in OpenAI’s [macOS release feed](https://persistent.oaistatic.com/codex-app-prod/appcast.xml) build 26.1212.21740. It stops before confirmation if a discovered Skydive identity is unexpected.

Finding a component inside ChatGPT does not include the parent app in the reset. If Skydive is missing, decodex says so and continues with any remaining targets. To specify a Skydive installation instead of the default locations, run `bash decodex.sh --skydive-app "/path/to/Skydive.app"`. This option leaves Computer Use discovery enabled.

To also reset main apps named `ChatGPT.app` or `Codex.app` directly in `/Applications` and `~/Applications`, opt in with:

```bash
bash decodex.sh --include-main-apps
```

Decodex reads bundle IDs from app metadata, displays the first path found for each distinct ID, and asks once for the full list. No manual selection is required.

Either runtime can be used alone. If no valid identities are found or an explicit path is invalid, the script exits without resetting anything.

When requested main apps are absent, decodex reports this before confirmation. Missing or invalid metadata on a required app stops the run. Malformed nested Computer Use helpers are listed as skipped.

Every listed identity gets these resets.

- Accessibility (`Accessibility`)
- Screen Recording (`ScreenCapture`)
- Automation (`AppleEvents`)

For Skydive (`com.openai.sky.dive`) and its helper (`com.openai.sky.dive.agent`), decodex also runs `tccutil reset Microphone` with the corresponding ID. [OpenAI’s setup guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) lists microphone access for voice, screen recording, and control through Accessibility or Device Control and Data Access. The helper receives the same scoped attempts as Skydive even if it has no separate grant. Decodex leaves the main ChatGPT/Codex microphone decisions unchanged even with `--include-main-apps`. Automation remains part of decodex’s existing policy.

Enter `y` or `yes` to proceed, or press Enter to cancel. Automation is always included; the former `--automation` flag has been removed. Reset mode requires an interactive terminal.

List discovered identities without changing permissions:

```bash
bash decodex.sh --diagnose
```

Supply a different Computer Use installation path (main apps still require opt-in):

```bash
bash decodex.sh --app "/path/to/Codex Computer Use.app"
```

Add main apps installed elsewhere or renamed on disk using `--main-app`. This option is repeatable, implies `--include-main-apps`, and adds the supplied paths to automatic main-app discovery:

```bash
bash decodex.sh --main-app "/Volumes/Apps/ChatGPT.app" --main-app "/path/to/Codex.app"
```

You can combine these options with `--diagnose` to preview every target.

Reset results are grouped by component, with successful and failed service counts and a distinction between unrecognized bundle IDs and other errors. To also show the original command output for each service, use:

```bash
bash decodex.sh --verbose
```

`--verbose` can be combined with the other options and still uses one confirmation. Running again with it attempts the resets again; it does not retrieve output from an earlier run.

Relative paths, paths ending in `/.`, and symlinks to the root application are resolved before discovery. Nested symlinks are not followed. If directory traversal fails, the script stops before confirmation and resets nothing.

Run `bash decodex.sh --help` for all options.

## What resetting means

The script uses macOS `tccutil reset` with a specific service and bundle ID. It forgets stored allow **and deny** decisions. It does not grant access, explicitly toggle System Settings switches, or prevent Codex from requesting permission again. macOS may prompt again the next time the component requests access.

End the session and quit Skydive and Computer Use before resetting. If including main apps, quit ChatGPT/Codex too. Restart them afterward if necessary. The script reports failures by component and returns a nonzero exit status if any reset fails. Resetting the main app's permissions can also affect features outside Computer Use, such as screenshots and Work with Apps.

Every completed reset run ends with counts of successful, failed, and attempted resets, for example: `Reset summary: 3 succeeded, 9 failed (12 attempted).` Each count represents one service/bundle-ID pair, based on the reset command's exit status; a successful command does not prove a permission had previously been granted.

If `tccutil` reports “No such bundle identifier,” the summary explains how many failed resets targeted IDs macOS could not find. A helper can exist on disk without macOS recognizing its ID for permission resets. Other failures are counted separately. Original error messages are shown with `--verbose`. Successful resets are still reported when other attempts fail. Skipped helpers are reported separately from attempted resets and are not counted as successes or failures.

## Current limitations

- Bundle discovery identifies installed components, not existing permission grants. The script attempts the listed resets for each discovered identity, including helpers that may have no stored decisions.
- Automatic main-app discovery is limited to the exact names and directories above. Use `--main-app` for other locations or names. The script does not search the whole disk or discover permission entries for uninstalled apps.
- The installation path limits discovery only. Resets target a service and bundle ID, so copies sharing a bundle ID cannot have their permissions reset independently by installation path.
- The script does not inspect or directly edit the TCC database, disable macOS security protections, or uninstall Codex.
- Actual permission resets have not been verified end to end. Tests use a mock reset command so they do not change macOS permissions.

## Development checks

On macOS, with Python 3 installed:

```bash
bash -n decodex.sh
python3 -m unittest discover -s tests -v
```

The tests create temporary application bundles and run a temporary copy of the script with `/usr/bin/tccutil` replaced by a mock. Automatic main-app discovery is redirected to fixture directories, so tests do not depend on apps installed on the test machine. They cover main apps being excluded by default, explicit opt-in, main apps and Computer Use together or separately, custom main-app paths, cross-installation duplicate IDs, equivalent application paths, symlink scope, traversal failures, missing option values, Skydive discovery and microphone scope, confirmation and cancellation, diagnostic mode, and reset failures. The production script has no command override for permission resets.

## License

MIT. See [LICENSE](LICENSE).

An independent project, not affiliated with or endorsed by OpenAI.
