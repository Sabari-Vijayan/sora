import 'dart:convert';
import 'dart:io';

import 'package:conversation_capture/src/room_client.dart';
import 'package:conversation_capture/src/room_server.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

class _UploadResponse {
  const _UploadResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

Future<_UploadResponse> _upload({
  required HttpClient client,
  required RoomServer server,
  required String participantId,
  required String token,
  required int sequence,
  required int offset,
  required String checksum,
  required List<int> bytes,
}) async {
  final uri = Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: server.port,
    path: '/chunks/$participantId/$sequence',
  );
  final request = await client.putUrl(uri);
  request.headers
    ..set('X-Join-Token', token)
    ..set('X-Chunk-Start-Offset-Micros', '$offset')
    ..set('X-Chunk-SHA256', checksum)
    ..contentLength = bytes.length;
  request.add(bytes);
  final response = await request.close();
  final body = await utf8.decoder.bind(response).join();
  return _UploadResponse(response.statusCode, body);
}

void main() {
  test('authenticated chunk upload validates checksum and retries idempotently', () async {
    final temp = await Directory.systemTemp.createTemp('capture-upload-');
    final server = await RoomServer.create(
      hostName: 'Host',
      hostConsentAt: DateTime.now().millisecondsSinceEpoch,
      bindAddress: InternetAddress.loopbackIPv4,
      storageDirectory: temp,
    );
    final guest = await RoomClient.join(
      invitation: server.inviteFor(InternetAddress.loopbackIPv4),
      roomCode: server.roomCode,
      name: 'Guest',
      deviceId: 'upload-guest',
      consentGiven: true,
      consentAt: DateTime.now().millisecondsSinceEpoch,
    );
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await guest.close();
      await server.close();
      await temp.delete(recursive: true);
    });

    final approval = guest.messages.firstWhere((message) => message.type == 'approved');
    await server.approve(guest.participantId);
    await approval;
    final token = guest.uploadToken!;
    final bytes = [1, 2, 3, 4];
    final checksum = sha256.convert(bytes).toString();

    final beforeStart = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: token,
      sequence: 0,
      offset: 500,
      checksum: checksum,
      bytes: bytes,
    );
    expect(beforeStart.statusCode, HttpStatus.conflict);

    final start = guest.messages.firstWhere((message) => message.type == 'start');
    await server.start();
    await start;

    final badChecksum = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: token,
      sequence: 0,
      offset: 500,
      checksum: List.filled(64, '0').join(),
      bytes: bytes,
    );
    expect(badChecksum.statusCode, HttpStatus.badRequest);

    final first = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: token,
      sequence: 0,
      offset: 500,
      checksum: checksum,
      bytes: bytes,
    );
    expect(first.statusCode, HttpStatus.created);
    expect(File('${server.storageDirectory.path}/${guest.participantId}/000000.pcm')
        .readAsBytesSync(), bytes);

    final retry = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: token,
      sequence: 0,
      offset: 500,
      checksum: checksum,
      bytes: bytes,
    );
    expect(retry.statusCode, HttpStatus.ok);
    expect(jsonDecode(retry.body)['duplicate'], isTrue);

    final conflictingBytes = [5, 6, 7, 8];
    final conflict = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: token,
      sequence: 0,
      offset: 500,
      checksum: sha256.convert(conflictingBytes).toString(),
      bytes: conflictingBytes,
    );
    expect(conflict.statusCode, HttpStatus.conflict);

    final unauthorized = await _upload(
      client: client,
      server: server,
      participantId: guest.participantId,
      token: 'wrong-token',
      sequence: 1,
      offset: 960500,
      checksum: checksum,
      bytes: bytes,
    );
    expect(unauthorized.statusCode, HttpStatus.unauthorized);
  });
}
