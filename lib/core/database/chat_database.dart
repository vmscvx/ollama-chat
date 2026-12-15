import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../agent_models.dart';
import '../models.dart';

class ChatDatabase {
  late final Future<Database> _database = _open();

  Future<String> _databaseDirectory() async {
    if (!Platform.isIOS) return getDatabasesPath();
    const channel = MethodChannel('ollama_chat/storage');
    final directory = await channel.invokeMethod<String>('databaseDirectory');
    if (directory == null || directory.isEmpty) {
      throw StateError('The local iOS database directory is unavailable.');
    }
    return directory;
  }

  Future<Database> _open() async => openDatabase(
    path.join(await _databaseDirectory(), 'ollama_chat.db'),
    version: 3,
    onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
    onUpgrade: (db, previous, _) async {
      if (previous < 2) {
        await db.execute(
          'ALTER TABLE chats ADD COLUMN agent INTEGER NOT NULL DEFAULT 0',
        );
        await db.execute(
          "ALTER TABLE messages ADD COLUMN agent_steps TEXT NOT NULL DEFAULT '[]'",
        );
      }
      if (previous < 3) {
        await db.execute('ALTER TABLE messages ADD COLUMN context_usage TEXT');
      }
    },
    onCreate: (db, version) async {
      await db.execute('''
        CREATE TABLE chats (
          id TEXT PRIMARY KEY, title TEXT NOT NULL, updated_at INTEGER NOT NULL,
          model TEXT NOT NULL, settings TEXT NOT NULL, agent INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE messages (
          id TEXT PRIMARY KEY,
          chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
          position INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL,
          thinking TEXT NOT NULL, model TEXT NOT NULL, photo BLOB,
          interrupted INTEGER NOT NULL, agent_steps TEXT NOT NULL DEFAULT '[]',
          context_usage TEXT,
          UNIQUE(chat_id, position)
        )
      ''');
      await db.execute('CREATE INDEX chats_updated ON chats(updated_at DESC)');
      await db.execute('''
        CREATE TABLE preferences (key TEXT PRIMARY KEY, value TEXT NOT NULL)
      ''');
      await db.execute('''
        CREATE TABLE profiles (id TEXT PRIMARY KEY, data TEXT NOT NULL)
      ''');
      await db.execute('''
        CREATE TABLE presets (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, prompt TEXT NOT NULL
        )
      ''');
    },
  );

