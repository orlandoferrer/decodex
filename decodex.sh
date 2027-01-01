#!/bin/bash
# Discover selected apps and reset only the requested macOS permission decisions.
# Compatible with the Bash 3.2 included with macOS. Never requires sudo.
set -euo pipefail
unset CDPATH

usage() {
  cat <<'EOF'
Usage: bash decodex.sh [--diagnose] [--verbose] [--app PATH] [--include-main-apps]
                      [--skydive-app PATH] [--main-app PATH ...]

Or: bash decodex.sh --select AGENT:PERMISSION [--select ...]
                    [--host-app PATH] [--cua-app PATH] [--diagnose] [--verbose]
Selections replace defaults. Agents: computer-use, skydive, chatgpt, codex,
claude-desktop, cua-driver, cua-spaces, cua-spacesd, cua-cli, cua-app, host.
Permissions: accessibility, screen-recording, automation, microphone (Skydive
only), all. Claude Desktop, standalone Spacesd and shared hosts support only
Accessibility and Screen Recording.
Example: bash decodex.sh --select skydive:microphone

--select cua:all  Select discovered Cua Driver, Spaces, Spacesd and bundled CLI.
--select cua-cli:all  Target the verified Cua app containing the cua command.
--cua-app PATH    Choose a Cua .app explicitly with --select cua-app:PERMISSION.
--host-app PATH   Choose a shared terminal or IDE with --select host:PERMISSION.
For the cua CLI, select the app shown in macOS Privacy & Security.
Example: bash decodex.sh --select cua:all --diagnose

By default target Computer Use, Skydive and their helpers. Ask once before resetting
Accessibility, Screen Recording and Automation, plus Microphone for Skydive.
--diagnose     List bundle identities only; change nothing.
--verbose      Show original reset command output for every service.
--skydive-app PATH  Specify a Skydive.app instead of automatic discovery.
--app PATH     Discover bundles inside a specific Computer Use .app.
--include-main-apps  Also discover and target the main ChatGPT/Codex apps.
--main-app PATH  Add a main app path; repeatable; implies --include-main-apps.
--help         Show this help.

With --include-main-apps, main apps are found in /Applications and
~/Applications. Bundle IDs are read from metadata. A missing default
Computer Use runtime is skipped; no main apps are targeted without opt-in.

Resetting forgets previous allow/deny decisions. It does not grant access or
toggle switches. macOS may ask again when Computer Use next requests access.
Finish any active sessions before resetting.
All discovered identities are targeted, even if they have no stored decision.
Discovery does not establish which bundle owns a particular TCC permission.
EOF
}

if [ "$#" -eq 0 ]; then
  cat <<'EOF'
Default run: reset permissions for Computer Use, Skydive and their helpers.
Optional parameters for another run:
  --select AGENT:PERMISSION  Replace defaults, e.g. --select skydive:microphone.
  --select cua:all     Target discovered Cua apps only, including a bundled CLI.
  --include-main-apps  Also reset permissions for ChatGPT/Codex.
  --diagnose           Preview targets without changing permissions.
  --verbose            Show original reset command output for every service.
  --skydive-app PATH   Use a different Skydive installation.
  --app PATH           Use a different Computer Use installation.
  --main-app PATH      Add a main app path (implies --include-main-apps).
  --help               Show full usage.
Example: bash decodex.sh --include-main-apps

EOF
fi

