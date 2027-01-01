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
| Cua Driver, Spaces and standalone Spacesd | Check the [named app bundles](#cua-bundles-and-commands) in `/Applications` and `~/Applications`. Only include their own IDs. |
| Cua CLI | Resolve the `cua` executable to a supported enclosing app, when one exists. |
| Other Cua app | Use the single app selected in the picker or with `--cua-app PATH`. Its bundle ID must start with `com.trycua.`. |
| Shared CLI host | Use only a user-selected terminal or IDE app. The path determines the bundle ID. Decodex cannot verify which app the user previously authorized. |

The CLI options `--app` and `--skydive-app` each replace automatic discovery for that runtime only. Each `--main-app` path adds a desktop app to check for bundled runtimes as well as its own ID. Automatic desktop app discovery remains enabled.

## Cua bundles and commands

The Cua project is independent of OpenAI’s Computer Use runtime. Decodex checks the following names and exact identifiers for automatic discovery. A mismatched identifier stops the selected scan. Old IDs are included only when a matching bundle is installed.

| Selection | App name | Accepted bundle IDs |
| --- | --- | --- |
| `cua-driver` | `CuaDriver.app` | `com.trycua.driver`, `com.trycua.cuadriver` |
| `cua-driver` | `CuaDriverRs.app` | `com.trycua.cuadriverrs` |
| `cua-driver` | `CuaDriverLocal.app` | `com.trycua.driver.local` |
| `cua-spaces` | `Cua Spaces.app` | `com.trycua.spaces.macos` |
| `cua-spaces` | `Cua Spaces Local.app` | `com.trycua.spaces.macos.local`, `com.trycua.spaces.local` |
| `cua-spacesd` | `Cua Spacesd.app` or `Cua Env Driver.app` | `com.trycua.cua-env-driver` |

The [driver installer](https://github.com/trycua/cua/blob/main/libs/cua-driver/scripts/_install-rust.sh) links `cua-driver` to the executable inside `CuaDriver.app`. The [older release IDs](https://cua.ai/docs/cua-driver/guides/troubleshoot) and [local build](https://github.com/trycua/cua/blob/main/libs/cua-driver/scripts/_install-local-rust.sh) can have separate decisions. The [Spaces channel definitions](https://github.com/trycua/cua/blob/main/libs/cua/crates/cua-home/src/channel.rs) and [standalone service manifest](https://github.com/trycua/cua/blob/main/libs/cua-spacesd/packaging/macos/Info.plist) distinguish app IDs from service labels.

Decodex also checks `cua-driver`, `cua-spacesd` and `cua` on the process’s `PATH`, then in `~/.local/bin`. Finder can have a different `PATH` from your terminal. The first executable for each command takes precedence. Decodex resolves symlinks without running the command. A target must resolve to `*.app/Contents/MacOS/<command>` with a matching app ID.

- For `cua-spacesd`, Decodex also checks `$CUA_HOME/host/bin/cua-spacesd`, normally [`~/.cua/host/bin/cua-spacesd`](https://github.com/trycua/cua/blob/main/libs/cua/crates/cua-host/src/service.rs). A standalone service without an app bundle needs manual review.
- For `cua-cli`, Decodex also checks `Cua Spaces.app/Contents/MacOS/cua` in the standard app directories. It accepts a Spaces ID above or an enclosing app whose actual `CFBundleIdentifier` is `com.trycua.cua`. The [bundled executable’s signing identifier](https://github.com/trycua/cua/blob/main/apps/cua-spaces-macos/scripts/build-release.sh) alone is insufficient.

`cua:all` combines the available automatic targets. A standalone executable receives a diagnostic and no reset. If no supported apps are found, discovery stops. The CLI never assumes a terminal or IDE owns the permission. For an unlisted location, use the Cua app picker or `--cua-app PATH --select cua-app:all`. The manual picker checks the ID namespace only. These metadata checks do not authenticate the software publisher.

## Identity checks

- Decodex resolves root paths, including relative paths, trailing `/.`, and symlinks. Computer Use traversal does not follow nested symlinks.
- A required app needs a readable, valid `CFBundleIdentifier`. Malformed nested Computer Use helpers are skipped and reported. If discovery finds no valid targets, the run stops.
- Decodex expects `com.openai.sky.dive` for Skydive and `com.openai.sky.dive.agent` for its helper, based on build 26.1212.21740 from [OpenAI’s macOS release feed](https://persistent.oaistatic.com/codex-app-prod/appcast.xml). An unexpected ID on either discovered bundle stops the run.
- Decodex displays the first path found for each unique ID. **Copies sharing a bundle ID cannot be reset independently by path.** The path controls discovery. The reset command addresses the service and ID.

## Reset scope

Each selection applies to all IDs in its group. All groups support `Accessibility` and `ScreenCapture` (Screen Recording). OpenAI groups and Cua apps other than standalone Spacesd also support `AppleEvents` (Automation). Cua lists these three services in its [driver reset instructions](https://cua.ai/docs/cua-driver/guides/troubleshoot), and [Spaces declares Automation for App Teleport](https://github.com/trycua/cua/blob/main/apps/cua-spaces-macos/Support/Info.plist). Cua Driver can [report Input Monitoring without requesting it](https://cua.ai/docs/cua-driver/reference/mcp-tools/batch-recording-and-settings). Decodex leaves Input Monitoring and Local Network unchanged.

Only the two Skydive IDs support `Microphone` for voice. [OpenAI’s Skydive setup guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) describes the feature’s permissions. Decodex attempts the same selected services for the helper even when it has no separate grant.

Decodex uses only these named services. It does not uninstall apps, disable macOS security protections, or perform an unrestricted reset of all permissions.