  Future<String?> preference(String key) async {
    final rows = await (await _database).query(
      'preferences',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setPreference(String key, String value) async {
    await (await _database).insert('preferences', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<OllamaProfile>> profiles() async {
    final rows = await (await _database).query('profiles', orderBy: 'rowid');
    return [
      for (final row in rows)
        OllamaProfile.fromJson(decodeObject(jsonDecode(row['data'] as String))),
    ];
  }

  Future<void> saveProfile(OllamaProfile profile) async {
    await (await _database).insert('profiles', {
      'id': profile.id,
      'data': jsonEncode(profile.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteProfile(String id) async {
    await (await _database).delete(
      'profiles',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<PromptPreset>> presets() async => _readPresets(await _database);

  Future<List<PromptPreset>> _readPresets(DatabaseExecutor db) async {
    final rows = await db.query('presets', orderBy: 'name');
    return [
      for (final row in rows)
        PromptPreset(
          row['id'] as String,
          row['name'] as String,
          row['prompt'] as String,
        ),
    ];
  }

  Future<void> savePreset(PromptPreset preset) async {
    await (await _database).insert(
      'presets',
      _presetRow(preset),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePreset(String id) async {
    await (await _database).delete('presets', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ChatSummary>> chats([String search = '']) async {
    final db = await _database;
    if (search.trim().isEmpty) return _readChats(db);

    // Dart's case folding also handles Cyrillic; SQLite's built-in LIKE does not.
    final query = search.trim().toLowerCase();
    final rows = await db.rawQuery('''
      SELECT chats.id, chats.title, messages.text
      FROM chats LEFT JOIN messages ON messages.chat_id = chats.id
    ''');
    final matches = {
      for (final row in rows)
        if ((row['title'] as String).toLowerCase().contains(query) ||
            ((row['text'] as String?) ?? '').toLowerCase().contains(query))
          row['id'] as String,
    };
    return (await _readChats(
      db,
    )).where((chat) => matches.contains(chat.id)).toList();
  }

  Future<List<ChatSummary>> _readChats(DatabaseExecutor db) async {
    final rows = await db.query('chats', orderBy: 'updated_at DESC');
    return [for (final row in rows) _chatFromRow(row)];
  }

  Future<ChatSummary?> chat(String id) async {
    final rows = await (await _database).query(
      'chats',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _chatFromRow(rows.single);
  }

  Future<void> renameChat(String id, String title) async {
    await (await _database).update(
      'chats',
      {'title': title},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<ChatMessage>> messages(String chatId) async =>
      _readMessages(await _database, chatId);

  Future<List<ChatMessage>> _readMessages(
    DatabaseExecutor db,
    String chatId,
  ) async {
    final rows = await db.query(
      'messages',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      orderBy: 'position',
    );
    return [for (final row in rows) _messageFromRow(row)];
  }

  Future<void> saveChat(ChatSummary chat) async {
    final db = await _database;
    await db.transaction((tx) async {
      await _saveChat(tx, chat);
    });
  }

  Future<void> _saveChat(DatabaseExecutor db, ChatSummary chat) async {
    final updated = await db.update(
      'chats',
      _chatRow(chat),
      where: 'id = ?',
      whereArgs: [chat.id],
    );
    if (updated == 0) await db.insert('chats', _chatRow(chat));
  }

  Future<void> deleteChat(String id) async {
    await (await _database).delete('chats', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> replaceMessages(
    ChatSummary chat,
    int from,
    List<ChatMessage> suffix,
  ) async {
    await (await _database).transaction((tx) async {
      await _saveChat(tx, chat);
      await tx.delete(
        'messages',
        where: 'chat_id = ? AND position >= ?',
        whereArgs: [chat.id, from],
      );
      for (final (offset, message) in suffix.indexed) {
        await tx.insert(
          'messages',
          _messageRow(chat.id, from + offset, message),
        );
      }
    });
  }

  Future<void> updateResponse(
    String chatId,
    int position,
    ChatMessage response,
  ) async {
    await (await _database).update(
      'messages',
      _messageRow(chatId, position, response),
      where: 'chat_id = ? AND position = ? AND id = ?',
      whereArgs: [chatId, position, response.id],
    );
  }

  Future<String> exportBackup() async =>
      (await _database).transaction((tx) async {
        final chats = await _readChats(tx);
        final presets = await _readPresets(tx);
        return jsonEncode({
          'format': 'ollama-chat',
          'version': 1,
          'presets': presets.map(_presetRow).toList(),
          'chats': [
            for (final chat in chats)
              {
                'id': chat.id,
                'title': chat.title,
                'updated_at': chat.updatedAt.millisecondsSinceEpoch,
                'model': chat.model,
                'settings': chat.settings.toJson(),
                if (chat.mode != ChatMode.standard) 'agent': 1,
                if (chat.mode == ChatMode.webSearch) 'web_search': true,
                'messages': [
                  for (final message in await _readMessages(tx, chat.id))
                    {
                      'id': message.id,
                      'role': message.role.name,
                      'text': message.text,
                      'thinking': message.thinking,
                      'model': message.model,
                      'interrupted': message.interrupted ? 1 : 0,
                      if (message.agentSteps.isNotEmpty)
                        'agent_steps': [
                          for (final step in message.agentSteps) step.toJson(),
                        ],
                      if (message.contextUsage case final usage?)
                        'context_usage': usage.toJson(),
                      if (message.photo case final photo?)
                        'photo': base64Encode(photo.bytes),
                    },
                ],
              },
          ],
        });
      });

  Future<int> importBackup(String payload) async {
    final backup = decodeObject(jsonDecode(payload));
    if (backup['format'] != 'ollama-chat' || backup['version'] != 1) {
      throw const FormatException('Формат резервной копии не поддерживается.');
    }
    final chats = backup['chats'] as List<Object?>;
    final presets = backup['presets'] as List<Object?>;
    return (await _database).transaction((tx) async {
      var imported = 0;
      for (final item in chats) {
        final row = decodeObject(item);
        final chat = _chatFromRow({
          ...row,
          if (row['web_search'] == true) 'agent': 2,
          'settings': jsonEncode(decodeObject(row['settings'])),
        });
        final existing = await tx.query(
          'chats',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [chat.id],
        );
        if (existing.isNotEmpty) continue;
        await tx.insert('chats', _chatRow(chat));
        for (final (position, item)
            in (row['messages'] as List<Object?>).indexed) {
          final message = decodeObject(item);
          final encoded = message['photo'] as String?;
          if (encoded != null &&
              encoded.length > ((maximumPhotoBytes + 2) ~/ 3) * 4) {
            throw const FormatException(
              'Фото в резервной копии превышает 1 МБ.',
            );
          }
          final restored = _messageFromRow({
            ...message,
            'photo': encoded == null ? null : base64Decode(encoded),
            'agent_steps': jsonEncode(message['agent_steps'] ?? const []),
            'context_usage': switch (message['context_usage']) {
              final Json usage => jsonEncode(usage),
              _ => null,
            },
          });
          await tx.insert('messages', _messageRow(chat.id, position, restored));
        }
        imported++;
      }
      for (final item in presets) {
        final preset = decodeObject(item);
        await tx.insert(
          'presets',
          _presetRow(
            PromptPreset(
              preset['id'] as String,
              preset['name'] as String,
              preset['prompt'] as String,
            ),
          ),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      return imported;
    });
  }

  Json _chatRow(ChatSummary chat) => {
    'id': chat.id,
    'title': chat.title,
    'updated_at': chat.updatedAt.millisecondsSinceEpoch,
    'model': chat.model,
    'settings': jsonEncode(chat.settings.toJson()),
    'agent': switch (chat.mode) {
      ChatMode.standard => 0,
      ChatMode.agent => 1,
      ChatMode.webSearch => 2,
    },
  };

  ChatSummary _chatFromRow(Json row) => ChatSummary(
    id: row['id'] as String,
    title: row['title'] as String,
    updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    model: row['model'] as String,
    mode: switch (row['agent']) {
      1 => ChatMode.agent,
      2 => ChatMode.webSearch,
      _ => ChatMode.standard,
    },
    settings: GenerationSettings.fromJson(
      decodeObject(jsonDecode(row['settings'] as String)),
    ),
  );

  Json _presetRow(PromptPreset preset) => {
    'id': preset.id,
    'name': preset.name,
    'prompt': preset.prompt,
  };

  Json _messageRow(String chatId, int position, ChatMessage message) => {
    'id': message.id,
    'chat_id': chatId,
    'position': position,
    'role': message.role.name,
    'text': message.text,
    'thinking': message.thinking,
    'model': message.model,
    'photo': message.photo?.bytes,
    'interrupted': message.interrupted ? 1 : 0,
    'agent_steps': jsonEncode([
      for (final step in message.agentSteps) step.toJson(),
    ]),
    'context_usage': switch (message.contextUsage) {
      final usage? => jsonEncode(usage.toJson()),
      null => null,
    },
  };

  ChatMessage _messageFromRow(Json row) => ChatMessage(
    id: row['id'] as String,
    role: MessageRole.values.byName(row['role'] as String),
    text: row['text'] as String,
    thinking: row['thinking'] as String,
    model: row['model'] as String,
    photo: switch (row['photo']) {
      final Uint8List bytes => PhotoAttachment(bytes),
      _ => null,
    },
    interrupted: row['interrupted'] == 1,
    agentSteps: AgentStep.readList(
      jsonDecode(row['agent_steps'] as String? ?? '[]'),
    ),
    contextUsage: ContextUsage.fromJson(
      jsonDecode(row['context_usage'] as String? ?? 'null'),
    ),
  );
}
