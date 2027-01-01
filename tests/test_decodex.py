"""Exercise the CLI with real bundle metadata and a mocked tccutil on macOS."""

import os
from pathlib import Path
import plistlib
import pty
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform == "darwin" and os.geteuid() != 0,
                     "requires macOS and a non-root user")
class DecodexTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="decodex tests ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.applications = self.root / "Applications"
        self.user_home = self.root / "home"
        self.command_dir = self.user_home / ".local/bin"
        self.command_dir.mkdir(parents=True)
        self.environment = dict(os.environ, HOME=str(self.user_home),
                                CODEX_HOME=str(self.root / "codex home"),
                                CUA_HOME=str(self.user_home / ".cua"),
                                PATH=f"{self.root}/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        self.app = self.root / "codex home" / "computer-use" / "Codex Computer Use.app"
        self.bundle(self.app, "com.example.computeruse")
        helpers = self.app / "Contents" / "SharedSupport"
        self.bundle(helpers / "Client.app", "com.example.client")
        self.bundle(helpers / "Worker.xpc", "com.example.worker")
        self.bundle(helpers / "Duplicate.app", "com.example.client")
        self.bundle(helpers / "Invalid.app", "invalid id")
        (helpers / "Missing.app").mkdir()
        self.log = self.root / "resets.log"
        mock = self.root / "mock-tccutil"
        mock.write_text(
            '#!/bin/bash\n'
            'printf "%s %s %s\\n" "$1" "$2" "$3" >> "$RESET_LOG"\n'
            'if [ "${MISSING_ID:-}" = "$3" ]; then\n'
            '  printf \'tccutil: No such bundle identifier "%s"\\n\' "$3" >&2\n'
            '  exit 1\n'
            'fi\n'
            'if [ "${FAIL_SERVICE:-}" = "$2" ] || [ "${FAIL_SERVICE:-}" = "*" ]; then\n'
            '  printf "tccutil: permission denied\\nAdditional error details\\n" >&2\n'
            '  exit 1\n'
            'fi\n'
        )
        mock.chmod(0o755)
        source = (Path(__file__).resolve().parents[1] / "decodex.sh").read_text()
        # Only the temporary test copy can call the mock. Never run the source
        # script's actual reset command during tests.
        self.assertEqual(source.count("/usr/bin/tccutil"), 1)
        # Isolate automatic discovery from apps installed on the test machine.
        self.assertEqual(source.count('"/Applications"'), 1)
        source = source.replace('"/Applications"', shlex.quote(str(self.applications)))
        self.script = self.root / "decodex.sh"
        self.script.write_text(source.replace("/usr/bin/tccutil", shlex.quote(str(mock))))

    @staticmethod
    def bundle(path, identifier):
        contents = path / "Contents"
        contents.mkdir(parents=True)
        with (contents / "Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleIdentifier": identifier}, stream)

    def run_script(self, *args, reply=None, fail_service="", missing_id="", cwd=None):
        env = dict(self.environment, RESET_LOG=str(self.log), FAIL_SERVICE=fail_service,
                   MISSING_ID=missing_id)
        command = ["/bin/bash", str(self.script), *args]
        if reply is None:
            return subprocess.run(command, env=env, cwd=cwd, stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=10)
        master, slave = pty.openpty()
        try:
            with subprocess.Popen(command, env=env, cwd=cwd, stdin=slave,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True) as proc:
                os.write(master, reply.encode())
                try:
                    stdout, stderr = proc.communicate(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.communicate()
                    raise
                return subprocess.CompletedProcess(command, proc.returncode, stdout, stderr)
        finally:
            os.close(master)
            os.close(slave)

    def resets(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def cua_command(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('#!/bin/bash\ntouch "$HOME/cua-was-run"\nexit 1\n')
        path.chmod(0o755)
        self.addCleanup(lambda: self.assertFalse((self.user_home / "cua-was-run").exists()))
        return path

    def install_cua(self):
        driver = self.applications / "CuaDriver.app"
        spaces = self.user_home / "Applications/Cua Spaces.app"
        daemon = self.applications / "Cua Spacesd.app"
        self.bundle(driver, "com.trycua.driver")
        self.bundle(spaces, "com.trycua.spaces.macos")
        self.bundle(daemon, "com.trycua.cua-env-driver")
        driver_cli = self.cua_command(driver / "Contents/MacOS/cua-driver")
        (self.command_dir / "cua-driver").symlink_to(driver_cli)
        cli = self.cua_command(spaces / "Contents/MacOS/cua")
        (self.command_dir / "cua").symlink_to(cli)
        return driver, spaces, daemon

    def test_protection_override_guidance_is_version_specific(self):
        original = self.script.read_text()
        for version, expected in (("14.7", False), ("27.2.1", False), ("27.3", True),
                                  ("27.3.1", True), ("27.10", True), ("28.0", True),
                                  ("unknown", False)):
            with self.subTest(version=version):
                self.script.write_text(original.replace("/usr/bin/sw_vers -productVersion",
                                                        "echo " + version))
                preview = self.run_script("--diagnose")
                self.assertEqual(preview.returncode, 0, preview.stderr)
                self.assertEqual("System & App Protection Override" in preview.stdout, expected)
                self.assertEqual(self.resets(), [])
        self.script.write_text(original.replace("/usr/bin/sw_vers -productVersion", "echo 27.3"))
        cancelled = self.run_script(reply="n\n")
        self.assertNotIn("Review remaining approvals", cancelled.stdout)
        self.assertEqual(self.resets(), [])
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Review remaining approvals", result.stdout)
        self.assertEqual(len(self.resets()), 9)
        self.assertEqual({line.split()[1] for line in self.resets()},
                         {"Accessibility", "AppleEvents", "ScreenCapture"})

    def test_gui_requires_exact_preview_before_reset(self):
        command = ["/bin/bash", str(self.script), "--gui"]
        env = dict(self.environment, RESET_LOG=str(self.log))

        def invoke(*args, data=b""):
            return subprocess.run(command + list(args), input=data, capture_output=True,
                                  env=env, timeout=10)

        self.bundle(self.app / "Contents" / "A\nHelper.app", "com.example.newline")
        preview = invoke("--diagnose")
        self.assertEqual(preview.returncode, 0, preview.stderr)
        self.assertIn(b"A\nHelper.app\0", preview.stdout)
        for data in (b"", b"y\n", preview.stdout[:-1], preview.stdout + b"extra"):
            self.assertNotEqual(invoke(data=data).returncode, 0)
        self.bundle(self.app / "Contents" / "New.app", "com.example.new")
        self.assertNotEqual(invoke(data=preview.stdout).returncode, 0)
        self.assertEqual(self.resets(), [])
        result = invoke(data=invoke("--diagnose").stdout)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.count(b"\0success\0"), 15)
        self.assertEqual(len(self.resets()), 15)

    def compile_engine_check(self):
        repo = Path(__file__).resolve().parents[1]
        check = self.root / "check"
        subprocess.run(["swiftc", repo / "macos/Engine.swift", repo / "tests/EngineCheck.swift",
                        "-o", check], check=True, timeout=120)
        return check

    @unittest.skipUnless(shutil.which("swiftc"), "requires Swift compiler")
    def test_launch_scan_is_read_only_and_keeps_missing_options_visible(self):
        check = self.compile_engine_check()
        trace = self.root / "scan.log"
        self.script.write_text('printf "%s\\n" "$*" >> "$SCAN_LOG"\n' + self.script.read_text())
        env = dict(self.environment, RESET_LOG=str(self.log), SCAN_LOG=str(trace))
        groups = ["computer-use", "skydive", "chatgpt", "codex", "claude-desktop",
                  "cua-driver", "cua-spaces", "cua-spacesd", "cua-cli"]

        def scan(expected):
            trace.write_text("")
            result = subprocess.run([check, self.script, "--scan"], env=env, check=True,
                                    text=True, capture_output=True, timeout=15)
            self.assertEqual(trace.read_text().splitlines(),
                             [f"--gui --diagnose --select {group}:all" for group in groups])
            self.assertEqual(result.stdout.splitlines(),
                             [f"{group} {expected.get(group, 'Not found')}" for group in groups])
            self.assertEqual(self.resets(), [])

        shutil.rmtree(self.app)
        scan({})
        self.bundle(self.applications / "Claude.app", "com.example.wrong")
        self.bundle(self.applications / "CuaDriver.app", "com.trycua.driver")
        self.cua_command(self.command_dir / "cua")
        scan({"claude-desktop": "Unavailable", "cua-driver": "Available",
              "cua-cli": "Review in System Settings"})
        shutil.rmtree(self.applications / "CuaDriver.app")
        (self.command_dir / "cua").unlink()
        spaces = self.user_home / "Applications/Cua Spaces.app"
        self.bundle(spaces, "com.trycua.spaces.macos")
        self.cua_command(spaces / "Contents/MacOS/cua")
        scan({"claude-desktop": "Unavailable", "cua-spaces": "Available",
              "cua-cli": "Included with Cua Spaces"})

    @unittest.skipUnless(shutil.which("swiftc"), "requires Swift compiler")
    def test_swift_engine_with_mocked_resets(self):
        sky = self.root / "codex home" / "skydive" / "Skydive.app"
        self.bundle(sky, "com.openai.sky.dive")
        self.bundle(sky / "Contents/SharedSupport/SkydiveHelper.app", "com.openai.sky.dive.agent")
        self.bundle(self.applications / "ChatGPT.app", "com.example.main")
        check = self.compile_engine_check()
        env = dict(self.environment, RESET_LOG=str(self.log), MISSING_ID="com.example.client",
                   FAIL_SERVICE="AppleEvents")
        self.bundle(self.applications / "Claude.app", "com.anthropic.claudefordesktop")
        host = self.root / "Test Terminal.app"
        self.bundle(host, "com.apple.Terminal")
        self.install_cua()
        self.cua_command(self.user_home / ".cua/host/bin/cua-spacesd")
        custom = self.root / "Cua Viewer.app"
        self.bundle(custom, "com.trycua.cua-viewer")
        subprocess.run([check, self.script, host, custom], env=env, check=True, timeout=15)
        self.assertEqual(self.resets()[:4], [
            "reset Microphone com.openai.sky.dive", "reset Microphone com.openai.sky.dive.agent",
            "reset ScreenCapture com.anthropic.claudefordesktop", "reset Accessibility com.apple.Terminal"])
        self.assertEqual(self.resets()[24:], [
            "reset Accessibility com.trycua.driver", "reset AppleEvents com.trycua.driver",
            "reset ScreenCapture com.trycua.spaces.macos", "reset Accessibility com.trycua.cua-env-driver",
            "reset ScreenCapture com.trycua.cua-viewer", "reset ScreenCapture com.apple.Terminal"])

    def test_mixed_selections_replace_defaults_and_deduplicate(self):
        self.install_skydive(self.root / "codex home/skydive/Skydive.app")
        self.install_main_apps()
        args = ("--select", "skydive:microphone", "--select", "computer-use:accessibility",
                "--select", "skydive:microphone", "--select", "chatgpt:screen-recording")
        preview = self.run_script("--diagnose", *args)
        self.assertNotIn("AppleEvents", preview.stdout)
        self.assertNotIn("com.example.maincode", preview.stdout)
        self.assertEqual(self.resets(), [])
        result = self.run_script(*args, reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertCountEqual(self.resets(), [
            "reset Accessibility com.example.computeruse", "reset Accessibility com.example.worker",
            "reset Accessibility com.example.client", "reset ScreenCapture com.example.mainchat",
            "reset Microphone com.openai.sky.dive", "reset Microphone com.openai.sky.dive.agent"])

    def test_claude_only_and_shared_host_require_opt_in(self):
        claude = self.applications / "Claude.app"
        self.bundle(claude, "com.anthropic.claudefordesktop")
        self.bundle(claude / "Contents/Helpers/Unrelated.app", "com.example.unrelated")
        host = self.root / "Renamed Terminal.app"
        self.bundle(host, "com.apple.Terminal")
        for path in (host, claude):
            for option in ("--app", "--main-app"):
                self.assertNotEqual(self.run_script(option, str(path), reply="y\n").returncode, 0)
        self.assertNotIn("anthropic", self.run_script("--diagnose").stdout)
        args = ("--select", "host:screen-recording", "--host-app", str(host))
        cancelled = self.run_script(*args, reply="n\n")
        self.assertIn("every tool", cancelled.stdout)
        self.assertEqual(self.resets(), [])
        result = self.run_script("--select", "claude-desktop:all", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.resets(), ["reset Accessibility com.anthropic.claudefordesktop",
                                         "reset ScreenCapture com.anthropic.claudefordesktop"])

    def test_cua_is_separate_from_openai_and_shared_hosts(self):
        driver, spaces, _ = self.install_cua()
        self.install_main_apps()
        for args in ((), ("--include-main-apps",), ("--select", "computer-use:all")):
            result = self.run_script("--diagnose", *args)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn("com.trycua.", result.stdout)
        for args in (("--app", str(driver)), ("--main-app", str(spaces)),
                     ("--host-app", str(driver), "--select", "host:all")):
            result = self.run_script(*args, reply="y\n")
            self.assertNotEqual(result.returncode, 0, args)
            self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_cua_combined_once_per_owner_and_only_after_confirmation(self):
        driver, spaces, _ = self.install_cua()
        self.bundle(driver / "Contents/Helpers/Other.app", "com.example.unrelated")
        self.bundle(spaces / "Contents/Helpers/CuaDriver.app", "com.trycua.driver.local")
        self.bundle(self.applications / "Cua Viewer.app", "com.trycua.cua-viewer")
        self.bundle(self.applications / "Cua Spaces.app", "com.trycua.spaces.macos")
        self.bundle(self.applications / "Cua Env Driver.app", "com.trycua.cua-env-driver")
        args = ("--select", "cua:all")
        preview = self.run_script(*args, "--diagnose")
        self.assertEqual(preview.returncode, 0, preview.stderr)
        self.assertIn("8 reset attempt(s)", preview.stdout)
        self.assertIn("stop Cua services", preview.stdout)
        self.assertEqual(preview.stdout.count("com.trycua.spaces.macos"), 1)
        cancelled = self.run_script(*args, reply="\n")
        self.assertIn("Cancelled.", cancelled.stdout)
        self.assertEqual(self.resets(), [])
        result = self.run_script(*args, reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertCountEqual(self.resets(), [
            f"reset {service} {identifier}"
            for identifier in ["com.trycua.driver", "com.trycua.spaces.macos", "com.trycua.cua-env-driver"]
            for service in ["Accessibility", "ScreenCapture", "AppleEvents"]
            if not (identifier == "com.trycua.cua-env-driver" and service == "AppleEvents")
        ])

    def test_cua_driver_alone_and_legacy_bundles_are_scoped(self):
        self.bundle(self.applications / "CuaDriver.app", "com.trycua.driver")
        preview = self.run_script("--select", "cua:all", "--diagnose")
        self.assertEqual(preview.returncode, 0, preview.stderr)
        self.assertIn("3 reset attempt(s)", preview.stdout)
        self.bundle(self.user_home / "Applications/CuaDriver.app", "com.trycua.cuadriver")
        self.bundle(self.applications / "CuaDriverRs.app", "com.trycua.cuadriverrs")
        self.bundle(self.applications / "CuaDriverLocal.app", "com.trycua.driver.local")
        self.bundle(self.user_home / "Applications/Cua Spaces Local.app", "com.trycua.spaces.macos.local")
        result = self.run_script("--select", "cua-driver:automation", "--select", "cua-driver:automation",
                                 "--select", "cua-spaces:accessibility", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertCountEqual(self.resets(), [
            "reset AppleEvents com.trycua.driver", "reset AppleEvents com.trycua.cuadriver",
            "reset AppleEvents com.trycua.cuadriverrs", "reset AppleEvents com.trycua.driver.local",
            "reset Accessibility com.trycua.spaces.macos.local"])

    def test_cua_driver_symlink_and_unbundled_host_service(self):
        moved = self.root / "Moved Driver.app"
        self.bundle(moved, "com.trycua.driver")
        driver = self.cua_command(moved / "Contents/MacOS/cua-driver")
        (self.command_dir / "cua-driver").symlink_to(driver)
        standalone = self.cua_command(self.user_home / ".cua/host/bin/cua-spacesd")
        service = self.run_script("--select", "cua-spacesd:all", reply="y\n")
        self.assertEqual(service.returncode, 3, service.stderr)
        self.assertIn(str(standalone), service.stderr)
        self.assertNotIn("[y/N]", service.stderr)
        self.assertEqual(self.resets(), [])
        result = self.run_script("--select", "cua:all", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Moved Driver.app", result.stdout)
        self.assertIn("Skipped", result.stderr)
        self.assertIn(str(standalone), result.stderr)
        self.assertEqual(self.resets(), [f"reset {s} com.trycua.driver"
                                         for s in ("Accessibility", "ScreenCapture", "AppleEvents")])

    def test_bundled_cua_cli_targets_only_its_enclosing_app(self):
        self.install_cua()
        args = ("--select", "cua-cli:screen-recording")
        preview = self.run_script(*args, "--diagnose")
        self.assertEqual(preview.returncode, 0, preview.stderr)
        self.assertIn("Cua Spaces.app", preview.stdout)
        self.assertIn("entire app", preview.stdout)
        self.assertIn("Local Network", preview.stdout)
        self.assertNotIn("com.trycua.cua", preview.stdout)
        self.assertEqual(self.resets(), [])
        result = self.run_script(*args, reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.resets(), ["reset ScreenCapture com.trycua.spaces.macos"])

    def test_cua_shortcut_deduplicates_a_cli_in_another_copy_by_id(self):
        self.install_cua()
        another = self.root / "Different Copy.app"
        self.bundle(another, "com.trycua.spaces.macos")
        cli = self.cua_command(another / "Contents/MacOS/cua")
        (self.root / "bin").mkdir()
        (self.root / "bin/cua").symlink_to(cli)
        result = self.run_script("--select", "cua:all", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.resets()), 8)
        self.assertEqual(len(set(self.resets())), 8)
        self.assertNotIn("Different Copy.app", result.stdout)

    def test_cua_shortcut_handles_no_apps_and_a_cli_only_install(self):
        args = ("--select", "cua:all")
        missing = self.run_script(*args, reply="y\n")
        self.assertEqual(missing.returncode, 3, missing.stderr)
        self.assertNotIn("[y/N]", missing.stderr)
        self.assertEqual(self.resets(), [])
        bundle = self.root / "CLI.app"
        self.bundle(bundle, "com.trycua.cua")
        cli = self.cua_command(bundle / "Contents/MacOS/cua")
        (self.command_dir / "cua").symlink_to(cli)
        result = self.run_script(*args, reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.resets(), [f"reset {s} com.trycua.cua"
                                         for s in ("Accessibility", "ScreenCapture", "AppleEvents")])

    def test_standalone_cua_cli_never_runs_or_implicitly_selects_a_host(self):
        self.cua_command(self.root / "bin/cua")
        for agent in ("cua:all", "cua-cli:all"):
            result = self.run_script("--select", agent, "--select", "computer-use:all", reply="y\n")
            self.assertEqual(result.returncode, 3, result.stderr)
            self.assertIn("No enclosing Cua app", result.stderr)
            self.assertIn("--host-app", result.stderr)
            self.assertNotIn("[y/N]", result.stderr)
        self.install_cua()  # The standalone command in PATH still takes precedence.
        result = self.run_script("--select", "cua-cli:all", reply="y\n")
        self.assertEqual(result.returncode, 3, result.stderr)
        self.assertEqual(self.resets(), [])
        host = self.root / "Terminal.app"
        self.bundle(host, "com.apple.Terminal")
        result = self.run_script("--select", "host:accessibility", "--host-app", str(host), reply="y\n")
        self.assertIn("every tool", result.stdout)
        self.assertEqual(self.resets(), ["reset Accessibility com.apple.Terminal"])

    def test_manual_cua_target_requires_exact_vendor_namespace_and_selection(self):
        custom = self.root / "Renamed Cua.app"
        self.bundle(custom, "com.trycua.cua-viewer")
        self.bundle(custom / "Contents/Helpers/Nested.app", "com.trycua.other")
        other = self.root / "Other.app"
        self.bundle(other, "com.trycua-lookalike.viewer")
        for args in (("--cua-app", str(custom)), ("--select", "cua-app:all"),
                     ("--select", "cua-app:all", "--cua-app", str(other)),
                     ("--select", "cua-app:all", "--cua-app", str(custom), "--cua-app", str(other)),
                     ("--select", "cua-app:all", "--cua-app", str(custom / "Contents")),
                     ("--select", "cua-app:microphone", "--cua-app", str(custom))):
            result = self.run_script(*args, reply="y\n")
            self.assertEqual(result.returncode, 2, args)
            self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])
        result = self.run_script("--select", "cua-app:screen-recording", "--cua-app", str(custom), reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.resets(), ["reset ScreenCapture com.trycua.cua-viewer"])

    def test_missing_invalid_or_conflicting_cua_selection_stops_every_reset(self):
        self.bundle(self.applications / "CuaDriver.app", "com.trycua.spaces.macos")
        daemon = self.applications / "Cua Spacesd.app"
        self.bundle(daemon, "com.trycua.cua-env-driver")
        unrelated = self.root / "Unrelated.app"
        self.bundle(unrelated, "com.example.unrelated")
        (self.command_dir / "cua").symlink_to(self.cua_command(unrelated / "Contents/MacOS/cua"))
        for args in (("cua:all",), ("cua:screen-recording",), ("cua-driver:all",),
                     ("cua-cli:all",), ("cua-spaces:accessibility",), ("cua-driver:microphone",),
                     ("cua-spacesd:automation",), ("cua-app:automation", "--cua-app", str(daemon)),
                     ("cua-spacesd:all", "--select", "cua-app:all", "--cua-app", str(daemon))):
            result = self.run_script("--select", "computer-use:all", "--select", *args, reply="y\n")
            self.assertNotEqual(result.returncode, 0, args)
            self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_gui_rejects_cua_cli_owner_change_after_preview(self):
        link = self.command_dir / "cua"
        env = dict(self.environment, RESET_LOG=str(self.log))
        command = ["/bin/bash", self.script, "--gui", "--select", "cua-cli:all"]
        for name in ("First.app", "Second.app"):
            owner = self.root / name
            self.bundle(owner, "com.trycua.spaces.macos")
            link.symlink_to(self.cua_command(owner / "Contents/MacOS/cua"))
            if name == "First.app":
                data = subprocess.check_output(command + ["--diagnose"], env=env)
                link.unlink()
        result = subprocess.run(command, env=env, input=data, capture_output=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"components changed", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_invalid_or_unavailable_selection_never_falls_back(self):
        self.bundle(self.applications / "Claude.app", "com.example.wrong")
        for args in [("bogus:all",), ("computer-use:microphone",), ("claude-desktop:automation",),
                     ("computer-use:",), ("host:all",), ("claude-desktop:all",),
                     ("computer-use:all", "--select", "skydive:accessibility"),
                     ("computer-use:all", "--include-main-apps")]:
            result = self.run_script("--select", *args, reply="y\n")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_gui_cannot_change_permission_after_preview(self):
        env = dict(self.environment, RESET_LOG=str(self.log))
        command = ["/bin/bash", self.script, "--gui", "--select"]
        data = subprocess.check_output(command + ["computer-use:automation", "--diagnose"], env=env, stderr=subprocess.PIPE)
        result = subprocess.run(command + ["computer-use:accessibility"], env=env, input=data, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.resets(), [])

    def test_27_3_notice_only_for_selected_accessibility(self):
        self.script.write_text(self.script.read_text().replace("/usr/bin/sw_vers -productVersion", "echo 27.3"))
        result = self.run_script("--diagnose", "--select", "computer-use:automation")
        self.assertNotIn("Protection Override", result.stdout)
        result = self.run_script("--select", "computer-use:accessibility", reply="y\n", fail_service="*")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Review remaining approvals", result.stdout)

    def test_diagnose_lists_unique_valid_components_without_resets(self):
        result = self.run_script("--diagnose", "--app", str(self.app))
        self.assertEqual(result.returncode, 0, result.stderr)
        for identifier in ("com.example.computeruse", "com.example.client", "com.example.worker"):
            self.assertEqual(result.stdout.count(identifier), 1)
        self.assertNotIn("invalid id", result.stdout)
        self.assertIn("AppleEvents (Automation)", result.stdout)
        self.assertNotIn("Optional parameters for another run:", result.stdout)
        self.assertIn("Skipped helper", result.stderr)
        self.assertIn("Invalid.app", result.stderr)
        self.assertIn("Missing.app", result.stderr)
        self.assertIn("Skipped 2 helper(s)", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_one_confirmation_resets_all_components_and_services(self):
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Optional parameters for another run:", result.stdout)
        for option in ("--include-main-apps", "--diagnose", "--app PATH", "--main-app PATH", "--help"):
            self.assertIn(option, result.stdout)
        expected = {
            f"reset {service} {identifier}"
            for service in ("Accessibility", "ScreenCapture", "AppleEvents")
            for identifier in ("com.example.computeruse", "com.example.client", "com.example.worker")
        }
        self.assertEqual(set(self.resets()), expected)
        self.assertEqual(len(self.resets()), 9)
        self.assertIn("Reset summary: 9 succeeded, 0 failed (9 attempted).", result.stdout)
        self.assertIn("Codex Computer Use [com.example.computeruse]: 3 succeeded, 0 failed", result.stdout)
        self.assertIn("Worker [com.example.worker]: 3 succeeded, 0 failed", result.stdout)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertNotIn("Select identity", result.stdout + result.stderr)

    def test_decline_or_empty_confirmation_cancels(self):
        for reply in ("n\n", "\n"):
            with self.subTest(reply=reply):
                result = self.run_script("--app", str(self.app), reply=reply)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("Cancelled.", result.stdout)
                self.assertEqual(self.resets(), [])

    def test_noninteractive_reset_is_rejected(self):
        result = self.run_script("--app", str(self.app))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Interactive terminal required", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_failures_are_reported_and_remaining_resets_continue(self):
        result = self.run_script("--app", str(self.app), reply="yes\n",
                                 fail_service="AppleEvents")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(self.resets()), 9)
        self.assertIn("Reset summary: 6 succeeded, 3 failed (9 attempted).", result.stdout)
        self.assertEqual((result.stdout + result.stderr).count("running again with --verbose"), 1)
        self.assertNotIn("use --verbose", result.stderr)
        self.assertIn("; 1 other error\n", result.stdout)
        self.assertNotIn("1 other errors", result.stdout)
        self.assertIn("3 reset(s) failed for other reasons", result.stderr)
        self.assertNotIn("macOS could not find", result.stdout)

    def test_missing_bundle_failures_are_explained(self):
        result = self.run_script(reply="y\n", missing_id="com.example.client")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Reset summary: 6 succeeded, 3 failed (9 attempted).", result.stdout)
        self.assertIn("3 failed reset(s) targeted bundle IDs that macOS could not find", result.stdout)
        self.assertIn("Those reset attempts did not complete", result.stdout)
        self.assertIn("The 6 successful reset(s) completed", result.stdout)
        self.assertIn("3 bundle ID not recognized", result.stdout)
        self.assertNotIn('tccutil: No such bundle identifier', result.stdout + result.stderr)
        self.assertIn("running again with --verbose", result.stdout)
        self.assertNotIn("failed for other reasons", result.stderr)

    def test_missing_bundle_and_other_failures_are_counted_separately(self):
        result = self.run_script(reply="y\n", missing_id="com.example.client",
                                 fail_service="AppleEvents")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(self.resets()), 9)
        self.assertIn("Reset summary: 4 succeeded, 5 failed (9 attempted).", result.stdout)
        self.assertIn("3 failed reset(s) targeted bundle IDs that macOS could not find", result.stdout)
        self.assertIn("2 reset(s) failed for other reasons", result.stderr)

    def test_verbose_preserves_original_errors_and_service_results(self):
        result = self.run_script("--verbose", reply="y\n", missing_id="com.example.client",
                                 fail_service="AppleEvents")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(self.resets()), 9)
        self.assertIn("Component results:", result.stdout)
        self.assertIn('tccutil: No such bundle identifier "com.example.client"', result.stdout)
        self.assertIn("tccutil: permission denied", result.stdout)
        self.assertIn("Accessibility: succeeded", result.stdout)
        self.assertIn("AppleEvents: failed", result.stdout)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertNotIn("running again with --verbose", result.stdout)
        self.assertNotIn("use --verbose", result.stdout + result.stderr)
        self.assertIn("    AppleEvents: failed\n      tccutil: permission denied\n      Additional error details\n",
                      result.stdout)

    def test_summary_reports_zero_successes_when_all_resets_fail(self):
        result = self.run_script(reply="y\n", fail_service="*")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(self.resets()), 9)
        self.assertIn("Reset summary: 0 succeeded, 9 failed (9 attempted).", result.stdout)
        self.assertNotIn("macOS may request permission again", result.stdout)

    def test_removed_automation_flag_is_rejected(self):
        result = self.run_script("--automation")
        self.assertEqual(result.returncode, 2)
        self.assertIn("Unknown option: --automation", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_invalid_explicit_computer_use_id_fails_without_reset(self):
        empty = self.root / "Empty.app"
        self.bundle(empty, "invalid id")
        result = self.run_script("--app", str(empty), reply="y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Cannot read a valid bundle ID for required app", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_missing_id_in_explicit_main_app_stops_before_resets(self):
        main = self.root / "Main.app"
        self.bundle(main, "com.example.main")
        with (main / "Contents" / "Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleName": "No bundle ID"}, stream)
        result = self.run_script("--main-app", str(main), reply="y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Cannot read a valid bundle ID for required app", result.stderr)
        self.assertIn(str(main), result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_unreadable_default_root_metadata_stops_before_resets(self):
        metadata = self.app / "Contents" / "Info.plist"
        self.addCleanup(metadata.chmod, 0o644)
        metadata.chmod(0)
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Cannot read a valid bundle ID for required app", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_invalid_automatically_found_main_app_id_stops_before_resets(self):
        chatgpt, _ = self.install_main_apps()
        with (chatgpt / "Contents" / "Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleIdentifier": "invalid id"}, stream)
        result = self.run_script("--include-main-apps", reply="y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Cannot read a valid bundle ID for required app", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_traversal_failure_stops_before_confirmation_or_resets(self):
        helpers = self.app / "Contents" / "SharedSupport"
        self.addCleanup(helpers.chmod, 0o755)
        helpers.chmod(0)
        result = self.run_script(reply="y\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Could not completely discover", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertNotIn("Discovered identities", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_equivalent_app_paths_reset_the_same_complete_target_set(self):
        linked = self.root / "Linked.app"
        linked.symlink_to(self.app, target_is_directory=True)
        expected = {
            f"reset {service} {identifier}"
            for service in ("Accessibility", "ScreenCapture", "AppleEvents")
            for identifier in ("com.example.computeruse", "com.example.client", "com.example.worker")
        }
        for path in (str(self.app), str(self.app) + "/.", ".", str(linked)):
            with self.subTest(path=path):
                if self.log.exists():
                    self.log.unlink()
                result = self.run_script("--app", path, reply="y\n", cwd=self.app)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(set(self.resets()), expected)
                self.assertEqual(len(self.resets()), 9)

    def test_nested_symlinks_do_not_expand_discovery_scope(self):
        outside = self.root / "Unrelated.app"
        self.bundle(outside, "com.example.unrelated")
        link = self.app / "Contents" / "SharedSupport" / "Linked.app"
        link.symlink_to(outside, target_is_directory=True)
        result = self.run_script("--diagnose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("com.example.unrelated", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_missing_app_value_is_rejected_before_any_prompt(self):
        for option in ("--app", "--main-app", "--skydive-app"):
            for suffix in ((), ("",), ("--diagnose",), ("--help",), ("-h",), ("--app",), ("--main-app",), ("--include-main-apps",)):
                with self.subTest(option=option, suffix=suffix):
                    result = self.run_script(option, *suffix, reply=f"{self.app}\ny\n")
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertIn(f"{option} requires a path", result.stderr)
                    self.assertNotIn("[y/N]", result.stderr)
                    self.assertEqual(self.resets(), [])

    def install_main_apps(self):
        # App names need not resemble their dynamically read bundle IDs.
        chatgpt = self.applications / "ChatGPT.app"
        codex = self.user_home / "Applications" / "Codex.app"
        self.bundle(chatgpt, "com.example.mainchat")
        self.bundle(codex, "com.example.maincode")
        self.bundle(self.applications / "Unrelated.app", "com.example.unrelated")
        self.bundle(chatgpt / "Contents" / "SharedSupport" / "Helper.app", "com.example.mainhelper")
        return chatgpt, codex

    def test_main_apps_and_computer_use_share_one_confirmation(self):
        self.install_main_apps()
        result = self.run_script("--include-main-apps", reply="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        expected_ids = {"com.example.computeruse", "com.example.client", "com.example.worker",
                        "com.example.mainchat", "com.example.maincode"}
        self.assertEqual(set(self.resets()), {
            f"reset {service} {identifier}"
            for service in ("Accessibility", "ScreenCapture", "AppleEvents")
            for identifier in expected_ids
        })
        self.assertEqual(len(self.resets()), 15)
        self.assertNotIn("No main ChatGPT/Codex apps found", result.stderr)

    def test_missing_requested_main_apps_is_reported_before_confirmation(self):
        result = self.run_script("--include-main-apps", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("No main ChatGPT/Codex apps found", result.stderr)
        self.assertIn("Only Computer Use and Skydive components will be targeted", result.stderr)
        self.assertLess(result.stderr.index("No main ChatGPT/Codex apps found"),
                        result.stderr.index("[y/N]"))
        self.assertEqual(len(self.resets()), 9)

    def test_missing_requested_main_apps_is_reported_in_diagnose(self):
        result = self.run_script("--include-main-apps", "--diagnose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("No main ChatGPT/Codex apps found", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_main_apps_are_listed_in_diagnose_without_resets(self):
        self.install_main_apps()
        result = self.run_script("--diagnose", "--include-main-apps")
        self.assertEqual(result.returncode, 0, result.stderr)
        for identifier in ("com.example.mainchat", "com.example.maincode"):
            self.assertIn(identifier, result.stdout)
        self.assertNotIn("com.example.unrelated", result.stdout)
        self.assertNotIn("com.example.mainhelper", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_cancellation_covers_main_apps_and_computer_use(self):
        self.install_main_apps()
        result = self.run_script("--include-main-apps", reply="\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("com.example.mainchat", result.stdout)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertEqual(self.resets(), [])

    def test_main_apps_work_without_computer_use(self):
        self.install_main_apps()
        shutil.rmtree(self.app)
        result = self.run_script("--include-main-apps", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Computer Use not found", result.stderr)
        self.assertEqual(len(self.resets()), 6)
        self.assertEqual({line.split()[2] for line in self.resets()},
                         {"com.example.mainchat", "com.example.maincode"})

    def test_missing_all_installations_fails_without_prompt(self):
        shutil.rmtree(self.app)
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("No bundle identifiers found", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_custom_main_paths_and_cross_installation_ids_are_deduplicated(self):
        chatgpt, _ = self.install_main_apps()
        custom = self.root / "Custom Main.app"
        self.bundle(custom, "com.example.client")  # Already in Computer Use.
        other = self.root / "Renamed.app"
        self.bundle(other, "com.example.custom")
        result = self.run_script("--main-app", str(chatgpt) + "/.",
                                 "--main-app", str(custom), "--main-app", str(other), reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.resets()), 18)
        self.assertEqual(len(set(self.resets())), 18)
        self.assertIn("reset AppleEvents com.example.custom", self.resets())

    def test_explicit_missing_paths_fail_even_when_other_apps_exist(self):
        self.install_main_apps()
        for option in ("--app", "--main-app", "--skydive-app"):
            with self.subTest(option=option):
                result = self.run_script(option, str(self.root / "Missing.app"), reply="y\n")
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("Not an application bundle", result.stderr)
                self.assertNotIn("[y/N]", result.stderr)
                self.assertEqual(self.resets(), [])

    def install_skydive(self, path):
        self.bundle(path, "com.openai.sky.dive")
        self.bundle(path / "Contents/SharedSupport/SkydiveHelper.app", "com.openai.sky.dive.agent")

    def test_bundled_skydive_is_default_and_mic_is_scoped(self):
        chat, _ = self.install_main_apps()
        self.install_skydive(chat / "Contents/Resources/Skydive.app")
        self.install_skydive(self.root / "codex home/skydive/Skydive.app")
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.count("[y/N]"), 1)
        self.assertEqual(len(self.resets()), 17)
        self.assertCountEqual([r for r in self.resets() if "com.openai.sky.dive" in r],
                              [f"reset {service} {identifier}"
                               for service in ("Accessibility", "ScreenCapture", "AppleEvents", "Microphone")
                               for identifier in ("com.openai.sky.dive", "com.openai.sky.dive.agent")])
        self.assertNotIn("com.example.mainchat", result.stdout)
        self.assertIn("17 succeeded, 0 failed", result.stdout)

    def test_bundled_skydive_preview_without_managed_copy(self):
        chat, _ = self.install_main_apps()
        self.install_skydive(chat / "Contents/Resources/Skydive.app")
        result = self.run_script("--diagnose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("com.openai.sky.dive.agent", result.stdout)
        self.assertIn("Microphone", result.stdout)
        self.assertNotIn("com.example.mainchat", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_managed_skydive_alone_and_mic_failure(self):
        shutil.rmtree(self.app)
        self.install_skydive(self.root / "codex home/skydive/Skydive.app")
        result = self.run_script("--verbose", reply="y\n", fail_service="Microphone")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Microphone: failed", result.stdout)
        self.assertIn("6 succeeded, 2 failed (8 attempted)", result.stdout)

    def test_custom_skydive_does_not_reset_main_app_microphone(self):
        self.install_main_apps()
        custom = self.root / "Custom Skydive.app"
        self.bundle(custom, "com.openai.sky.dive")
        result = self.run_script("--skydive-app", str(custom), "--include-main-apps", reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("reset Accessibility com.example.mainchat", self.resets())
        self.assertEqual([r for r in self.resets() if "Microphone" in r],
                         ["reset Microphone com.openai.sky.dive"])

    def test_unexpected_skydive_id_stops_before_confirmation(self):
        result = self.run_script("--skydive-app", str(self.app), reply="y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Cannot verify Skydive", result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertEqual(self.resets(), [])

    def test_bundled_computer_use_fallback(self):
        chat, _ = self.install_main_apps()
        shutil.rmtree(self.app)
        bundled = chat / "Contents/Resources/cua_node/lib/node_modules/@oai/sky/Codex Computer Use.app"
        self.bundle(bundled, "com.openai.sky.CUAService")
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Skydive not found", result.stderr)
        self.assertCountEqual(self.resets(), [f"reset {s} com.openai.sky.CUAService"
                                              for s in ("Accessibility", "ScreenCapture", "AppleEvents")])

    def test_default_reset_excludes_installed_main_apps(self):
        self.install_main_apps()
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.resets()), 9)
        self.assertEqual({line.split()[2] for line in self.resets()},
                         {"com.example.computeruse", "com.example.client", "com.example.worker"})
        self.assertNotIn("com.example.mainchat", result.stdout)
        self.assertNotIn("com.example.maincode", result.stdout)
        self.assertEqual(result.stderr.count("[y/N]"), 1)

    def test_default_diagnose_excludes_installed_main_apps(self):
        self.install_main_apps()
        result = self.run_script("--diagnose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("com.example.mainchat", result.stdout)
        self.assertNotIn("com.example.maincode", result.stdout)
        self.assertEqual(self.resets(), [])

    def test_default_does_not_fall_back_to_main_apps_without_computer_use(self):
        self.install_main_apps()
        shutil.rmtree(self.app)
        result = self.run_script(reply="y\n")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertNotIn("[y/N]", result.stderr)
        self.assertNotIn("com.example.mainchat", result.stdout)
        self.assertEqual(self.resets(), [])


if __name__ == "__main__":
    unittest.main()
