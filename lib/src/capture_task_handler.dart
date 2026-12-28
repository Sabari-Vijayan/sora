import 'dart:async';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_chunk_recorder.dart';
import 'capture_protocol.dart';
import 'local_store.dart';

@pragma('vm:entry-point')
void captureServiceEntryPoint() {
  FlutterForegroundTask.setTaskHandler(CaptureTaskHandler());
}

/// Runs microphone capture in the foreground-service isolate.
class CaptureTaskHandler extends TaskHandler {
  AudioChunkRecorder? _recorder;
  LocalStore? _store;
  StreamSubscription<AudioChunk>? _chunks;
  bool _released = false;
  bool _armed = false;
  bool _recording = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    try {
      final sessionId = await FlutterForegroundTask.getData<String>(key: captureSessionKey);
      final participantId =
          await FlutterForegroundTask.getData<String>(key: captureParticipantKey);
      final token = await FlutterForegroundTask.getData<String>(key: captureTokenKey);
      final consented =
          await FlutterForegroundTask.getData<bool>(key: captureConsentKey) ?? false;
      if (sessionId == null || participantId == null || token == null) {
        throw StateError('Capture participant data is missing.');
      }
      if (!consented) {
        throw StateError('Participant consent is required before service startup.');
      }

      final support = await getApplicationSupportDirectory();
      _store = await LocalStore.open('${support.path}/conversation_capture.db');
      if (!await _store!.mayArmCapture(sessionId, participantId)) {
        throw StateError('Participant consent is not present in local session storage.');
      }
      _armed = true;
      await FlutterForegroundTask.saveData(key: captureArmedKey, value: true);
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Discussion recording ready',
        notificationText: 'Microphone off — waiting for the host to start.',
        notificationButtons: const [
          NotificationButton(id: 'stop_recording', text: 'Stop'),
        ],
      );
      FlutterForegroundTask.sendDataToMain({'type': 'armed'});
    } on Object catch (error) {
      await _release();
      FlutterForegroundTask.sendDataToMain({
        'type': 'capture_error',
        'message': error.toString(),
      });
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _release();
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'stop_recording') {
      FlutterForegroundTask.sendDataToMain({'type': 'stop_requested'});
    }
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map && data['action'] == 'begin_recording') {
      unawaited(_beginRecording(data));
    } else if (data == 'stop') {
      unawaited(FlutterForegroundTask.stopService());
    }
  }

  Future<void> _beginRecording(Map data) async {
    if (_released || !_armed || _recording) return;
    try {
      final sessionId = await FlutterForegroundTask.getData<String>(key: captureSessionKey);
      final participantId =
          await FlutterForegroundTask.getData<String>(key: captureParticipantKey);
      final consented =
          await FlutterForegroundTask.getData<bool>(key: captureConsentKey) ?? false;
      final hostStarted =
          await FlutterForegroundTask.getData<bool>(key: captureStartedKey) ?? false;
      final token = data['uploadToken'];
      final offset = data['hostClockOffsetMicros'];
      if (!consented || !hostStarted || token is! String || sessionId == null ||
          participantId == null || offset is! int || _store == null) {
        throw StateError('Consent, host start, or participant credentials are missing.');
      }

      _recorder = AudioChunkRecorder();
      _chunks = _recorder!.completedChunks.listen(
        (chunk) => unawaited(_reportChunk(chunk)),
        onError: (Object error, StackTrace stack) {
          FlutterForegroundTask.sendDataToMain({
            'type': 'capture_error',
            'message': error.toString(),
          });
        },
      );
      await _recorder!.start(
        participantConsented: consented,
        hostStarted: hostStarted,
        hostClockOffsetMicros: offset,
        sessionId: sessionId,
        participantId: participantId,
        uploadToken: token,
        store: _store!,
      );
      _recording = true;
      _armed = false;
      await FlutterForegroundTask.saveData(key: captureArmedKey, value: false);
      await FlutterForegroundTask.saveData(key: captureMicOnKey, value: true);
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Microphone on — discussion recording',
        notificationText: 'Audio is being saved on this phone.',
        notificationButtons: const [
          NotificationButton(id: 'stop_recording', text: 'Stop'),
        ],
      );
      FlutterForegroundTask.sendDataToMain({'type': 'mic_on'});
    } on Object catch (error) {
      FlutterForegroundTask.sendDataToMain({
        'type': 'capture_error',
        'message': error.toString(),
      });
      await FlutterForegroundTask.stopService();
    }
  }

  Future<void> _reportChunk(AudioChunk chunk) async {
    await FlutterForegroundTask.saveData(
      key: captureLastChunkKey,
      value: chunk.sequence,
    );
    FlutterForegroundTask.sendDataToMain({
      'type': 'chunk_saved',
      'sequence': chunk.sequence,
    });
  }

  Future<void> _release() async {
    if (_released) return;
    _released = true;
    try {
      await _recorder?.dispose();
    } on Object catch (error) {
      FlutterForegroundTask.sendDataToMain({
        'type': 'capture_error',
        'message': error.toString(),
      });
    }
    await _chunks?.cancel();
    await _store?.close();
    await FlutterForegroundTask.saveData(key: captureMicOnKey, value: false);
    await FlutterForegroundTask.saveData(key: captureArmedKey, value: false);
    FlutterForegroundTask.sendDataToMain({'type': 'mic_off'});
  }
}
