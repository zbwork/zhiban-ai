"""Real filesystem regression for deep, non-ASCII npm dependency paths."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from bundle_local_agent_windows import copy_skill_runtime, copy_tree, filesystem_path, promote_stage, publish_runtime


class WindowsBundlePromotion(unittest.TestCase):
    def test_failed_upgrade_restores_previous_complete_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            old, new = Path(tmp) / 'local-agent', Path(tmp) / 'staged'
            for tree in (old, new):
                tree.mkdir()
                (tree / 'version').write_text(tree.name)
            def fail_new(source, target):
                if source == new:
                    raise PermissionError('busy')
                promote_stage(source, target)
            with patch('bundle_local_agent_windows.promote_stage', side_effect=fail_new):
                with self.assertRaises(PermissionError):
                    publish_runtime(new, old)
            self.assertEqual((old / 'version').read_text(), 'local-agent')
            self.assertEqual((new / 'version').read_text(), 'staged')
            publish_runtime(new, old)
            self.assertEqual((old / 'version').read_text(), 'staged')
            self.assertEqual(list(Path(tmp).iterdir()), [old])

    def failure(self, code):
        error = OSError('rename failed')
        error.winerror = code
        return error

    def test_transient_windows_refusal_recovers(self):
        for code in (5, 32):
            with self.subTest(code=code):
                stage, destination = Mock(), Mock()
                destination.exists.return_value = False
                stage.replace.side_effect = [self.failure(code), None]
                with patch('bundle_local_agent_windows.sys.platform', 'win32'), patch('bundle_local_agent_windows.time.sleep') as sleep:
                    promote_stage(stage, destination)
                self.assertEqual(stage.replace.call_count, 2)
                sleep.assert_called_once()

    def test_persistent_refusal_raises_original_error_at_deadline(self):
        stage, destination = Mock(), Mock()
        destination.exists.return_value = False
        error = self.failure(5)
        stage.replace.side_effect = error
        with patch('bundle_local_agent_windows.sys.platform', 'win32'), patch('bundle_local_agent_windows.time.monotonic', side_effect=[0, 0, 10]), patch('bundle_local_agent_windows.time.sleep'):
            with self.assertRaises(OSError) as caught:
                promote_stage(stage, destination)
        self.assertIs(caught.exception, error)
        self.assertEqual(stage.replace.call_count, 2)

    def test_other_errors_platforms_and_new_targets_fail_without_waiting(self):
        for platform, code, exists in [('win32', 2, False), ('linux', 5, False), ('win32', 5, True)]:
            with self.subTest(platform=platform, code=code, exists=exists):
                stage, destination = Mock(), Mock()
                destination.exists.return_value = exists
                error = self.failure(code)
                stage.replace.side_effect = error
                with patch('bundle_local_agent_windows.sys.platform', platform), patch('bundle_local_agent_windows.time.sleep') as sleep:
                    with self.assertRaises(OSError) as caught:
                        promote_stage(stage, destination)
                self.assertIs(caught.exception, error)
                stage.replace.assert_called_once_with(destination)
                sleep.assert_not_called()


class WindowsSkillRuntime(unittest.TestCase):
    def test_requires_and_copies_python_and_headless_shell(self):
        with tempfile.TemporaryDirectory() as directory:
            package, helper = Path(directory) / 'package', Path(directory) / 'helper'
            (helper / 'native').mkdir(parents=True)
            with self.assertRaisesRegex(RuntimeError, 'skill Python'):
                copy_skill_runtime(helper, package)
            (package / 'native/python-win32-x64').mkdir(parents=True)
            (package / 'native/python-win32-x64/python.exe').write_bytes(b'MZ')
            with self.assertRaisesRegex(RuntimeError, 'skill browser'):
                copy_skill_runtime(helper, package)
            shell = package / 'native/ms-playwright-win32-x64/chromium_headless_shell-1243'
            (shell / 'chrome-headless-shell-win64').mkdir(parents=True)
            (shell / 'chrome-headless-shell-win64/chrome-headless-shell.exe').write_bytes(b'MZ')
            with self.assertRaisesRegex(RuntimeError, 'skill browser'):
                copy_skill_runtime(helper, package)
            (shell / 'INSTALLATION_COMPLETE').touch()
            copy_skill_runtime(helper, package)
            self.assertTrue((helper / 'native/python-win32-x64/python.exe').is_file())
            self.assertEqual((helper / 'native/python-win32-x64/python3.exe').read_bytes(), b'MZ')
            self.assertTrue((helper / 'native/ms-playwright-win32-x64/chromium_headless_shell-1243/chrome-headless-shell-win64/chrome-headless-shell.exe').is_file())


class WindowsBundleChecks(unittest.TestCase):
    def test_failure_is_visible_in_non_verbose_flutter_build(self):
        script = Path(__file__).with_name('bundle_local_agent_windows.py')
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run([sys.executable, str(script), str(Path(directory) / 'invalid'),
                                     '--sandbox', str(Path(directory) / 'missing.exe'),
                                     '--path-addon', str(Path(directory) / 'missing.node')],
                                    capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertRegex(result.stderr, r':\s*error ZB1002: ')


class WindowsBundlePaths(unittest.TestCase):
    def test_copies_and_removes_deep_dependency_tree(self):
        with tempfile.TemporaryDirectory(prefix='zhiban bundle ') as temporary:
            root = Path(temporary)
            source = root / '源 dependencies'
            destination = root / '安装目录 with spaces'
            relative = Path(*(['nested-package-name-0123456789'] * 10)) / '模块.js'
            original = Path(filesystem_path(source / relative))
            original.parent.mkdir(parents=True)
            original.write_bytes(b'export const intact = true;\n')
            self.assertGreater(len(str(destination / relative)), 260)
            try:
                copy_tree(source, destination)
                self.assertEqual(Path(filesystem_path(destination / relative)).read_bytes(), original.read_bytes())
            finally:
                shutil.rmtree(filesystem_path(source))
                if destination.exists():
                    shutil.rmtree(filesystem_path(destination))

    @unittest.skipUnless(sys.platform == 'win32', 'requires Windows path semantics')
    def test_preserves_extended_paths_and_formats_unc(self):
        self.assertEqual(filesystem_path(r'\\?\C:\bundle'), r'\\?\C:\bundle')
        self.assertEqual(filesystem_path(r'\\server\share\bundle'), r'\\?\UNC\server\share\bundle')


if __name__ == '__main__':
    unittest.main()