fail_usage() { echo "$1" >&2; exit 2; }
selection=" "
host_path=
cua_path=
gui=0
diagnose=0
verbose=0
explicit_app=0
skydive_path=
codex_dir="${CODEX_HOME:-$HOME/.codex}"
include_main_apps=0
main_apps=()
app_path="$codex_dir/computer-use/Codex Computer Use.app"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --gui) gui=1 ;;
    --select)
      [ "$#" -ge 2 ] || fail_usage 'Expected --select AGENT:PERMISSION.'
      agent=${2%%:*}
      permission=${2#*:}
      case "$agent" in
        computer-use|skydive|chatgpt|codex|claude-desktop|host|cua-driver|cua-spaces|cua-spacesd|cua-cli|cua-app) ;;
        cua) [ "$permission" = all ] || fail_usage 'Use cua:all or select a specific Cua component and permission.' ;;
        *) fail_usage "Unknown agent: $agent" ;;
      esac
      case "$permission" in
        all|accessibility|screen-recording) ;;
        automation) case "$agent" in host|claude-desktop|cua-spacesd) fail_usage "Unsupported selection: $2" ;; esac ;;
        microphone) [ "$agent" = skydive ] || fail_usage "Unsupported selection: $2" ;;
        *) fail_usage "Unsupported selection: $2" ;;
      esac
      selection+="$2 "
      shift ;;
    --host-app)
      [ "$#" -ge 2 ] && [ -z "$host_path" ] || fail_usage 'Specify one --host-app PATH.'
      case "$2" in *.app|*.app/) host_path=${2%/} ;; *) fail_usage 'Choose a terminal or IDE .app.' ;; esac
      shift ;;
    --cua-app)
      [ "$#" -ge 2 ] && [ -z "$cua_path" ] || fail_usage 'Specify one --cua-app PATH.'
      case "$2" in *.app|*.app/) cua_path=${2%/} ;; *) fail_usage 'Choose a Cua .app bundle.' ;; esac
      shift ;;
    --diagnose) diagnose=1 ;;
    --verbose) verbose=1 ;;
    --include-main-apps) include_main_apps=1 ;;
    --app|--main-app|--skydive-app)
      option=$1
      [ "$#" -ge 2 ] || { echo "$option requires a path." >&2; exit 2; }
      case "$2" in
        ''|-*) echo "$option requires a path. Prefix paths beginning with - with ./." >&2; exit 2 ;;
      esac
      if [ "$option" = --app ]; then
        app_path=$2
        explicit_app=1
      elif [ "$option" = --skydive-app ]; then
        skydive_path=$2
      else
        main_apps+=("$2")
        include_main_apps=1
      fi
      shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[ "$(uname -s)" = Darwin ] || { echo 'This script requires macOS.' >&2; exit 1; }
[ "${EUID}" -ne 0 ] || { echo 'Run as your normal logged-in user, without sudo.' >&2; exit 1; }

# Selections are a closed vocabulary, never arbitrary tccutil arguments.
selected() { [[ "$selection" == *" $1:"* ]]; }
if [ "$selection" != " " ]; then
  [ "$include_main_apps" = 0 ] && [ "$explicit_app" = 0 ] && [ -z "$skydive_path" ] || fail_usage 'Use --select separately from legacy path and inclusion flags.'
fi
if selected host; then
  [ -n "$host_path" ] || fail_usage 'Select the shared terminal or IDE with --host-app PATH.'
elif [ -n "$host_path" ]; then
  fail_usage '--host-app requires --select host:PERMISSION.'
fi
if selected cua-app; then
  [ -n "$cua_path" ] || fail_usage 'Choose a Cua app with --cua-app PATH.'
elif [ -n "$cua_path" ]; then
  fail_usage '--cua-app requires --select cua-app:PERMISSION.'
fi

# Finish traversal and check its status before consuming any partial results.
# Nested symlinks are deliberately not followed outside the installation.
discovery_file=$(/usr/bin/mktemp "${TMPDIR:-/tmp}/decodex.XXXXXX")
trap '/bin/rm -f "$discovery_file"' EXIT
required_roots=()
expected_ids=()
root_groups=()

