import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'community_skill_catalog.dart';
import 'community_skill_installer.dart';

/// Opens an unsent desktop agent draft. It never starts a thread/run through an API.
/// Both clients reuse the readyagent workspace with their project-scoped skills.
enum SkillHandoffTarget {
  codex('Codex', '.agents'),
  claudeCode('Claude Code', '.claude');

  const SkillHandoffTarget(this.label, this.skillDirectory);
  final String label;
  final String skillDirectory;
}

class DesktopSkillHandoff {
  DesktopSkillHandoff(
      {CommunitySkillCatalog? catalog,
      this.root,
      this.launcher,
      this.target = SkillHandoffTarget.codex})
      : catalog = catalog ?? CommunitySkillCatalog();

  final SkillHandoffTarget target;
  final CommunitySkillCatalog catalog;
  final String? root;
  final Future<bool> Function(Uri)? launcher;

  Future<String> open(Map<String, dynamic> skill, String prompt) async {
    if (prompt.trim().isEmpty) throw StateError('请先填写提示词');
    if (target == SkillHandoffTarget.claudeCode && prompt.length > 14000) {
      throw StateError('提示词超过 Claude Code 链接的 14000 字符限制，请缩短后重试');
    }
    final bundle = await catalog.downloadBundle(skill['skill_uuid'] as String);
    final parsed = await compute(parseCommunitySkillBundle, <String, Object>{
      'bytes': bundle.bytes,
      'sha256': bundle.sha256,
      'code': skill['code'] as String,
      'version': skill['latest_version'] as String,
    });
    final base =
        root ?? '${(await getApplicationDocumentsDirectory()).path}/readyagent';
    final workspace = await compute(_writeWorkspace, <String, Object>{
      'base': base,
      'code': skill['code'] as String,
      'files': parsed['files']!,
      'prompt': prompt,
      'skillDirectory': target.skillDirectory,
    });
    final uri = target == SkillHandoffTarget.codex
        ? codexDraftUri(workspace, prompt)
        : claudeDraftUri(workspace, prompt);
    try {
      final opened = await (launcher ?? _launch)(uri);
      if (!opened) throw StateError('${target.label} 未响应');
    } catch (_) {
      throw StateError('无法打开 ${target.label}，请确认已安装并打开过客户端。'
          '技能和提示词已保存在：$workspace');
    }
    return workspace;
  }

  static Future<bool> _launch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Use percent encoding (including spaces/newlines) for the custom URL scheme.
Uri codexDraftUri(String workspace, String prompt) =>
    Uri.parse('codex://threads/new?path=${Uri.encodeComponent(workspace)}'
        '&prompt=${Uri.encodeComponent(prompt)}');

Uri claudeDraftUri(String workspace, String prompt) =>
    Uri.parse('claude://code/new?folder=${Uri.encodeComponent(workspace)}'
        '&q=${Uri.encodeComponent(prompt)}');

String _writeWorkspace(Map<String, Object> input) {
  final base = Directory(input['base'] as String)..createSync(recursive: true);
  final workspace = base.resolveSymbolicLinksSync();
  final code =
      input['code'] as String; // Validated by parseCommunitySkillBundle.
  final skills = Directory('$workspace/${input['skillDirectory']}/skills');
  for (final path in ['$workspace/${input['skillDirectory']}', skills.path]) {
    _requireType(path, FileSystemEntityType.directory);
    Directory(path).createSync();
  }
  final destination = Directory('${skills.path}/$code');
  _requireType(destination.path, FileSystemEntityType.directory);
  final prompt = File('$workspace/prompt.txt');
  _requireType(prompt.path, FileSystemEntityType.file);
  final files = input['files'] as Map<String, Uint8List>;
  // Do not rewrite unchanged skills while an existing desktop session uses them.
  final unchanged = destination.existsSync() &&
      destination
              .listSync(recursive: true, followLinks: false)
              .where((e) => e is! Directory)
              .length ==
          files.length &&
      files.entries.every((e) {
        final file = File('${destination.path}/${e.key}');
        return FileSystemEntity.typeSync(file.path, followLinks: false) ==
                FileSystemEntityType.file &&
            file.resolveSymbolicLinksSync() == file.absolute.path &&
            listEquals(file.readAsBytesSync(), e.value);
      });
  if (!unchanged) _replaceSkill(destination, files);
  prompt.writeAsStringSync(input['prompt'] as String, flush: true);
  return workspace;
}

void _requireType(String path, FileSystemEntityType expected) {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type != FileSystemEntityType.notFound && type != expected) {
    throw StateError('技能工作目录存在不兼容的文件或链接：$path');
  }
}

void _replaceSkill(Directory destination, Map<String, Uint8List> files) {
  final stage = destination.parent.createTempSync('.handoff-');
  final previous = Directory('${stage.path}/previous');
  final next = Directory('${stage.path}/next')..createSync();
  var committed = false;
  try {
    for (final entry in files.entries) {
      final file = File('${next.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(entry.value, flush: true);
    }
    if (destination.existsSync()) destination.renameSync(previous.path);
    try {
      next.renameSync(destination.path);
      committed = true;
    } catch (_) {
      if (previous.existsSync()) previous.renameSync(destination.path);
      rethrow;
    }
  } finally {
    // Only staging/old skill resources are removed, never the workspace/output.
    // If rollback itself fails, retain the previous copy for recovery.
    if (stage.existsSync() && (committed || !previous.existsSync())) {
      stage.deleteSync(recursive: true);
    }
  }
}
