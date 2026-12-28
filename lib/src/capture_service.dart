import 'dart:async';
import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:record/record.dart';

import 'capture_protocol.dart';
import 'capture_task_handler.dart';
import 'local_store.dart';

enum CapturePhase { stopped, starting, armed, recording, stopping, error }

class CaptureStatus {
  const CaptureStatus({
    required this.phase,
    this.lastChunk = -1,
    this.error,
  });

  final CapturePhase phase;
  final int lastChunk;
  final String? error;

  bool get microphoneOn => phase == CapturePhase.recording;
}

/// Main-isolate coordinator for the Android microphone foreground service.
class CaptureService {
  CaptureService._();

  static final CaptureService instance = CaptureService._();
  static const _stopButtonId = 'stop_recording';

  final _status = StreamController<CaptureStatus>.broadcast();
  CaptureStatus _current = const CaptureStatus(phase: CapturePhase.stopped);
  Completer<void>? _startCompleted;
  Completer<void>? _armedCompleted;
  Completer<void>? _recordingStarted;
  bool _initialized = false;

  CaptureStatus get current => _current;
  Stream<CaptureStatus> get status => _status.stream;

  Future<void> initialize() async {
    if (_initialized) return;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'conversation_capture_microphone',
        channelName: 'Discussion recording',
        channelDescription: 'Visible while this phone microphone is recording.',
        channelImportance: NotificationChannelImportance.MAX,
        priority: NotificationPriority.MAX,
        onlyAlertOnce: true,
        enableVibration: false,
        playSound: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: false,
        allowAutoRestart: false,
        stopWithTask: true,
      ),
    );
    _initialized = true;

    if (Platform.isAndroid && await FlutterForegroundTask.isRunningService) {
      final micOn = await FlutterForegroundTask.getData<bool>(key: captureMicOnKey) ?? false;
      final armed = await FlutterForegroundTask.getData<bool>(key: captureArmedKey) ?? false;
      _setStatus(CaptureStatus(
        phase: micOn
            ? CapturePhase.recording
            : armed
                ? CapturePhase.armed
                : CapturePhase.starting,
        lastChunk: await FlutterForegroundTask.getData<int>(key: captureLastChunkKey) ?? -1,
      ));
      if (!micOn && !armed) _armedCompleted = Completer<void>();
    }
  }

  Future<void> arm({
    required LocalStore store,
    required String sessionId,
    required String participantId,
    required bool participantConsented,
  }) async {
    if (!_initialized) throw StateError('Capture service is not initialized.');
    if (!Platform.isAndroid) throw UnsupportedError('Microphone service is Android-only.');
    if (!participantConsented) {
      throw StateError('Participant consent is required before service startup.');
    }
    if (_current.phase == CapturePhase.recording) {
      throw StateError('Stop the current recording before arming another session.');
    }
    if (_current.phase == CapturePhase.armed ||
        _current.phase == CapturePhase.starting) {
      final currentSession =
          await FlutterForegroundTask.getData<String>(key: captureSessionKey);
      final currentParticipant =
          await FlutterForegroundTask.getData<String>(key: captureParticipantKey);
      if (currentSession == sessionId && currentParticipant == participantId) return;
      await stop();
    }
    if (!await store.mayArmCapture(sessionId, participantId)) {
      throw StateError('Local participant consent has not been recorded.');
    }

    await ensurePermissions();

    await FlutterForegroundTask.saveData(key: captureSessionKey, value: sessionId);
    await FlutterForegroundTask.saveData(key: captureParticipantKey, value: participantId);
    await FlutterForegroundTask.saveData(key: captureTokenKey, value: '');
    await FlutterForegroundTask.saveData(key: captureConsentKey, value: participantConsented);
    await FlutterForegroundTask.saveData(key: captureStartedKey, value: false);
    await FlutterForegroundTask.saveData(key: captureClockOffsetKey, value: 0);
    await FlutterForegroundTask.saveData(key: captureMicOnKey, value: false);
    await FlutterForegroundTask.saveData(key: captureArmedKey, value: false);
    _setStatus(const CaptureStatus(phase: CapturePhase.starting));

    _startCompleted = Completer<void>();
    _armedCompleted = Completer<void>();
    try {
      final result = await FlutterForegroundTask.startService(
        serviceId: 412,
        serviceTypes: [ForegroundServiceTypes.microphone],
        notificationTitle: 'Discussion recording',
        notificationText: 'Microphone off — waiting for the host to start.',
        notificationButtons: const [
          NotificationButton(id: _stopButtonId, text: 'Stop'),
        ],
        callback: captureServiceEntryPoint,
      );
      if (result is ServiceRequestFailure) {
        await _clearRequestData();
        _setStatus(CaptureStatus(phase: CapturePhase.error, error: result.error.toString()));
        throw result.error;
      }
    } on Object catch (error) {
      if (_current.phase == CapturePhase.starting) {
        _setStatus(CaptureStatus(phase: CapturePhase.error, error: error.toString()));
      }
      if (_armedCompleted != null && !_armedCompleted!.isCompleted) {
        _armedCompleted!.complete();
      }
      rethrow;
    } finally {
      _startCompleted?.complete();
      _startCompleted = null;
    }
  }

  Future<void> beginRecording({
    required LocalStore store,
    required String sessionId,
    required String participantId,
    required String uploadToken,
    required int hostClockOffsetMicros,
  }) async {
    if (_current.phase == CapturePhase.starting) {
      await _armedCompleted?.future.timeout(const Duration(seconds: 15));
    }
    if (_current.phase != CapturePhase.armed) {
      throw StateError('Foreground microphone service is not armed.');
    }
    if (!await store.mayRecordAudio(sessionId, participantId, uploadToken)) {
      throw StateError('Consent, host approval, or host start has not been recorded.');
    }
    await FlutterForegroundTask.saveData(key: captureTokenKey, value: uploadToken);
    await FlutterForegroundTask.saveData(key: captureStartedKey, value: true);
    await FlutterForegroundTask.saveData(
      key: captureClockOffsetKey,
      value: hostClockOffsetMicros,
    );
    _recordingStarted = Completer<void>();
    _setStatus(const CaptureStatus(phase: CapturePhase.starting));
    FlutterForegroundTask.sendDataToTask({
      'action': 'begin_recording',
      'uploadToken': uploadToken,
      'hostClockOffsetMicros': hostClockOffsetMicros,
    });
    try {
      await _recordingStarted!.future.timeout(const Duration(seconds: 20));
      if (_current.phase != CapturePhase.recording) {
        throw StateError(_current.error ?? 'Microphone did not start.');
      }
    } finally {
      _recordingStarted = null;
    }
  }

  Future<void> ensurePermissions() async {
    if (!_initialized) throw StateError('Capture service is not initialized.');
    final notificationPermission =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notificationPermission != NotificationPermission.granted) {
      final requested = await FlutterForegroundTask.requestNotificationPermission();
      if (requested != NotificationPermission.granted) {
        throw StateError('Notification permission is required to show microphone status.');
      }
    }
    final permissionRecorder = AudioRecorder();
    final hasMicrophonePermission = await permissionRecorder.hasPermission();
    await permissionRecorder.dispose();
    if (!hasMicrophonePermission) {
      throw StateError('Microphone permission was not granted.');
    }
  }

  Future<void> stop() async {
    if (_current.phase == CapturePhase.starting) {
      await _startCompleted?.future;
    }
    if (!_initialized ||
        _current.phase == CapturePhase.stopped ||
        _current.phase == CapturePhase.stopping) {
      return;
    }
    _setStatus(CaptureStatus(
      phase: CapturePhase.stopping,
      lastChunk: _current.lastChunk,
    ));
    if (!await FlutterForegroundTask.isRunningService) {
      _setStatus(const CaptureStatus(phase: CapturePhase.stopped));
      return;
    }
    final result = await FlutterForegroundTask.stopService();
    if (result is ServiceRequestFailure) {
      _setStatus(CaptureStatus(
        phase: CapturePhase.error,
        lastChunk: _current.lastChunk,
        error: result.error.toString(),
      ));
      throw result.error;
    }
    _setStatus(const CaptureStatus(phase: CapturePhase.stopped));
  }

  Future<void> _clearRequestData() async {
    for (final key in [
      captureSessionKey,
      captureParticipantKey,
      captureTokenKey,
      captureConsentKey,
      captureStartedKey,
      captureClockOffsetKey,
      captureMicOnKey,
      captureLastChunkKey,
      captureArmedKey,
    ]) {
      await FlutterForegroundTask.removeData(key: key);
    }
  }

  void _onTaskData(Object data) {
    if (data is! Map) return;
    switch (data['type']) {
      case 'mic_on':
        _setStatus(CaptureStatus(
          phase: CapturePhase.recording,
          lastChunk: _current.lastChunk,
        ));
        if (_recordingStarted != null && !_recordingStarted!.isCompleted) {
          _recordingStarted!.complete();
        }
        break;
      case 'armed':
        _setStatus(CaptureStatus(
          phase: CapturePhase.armed,
          lastChunk: _current.lastChunk,
        ));
        if (_armedCompleted != null && !_armedCompleted!.isCompleted) {
          _armedCompleted!.complete();
        }
        break;
      case 'chunk_saved':
        final sequence = data['sequence'];
        if (sequence is int) {
          _setStatus(CaptureStatus(
            phase: _current.phase,
            lastChunk: sequence,
            error: _current.error,
          ));
        }
        break;
      case 'mic_off':
        unawaited(_clearRequestData());
        _setStatus(const CaptureStatus(phase: CapturePhase.stopped));
        if (_recordingStarted != null && !_recordingStarted!.isCompleted) {
          _recordingStarted!.complete();
        }
        break;
      case 'stop_requested':
        unawaited(stop());
        break;
      case 'capture_error':
        _setStatus(CaptureStatus(
          phase: CapturePhase.error,
          lastChunk: _current.lastChunk,
          error: data['message']?.toString() ?? 'Microphone service failed.',
        ));
        if (_armedCompleted != null && !_armedCompleted!.isCompleted) {
          _armedCompleted!.complete();
        }
        if (_recordingStarted != null && !_recordingStarted!.isCompleted) {
          _recordingStarted!.complete();
        }
        break;
    }
  }

  void _setStatus(CaptureStatus status) {
    _current = status;
    if (!_status.isClosed) _status.add(status);
  }
}
