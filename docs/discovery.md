# How Decodex finds components

The [Mac app and CLI](../README.md) use the same discovery code in [decodex.sh](../decodex.sh). Decodex reads bundle IDs from installed app metadata. It cannot determine whether a component currently has a permission or find decisions for uninstalled apps.

## Search locations

The runtime directory defaults to `$HOME/.codex`. A nonempty `CODEX_HOME` in the launching process’s environment overrides it. Standard desktop apps are named `ChatGPT.app` or `Codex.app` and installed directly in `/Applications` or `~/Applications`.

| Component | Search order |
| --- | --- |
| Computer Use | Look for `computer-use/Codex Computer Use.app` in the runtime directory. If absent, look inside desktop apps under `Contents/Resources/cua_node/lib/node_modules/@oai/sky/Codex Computer Use.app`. |
| Computer Use helpers | Traverse nested `.app` and `.xpc` bundles under the selected Computer Use installation. |
| Skydive | Check both `skydive/Skydive.app` in the runtime directory and `Contents/Resources/Skydive.app` inside each desktop app. |
| Skydive helper | Check `Contents/SharedSupport/SkydiveHelper.app` inside each Skydive installation. |
| Main apps | Include the desktop app IDs only when selected in the app, explicitly selected in the CLI, or requested using `--include-main-apps` or `--main-app PATH`. |
| Claude Desktop | Check `/Applications/Claude.app` and `~/Applications/Claude.app` for `com.anthropic.claudefordesktop`. Skip nested bundles. |
| Claude Code CLI host | Use only a user-selected terminal or IDE app. The path determines the bundle ID. Decodex cannot verify which app the user previously authorized. |

The CLI options `--app` and `--skydive-app` each replace automatic discovery for that runtime only. Each `--main-app` path adds a desktop app to check for bundled runtimes as well as its own ID. Automatic desktop app discovery remains enabled.

## Identity checks

- Decodex resolves root paths, including relative paths, trailing `/.`, and symlinks. Computer Use traversal does not follow nested symlinks.
- A required app needs a readable, valid `CFBundleIdentifier`. Malformed nested Computer Use helpers are skipped and reported. If discovery finds no valid targets, the run stops.
- Decodex expects `com.openai.sky.dive` for Skydive and `com.openai.sky.dive.agent` for its helper, based on build 26.1212.21740 from [OpenAI’s macOS release feed](https://persistent.oaistatic.com/codex-app-prod/appcast.xml). An unexpected ID on either discovered bundle stops the run.
- Decodex displays the first path found for each unique ID. **Copies sharing a bundle ID cannot be reset independently by path.** The path controls discovery. The reset command addresses the service and ID.

## Reset scope

Each selection applies to all IDs in its group. All groups support `Accessibility` and `ScreenCapture` (Screen Recording). OpenAI groups also support `AppleEvents` (Automation). Only the two Skydive IDs support `Microphone` for voice. [OpenAI’s Skydive setup guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) describes the feature’s permissions. Decodex attempts the same selected services for the helper even when it has no separate grant.

Decodex uses only these named services. It does not uninstall apps, disable macOS security protections, or perform an unrestricted reset of all permissions.
