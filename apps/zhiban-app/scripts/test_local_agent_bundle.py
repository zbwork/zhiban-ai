import importlib.util
from pathlib import Path
import unittest
import json
from community_agent_bundle import check_community_bundle, reject_bundled_engines
import tempfile

spec = importlib.util.spec_from_file_location('bundle', Path(__file__).with_name('bundle_local_agent_macos.py'))
bundle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bundle)


class Architectures(unittest.TestCase):
    def test_single_and_universal(self):
        self.assertEqual(bundle.target_architectures({}, 'arm64'), ['arm64'])
        self.assertEqual(bundle.target_architectures({}, 'x86_64'), ['x64'])
        self.assertEqual(bundle.target_architectures({'ARCHS': 'x86_64 arm64'}, 'arm64'), ['arm64', 'x64'])
        self.assertEqual(bundle.target_architectures({'ARCHS': 'arm64 x86_64 arm64'}, 'x86_64'), ['arm64', 'x64'])

    def test_active_debug_architecture(self):
        self.assertEqual(bundle.target_architectures({'ARCHS': 'arm64 x86_64', 'ONLY_ACTIVE_ARCH': 'YES'}, 'arm64'), ['arm64'])
        self.assertEqual(bundle.target_architectures({'ARCHS': 'arm64 x86_64', 'ONLY_ACTIVE_ARCH': 'YES'}, 'x86_64'), ['x64'])

    def test_explicit_intel_debug_target_is_not_replaced_with_arm(self):
        self.assertEqual(bundle.target_architectures({'ARCHS': 'x86_64', 'ONLY_ACTIVE_ARCH': 'YES'}, 'arm64'), ['x64'])

    def test_invalid_target_fails_before_writing(self):
        for target in ['', 'i386', 'arm64 i386', '$(ARCHS_STANDARD)']:
            with self.assertRaises(RuntimeError):
                bundle.target_architectures({'ARCHS': target}, 'arm64')


class CommunityPayload(unittest.TestCase):
    def test_default_build_uses_engine_free_lock(self):
        reject_bundled_engines(bundle.PACKAGE)

    def test_rejects_optional_payload_before_running_helper(self):
        with tempfile.TemporaryDirectory() as directory:
            helper = Path(directory)
            (helper / 'package-lock.json').write_text('{"packages": {}}')
            for path in ('native/python-win32-x64', 'native/ms-playwright-darwin-arm64',
                         'node_modules/@deepseek-ai/libreoffice-kit', 'node_modules/tesseract.js-core'):
                with self.subTest(path=path):
                    payload = helper / path
                    payload.mkdir(parents=True)
                    with self.assertRaisesRegex(RuntimeError, 'included in the installer'):
                        check_community_bundle(None, helper, {}, 1)
                    payload.rmdir()

    def test_rejects_stale_or_transitive_engine(self):
        with tempfile.TemporaryDirectory() as directory:
            helper = Path(directory)
            lock = helper / 'package-lock.json'
            lock.write_text(json.dumps({'packages': {'node_modules/example/node_modules/@openai/codex': {}}}))
            with self.assertRaisesRegex(RuntimeError, 'dependency'):
                reject_bundled_engines(helper)
            lock.write_text('{"packages": {}}')
            for path in ('native/codex', 'node_modules/@deepseek-ai/dsh-app-boot'):
                stale = helper / path
                stale.mkdir(parents=True)
                with self.assertRaisesRegex(RuntimeError, 'Unexpected bundled engine'):
                    reject_bundled_engines(helper)
                stale.rmdir()


if __name__ == '__main__':
    unittest.main()
