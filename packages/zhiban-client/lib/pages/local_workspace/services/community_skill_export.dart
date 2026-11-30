import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'community_skill_catalog.dart';
import 'community_skill_installer.dart';

/// Export a portable skill ZIP, not the catalog's nested transport envelope.
/// Uses the same checksum/path/size validation as installation, without installing.
Future<Uint8List> exportCommunitySkill(
  Map<String, dynamic> item, {
  CommunitySkillCatalog? client,
}) async {
  final bundle = await (client ?? CommunitySkillCatalog())
      .downloadBundle(item['skill_uuid'] as String);
  return compute(buildCommunitySkillExport, <String, Object>{
    'bytes': bundle.bytes,
    'sha256': bundle.sha256,
    'code': item['code'] as String,
    'version': item['latest_version'] as String,
  });
}

Uint8List buildCommunitySkillExport(Map<String, Object> input) {
  final parsed = parseCommunitySkillBundle(input);
  final files = parsed['files'] as Map<String, Uint8List>;
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
