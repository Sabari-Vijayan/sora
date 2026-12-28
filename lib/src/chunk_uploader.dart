import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'chunk_vault.dart';
import 'local_network.dart';
import 'local_store.dart';

class ChunkUploadResult {
  const ChunkUploadResult({
    required this.acknowledged,
    required this.pending,
  });

  final int acknowledged;
  final int pending;
  bool get complete => pending == 0;
}

class _RejectedChunkUpload implements Exception {
  const _RejectedChunkUpload(this.message);
  final String message;
}

/// Retries unacknowledged chunks in sequence order. A process restart simply
/// queries the same persistent queue and resumes at the first missing ack.
class ChunkUploader {
  ChunkUploader({HttpClient? httpClient}) : _httpClient = httpClient ?? HttpClient() {
    _httpClient.connectionTimeout = const Duration(seconds: 8);
  }

  final HttpClient _httpClient;
  static const _maxAttempts = 4;

  Future<ChunkUploadResult> uploadPending({
    required LocalStore store,
    required String sessionId,
    required String participantId,
    required Uri roomInvitation,
    required String token,
  }) async {
    final address = InternetAddress.tryParse(roomInvitation.host);
    if (roomInvitation.scheme != 'ws' ||
        address == null ||
        !isLocalRoomAddress(address)) {
      throw ArgumentError.value(roomInvitation, 'roomInvitation', 'must be a local room URL');
    }
    if (token.isEmpty) throw ArgumentError.value(token, 'token');
    if (!await store.mayUploadAudio(sessionId, participantId, token)) {
      throw StateError('Consent, host start, or host approval is missing.');
    }
    final pending = await store.pendingChunks(sessionId, participantId);
    var acknowledged = 0;
    for (final chunk in pending) {
      await _uploadOne(chunk, roomInvitation, token);
      await store.acknowledgeChunk(sessionId, participantId, chunk.sequence);
      acknowledged++;
    }
    final remaining = await store.pendingChunks(sessionId, participantId);
    if (remaining.isEmpty) {
      final allChunks = await store.allChunks(sessionId, participantId);
      for (final chunk in allChunks) {
        final file = File(chunk.path);
        if (await file.exists()) await file.delete();
      }
    }
    return ChunkUploadResult(acknowledged: acknowledged, pending: remaining.length);
  }

  /// Resume previously consented, host-started transfers when the app opens.
  /// Failures stay queued for the next launch or an explicit retry.
  Future<void> resumePending(LocalStore store) async {
    final targets = await store.pendingUploadTargets();
    for (final target in targets) {
      try {
        await uploadPending(
          store: store,
          sessionId: target.sessionId,
          participantId: target.participantId,
          roomInvitation: Uri.parse(target.invitation),
          token: target.token,
        );
      } on Object {
        // The durable queue remains unacknowledged and can be resumed later.
      }
    }
  }

  Future<void> _uploadOne(LocalChunk chunk, Uri invitation, String token) async {
    final file = File(chunk.path);
    if (!await file.exists()) {
      throw FileSystemException('Pending audio chunk is missing', chunk.path);
    }
    final bytes = await file.readAsBytes();
    if (bytes.length != chunk.sizeBytes ||
        sha256.convert(bytes).toString() != chunk.sha256.toLowerCase()) {
      throw const ChunkIntegrityException('local chunk failed checksum verification');
    }

    final uri = Uri(
      scheme: 'http',
      host: invitation.host,
      port: invitation.port,
      pathSegments: ['chunks', chunk.participantId, '${chunk.sequence}'],
    );
    Object? lastError;
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      try {
        final request = await _httpClient.putUrl(uri);
        request.headers
          ..set('X-Join-Token', token)
          ..set('X-Chunk-Start-Offset-Micros', '${chunk.startOffsetMicros}')
          ..set('X-Chunk-SHA256', chunk.sha256)
          ..contentLength = bytes.length;
        request.add(bytes);
        final response =
            await request.close().timeout(const Duration(seconds: 20));
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == HttpStatus.ok ||
            response.statusCode == HttpStatus.created) {
          final decoded = jsonDecode(body);
          if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
            throw const HttpException('host did not acknowledge the audio chunk');
          }
          return;
        }
        if (response.statusCode == HttpStatus.internalServerError ||
            response.statusCode == HttpStatus.serviceUnavailable ||
            response.statusCode == HttpStatus.requestTimeout) {
          lastError = HttpException('temporary upload error: ${response.statusCode}');
        } else {
          throw _RejectedChunkUpload(
            'host rejected chunk ${chunk.sequence}: ${response.statusCode} $body',
          );
        }
      } on SocketException catch (error) {
        lastError = error;
      } on HttpException catch (error) {
        lastError = error;
      } on FormatException catch (error) {
        lastError = error;
      } on TimeoutException catch (error) {
        lastError = error;
      }
      if (attempt + 1 < _maxAttempts) {
        await Future<void>.delayed(Duration(milliseconds: 250 * (1 << attempt)));
      }
    }
    throw lastError ?? const SocketException('chunk upload failed');
  }

  void close() => _httpClient.close(force: true);
}
