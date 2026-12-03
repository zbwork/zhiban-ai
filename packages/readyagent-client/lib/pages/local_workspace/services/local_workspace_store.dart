import 'dart:convert';
import 'dart:io';
import 'package:collection/collection.dart';
import 'builtin_employee.dart';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:uuid/uuid.dart';

typedef LocalRow = Map<String, Object?>;

/// Authoritative local data. This is intentionally separate from the expiring
/// server chat cache and never stores credentials.
class LocalWorkspaceStore {
  LocalWorkspaceStore(this.db);
  final Database db;
  static const uuid = Uuid();

  static Future<String> databasePath() async =>
      '${(await getApplicationSupportDirectory()).path}/community_workspace_v1.db';

  static Future<LocalWorkspaceStore> open({
    DatabaseFactory? factory,
    String? path,
    List<dynamic>? skills,
  }) async {
    if (factory == null && (Platform.isWindows || Platform.isLinux)) {
      ffi.sqfliteFfiInit();
      factory = ffi.databaseFactoryFfi;
    }
    final location = path ?? await databasePath();
    final database = await (factory ?? databaseFactory).openDatabase(location,
        options: OpenDatabaseOptions(
          version: 8,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onUpgrade: (db, oldVersion, newVersion) async {
            if (oldVersion < 8) {
              await db.execute(
                  "ALTER TABLE messages ADD COLUMN blocks TEXT NOT NULL DEFAULT '[]'");
            }
            if (oldVersion < 7) await _createTaskTables(db);
            if (oldVersion < 6) {
              await db.execute(
                  "ALTER TABLE messages ADD COLUMN timeline TEXT NOT NULL DEFAULT '[]'");
            }
            if (oldVersion < 5) {
              await _addSkillPresentationColumns(db);
            }
            if (oldVersion < 4) {
              await db.execute(
                  "ALTER TABLE messages ADD COLUMN attachments TEXT NOT NULL DEFAULT '[]'");
            }
            if (oldVersion < 3) {
              await db.execute(
                  "ALTER TABLE employees ADD COLUMN metadata TEXT NOT NULL DEFAULT '{}'");
            }
            if (oldVersion < 2) {
              for (final column in [
                'category_id INTEGER NOT NULL DEFAULT 1',
                "version TEXT NOT NULL DEFAULT ''",
                "usage_example TEXT NOT NULL DEFAULT ''",
                'executable INTEGER NOT NULL DEFAULT 1',
                'sort_order INTEGER NOT NULL DEFAULT 1000',
              ]) {
                await db.execute('ALTER TABLE skills ADD COLUMN $column');
              }
            }
          },
          onCreate: (db, version) async {
            await _createTaskTables(db);
            await db.execute(
                'CREATE TABLE employees (id TEXT PRIMARY KEY, name TEXT NOT NULL, prompt TEXT NOT NULL, provider_id TEXT NOT NULL, model_id TEXT NOT NULL, skills TEXT NOT NULL, created INTEGER NOT NULL)');
            await db.execute(
                "CREATE TABLE messages (id TEXT PRIMARY KEY, employee_id TEXT NOT NULL REFERENCES employees(id) ON DELETE CASCADE, role TEXT NOT NULL, content TEXT NOT NULL, status TEXT NOT NULL, created INTEGER NOT NULL, blocks TEXT NOT NULL DEFAULT '[]')");
            await db.execute(
                "ALTER TABLE messages ADD COLUMN attachments TEXT NOT NULL DEFAULT '[]'");
            await db.execute(
                "ALTER TABLE messages ADD COLUMN timeline TEXT NOT NULL DEFAULT '[]'");
            await db.execute(
                'CREATE INDEX messages_employee ON messages(employee_id, created)');
            await db.execute(
                "ALTER TABLE employees ADD COLUMN metadata TEXT NOT NULL DEFAULT '{}'");
            await db.execute(
                "CREATE TABLE skills (id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL, prompt TEXT NOT NULL, category_id INTEGER NOT NULL DEFAULT 1, version TEXT NOT NULL DEFAULT '', usage_example TEXT NOT NULL DEFAULT '', executable INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 1000)");
            await _addSkillPresentationColumns(db);
          },
        ));
    final store = LocalWorkspaceStore(database);
    await database.transaction((txn) async {
      await txn.execute(
          'CREATE TABLE IF NOT EXISTS community_catalog (id INTEGER PRIMARY KEY, body TEXT NOT NULL)');
      await txn.execute(
          'CREATE TABLE IF NOT EXISTS community_skill_packages (id TEXT PRIMARY KEY, body TEXT NOT NULL)');
      // Old catalog rows remain available to employee bindings, never the market.
      await txn.update('skills', {'listed': 0});
      await txn.update('skills', {'icon_url': ''},
          where: 'icon_url LIKE ?', whereArgs: ['asset:assets/local_skills/%']);
      for (final skill in skills ?? const []) {
        await txn.insert('skills', Map<String, Object?>.from(skill as Map),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      final interrupted = await txn.query('local_task_runs',
          where: 'status = ?', whereArgs: ['running']);
      for (final run in interrupted) {
        final jobs = await txn
            .query('local_tasks', where: 'id = ?', whereArgs: [run['job_id']]);
        if (jobs.isNotEmpty) {
          final body = Map<String, dynamic>.from(
              jsonDecode(jobs.single['body'] as String) as Map);
          await txn.update(
              'local_tasks',
              {
                'body': jsonEncode({
                  ...body,
                  'last_run_status': 'cancelled',
                  'last_run_summary': '客户端退出，本次执行已中断'
                })
              },
              where: 'id = ?',
              whereArgs: [run['job_id']]);
        }
      }
      await txn.update('local_task_runs',
          {'status': 'interrupted', 'error': '客户端退出，本次执行已中断'},
          where: 'status = ?', whereArgs: ['running']);
      await txn.update('messages', {'status': 'interrupted'},
          where: 'status = ?', whereArgs: ['pending']);
    });
    return store;
  }

  static Future<void> _createTaskTables(Database db) async {
    await db.execute(
        'CREATE TABLE local_tasks (id TEXT PRIMARY KEY, employee_id TEXT NOT NULL, body TEXT NOT NULL, next_run INTEGER, enabled INTEGER NOT NULL, updated INTEGER NOT NULL)');
    await db.execute(
        'CREATE INDEX local_tasks_due ON local_tasks(enabled, next_run)');
    // Snapshots intentionally survive deleting a task or employee.
    await db.execute(
        "CREATE TABLE local_task_runs (id TEXT PRIMARY KEY, job_id TEXT NOT NULL, employee_id TEXT NOT NULL, job_name TEXT NOT NULL, started INTEGER NOT NULL, status TEXT NOT NULL, body TEXT NOT NULL, summary TEXT NOT NULL DEFAULT '', error TEXT, message_id TEXT, duration INTEGER NOT NULL DEFAULT 0)");
    await db.execute(
        'CREATE INDEX local_task_runs_job ON local_task_runs(job_id, started)');
  }

  static Future<void> _addSkillPresentationColumns(Database db) async {
    for (final column in [
      "icon_url TEXT NOT NULL DEFAULT ''",
      "source TEXT NOT NULL DEFAULT 'builtin'",
      'download_count INTEGER NOT NULL DEFAULT 0',
      'listed INTEGER NOT NULL DEFAULT 1',
    ]) {
      await db.execute('ALTER TABLE skills ADD COLUMN $column');
    }
  }

  Future<void> ensureBuiltinEmployee() async {
    await db.transaction((txn) async {
      await txn.insert('employees', BuiltinEmployee.row(),
          conflictAlgorithm: ConflictAlgorithm.ignore);
      // Keep one existing employee row, its messages and all other preferences.
      await txn.rawUpdate(r"""UPDATE employees SET metadata =
        json_set(COALESCE(metadata, '{}'), '$.local_engine', 'codex')
        WHERE json_extract(metadata, '$.local_engine') IS NULL
        OR json_extract(metadata, '$.local_engine') IN ('dsh','codex_app_server')""");
      final rows = await txn.query('employees',
          where: 'id = ?', whereArgs: [BuiltinEmployee.id], limit: 1);
      final metadata = Map<String, dynamic>.from(
          jsonDecode(rows.single['metadata'] as String) as Map);
      // Upgrade the bundled portrait without replacing chat preferences/history.
      if (metadata['official_collection_version'] != 2 &&
          metadata['avatar_url'] != BuiltinEmployee.avatarUrl) {
        metadata['avatar_url'] = BuiltinEmployee.avatarUrl;
        await txn.update('employees', {'metadata': jsonEncode(metadata)},
            where: 'id = ?', whereArgs: [BuiltinEmployee.id]);
      }
    });
  }

  /// Official profile refresh must never replace chat settings or user data.
  Future<void> syncBuiltinProfile(Map<String, dynamic> item) async {
    if (item['uuid'] != BuiltinEmployee.id) return;
    await ensureBuiltinEmployee();
    await db.transaction((txn) async {
      final row = (await txn.query('employees', where: 'id = ?',
          whereArgs: [BuiltinEmployee.id], limit: 1)).single;
      final metadata = Map<String, dynamic>.from(
          jsonDecode(row['metadata'] as String) as Map);
      metadata.addAll({
        'official_collection_version': 2,
        'avatar_url': item['avatar_url'],
        'description': item['intro'] ?? '',
        'welcome_msg': item['welcome_msg'] ?? '',
        'system_prompt': item['system_prompt'],
        'tags': item['tags'] ?? [],
      });
      await txn.update('employees', {
        'name': item['name'], 'prompt': item['system_prompt'],
        'metadata': jsonEncode(metadata),
      }, where: 'id = ?', whereArgs: [BuiltinEmployee.id]);
    });
  }

  Future<List<LocalRow>> employees() => db.rawQuery('''
    SELECT e.*, (SELECT content FROM messages WHERE employee_id=e.id ORDER BY created DESC, rowid DESC LIMIT 1) AS last_content, (SELECT MAX(created) FROM messages WHERE employee_id=e.id) AS last_message
    FROM employees e ORDER BY COALESCE(last_message,e.created) DESC
  ''');
  Future<List<LocalRow>> skills() =>
      db.query('skills', orderBy: 'sort_order, id');

  Future<Map<String, dynamic>?> cachedSkillCatalog() async {
    final rows = await db.query('community_catalog', limit: 1);
    return rows.isEmpty
        ? null
        : jsonDecode(rows.first['body'] as String) as Map<String, dynamic>;
  }

  Future<void> cacheSkillCatalog(
      Map<String, dynamic> catalog, List<LocalRow> rows) async {
    await db.transaction((txn) async {
      // Preserve executable skills and existing employee bindings. Removed
      // catalog entries stay available to old bindings but leave the market.
      await txn.update('skills', {'listed': 0});
      for (final row in rows) {
        final existing = await txn.query('skills',
            where: 'id = ?', whereArgs: [row['id']], limit: 1);
        final value = {...row};
        if (existing.isNotEmpty && existing.first['executable'] != 0) {
          value['prompt'] = existing.first['prompt'];
          value['executable'] = existing.first['executable'];
          value['version'] = existing.first['version'];
        }
        await txn.insert('skills', value,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await txn.insert(
          'community_catalog', {'id': 1, 'body': jsonEncode(catalog)},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<Map<String, dynamic>?> installedSkill(String id) async {
    final rows = await db.query('community_skill_packages',
        where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty
        ? null
        : jsonDecode(rows.single['body'] as String) as Map<String, dynamic>;
  }

  Future<void> recordInstalledSkill(
      String id, Map<String, dynamic> metadata, String prompt) async {
    await db.transaction((txn) async {
      await txn.insert(
          'community_skill_packages', {'id': id, 'body': jsonEncode(metadata)},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.update('skills',
          {'prompt': prompt, 'executable': 1, 'version': metadata['version']},
          where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<List<LocalRow>> messages(String employee) => db.query('messages',
      where: 'employee_id = ?',
      whereArgs: [employee],
      orderBy: 'created, rowid');

  /// Conditional update preserves concurrent manual choices and other fields.
  Future<int> fillMissingEmployeeModels(String providerId, String modelId) =>
      db.update('employees', {'provider_id': providerId, 'model_id': modelId},
          where: "COALESCE(provider_id, '') = '' AND COALESCE(model_id, '') = ''");

  Future<void> saveEmployee(LocalRow row) async {
    final value = Map<String, Object?>.from(row)
      ..remove('last_message')
      ..remove('last_content');
    final settings = jsonDecode(value['metadata'] as String? ?? '{}') as Map;
    if (const ['dsh', 'codex_app_server'].contains(settings['local_engine'])) {
      settings['local_engine'] = 'codex';
      value['metadata'] = jsonEncode(settings);
    }
    if (settings.containsKey('local_engine') && !const ['codex', 'claude'].contains(settings['local_engine'])) {
      throw StateError('请选择 Codex 或 Claude Code');
    }
    await db.transaction((txn) async {
      if (value['id'] == BuiltinEmployee.id) {
        final existing = await txn.query('employees',
            where: 'id = ?', whereArgs: [BuiltinEmployee.id], limit: 1);
        if (existing.isEmpty ||
            !const DeepCollectionEquality().equals(
                _builtinProfile(existing.single),
                _builtinProfile({...existing.single, ...value}))) {
          throw StateError('小知是内置员工，不能编辑');
        }
      }
      final count = await txn.update('employees', value,
          where: 'id = ?', whereArgs: [value['id']]);
      if (count == 0) await txn.insert('employees', value);
    });
  }

  // Chat preferences remain configurable; the built-in identity and persona do not.
  static LocalRow _builtinProfile(LocalRow row) {
    final metadata = Map<String, dynamic>.from(
        jsonDecode(row['metadata'] as String? ?? '{}') as Map)
      ..remove('workspace')
      ..remove('permission_mode')
      ..remove('local_engine');
    return {
      'name': row['name'],
      'prompt': row['prompt'],
      'skills': row['skills'],
      'metadata': metadata,
    };
  }

  Future<void> deleteEmployee(String id) async {
    if (id == BuiltinEmployee.id) throw StateError('小知是内置员工，不能删除');
    await db.transaction((txn) async {
      await txn
          .delete('local_tasks', where: 'employee_id = ?', whereArgs: [id]);
      await txn.delete('employees', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<({String user, String reply})> startTurn(String employee, String text,
      {required String attachments, required List<Map<String, Object?>> blocks}) =>
      db.transaction((txn) async {
        final user = await _insertMessage(txn, employee, 'user', text,
            attachments: attachments, blocks: blocks);
        final reply = await _insertMessage(txn, employee, 'assistant', '', status: 'pending');
        return (user: user, reply: reply);
      });

  Future<String> addMessage(String employee, String role, String content,
      {String status = 'complete',
      String attachments = '[]',
      List<Map<String, Object?>> blocks = const []}) =>
      _insertMessage(db, employee, role, content,
          status: status, attachments: attachments, blocks: blocks);

  Future<String> _insertMessage(DatabaseExecutor executor, String employee,
      String role, String content,
      {String status = 'complete',
      String attachments = '[]',
      List<Map<String, Object?>> blocks = const []}) async {
    final id = uuid.v4();
    await executor.insert('messages', {
      'id': id,
      'employee_id': employee,
      'role': role,
      'content': content,
      'attachments': attachments,
      'blocks': jsonEncode(blocks),
      'status': status,
      'created': DateTime.now().millisecondsSinceEpoch,
    });
    return id;
  }

  Future<void> finishMessage(String id, String content, String status,
      {String? attachments, String? timeline}) async {
    await db.update(
        'messages',
        {
          'content': content,
          'status': status,
          if (attachments != null) 'attachments': attachments,
          if (timeline != null) 'timeline': timeline
        },
        where: 'id = ?',
        whereArgs: [id]);
  }
}
