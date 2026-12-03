"""Build the six reviewed skill snapshots from an explicit local source directory.
No runtime fetch, credentials, dependency caches or generated decks are included.
Usage: python3 tools/package_curated_skills.py --source /path/to/skills
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'packages/readyagent-client/assets/community_skills'
VERSION = '2026.12.03'
SPECS = [
 ('baoyu-slide-deck', '宝玉 · 路演与提案', '适合融资路演、客户产品提案、产品发布会。生成图片式演示页，适合重视觉的展示。', '请根据我提供的产品资料，制作一份面向投资人的融资路演，先确认大纲与视觉风格。图片生成需要可用的生图服务。', 'https://github.com/JimLiu/baoyu-skills'),
 ('dashi-ppt', '大师 · 品牌与分享', '适合品牌宣讲、线下沙龙、校友会和行业分享会。交付可在浏览器播放和编辑的 HTML 演示。', '根据我的材料做一份 15 分钟的线下沙龙分享，先确认主题风格，交付 HTML 演示。需要 Node.js 20+，首次运行需安装依赖；也可按需导出 PPTX。', 'https://github.com/chuspeeism/dashi-ppt-skill'),
 ('huashu-design', '花叔 · 工作汇报', '适合工作汇报、述职、项目进度汇报和产品功能演示。以 HTML 呈现重点、数据与演示内容。', '把这份项目资料整理成向领导汇报的演示，突出进度、数据和需要决策的事项，先给出设计方向。', 'https://github.com/alchaincyf/huashu-design'),
 ('gorden-ppt-skill', 'Gorden · 培训与例会', '适合新员工培训、制度宣讲、部门例会汇报。使用你有权使用的 PPTX 模板替换文案，保留原版式。', '使用我提供的 PPTX 模板，把入职材料制作成新员工培训课件，保持模板排版。需提供有权使用的模板；本版本不包含上游限制商用的模板图片及 PPTX。需要 Python 与相关依赖。', 'https://github.com/GordenSun/GordenPPTSkill'),
 ('ppt-master', 'PPT Master · 汇报初稿', '适合先给领导确认汇报框架、各页标题的初稿阶段。先梳理逻辑，再逐步制作演示稿。', '请先把材料整理成汇报框架与每页结论标题，确认后再生成 PPTX。保留可编辑元素，需要 Python 及技能要求的依赖。', 'https://github.com/hugohe3/ppt-master'),
 ('codex-ppt', 'Codex PPT · 大屏展示', '适合直播大屏、发布会开场、线下活动播放、海报式展示。交付图片式 PPTX，页面文字不能单独编辑。', '根据活动主题生成一套 16:9 大屏展示 PPTX，先确认大纲、视觉风格和一页样张。需要可用的图片生成服务与 Python 依赖。', 'https://github.com/ningzimu/codex-ppt-skill'),
]
# dist can contain the only distributable runtime (e.g. Dashi's prebuilt themes).
# Exclude dependency caches and task outputs, not upstream runtime artifacts.
EXCLUDED = {'node_modules', '__pycache__', '.git', '.DS_Store', '.venv', 'venv', 'output', 'outputs'}

def snapshot(root):
    result = {}
    for path in sorted(root.rglob('*')):
        rel = path.relative_to(root)
        if any(part in EXCLUDED or part.startswith('.env') for part in rel.parts):
            continue
        if path.is_symlink():
            raise ValueError(f'Symlink is not distributable: {rel}')
        if path.is_file() and path.suffix not in {'.pyc', '.log'}:
            result[rel.as_posix()] = path.read_bytes()
    return result

def archive(files):
    result = io.BytesIO()
    with zipfile.ZipFile(result, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, data in sorted(files.items()):
            info = zipfile.ZipInfo(name, (2026, 11, 28, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (0o100755 if name.endswith('.sh') else 0o100644) << 16
            z.writestr(info, data)
    return result.getvalue()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--only', choices=[spec[0] for spec in SPECS], action='append')
    args = parser.parse_args()
    source = args.source
    DEST.mkdir(parents=True, exist_ok=True)
    catalog = DEST / 'catalog.json'
    items = json.loads(catalog.read_text())['items'] if args.only and catalog.exists() else []
    for order, (code, name, desc, example, upstream) in enumerate(SPECS):
        if args.only and code not in args.only:
            continue
        files = snapshot(source / code)
        assert 'SKILL.md' in files, code
        if code == 'baoyu-slide-deck':
            files.update({f'dependencies/baoyu-image-gen/{p}': data for p, data in snapshot(source / 'baoyu-image-gen').items()})
        if code == 'gorden-ppt-skill':
            files = {p: data for p, data in files.items() if not p.startswith('templates/')}
            files['UPSTREAM_SKILL.md'] = files['SKILL.md']
            files['SKILL.md'] = '''---
name: gorden-ppt-skill
description: 使用用户提供的有权使用的 PPTX 模板制作新员工培训、制度宣讲和部门例会汇报，保留排版并替换文字。
---
# Gorden PPT · 自有模板版
本发行包不包含上游 templates/ 下限制商用的视觉资产。先请用户提供有权使用的 PPTX 模板。
有模板后，读取本目录 UPSTREAM_SKILL.md 的「模式 B：用户自己带 PPT 模板」和 references/workflow.md，使用包内 scripts/ 完成替换与验收。
不要执行模式 A，不要假称存在内置模板，不要自动下载受限模板。用户未提供模板时说明需要模板，或经用户同意选择其他已添加技能。
保留原模板与源文件，另存可编辑 PPTX；检查文本溢出、页数、数据一致性并交付真实文件。
原始来源与授权说明见 LICENSE、NOTICE.md 和 UPSTREAM_SKILL.md。
'''.encode()
        files['READYAGENT_INTEGRATION.md'] = f'''# ReadyAgent 集成说明
来源：{upstream}
快照版本：{VERSION}
适用场景：{desc}
使用前确认交付格式和依赖，缺少依赖/生图服务时如实说明，不能伪造生成成功。
运行目录可能只读；需要安装依赖、写缓存或输出时，将完整技能复制到用户工作目录后操作，并遵守当前权限审批。不要改原始资料。
宝玉生图后端随该技能存放于 dependencies/baoyu-image-gen/SKILL.md；其余技能按原说明选择可用后端。
首次运行联网安装依赖或使用收费图片服务前说明用途，不携带发布者的环境配置或密钥。
上游署名、LICENSE/NOTICE（如有）保留。Gorden 模板资产不随包分发。
'''.encode()
        assert len(files) <= 20000 and sum(map(len, files.values())) <= 100 * 1024**2, code
        pkg = archive(files)
        assert len(pkg) <= 50 * 1024**2, code
        manifest = {'format_version': 1, 'skills': [{'code': code, 'version': {'version': VERSION, 'package_path': 'skill.zip', 'package_sha256': hashlib.sha256(pkg).hexdigest()}}]}
        bundle = archive({'manifest.json': json.dumps(manifest).encode(), 'skill.zip': pkg})
        (DEST / f'{code}.zip').write_bytes(bundle)
        items = [item for item in items if item['code'] != code]
        items.append({'skill_uuid': f'curated-{code}', 'code': code, 'name': name, 'description': desc,
                      'latest_version': VERSION, 'category_id': 1, 'sort_order': order, 'install_count': 0,
                      'usage_example': example, 'source': 'open_source', 'upstream_url': upstream,
                      'bundle_asset': f'assets/community_skills/{code}.zip', 'bundle_sha256': hashlib.sha256(bundle).hexdigest()})
        print(code, len(files), f'{len(bundle)/1024**2:.1f} MB')
    presentation = json.loads((ROOT / 'tools/curated_skill_presentation.json').read_text())
    items.sort(key=lambda item: item['sort_order'])
    for item in items:
        item.update(presentation.get(item['code'], {}))
    (DEST / 'catalog.json').write_text(json.dumps({'items': items, 'categories': [{'id': 1, 'code': 'presentation', 'name': 'PPT 与演示', 'sort_order': 0}], 'total': len(items)}, ensure_ascii=False, indent=2)+'\n')

if __name__ == '__main__':
    main()
