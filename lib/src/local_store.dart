import 'package:sqflite/sqflite.dart';

class LocalSession {
  const LocalSession({
    required this.id,
    required this.hostName,
    required this.roomCode,
    required this.state,
    required this.createdAt,
    this.processingProgress = 0,
  });

  final String id;
  final String hostName;
  final String roomCode;
  final String state;
  final int createdAt;
  final double processingProgress;
}

class LocalParticipant {
  const LocalParticipant({
    required this.id,
    required this.sessionId,
    required this.name,
    required this.deviceId,
    required this.consentAt,
    required this.isHost,
    required this.approved,
    required this.connected,
    this.uploadToken,
    this.roomInvitation,
  });

  final String id;
  final String sessionId;
  final String name;
  final String deviceId;
  final int consentAt;
  final bool isHost;
  final bool approved;
  final bool connected;
  final String? uploadToken;
  final String? roomInvitation;
}

class PendingUploadTarget {
  const PendingUploadTarget({
    required this.sessionId,
    required this.participantId,
    required this.token,
    required this.invitation,
  });

  final String sessionId;
  final String participantId;
  final String token;
  final String invitation;
}

class TranscriptSegment {
  const TranscriptSegment({
    this.id,
    required this.sessionId,
    required this.participantId,
    required this.sourceSequence,
    required this.segmentIndex,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.edited = false,
  });

  final int? id;
  final String sessionId;
  final String participantId;
  final int sourceSequence;
  final int segmentIndex;
  final int startMs;
  final int endMs;
  final String text;
  final bool edited;
}

class LocalChunk {
  const LocalChunk({
    required this.sessionId,
    required this.participantId,
    required this.sequence,
    required this.path,
    required this.startOffsetMicros,
    required this.sha256,
    required this.sizeBytes,
    required this.acknowledged,
  });

  final String sessionId;
  final String participantId;
  final int sequence;
  final String path;
  final int startOffsetMicros;
  final String sha256;
  final int sizeBytes;
  final bool acknowledged;
}

/// On-device SQLite metadata store. Audio remains in private app files.
class LocalStore {
  LocalStore._(this._database, this._databasePath);

  static final Map<String, Future<Database>> _openDatabases = {};
  static final Map<String, int> _references = {};
  final Database _database;
  final String _databasePath;
  bool _closed = false;

