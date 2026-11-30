import 'dart:convert';
import 'dart:io';

import '../../chat/widgets/messages/chat_markdown.dart' show isChatDocumentUrl;
import 'local_attachment.dart';
import 'local_workspace_store.dart';

/// Projects published documents into the Markdown download cards. Raw messages
/// and all revision files stay in storage.
class LocalDownloadCards {
  final _sources = <String, Future<({String absolute, String relative})?>>{};

  // A snapshot has its own path even when the same source is published twice.
  // The private artifact record keeps the original identity after a file moves.
  static Future<({String absolute, String relative})?> _readSource(
      String snapshot) async {
    final revision = File(snapshot).parent;
    final outputs = revision.parent.parent;
    if (outputs.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull !=
        'outputs') {
      return null;
    }
    final revisionId =
        revision.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final record = File.fromUri(
        outputs.parent.uri.resolve('artifacts/$revisionId/record.json'));
    try {
      final data = jsonDecode(await record.readAsString());
      final source = data is Map ? data['source'] : null;
      if (source is Map &&
          source['workspace'] is String &&
          source['name'] is String) {
        final relative = source['name'] as String;
        final absolute = Directory(source['workspace'] as String)
            .uri
            .resolveUri(Uri(path: relative))
            .toFilePath();
        return (absolute: absolute, relative: relative);
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
    return null;
  }

  Future<LocalRow> project(LocalRow row) async {
    if (row['role'] != 'assistant') return row;
    final attachments = LocalAttachment.decode(row['attachments']);
    final docs = attachments.where((f) => isChatDocumentUrl(f.name)).toList();
    if (docs.isEmpty) return row;

    // Markdown often uses forward slashes even when a Windows snapshot
    // records the same file with native drive and directory separators.
    String pathKey(String path) =>
        Platform.isWindows ? path.replaceAll(r'\', '/') : path;
    final latest = <String, LocalAttachment>{};
    final aliases = <String, String>{};
    for (final doc in docs) {
      final source = await (_sources[doc.path] ??= _readSource(doc.path));
      final key = pathKey(source?.absolute ?? doc.path);
      if (source != null) {
        aliases[pathKey(source.relative)] = key;
        aliases[pathKey('./${source.relative}')] = key;
      }
      latest[key] = doc;
      aliases[key] = key;
      aliases[pathKey(doc.path)] = key;
    }

    final shown = <String>{};
    String card(String key, String label) {
      final uri = Uri.file(latest[key]!.path)
          .toString()
          .replaceAll('(', '%28')
          .replaceAll(')', '%29');
      return '[$label](<$uri>)';
    }

    final body =
        (row['content'] as String).replaceAllMapped(_markdownTokens, (match) {
      final m = match as RegExpMatch;
      final target = m.namedGroup('angle') ?? m.namedGroup('url');
      if (target == null) return m[0]!; // fenced code or inline code
      final decoded = _decodedPath(target);
      final key = aliases[pathKey(target)] ??
          (decoded == null ? null : aliases[pathKey(decoded)]);
      if (key == null) return m[0]!;
      final label = m.namedGroup('label')!;
      return shown.add(key) ? card(key, label) : '';
    });
    return {
      ...row,
      'content': [
        if (body.trim().isNotEmpty) body.trimRight(),
        for (final key in latest.keys)
          if (!shown.contains(key))
            card(key, latest[key]!.name.replaceAll(']', r'\]')),
      ].join('\n\n'),
      'attachments': jsonEncode(attachments
          .where((f) => !isChatDocumentUrl(f.name))
          .map((f) => f.toJson())
          .toList()),
      'output_files': latest.values.map((f) => f.file).toList(),
    };
  }

  static String? _decodedPath(String target) {
    try {
      if (target.startsWith('file:')) return Uri.parse(target).toFilePath();
      return Uri.decodeComponent(target);
    } on FormatException {
      return null;
    } on UnsupportedError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static final _markdownTokens = RegExp(
    r'(?<fence>^`{3,}|^~{3,})[^\n]*\n[\s\S]*?(?:^\k<fence>[ \t]*$|(?![\s\S]))'
    r'|(?<ticks>`+)[^`]*?\k<ticks>'
    r'|!?\[(?<label>(?:\\.|[^\]\n])*)\]\((?:<(?<angle>[^>\n]+)>|(?<url>(?:[^()\s]|\([^()\n]*\))+))\)',
    multiLine: true,
  );
}
