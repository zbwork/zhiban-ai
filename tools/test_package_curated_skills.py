import io
from pathlib import Path
import tempfile
import unittest
import zipfile

from package_curated_skills import archive, snapshot


class SkillPackageTests(unittest.TestCase):
    def test_runtime_distributions_survive_without_secrets_or_caches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            included = ['SKILL.md', 'project/dist/theme-runtime/theme09.module.mjs',
                        'project/packages/html-deck-to-pptx/dist/editable.min.mjs',
                        'scripts/render_goal_deck.sh']
            excluded = ['project/node_modules/pkg/index.js', '.env.local',
                        'project/.env', 'output/deck.html', '__pycache__/a.pyc']
            for name in included + excluded:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('test')
            files = snapshot(root)
            self.assertEqual(set(included), set(files))
            with zipfile.ZipFile(io.BytesIO(archive(files))) as bundle:
                self.assertEqual(set(included), set(bundle.namelist()))
                self.assertTrue(bundle.getinfo('scripts/render_goal_deck.sh').external_attr >> 16 & 0o111)


if __name__ == '__main__':
    unittest.main()