  static Future<LocalStore> open(String databasePath) async {
    final future = _openDatabases.putIfAbsent(
      databasePath,
      () => openDatabase(
        databasePath,
        version: 3,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          await db.execute('''
          CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            host_name TEXT NOT NULL,
            room_code TEXT NOT NULL,
            state TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            started_at INTEGER,
            stopped_at INTEGER,
            processing_progress REAL NOT NULL DEFAULT 0
          )
          ''');
          await db.execute('''
          CREATE TABLE participants (
            id TEXT NOT NULL,
            session_id TEXT NOT NULL,
            name TEXT NOT NULL,
            device_id TEXT NOT NULL,
            consent_at INTEGER NOT NULL,
            is_host INTEGER NOT NULL,
            approved INTEGER NOT NULL,
            connected INTEGER NOT NULL,
            upload_token TEXT,
            room_invitation TEXT,
            PRIMARY KEY (session_id, id),
            FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE
          )
          ''');
          await db.execute('''
          CREATE TABLE chunks (
            session_id TEXT NOT NULL,
            participant_id TEXT NOT NULL,
            sequence INTEGER NOT NULL,
            path TEXT NOT NULL,
            start_offset_us INTEGER NOT NULL,
            sha256 TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            acknowledged INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (session_id, participant_id, sequence),
            FOREIGN KEY (session_id, participant_id)
              REFERENCES participants(session_id, id) ON DELETE CASCADE
          )
          ''');
          await db.execute('''
          CREATE TABLE transcript_segments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            participant_id TEXT NOT NULL,
            source_sequence INTEGER NOT NULL,
            segment_index INTEGER NOT NULL,
            start_ms INTEGER NOT NULL,
            end_ms INTEGER NOT NULL,
            text TEXT NOT NULL,
            edited INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY (session_id, participant_id)
              REFERENCES participants(session_id, id) ON DELETE CASCADE
          )
          ''');
          await db.execute('''
          CREATE TABLE asr_chunks (
            session_id TEXT NOT NULL,
            participant_id TEXT NOT NULL,
            sequence INTEGER NOT NULL,
            engine_id TEXT NOT NULL,
            status TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            error TEXT,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (session_id, participant_id, sequence, engine_id),
            FOREIGN KEY (session_id, participant_id, sequence)
              REFERENCES chunks(session_id, participant_id, sequence) ON DELETE CASCADE
          )
          ''');
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('ALTER TABLE participants ADD COLUMN upload_token TEXT');
            await db.execute('ALTER TABLE participants ADD COLUMN room_invitation TEXT');
          }
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE transcript_segments ADD COLUMN source_sequence INTEGER NOT NULL DEFAULT -1',
            );
            await db.execute(
              'ALTER TABLE transcript_segments ADD COLUMN segment_index INTEGER NOT NULL DEFAULT 0',
            );
            await db.execute('''
              CREATE TABLE asr_chunks (
                session_id TEXT NOT NULL,
                participant_id TEXT NOT NULL,
                sequence INTEGER NOT NULL,
                engine_id TEXT NOT NULL,
                status TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                error TEXT,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (session_id, participant_id, sequence, engine_id),
                FOREIGN KEY (session_id, participant_id, sequence)
                  REFERENCES chunks(session_id, participant_id, sequence) ON DELETE CASCADE
              )
            ''');
          }
        },
      ),
    );
    _references[databasePath] = (_references[databasePath] ?? 0) + 1;
    try {
      final database = await future;
      return LocalStore._(database, databasePath);
    } on Object {
      final references = (_references[databasePath] ?? 1) - 1;
      if (references <= 0) {
        _references.remove(databasePath);
        _openDatabases.remove(databasePath);
      } else {
        _references[databasePath] = references;
      }
      rethrow;
    }
  }

  Future<void> createSession(LocalSession session) async {
    await _database.insert('sessions', {
      'id': session.id,
      'host_name': session.hostName,
      'room_code': session.roomCode,
      'state': session.state,
      'created_at': session.createdAt,
    });
  }

  Future<void> upsertSession(LocalSession session) async {
    final existing = await _database.query(
      'sessions',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [session.id],
    );
    if (existing.isEmpty) {
      await createSession(session);
    } else {
      await _database.update(
        'sessions',
        {
          'host_name': session.hostName,
          'room_code': session.roomCode,
        },
        where: 'id = ?',
        whereArgs: [session.id],
      );
    }
  }

  Future<void> setSessionState(String sessionId, String state) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final values = <String, Object?>{'state': state};
    if (state == 'recording') values['started_at'] = now;
    if (state == 'uploading') values['stopped_at'] = now;
    await _database.update('sessions', values, where: 'id = ?', whereArgs: [sessionId]);
  }

  Future<void> upsertParticipant(LocalParticipant participant) async {
    final values = <String, Object?>{
      'id': participant.id,
      'session_id': participant.sessionId,
      'name': participant.name,
      'device_id': participant.deviceId,
      'consent_at': participant.consentAt,
      'is_host': participant.isHost ? 1 : 0,
      'approved': participant.approved ? 1 : 0,
      'connected': participant.connected ? 1 : 0,
      'upload_token': participant.uploadToken,
      'room_invitation': participant.roomInvitation,
    };
    await _database.transaction((txn) async {
      final existing = await txn.query(
        'participants',
        columns: ['id'],
        where: 'session_id = ? AND id = ?',
        whereArgs: [participant.sessionId, participant.id],
      );
      if (existing.isEmpty) {
        await txn.insert('participants', values);
      } else {
        if (participant.uploadToken == null) values.remove('upload_token');
        if (participant.roomInvitation == null) values.remove('room_invitation');
        values.remove('id');
        values.remove('session_id');
        await txn.update(
          'participants',
          values,
          where: 'session_id = ? AND id = ?',
          whereArgs: [participant.sessionId, participant.id],
        );
      }
    });
  }

  Future<void> setParticipantState(
    String sessionId,
    String participantId, {
    bool? approved,
    bool? connected,
  }) async {
    final values = <String, Object?>{};
    if (approved != null) values['approved'] = approved ? 1 : 0;
    if (connected != null) values['connected'] = connected ? 1 : 0;
    if (values.isEmpty) return;
    await _database.update(
      'participants',
      values,
      where: 'session_id = ? AND id = ?',
      whereArgs: [sessionId, participantId],
    );
  }

  Future<void> saveUploadCredentials(
    String sessionId,
    String participantId, {
    required String token,
    required String roomInvitation,
  }) async {
    await _database.update(
      'participants',
      {
        'approved': 1,
        'upload_token': token,
        'room_invitation': roomInvitation,
      },
      where: 'session_id = ? AND id = ?',
      whereArgs: [sessionId, participantId],
    );
  }

  Future<void> revokeUploadCredentials(
    String sessionId,
    String participantId,
  ) async {
    await _database.update(
      'participants',
      {'approved': 0, 'connected': 0, 'upload_token': null},
      where: 'session_id = ? AND id = ?',
      whereArgs: [sessionId, participantId],
    );
  }

  Future<List<PendingUploadTarget>> pendingUploadTargets() async {
    final rows = await _database.rawQuery('''
      SELECT DISTINCT c.session_id, c.participant_id,
          p.upload_token, p.room_invitation
      FROM chunks c
      JOIN participants p
        ON p.session_id = c.session_id AND p.id = c.participant_id
      JOIN sessions s ON s.id = c.session_id
      WHERE c.acknowledged = 0
        AND p.approved = 1
        AND p.consent_at > 0
        AND p.upload_token IS NOT NULL
        AND p.room_invitation IS NOT NULL
        AND s.state IN ('recording', 'uploading')
    ''');
    return rows
        .map((row) => PendingUploadTarget(
              sessionId: row['session_id']! as String,
              participantId: row['participant_id']! as String,
              token: row['upload_token']! as String,
              invitation: row['room_invitation']! as String,
            ))
        .toList(growable: false);
  }

  Future<bool> mayUploadAudio(
    String sessionId,
    String participantId,
    String token,
  ) async {
    final rows = await _database.rawQuery('''
      SELECT 1
      FROM participants p
      JOIN sessions s ON s.id = p.session_id
      WHERE p.session_id = ?
        AND p.id = ?
        AND p.approved = 1
        AND p.consent_at > 0
        AND p.upload_token = ?
        AND s.state IN ('recording', 'uploading')
      LIMIT 1
    ''', [sessionId, participantId, token]);
    return rows.isNotEmpty;
  }

  Future<bool> mayRecordAudio(
    String sessionId,
    String participantId,
    String token,
  ) async {
    final rows = await _database.rawQuery('''
      SELECT 1
      FROM participants p
      JOIN sessions s ON s.id = p.session_id
      WHERE p.session_id = ?
        AND p.id = ?
        AND p.approved = 1
        AND p.consent_at > 0
        AND (p.is_host = 1 OR p.upload_token = ?)
        AND s.state = 'recording'
      LIMIT 1
    ''', [sessionId, participantId, token]);
    return rows.isNotEmpty;
  }

  Future<bool> mayArmCapture(String sessionId, String participantId) async {
    final rows = await _database.rawQuery('''
      SELECT 1
      FROM participants p
      JOIN sessions s ON s.id = p.session_id
      WHERE p.session_id = ?
        AND p.id = ?
        AND p.consent_at > 0
        AND s.state IN ('lobby', 'recording')
      LIMIT 1
    ''', [sessionId, participantId]);
    return rows.isNotEmpty;
  }

  Future<void> recordChunk(LocalChunk chunk) async {
    await _database.transaction((txn) async {
      final existing = await txn.query(
        'chunks',
        columns: ['sha256', 'size_bytes', 'start_offset_us'],
        where: 'session_id = ? AND participant_id = ? AND sequence = ?',
        whereArgs: [chunk.sessionId, chunk.participantId, chunk.sequence],
      );
      if (existing.isNotEmpty) {
        if (existing.single['sha256'] != chunk.sha256 ||
            existing.single['size_bytes'] != chunk.sizeBytes ||
            existing.single['start_offset_us'] != chunk.startOffsetMicros) {
          throw StateError('Chunk sequence already exists with different contents.');
        }
        if (chunk.acknowledged) {
          await txn.update(
            'chunks',
            {'acknowledged': 1},
            where: 'session_id = ? AND participant_id = ? AND sequence = ?',
            whereArgs: [chunk.sessionId, chunk.participantId, chunk.sequence],
          );
        }
        return;
      }
      await txn.insert('chunks', {
        'session_id': chunk.sessionId,
        'participant_id': chunk.participantId,
        'sequence': chunk.sequence,
        'path': chunk.path,
        'start_offset_us': chunk.startOffsetMicros,
        'sha256': chunk.sha256,
        'size_bytes': chunk.sizeBytes,
        'acknowledged': chunk.acknowledged ? 1 : 0,
      });
    });
  }

  Future<List<LocalChunk>> unprocessedChunks(String sessionId, String engineId) async {
    final rows = await _database.rawQuery('''
      SELECT c.*
      FROM chunks c
      LEFT JOIN asr_chunks a
        ON a.session_id = c.session_id
        AND a.participant_id = c.participant_id
        AND a.sequence = c.sequence
        AND a.engine_id = ?
        AND a.status = 'done'
      WHERE c.session_id = ? AND a.sequence IS NULL
      ORDER BY c.start_offset_us ASC, c.participant_id ASC, c.sequence ASC
    ''', [engineId, sessionId]);
    return rows.map(_chunkFromRow).toList(growable: false);
  }

  Future<List<LocalChunk>> chunksForSession(String sessionId) async {
    final rows = await _database.query(
      'chunks',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'start_offset_us ASC, participant_id ASC, sequence ASC',
    );
    return rows.map(_chunkFromRow).toList(growable: false);
  }

  Future<int> processedChunkCount(String sessionId, String engineId) async {
    final rows = await _database.rawQuery('''
      SELECT COUNT(*) AS count FROM asr_chunks
      WHERE session_id = ? AND engine_id = ? AND status = 'done'
    ''', [sessionId, engineId]);
    return rows.single['count']! as int;
  }

  Future<bool> isChunkProcessed(
    String sessionId,
    String participantId,
    int sequence,
    String engineId,
  ) async {
    final rows = await _database.query(
      'asr_chunks',
      columns: ['status'],
      where: 'session_id = ? AND participant_id = ? AND sequence = ? AND engine_id = ?',
      whereArgs: [sessionId, participantId, sequence, engineId],
    );
    return rows.isNotEmpty && rows.single['status'] == 'done';
  }

  Future<void> markChunkProcessing(LocalChunk chunk, String engineId) async {
    await _database.transaction((txn) async {
      final where =
          'session_id = ? AND participant_id = ? AND sequence = ? AND engine_id = ?';
      final args = [chunk.sessionId, chunk.participantId, chunk.sequence, engineId];
      final rows = await txn.query('asr_chunks', where: where, whereArgs: args);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rows.isEmpty) {
        await txn.insert('asr_chunks', {
          'session_id': chunk.sessionId,
          'participant_id': chunk.participantId,
          'sequence': chunk.sequence,
          'engine_id': engineId,
          'status': 'processing',
          'attempts': 1,
          'updated_at': now,
        });
      } else {
        await txn.update(
          'asr_chunks',
          {
            'status': 'processing',
            'attempts': (rows.single['attempts']! as int) + 1,
            'error': null,
            'updated_at': now,
          },
          where: where,
          whereArgs: args,
        );
      }
    });
  }

  Future<void> completeChunkTranscription({
    required LocalChunk chunk,
    required String engineId,
    required List<TranscriptSegment> segments,
  }) async {
    await _database.transaction((txn) async {
      await txn.delete(
        'transcript_segments',
        where: 'session_id = ? AND participant_id = ? AND source_sequence = ?',
        whereArgs: [chunk.sessionId, chunk.participantId, chunk.sequence],
      );
      for (final segment in segments) {
        await txn.insert('transcript_segments', {
          'session_id': segment.sessionId,
          'participant_id': segment.participantId,
          'source_sequence': segment.sourceSequence,
          'segment_index': segment.segmentIndex,
          'start_ms': segment.startMs,
          'end_ms': segment.endMs,
          'text': segment.text,
          'edited': segment.edited ? 1 : 0,
        });
      }
      final where =
          'session_id = ? AND participant_id = ? AND sequence = ? AND engine_id = ?';
      final args = [chunk.sessionId, chunk.participantId, chunk.sequence, engineId];
      final rows = await txn.query('asr_chunks', where: where, whereArgs: args);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rows.isEmpty) {
        await txn.insert('asr_chunks', {
          'session_id': chunk.sessionId,
          'participant_id': chunk.participantId,
          'sequence': chunk.sequence,
          'engine_id': engineId,
          'status': 'done',
          'attempts': 1,
          'updated_at': now,
        });
      } else {
        await txn.update(
          'asr_chunks',
          {'status': 'done', 'error': null, 'updated_at': now},
          where: where,
          whereArgs: args,
        );
      }
    });
  }

  Future<void> failChunkTranscription({
    required LocalChunk chunk,
    required String engineId,
    required String error,
  }) async {
    final where =
        'session_id = ? AND participant_id = ? AND sequence = ? AND engine_id = ?';
    final args = [chunk.sessionId, chunk.participantId, chunk.sequence, engineId];
    final rows = await _database.query('asr_chunks', where: where, whereArgs: args);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (rows.isEmpty) {
      await _database.insert('asr_chunks', {
        'session_id': chunk.sessionId,
        'participant_id': chunk.participantId,
        'sequence': chunk.sequence,
        'engine_id': engineId,
        'status': 'error',
        'attempts': 1,
        'error': error,
        'updated_at': now,
      });
    } else {
      await _database.update(
        'asr_chunks',
        {'status': 'error', 'error': error, 'updated_at': now},
        where: where,
        whereArgs: args,
      );
    }
  }

  Future<int?> sessionStartedAtMillis(String sessionId) async {
    final rows = await _database.query(
      'sessions',
      columns: ['started_at'],
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    if (rows.isEmpty) return null;
    return rows.single['started_at'] as int?;
  }

  Future<String?> sessionState(String sessionId) async {
    final rows = await _database.query(
      'sessions',
      columns: ['state'],
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    return rows.isEmpty ? null : rows.single['state']! as String;
  }

  Future<void> setProcessingProgress(
    String sessionId,
    double progress, {
    String? state,
  }) async {
    if (progress < 0 || progress > 1) {
      throw ArgumentError.value(progress, 'progress', 'must be between 0 and 1');
    }
    final values = <String, Object?>{'processing_progress': progress};
    if (state != null) values['state'] = state;
    await _database.update('sessions', values, where: 'id = ?', whereArgs: [sessionId]);
  }

  Future<List<TranscriptSegment>> transcriptSegments(String sessionId) async {
    final rows = await _database.query(
      'transcript_segments',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'start_ms ASC, participant_id ASC, segment_index ASC',
    );
    return rows
        .map((row) => TranscriptSegment(
              id: row['id']! as int,
              sessionId: row['session_id']! as String,
              participantId: row['participant_id']! as String,
              sourceSequence: row['source_sequence']! as int,
              segmentIndex: row['segment_index']! as int,
              startMs: row['start_ms']! as int,
              endMs: row['end_ms']! as int,
              text: row['text']! as String,
              edited: row['edited'] == 1,
            ))
        .toList(growable: false);
  }

  Future<void> updateTranscriptText(int id, String text) async {
    await _database.update(
      'transcript_segments',
      {'text': text, 'edited': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateParticipantName(
    String sessionId,
    String participantId,
    String name,
  ) async {
    final normalized = name.trim();
    if (normalized.isEmpty || normalized.length > 80) {
      throw ArgumentError.value(name, 'name');
    }
    await _database.update(
      'participants',
      {'name': normalized},
      where: 'session_id = ? AND id = ?',
      whereArgs: [sessionId, participantId],
    );
  }

  Future<void> acknowledgeChunk(
    String sessionId,
    String participantId,
    int sequence,
  ) async {
    await _database.update(
      'chunks',
      {'acknowledged': 1},
      where: 'session_id = ? AND participant_id = ? AND sequence = ?',
      whereArgs: [sessionId, participantId, sequence],
    );
  }

  Future<List<LocalChunk>> pendingChunks(String sessionId, String participantId) async {
    final rows = await _database.query(
      'chunks',
      where: 'session_id = ? AND participant_id = ? AND acknowledged = 0',
      whereArgs: [sessionId, participantId],
      orderBy: 'sequence ASC',
    );
    return rows.map(_chunkFromRow).toList(growable: false);
  }

  Future<List<LocalChunk>> allChunks(String sessionId, String participantId) async {
    final rows = await _database.query(
      'chunks',
      where: 'session_id = ? AND participant_id = ?',
      whereArgs: [sessionId, participantId],
      orderBy: 'sequence ASC',
    );
    return rows.map(_chunkFromRow).toList(growable: false);
  }

  Future<List<LocalSession>> sessions() async {
    final rows = await _database.query('sessions', orderBy: 'created_at DESC');
    return rows
        .map((row) => LocalSession(
              id: row['id']! as String,
              hostName: row['host_name']! as String,
              roomCode: row['room_code']! as String,
              state: row['state']! as String,
              createdAt: row['created_at']! as int,
              processingProgress:
                  ((row['processing_progress'] as num?) ?? 0).toDouble(),
            ))
        .toList(growable: false);
  }

  Future<List<LocalParticipant>> participants(String sessionId) async {
    final rows = await _database.query(
      'participants',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'is_host DESC, name COLLATE NOCASE ASC',
    );
    return rows
        .map((row) => LocalParticipant(
              id: row['id']! as String,
              sessionId: row['session_id']! as String,
              name: row['name']! as String,
              deviceId: row['device_id']! as String,
              consentAt: row['consent_at']! as int,
              isHost: row['is_host'] == 1,
              approved: row['approved'] == 1,
              connected: row['connected'] == 1,
              uploadToken: row['upload_token'] as String?,
              roomInvitation: row['room_invitation'] as String?,
            ))
        .toList(growable: false);
  }

  Future<void> deleteSession(String sessionId) async {
    await _database.delete('sessions', where: 'id = ?', whereArgs: [sessionId]);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final references = (_references[_databasePath] ?? 1) - 1;
    if (references > 0) {
      _references[_databasePath] = references;
      return;
    }
    _references.remove(_databasePath);
    _openDatabases.remove(_databasePath);
    await _database.close();
  }

  static LocalChunk _chunkFromRow(Map<String, Object?> row) => LocalChunk(
        sessionId: row['session_id']! as String,
        participantId: row['participant_id']! as String,
        sequence: row['sequence']! as int,
        path: row['path']! as String,
        startOffsetMicros: row['start_offset_us']! as int,
        sha256: row['sha256']! as String,
        sizeBytes: row['size_bytes']! as int,
        acknowledged: row['acknowledged'] == 1,
      );
}
