import 'dart:io';
import 'dart:async';

import 'package:crypto/crypto.dart';

class ChunkIntegrityException implements Exception {
  const ChunkIntegrityException(this.message);
  final String message;

  @override
  String toString() => 'ChunkIntegrityException: $message';
}

class ChunkConflictException implements Exception {
  const ChunkConflictException(this.message);
  final String message;
}

class StoredChunk {
  const StoredChunk({
    required this.path,
    required this.sequence,
    required this.startOffsetMicros,
    required this.sha256,
    required this.sizeBytes,
    required this.duplicate,
  });

  final String path;
  final int sequence;
  final int startOffsetMicros;
  final String sha256;
  final int sizeBytes;
  final bool duplicate;
}

/// Durable, idempotent host storage for validated PCM16 audio chunks.
class ChunkVault {
  ChunkVault(this.rootDirectory);

  static const maxChunkBytes = 960000;
  static final Map<String, Future<void>> _writes = {};
  final Directory rootDirectory;

  Future<StoredChunk> store({
    required String participantId,
    required int sequence,
    required int startOffsetMicros,
    required String expectedSha256,
    required List<int> bytes,
  }) async {
    if (!_safeId.hasMatch(participantId)) {
      throw const ChunkIntegrityException('invalid participant ID');
    }
    if (sequence < 0 || startOffsetMicros < 0) {
      throw const ChunkIntegrityException('sequence and offset must be non-negative');
    }
    if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(expectedSha256)) {
      throw const ChunkIntegrityException('SHA-256 checksum must be 64 hexadecimal characters');
    }
    if (bytes.isEmpty || bytes.length > maxChunkBytes || bytes.length.isOdd) {
      throw const ChunkIntegrityException('chunk size must be 2..960000 even PCM bytes');
    }
    final actualSha256 = sha256.convert(bytes).toString();
    if (actualSha256 != expectedSha256.toLowerCase()) {
      throw const ChunkIntegrityException('chunk checksum does not match');
    }

    final participantDirectory = Directory('${rootDirectory.path}/$participantId');
    await participantDirectory.create(recursive: true);
    final target = File(
      '${participantDirectory.path}/${sequence.toString().padLeft(6, '0')}.pcm',
    );
    final previous = _writes[target.path] ?? Future<void>.value();
    final released = Completer<void>();
    _writes[target.path] = released.future;
    await previous;
    try {
      return await _storeLocked(
        target: target,
        sequence: sequence,
        startOffsetMicros: startOffsetMicros,
        actualSha256: actualSha256,
        bytes: bytes,
      );
    } finally {
      released.complete();
      if (identical(_writes[target.path], released.future)) {
        _writes.remove(target.path);
      }
    }
  }

  Future<StoredChunk> _storeLocked({
    required File target,
    required int sequence,
    required int startOffsetMicros,
    required String actualSha256,
    required List<int> bytes,
  }) async {
    if (await target.exists()) {
      final existing = await target.readAsBytes();
      if (sha256.convert(existing).toString() != actualSha256 ||
          existing.length != bytes.length) {
        throw const ChunkConflictException(
          'a different chunk already occupies this participant sequence',
        );
      }
      return StoredChunk(
        path: target.path,
        sequence: sequence,
        startOffsetMicros: startOffsetMicros,
        sha256: actualSha256,
        sizeBytes: bytes.length,
        duplicate: true,
      );
    }

    final temporary = File('${target.path}.${_temporarySuffix()}.tmp');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
    } on FileSystemException {
      // A concurrent idempotent retry may win the rename race.
      if (await target.exists()) {
        final existing = await target.readAsBytes();
        if (sha256.convert(existing).toString() == actualSha256 &&
            existing.length == bytes.length) {
          return StoredChunk(
            path: target.path,
            sequence: sequence,
            startOffsetMicros: startOffsetMicros,
            sha256: actualSha256,
            sizeBytes: bytes.length,
            duplicate: true,
          );
        }
        throw const ChunkConflictException(
          'a different chunk already occupies this participant sequence',
        );
      }
      rethrow;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    return StoredChunk(
      path: target.path,
      sequence: sequence,
      startOffsetMicros: startOffsetMicros,
      sha256: actualSha256,
      sizeBytes: bytes.length,
      duplicate: false,
    );
  }

  static final _safeId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static int _nonce = 0;
  static String _temporarySuffix() => '${DateTime.now().microsecondsSinceEpoch}-${_nonce++}';
}
