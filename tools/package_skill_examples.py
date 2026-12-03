"""Bundle the six curated results and render real PDF pages for offline preview.
Usage: python tools/package_skill_examples.py /path/to/成品
Requires Poppler (pdftoppm) and Pillow. Originals are copied byte-for-byte.
"""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
PAIRS = {
    'baoyu-slide-deck': '晚安面包 · 天使轮融资路演 (1)',
    'dashi-ppt': '每周留半天，不开会 (1)',
    'huashu-design': '青禾家居｜第三季度运营复盘',
    'gorden-ppt-skill': '老街面馆·新员工上岗培训',
    'ppt-master': '燃动健身－2027年度推广方案初稿 (1)',
    'codex-ppt': '山茶记秋冬新品直播发布',
}

def main():
    source = Path(sys.argv[1])
    out = ROOT / 'packages/readyagent-client/assets/skill_examples'
    out.mkdir(parents=True, exist_ok=True)
    meta = json.loads((ROOT / 'tools/curated_skill_presentation.json').read_text())
    manifest = {}
    for code, stem in PAIRS.items():
        entry = {'title': stem.replace(' (1)', ''), 'prompt': meta[code]['usage_example'], 'files': {}, 'pages': []}
        for ext in ('pptx', 'pdf'):
            original = source / f'{stem}.{ext}'
            dest = out / f'{code}.{ext}'
            shutil.copyfile(original, dest)
            entry['files'][ext] = {'asset': dest.name, 'name': f"{entry['title']}.{ext}", 'sha256': hashlib.sha256(dest.read_bytes()).hexdigest()}
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(['pdftoppm', '-scale-to', '1600', '-png', str(source / f'{stem}.pdf'), str(Path(tmp) / 'page')], check=True, stdout=subprocess.DEVNULL)
            for i, page in enumerate(sorted(Path(tmp).glob('page-*.png')), 1):
                image = Image.open(page).convert('RGB')
                name = f'{code}-{i:02d}.webp'
                image.save(out / name, quality=88)
                image.thumbnail((240, 150))
                thumb = f'{code}-{i:02d}-thumb.webp'
                image.save(out / thumb, quality=80)
                entry['pages'].append({'image': name, 'thumbnail': thumb})
        manifest[code] = entry
        print(code, len(entry['pages']), 'pages', flush=True)
    (out / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')

if __name__ == '__main__':
    main()