add_root() {
  local root=$1
  local include_helpers=$2
  [ -d "$root" ] && [ -f "$root/Contents/Info.plist" ] || {
    echo "Not an application bundle: $root" >&2; exit 1;
  }
  # Include the root explicitly, regardless of its name or path spelling.
  root=$(cd -- "$root" && pwd -P) || {
    echo "Could not resolve the application path: $root" >&2; exit 1;
  }
  if [ "$include_helpers" -eq 1 ]; then
    case "${root##*/}" in
      ChatGPT.app|Codex.app|Claude.app|Terminal.app) fail_usage '--app requires Computer Use. Select main apps or shared hosts separately.' ;;
    esac
  fi
  printf '%s\0' "$root" >> "$discovery_file"
  required_roots+=("$root")
  expected_ids+=("${3:-}")
  root_groups+=("${4:-computer-use}")
  if [ "$include_helpers" -eq 1 ]; then
    if ! /usr/bin/find "$root" -mindepth 1 -type d \( -name '*.app' -o -name '*.xpc' \) -print0 >> "$discovery_file"; then
      echo 'Could not completely discover Computer Use components. No permissions were reset.' >&2
      exit 1
    fi
  fi
}

application_dirs=("/Applications" "$HOME/Applications")
desktop_apps=("${main_apps[@]+"${main_apps[@]}"}")
for name in ChatGPT.app Codex.app; do
  for directory in "${application_dirs[@]}"; do
    candidate="$directory/$name"
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      desktop_apps+=("$candidate")
    fi
  done
done

if [ "$selection" = " " ] || selected computer-use; then
  if [ "$explicit_app" -eq 1 ] || [ -e "$app_path" ] || [ -L "$app_path" ]; then
    add_root "$app_path" 1
  else
    echo "Computer Use not found: $app_path. Checking bundled copies." >&2
    for desktop in "${desktop_apps[@]+"${desktop_apps[@]}"}"; do
      bundled="$desktop/Contents/Resources/cua_node/lib/node_modules/@oai/sky/Codex Computer Use.app"
      if [ -d "$bundled" ]; then
        add_root "$bundled" 1
      fi
    done
  fi
fi

# The desktop app ships Skydive and can launch a managed copy in CODEX_HOME.
# Check the two release identities before adding them to the reset list.
add_skydive() {
  local helper="$1/Contents/SharedSupport/SkydiveHelper.app"
  add_root "$1" 0 com.openai.sky.dive skydive
  if [ -d "$helper" ] && [ ! -L "$helper" ]; then
    add_root "$helper" 0 com.openai.sky.dive.agent skydive
  fi
}

if [ "$selection" = " " ] || selected skydive; then
  if [ -n "$skydive_path" ]; then
    add_skydive "$skydive_path"
  else
    skydive_apps=("$codex_dir/skydive/Skydive.app")
    for desktop in "${desktop_apps[@]+"${desktop_apps[@]}"}"; do
      skydive_apps+=("$desktop/Contents/Resources/Skydive.app")
    done
    found_skydive=0
    for app in "${skydive_apps[@]}"; do
      if [ -d "$app" ]; then
        add_skydive "$app"
        found_skydive=1
      fi
    done
    if [ "$found_skydive" -eq 0 ]; then
      echo 'Skydive not found. No Skydive permissions targeted. Use --skydive-app PATH for a custom location.' >&2
    fi
  fi
fi

if [ "$include_main_apps" -eq 1 ] && [ "${#desktop_apps[@]}" -eq 0 ]; then
  echo 'No main ChatGPT/Codex apps found. Only Computer Use and Skydive components will be targeted, if available.' >&2
fi
for main_app in "${desktop_apps[@]+"${desktop_apps[@]}"}"; do
  case "${main_app##*/}" in
    ChatGPT.app) group=chatgpt ;;
    Codex.app) group=codex ;;
    *) group=main ;;
  esac
  if [ "$include_main_apps" -eq 1 ] || selected "$group"; then
    add_root "$main_app" 0 "" "$group"
  fi
done
if selected claude-desktop; then
  for directory in "${application_dirs[@]}"; do
    if [ -d "$directory/Claude.app" ]; then
      add_root "$directory/Claude.app" 0 com.anthropic.claudefordesktop claude-desktop
    fi
  done
fi

# Cua's standalone driver and the driver embedded in Cua Spaces have
# different permission owners. Only inspect the named app bundles, never
# launch the CLI or treat a command name or launchd label as a bundle ID.
add_cua_installations() {
  local group=$1 name=$2 allowed=$3 directory candidate
  for directory in "${application_dirs[@]}"; do
    candidate="$directory/$name"
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      add_root "$candidate" 0 "$allowed" "$group"
    fi
  done
}

