import 'dart:io';

import 'local_store.dart';

/// Deletes a local session's private files and metadata.
class SessionArchive {
  SessionArchive({required this.store, required this.sessionsDirectory});

  final LocalStore store;
  final Directory sessionsDirectory;
  static final _safeSessionId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  Future<void> delete(String sessionId) async {
    if (!_safeSessionId.hasMatch(sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId', 'invalid session ID');
    }
    final sessionDirectory = Directory('${sessionsDirectory.path}/$sessionId');
    if (await sessionDirectory.exists()) {
      await sessionDirectory.delete(recursive: true);
    }
    await store.deleteSession(sessionId);
  }
}
