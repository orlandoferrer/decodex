#!/bin/bash
# Discover ChatGPT/Codex and Computer Use identities and reset TCC decisions.
# Compatible with the Bash 3.2 included with macOS. Never requires sudo.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash decodex.sh [--diagnose] [--verbose] [--app PATH] [--include-main-apps]
                      [--skydive-app PATH] [--main-app PATH ...]

Target Computer Use, Skydive and their helpers. Ask once before resetting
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
Finish any active Computer Use or Skydive sessions before resetting.
All discovered identities are targeted, even if they have no stored decision.
Discovery does not establish which bundle owns a particular TCC permission.
EOF
}

if [ "$#" -eq 0 ]; then
  cat <<'EOF'
Default run: reset permissions for Computer Use, Skydive and their helpers.
Optional parameters for another run:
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

# Finish traversal and check its status before consuming any partial results.
# Nested symlinks are deliberately not followed outside the installation.
discovery_file=$(/usr/bin/mktemp "${TMPDIR:-/tmp}/decodex.XXXXXX")
trap '/bin/rm -f "$discovery_file"' EXIT
required_roots=()
expected_ids=()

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
  printf '%s\0' "$root" >> "$discovery_file"
  required_roots+=("$root")
  expected_ids+=("${3:-}")
  if [ "$include_helpers" -eq 1 ]; then
    if ! /usr/bin/find "$root" -mindepth 1 -type d \( -name '*.app' -o -name '*.xpc' \) -print0 >> "$discovery_file"; then
      echo 'Could not completely discover Computer Use components. No permissions were reset.' >&2
      exit 1
    fi
  fi
}

application_dirs=("/Applications" "$HOME/Applications")
desktop_apps=("${main_apps[@]+"${main_apps[@]}"}")
for directory in "${application_dirs[@]}"; do
  for name in ChatGPT.app Codex.app; do
    candidate="$directory/$name"
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      desktop_apps+=("$candidate")
    fi
  done
done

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

# The desktop app ships Skydive and can launch a managed copy in CODEX_HOME.
# Check the two release identities before adding them to the reset list.
add_skydive() {
  local helper="$1/Contents/SharedSupport/SkydiveHelper.app"
  add_root "$1" 0 com.openai.sky.dive
  if [ -d "$helper" ] && [ ! -L "$helper" ]; then
    add_root "$helper" 0 com.openai.sky.dive.agent
  fi
}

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

main_roots=()
if [ "$include_main_apps" -eq 1 ]; then
  if [ "${#desktop_apps[@]}" -eq 0 ]; then
    echo 'No main ChatGPT/Codex apps found. Only Computer Use and Skydive components will be targeted, if available.' >&2
  fi
  for main_app in "${desktop_apps[@]+"${desktop_apps[@]}"}"; do
    add_root "$main_app" 0
    main_roots+=("${required_roots[${#required_roots[@]}-1]}")
  done
fi

is_skydive() {
  [[ "$1" = com.openai.sky.dive || "$1" = com.openai.sky.dive.agent ]]
}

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
  for ((r=0; r<${#required_roots[@]}; r++)); do
    if [ "$bundle" = "${required_roots[$r]}" ] && [ -n "${expected_ids[$r]}" ] && [ "$id" != "${expected_ids[$r]}" ]; then
      echo "Cannot verify Skydive bundle ID at $bundle. No permissions were reset." >&2
      exit 1
    fi
  done
  duplicate=0
  for existing in "${ids[@]+${ids[@]}}"; do
    [ "$existing" != "$id" ] || duplicate=1
  done
  [ "$duplicate" -eq 0 ] || continue
  ids+=("$id")
  paths+=("$bundle")
done < "$discovery_file"

[ "${#ids[@]}" -gt 0 ] || { echo 'No bundle identifiers found. Use --app PATH, --skydive-app PATH or --main-app PATH for another location.' >&2; exit 1; }
# Private app protocol. NUL fields preserve paths containing tabs or newlines.
# The GUI returns the exact preview after confirmation. Recheck every target
# before running even the first reset, including newly installed helpers.
gui_plan() {
  local i group main
  for ((i=0; i<${#ids[@]}; i++)); do
    group=computer
    for main in "${main_roots[@]+"${main_roots[@]}"}"; do
      if [ "${paths[$i]}" = "$main" ]; then group=main; fi
    done
    if is_skydive "${ids[$i]}"; then group=skydive; fi
    printf '%s\0%s\0%s\0' "$group" "${ids[$i]}" "${paths[$i]}"
  done
}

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
    if is_skydive "${ids[$i]}"; then
      printf '     Also reset Microphone (Skydive voice)\n'
    fi
  done
  printf '\nServices: Accessibility, ScreenCapture (Screen Recording), AppleEvents (Automation)\n'
  [ "$skipped" -eq 0 ] || printf 'Skipped %d helper(s) with unusable bundle metadata; see the paths above.\n' "$skipped"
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
  services=(Accessibility ScreenCapture AppleEvents)
  if is_skydive "$id"; then
    services+=(Microphone)
  fi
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
if [ "$failures" -gt 0 ]; then
  exit 1
fi