# A command can have a signing identifier without being an app. Follow the
# first executable without running it, and require actual bundle metadata.
find_cua_command() {
  local group=$1 name=$2 allowed=$3 command_path candidate resolved
  shift 3
  command_path=$(type -P "$name" || :)
  for candidate in "$command_path" "$HOME/.local/bin/$name" "$@"; do
    [ -f "$candidate" ] && [ -x "$candidate" ] || continue
    resolved=$(/usr/bin/readlink -f "$candidate" 2>/dev/null) || resolved=
    case "$resolved" in
      *.app/Contents/MacOS/"$name")
        add_root "${resolved%/Contents/MacOS/*}" 0 "$allowed" "$group"
        ;;
      *)
        echo "Skipped $candidate. No enclosing Cua app could be verified. Review its entry in Privacy & Security." >&2
        if [ "$gui" = 0 ]; then
          echo 'Select a shared terminal or IDE only if listed, using --host-app PATH and --select host:PERMISSION.' >&2
        fi
        ;;
    esac
    break
  done
}

cua_spaces_ids='com.trycua.spaces.macos com.trycua.spaces.macos.local com.trycua.spaces.local'
if selected cua || selected cua-driver; then
  add_cua_installations cua-driver CuaDriver.app 'com.trycua.driver com.trycua.cuadriver'
  add_cua_installations cua-driver CuaDriverRs.app com.trycua.cuadriverrs
  add_cua_installations cua-driver CuaDriverLocal.app com.trycua.driver.local
  find_cua_command cua-driver cua-driver 'com.trycua.driver com.trycua.cuadriver com.trycua.cuadriverrs com.trycua.driver.local'
fi
if selected cua || selected cua-spaces; then
  add_cua_installations cua-spaces 'Cua Spaces.app' com.trycua.spaces.macos
  add_cua_installations cua-spaces 'Cua Spaces Local.app' 'com.trycua.spaces.macos.local com.trycua.spaces.local'
fi
if selected cua || selected cua-spacesd; then
  add_cua_installations cua-spacesd 'Cua Spacesd.app' com.trycua.cua-env-driver
  add_cua_installations cua-spacesd 'Cua Env Driver.app' com.trycua.cua-env-driver
  find_cua_command cua-spacesd cua-spacesd com.trycua.cua-env-driver "${CUA_HOME:-$HOME/.cua}/host/bin/cua-spacesd"
fi
if selected cua || selected cua-cli; then
  find_cua_command cua-cli cua "com.trycua.cua $cua_spaces_ids" \
    "${application_dirs[0]}/Cua Spaces.app/Contents/MacOS/cua" "${application_dirs[1]}/Cua Spaces.app/Contents/MacOS/cua"
fi
if selected cua-app; then
  add_root "$cua_path" 0 "" cua-app
fi
if selected host; then
  add_root "$host_path" 0 "" host
fi

# In a combined Cua scan the CLI may be a second path to the Spaces app.
# Match aliases by bundle ID even when the paths point to different copies.
conflicting_groups() {
  [ "$selection" != " " ] && [ -n "$1" ] && [ "$1" != "$2" ] || return 1
  if [ "$1" = cua-spaces ] && [ "$2" = cua-cli ] && ! selected cua-cli; then return 1; fi
  return 0
}

# Build the service list once for preview, confirmation and execution.
services_for() {
  local group=$1 id=$2 all=0
  services=()
  if [ "$selection" = " " ] || [[ "$selection" == *" $group:all "* ]]; then all=1; fi
  case "$group" in
    cua-driver|cua-spaces|cua-spacesd|cua-cli)
      found_cua=1
      if selected cua; then all=1; fi ;;
  esac
  if [ "$all" = 1 ] || [[ "$selection" == *" $group:accessibility "* ]]; then
    services+=(Accessibility)
    has_accessibility=1
  fi
  if [ "$all" = 1 ] || [[ "$selection" == *" $group:screen-recording "* ]]; then services+=(ScreenCapture); fi
  if [ "$group" != host ] && [ "$group" != claude-desktop ] && [ "$id" != com.trycua.cua-env-driver ]; then
    if [ "$all" = 1 ] || [[ "$selection" == *" $group:automation "* ]]; then services+=(AppleEvents); fi
  elif [[ "$selection" == *" $group:automation "* ]]; then
    fail_usage "Automation is not supported for $id."
  fi
  if [ "$group" = skydive ] && { [ "$all" = 1 ] || [[ "$selection" == *" $group:microphone "* ]]; }; then
    services+=(Microphone)
  fi
}

groups=()
service_lists=()
has_accessibility=0
found=" "
found_cua=0
has_spaces=0
attempts=0
ids=()
paths=()
skipped=0
while IFS= read -r -d '' bundle; do
  if ! id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null) ||
      ! [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    for required in "${required_roots[@]+${required_roots[@]}}"; do
      if [ "$required" = "$bundle" ]; then
        printf 'Cannot read a valid bundle ID for required app: %s\nNo permissions were reset.\n' "$bundle" >&2
        exit 1
      fi
    done
    printf 'Skipped helper (missing, unreadable, or invalid bundle ID): %s\n' "$bundle" >&2
    skipped=$((skipped+1))
    continue
  fi
  group=
  for ((r=0; r<${#required_roots[@]}; r++)); do
    if [ "$bundle" = "${required_roots[$r]}" ]; then
      if conflicting_groups "$group" "${root_groups[$r]}"; then
        fail_usage "Conflicting selections share bundle ID $id. Select one."
      fi
      if [ -z "$group" ] || [ "$selection" = " " ]; then group=${root_groups[$r]}; fi
      if [ -n "${expected_ids[$r]}" ] && [[ " ${expected_ids[$r]} " != *" $id "* ]]; then
        case "$group" in
          claude-desktop) label="Claude Desktop" ;;
          cua-*) label="Cua" ;;
          *) label=Skydive ;;
        esac
        echo "Cannot verify $label bundle ID at $bundle. No permissions were reset." >&2
        exit 1
      fi
    fi
  done
  group=${group:-computer-use}
  if [ "$group" = cua-app ] && [[ "$id" != com.trycua.?* ]]; then
    fail_usage "Choose a Cua app with a com.trycua.* bundle ID. Found $id at $bundle."
  fi
  case "$id" in
    com.trycua.*) case "$group" in cua-*) ;; *) fail_usage 'Select Cua apps separately with --select cua:all or --cua-app.' ;; esac ;;
    com.openai.sky.CUAService|com.openai.sky.CUAService.*) [ "$group" = computer-use ] || fail_usage 'Select Computer Use separately.' ;;
    com.orlandoferrer.decodex) fail_usage 'Decodex cannot target itself.' ;;
    com.anthropic.claudefordesktop) [ "$group" = claude-desktop ] || fail_usage 'Use --select claude-desktop:PERMISSION.' ;;
    com.anthropic.claude-code) fail_usage 'Choose the actual terminal or IDE that holds the permission.' ;;
    com.openai.codex|com.openai.chat) case "$group" in chatgpt|codex|main) ;; *) fail_usage 'Select main apps separately.' ;; esac ;;
    com.openai.sky.dive|com.openai.sky.dive.agent) [ "$group" = skydive ] || fail_usage 'Select Skydive separately.' ;;
    com.apple.Terminal|com.googlecode.iterm2|com.microsoft.VSCode|com.mitchellh.ghostty|com.todesktop.230313mzl4w4u92)
      [ "$group" = host ] || fail_usage 'Use --host-app and --select host:PERMISSION for shared hosts.' ;;
  esac
  duplicate=0
  for ((r=0; r<${#ids[@]}; r++)); do
    if [ "${ids[$r]}" = "$id" ]; then
      if conflicting_groups "${groups[$r]}" "$group"; then
        fail_usage "Conflicting selections share bundle ID $id. Select one."
      fi
      duplicate=1
    fi
  done
  [ "$duplicate" -eq 0 ] || continue
  services_for "$group" "$id"
  if [[ " $cua_spaces_ids " == *" $id "* ]]; then has_spaces=1; fi
  groups+=("$group")
  service_lists+=("${services[*]}")
  found+="$group "
  attempts=$((attempts+${#services[@]}))
  ids+=("$id")
  paths+=("$bundle")
done < "$discovery_file"

if selected cua && [ "$found_cua" = 0 ]; then
  echo 'No supported Cua apps found. No permissions were reset.' >&2
  echo 'For a custom Cua bundle use --cua-app PATH with --select cua-app:all.' >&2
  exit 3
fi
for group in computer-use skydive chatgpt codex claude-desktop cua-driver cua-spaces cua-spacesd cua-cli cua-app host; do
  if selected "$group" && [[ "$found" != *" $group "* ]]; then
    if [ "$gui" = 0 ] || [ "$diagnose" = 0 ]; then
      echo "Selected agent not found: $group. No permissions were reset." >&2
    fi
    exit 3
  fi
done
[ "${#ids[@]}" -gt 0 ] || { echo 'No bundle identifiers found. Use --app PATH, --skydive-app PATH or --main-app PATH for another location.' >&2; exit 1; }
# Private app protocol. NUL fields preserve paths containing tabs or newlines.
# The GUI returns the exact preview after confirmation. Recheck every target
# before running even the first reset, including newly installed helpers.
gui_plan() {
  local i
  for ((i=0; i<${#ids[@]}; i++)); do
    printf '%s\0%s\0%s\0%s\0' "${groups[$i]}" "${ids[$i]}" "${paths[$i]}" "${service_lists[$i]}"
  done
}

# The GUI uses ProcessInfo for this same display-only check.
has_protection_override() {
  local version major minor
  version=$(/usr/bin/sw_vers -productVersion) || return 1
  [[ "$version" =~ ^([0-9]+)\.([0-9]+)(\.|$) ]] || return 1
  major=${BASH_REMATCH[1]}
  minor=${BASH_REMATCH[2]}
  (( 10#$major > 27 || (10#$major == 27 && 10#$minor >= 3) ))
}

check_override=0
if [ "$gui" -eq 1 ]; then
  if [ "$diagnose" -eq 1 ]; then
    gui_plan
    exit 0
  fi
  gui_plan > "$discovery_file"
  if ! /usr/bin/cmp -s "$discovery_file" -; then
    echo 'The components changed. Scan again before resetting. No permissions were reset.' >&2
    exit 1
  fi
  # Keep human-readable output separate from the result records.
  exec 3>&1 > /dev/null
else
  printf '\nDiscovered identities (including helpers, which may not own permissions):\n'
  for ((i=0; i<${#ids[@]}; i++)); do
    printf '\n  %d) %s\n     %s\n' "$((i+1))" "${ids[$i]}" "${paths[$i]}"
    labels=${service_lists[$i]/ScreenCapture/ScreenCapture (Screen Recording)}
    printf '     Services: %s\n' "${labels/AppleEvents/AppleEvents (Automation)}"
  done
  printf '\n%d reset attempt(s).\n' "$attempts"
  printf 'Resets clear saved approvals and denials. Current access is unknown.\n'
  if selected host; then
    printf 'Shared host: resetting %s affects every tool using this app.\n' "$host_path"
  fi
  if [[ "$found" == *" cua-"* ]]; then
    echo 'Finish active sessions and stop Cua services first. All clients sharing the listed apps are affected.'
    if selected cua-cli; then echo 'The selected permissions apply to the entire app containing the cua CLI.'; fi
    if [ "$has_spaces" = 1 ]; then
      echo 'Review Cua Spaces under Privacy & Security > Local Network separately.'
    fi
  fi
  if selected claude-desktop; then echo 'Claude Desktop resets may affect Quick Entry and Quick Write.'; fi
  [ "$skipped" -eq 0 ] || printf 'Skipped %d helper(s) with unusable bundle metadata; see the paths above.\n' "$skipped"
  if [ "$has_accessibility" = 1 ] && has_protection_override; then
    check_override=1
    printf '\nmacOS 27.3 or later: Decodex cannot verify whether Accessibility resets clear all approvals under System & App Protection Override.\n'
  fi
  [ "$diagnose" -eq 0 ] || exit 0
  [ -t 0 ] || { echo 'Interactive terminal required. Use --diagnose for discovery.' >&2; exit 1; }

  if ! read -r -p 'Reset the permissions listed above? [y/N] ' answer; then
    echo 'Cancelled.'
    exit 0
  fi
  case "$answer" in y|Y|yes|YES) ;; *) echo 'Cancelled.'; exit 0 ;; esac

fi

successes=0
failures=0
not_found=0
printf '\nComponent results:\n'
for ((i=0; i<${#ids[@]}; i++)); do
  id=${ids[$i]}
  component=${paths[$i]##*/}
  component=${component%.app}
  component=${component%.xpc}
  component_successes=0
  component_not_found=0
  component_other_failures=0
  read -r -a services <<< "${service_lists[$i]}"
  details=()
  for service in "${services[@]}"; do
    if reset_output=$(LC_ALL=C /usr/bin/tccutil reset "$service" "$id" 2>&1); then
      outcome=success
      details+=("$service: succeeded" "$reset_output")
      successes=$((successes+1))
      component_successes=$((component_successes+1))
    else
      outcome=error
      details+=("$service: failed" "$reset_output")
      failures=$((failures+1))
      case "$reset_output" in
        *'No such bundle identifier'*)
          outcome=unknown
          not_found=$((not_found+1))
          component_not_found=$((component_not_found+1)) ;;
        *) component_other_failures=$((component_other_failures+1)) ;;
      esac
    fi
    if [ "$gui" -eq 1 ]; then
      printf '%s\0%s\0%s\0%s\0' "$id" "$service" "$outcome" "$reset_output" >&3
    fi
  done
  printf '  %s [%s]: %d succeeded, %d failed' "$component" "$id" "$component_successes" "$((component_not_found+component_other_failures))"
  [ "$component_not_found" -eq 0 ] || printf '; %d bundle ID not recognized' "$component_not_found"
  if [ "$component_other_failures" -eq 1 ]; then
    printf '; 1 other error'
  elif [ "$component_other_failures" -gt 1 ]; then
    printf '; %d other errors' "$component_other_failures"
  fi
  printf '\n'
  if [ "$verbose" -eq 1 ]; then
    for ((d=0; d<${#details[@]}; d+=2)); do
      printf '    %s\n' "${details[$d]}"
      if [ -n "${details[$((d+1))]}" ]; then
        while IFS= read -r line; do
          printf '      %s\n' "$line"
        done <<< "${details[$((d+1))]}"
      fi
    done
  fi
done
printf '\nReset summary: %d succeeded, %d failed (%d attempted).\n' "$successes" "$failures" "$((successes+failures))"
if [ "$not_found" -gt 0 ]; then
  printf '\n%d failed reset(s) targeted bundle IDs that macOS could not find.\n' "$not_found"
  printf 'Those reset attempts did not complete. Finding a helper on disk does not\nnecessarily mean macOS recognizes its bundle ID for permission resets.\n'
fi
other_failures=$((failures-not_found))
if [ "$other_failures" -gt 0 ]; then
  printf '\n%d reset(s) failed for other reasons.\n' "$other_failures" >&2
fi
[ "$failures" -eq 0 ] || [ "$verbose" -eq 1 ] || printf 'Original reset command output is available by running again with --verbose.\n'
if [ "$successes" -gt 0 ]; then
  printf '\nThe %d successful reset(s) completed. macOS may request permission again on next use.\n' "$successes"
fi
if [ "$check_override" -eq 1 ]; then
  printf '\nReview remaining approvals in System Settings > Privacy & Security > System & App Protection Override.\n'
fi
if [ "$failures" -gt 0 ]; then
  exit 1
fi
