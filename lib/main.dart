import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'src/chunk_uploader.dart';
import 'src/capture_service.dart';
import 'src/local_network.dart';
import 'src/local_store.dart';
import 'src/message_protocol.dart';
import 'src/room_client.dart';
import 'src/room_discovery.dart';
import 'src/room_server.dart';
import 'src/session_archive.dart';
import 'src/transcript_processor.dart';
import 'src/tinyasr_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CaptureService.instance.initialize();
  runApp(const ConversationCaptureApp());
}

class ConversationCaptureApp extends StatelessWidget {
  const ConversationCaptureApp({super.key});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF18302C);
    return MaterialApp(
      title: 'Conversation Capture',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: ink,
          brightness: Brightness.light,
          surface: const Color(0xFFF3F1E9),
        ),
        scaffoldBackgroundColor: const Color(0xFFF3F1E9),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF3F1E9),
          foregroundColor: ink,
          elevation: 0,
        ),
        useMaterial3: true,
      ),
      builder: (context, child) => StreamBuilder<CaptureStatus>(
        stream: CaptureService.instance.status,
        initialData: CaptureService.instance.current,
        builder: (context, snapshot) {
          final status = snapshot.data ?? CaptureService.instance.current;
          return Column(
            children: [
              if (status.phase != CapturePhase.stopped)
                SafeArea(bottom: false, child: _captureIndicator(status)),
              Expanded(child: child ?? const SizedBox.shrink()),
            ],
          );
        },
      ),
      home: const WelcomeScreen(),
    );
  }
}

Widget _captureIndicator(CaptureStatus status) {
  final recording = status.phase == CapturePhase.recording;
  final starting = status.phase == CapturePhase.starting;
  final stopping = status.phase == CapturePhase.stopping;
  final color = (recording || starting || stopping)
      ? const Color(0xFFC63D32)
      : const Color(0xFF66736C);
  final label = switch (status.phase) {
    CapturePhase.stopped => 'MICROPHONE OFF',
    CapturePhase.starting => 'MICROPHONE STARTING',
    CapturePhase.armed => 'MICROPHONE OFF · WAITING',
    CapturePhase.recording => 'MICROPHONE ON',
    CapturePhase.stopping => 'MICROPHONE STOPPING',
    CapturePhase.error => 'MICROPHONE ERROR',
  };
  return Chip(
    avatar: Icon(Icons.fiber_manual_record, size: 14, color: Colors.white),
    label: Text(label),
    backgroundColor: color,
    labelStyle: const TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w600,
    ),
  );
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_resumePendingUploads());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Conversation Capture'),
      actions: [
        IconButton(
          tooltip: 'Transcript history',
          onPressed: _openHistory,
          icon: const Icon(Icons.library_books_outlined),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
        children: [
          const Icon(Icons.graphic_eq, size: 52, color: Color(0xFF18302C)),
          const SizedBox(height: 28),
          Text(
            'Keep every voice in the room',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              color: const Color(0xFF18302C),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Record solo or together. Audio stays on the phones.',
            style: TextStyle(color: Color(0xFF66736C), height: 1.5),
          ),
          const SizedBox(height: 32),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Your name',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy ? null : () => _createRoom(solo: true),
            icon: const Icon(Icons.mic_none),
            label: const Text('Record solo'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _createRoom,
            icon: const Icon(Icons.add),
            label: const Text('Create room'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _joinRoom,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan host QR code'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : _joinByCode,
            icon: const Icon(Icons.dialpad),
            label: const Text('Enter a room code'),
          ),
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 12),
          const Text(
            'Everyone in the room should join. Nearby voices may be picked up. '
            'Recording starts only after consent and the host taps Start. '
            'Guests can leave at any time.',
            style: TextStyle(color: Color(0xFF66736C), height: 1.5),
          ),
        ],
      ),
    ),
  );

  Future<void> _resumePendingUploads() async {
    LocalStore? store;
    final uploader = ChunkUploader();
    try {
      final support = await getApplicationSupportDirectory();
      store = await LocalStore.open('${support.path}/conversation_capture.db');
      await uploader.resumePending(store);
    } on Object {
      // The app remains usable when local storage is unavailable.
    } finally {
      uploader.close();
      await store?.close();
    }
  }

  Future<void> _openHistory() async {
    LocalStore? store;
    try {
      final support = await getApplicationSupportDirectory();
      store = await LocalStore.open('${support.path}/conversation_capture.db');
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SessionHistoryScreen(
            store: store!,
            sessionsDirectory: Directory('${support.path}/sessions'),
          ),
        ),
      );
    } on Object catch (error) {
      if (mounted) _message('Could not open transcript history: $error');
    } finally {
      await store?.close();
    }
  }

  Future<void> _createRoom({bool solo = false}) async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _message('Enter your name to continue.');
      return;
    }
    final consent = await _askConsent(isHost: true, solo: solo);
    if (consent != true || !mounted) return;
    setState(() => _busy = true);
    LocalStore? store;
    RoomServer? room;
    try {
      final addresses = solo
          ? <NetworkInterface>[]
          : await NetworkInterface.list(
              type: InternetAddressType.IPv4,
              includeLoopback: false,
            );
      final candidates = addresses
          .expand((network) => network.addresses)
          .where(isLocalRoomAddress)
          .toList();
      final address = solo
          ? InternetAddress.loopbackIPv4
          : candidates.isEmpty
          ? null
          : candidates.first;
      if (address == null) {
        throw const SocketException(
          'Connect to the same Wi-Fi or host hotspot first.',
        );
      }
      final support = await getApplicationSupportDirectory();
      store = await LocalStore.open('${support.path}/conversation_capture.db');
      final createdRoom = await RoomServer.create(
        hostName: name,
        hostConsentAt: DateTime.now().millisecondsSinceEpoch,
        bindAddress: address,
        storageDirectory: Directory('${support.path}/sessions'),
        localStore: store,
        solo: solo,
      );
      room = createdRoom;
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => HostRoomScreen(
            room: createdRoom,
            invite: solo ? null : createdRoom.inviteFor(address),
          ),
        ),
      );
    } on Object catch (error) {
      if (mounted)
        _message(
          'Could not create ${solo ? 'solo recording' : 'room'}: $error',
        );
    } finally {
      try {
        await room?.close();
      } finally {
        try {
          await store?.close();
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      }
    }
  }

  Future<void> _joinRoom() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _message('Enter your name to continue.');
      return;
    }
    final scanned = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const ScanInviteScreen()));
    if (scanned == null || !mounted) return;
    final invitation = Uri.tryParse(scanned);
    final code = invitation?.queryParameters['code'];
    if (invitation == null || invitation.scheme != 'ws' || code == null) {
      _message('That QR code is not a room invitation.');
      return;
    }
    await _connectToRoom(name, invitation, code);
  }

  Future<void> _joinByCode() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _message('Enter your name to continue.');
      return;
    }
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Enter room code'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          maxLength: 6,
          decoration: const InputDecoration(labelText: '6-character code'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Find room'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final invitation = await RoomDiscovery.find(code);
      final normalized = invitation.queryParameters['code']!;
      await _connectToRoom(name, invitation, normalized, alreadyBusy: true);
    } on Object catch (error) {
      if (mounted) _message('Could not find/join that room: $error');
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectToRoom(
    String name,
    Uri invitation,
    String code, {
    bool alreadyBusy = false,
  }) async {
    final consent = await _askConsent(isHost: false);
    if (consent != true || !mounted) {
      if (alreadyBusy && mounted) setState(() => _busy = false);
      return;
    }
    if (!alreadyBusy) setState(() => _busy = true);
    RoomClient? guest;
    LocalStore? store;
    final consentAt = DateTime.now().millisecondsSinceEpoch;
    final deviceId = _newDeviceId();
    try {
      final joinedGuest = await RoomClient.join(
        invitation: invitation,
        roomCode: code,
        name: name,
        deviceId: deviceId,
        consentGiven: true,
        consentAt: consentAt,
      );
      guest = joinedGuest;
      final support = await getApplicationSupportDirectory();
      final openedStore = await LocalStore.open(
        '${support.path}/conversation_capture.db',
      );
      store = openedStore;
      await openedStore.upsertSession(
        LocalSession(
          id: joinedGuest.sessionId,
          hostName: joinedGuest.hostName,
          roomCode: code,
          state: 'lobby',
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await openedStore.upsertParticipant(
        LocalParticipant(
          id: joinedGuest.participantId,
          sessionId: joinedGuest.sessionId,
          name: name,
          deviceId: deviceId,
          consentAt: consentAt,
          isHost: false,
          approved: false,
          connected: true,
          roomInvitation: invitation.toString(),
        ),
      );
      final token = joinedGuest.uploadToken;
      if (token != null) {
        await openedStore.saveUploadCredentials(
          joinedGuest.sessionId,
          joinedGuest.participantId,
          token: token,
          roomInvitation: invitation.toString(),
        );
      }
      // Arm while the join flow is foregrounded. This service remains
      // microphone-off until the host's explicit start message is accepted.
      await CaptureService.instance.arm(
        store: openedStore,
        sessionId: joinedGuest.sessionId,
        participantId: joinedGuest.participantId,
        participantConsented: true,
      );
      if (joinedGuest.state == GuestRoomState.recording) {
        await openedStore.setSessionState(joinedGuest.sessionId, 'recording');
      } else if (joinedGuest.state == GuestRoomState.uploading) {
        await openedStore.setSessionState(joinedGuest.sessionId, 'uploading');
      }
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => GuestRoomScreen(
            guest: joinedGuest,
            store: openedStore,
            invitation: invitation,
          ),
        ),
      );
    } on Object catch (error) {
      if (mounted) _message('Could not join room: $error');
    } finally {
      try {
        await guest?.close();
      } finally {
        try {
          await store?.close();
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      }
    }
  }

  Future<bool?> _askConsent({
    required bool isHost,
    bool solo = false,
  }) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(solo ? 'Before you record' : 'Before you join'),
      content: Text(
        solo
            ? 'Recording begins only when you tap Start recording. Audio and the '
                  'transcript stay on this phone. Nearby voices may be picked up; '
                  'get permission from anyone present. The transcript uses your name '
                  'for all speech and does not separate speakers.'
            : 'Your phone records audio only after the host starts. The host can '
                  'process the audio into a transcript on their phone. Everyone '
                  'present should join; nearby voices may be picked up.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(
            solo
                ? 'Agree and continue'
                : isHost
                ? 'Agree and create room'
                : 'I agree and join',
          ),
        ),
      ],
    ),
  );

  String _newDeviceId() {
    final random = Random.secure();
    return base64UrlEncode(
      List<int>.generate(16, (_) => random.nextInt(256)),
    ).replaceAll('=', '');
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

class ScanInviteScreen extends StatefulWidget {
  const ScanInviteScreen({super.key});

  @override
  State<ScanInviteScreen> createState() => _ScanInviteScreenState();
}

class _ScanInviteScreenState extends State<ScanInviteScreen> {
  bool _returned = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan room QR code')),
    body: MobileScanner(
      onDetect: (capture) {
        if (_returned) return;
        final values = capture.barcodes
            .map((barcode) => barcode.rawValue)
            .whereType<String>()
            .toList();
        final value = values.isEmpty ? null : values.first;
        if (value == null) return;
        _returned = true;
        Navigator.of(context).pop(value);
      },
    ),
  );
}

class HostRoomScreen extends StatefulWidget {
  const HostRoomScreen({required this.room, this.invite, super.key});

  final RoomServer room;
  final Uri? invite;

  @override
  State<HostRoomScreen> createState() => _HostRoomScreenState();
}

class _HostRoomScreenState extends State<HostRoomScreen> {
  StreamSubscription<RoomEvent>? _events;
  StreamSubscription<TranscriptProcessingProgress>? _processingEvents;
  StreamSubscription<CaptureStatus>? _captureEvents;
  bool _processing = false;
  bool _stoppingRoom = false;
  String? _processingError;
  double _progress = 0;
  Future<List<LocalSession>>? _sessions;
  CaptureStatus _captureStatus = CaptureService.instance.current;

  @override
  void initState() {
    super.initState();
    _events = widget.room.events.listen((_) {
      if (mounted) setState(() {});
    });
    _sessions = widget.room.localStore?.sessions();
    _captureEvents = CaptureService.instance.status.listen(_onCaptureStatus);
    unawaited(_armHostCapture());
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    unawaited(_processingEvents?.cancel());
    unawaited(_captureEvents?.cancel());
    if (_captureStatus.phase != CapturePhase.stopped) {
      unawaited(CaptureService.instance.stop());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final guests = widget.room.participants;
    final hasApprovedGuest = guests.any(
      (guest) => !guest.isHost && guest.approved,
    );
    final recording = widget.room.state == RoomState.recording;
    final canLeaveRoom =
        !_processing &&
        !recording &&
        (_captureStatus.phase == CapturePhase.stopped ||
            _captureStatus.phase == CapturePhase.armed ||
            _captureStatus.phase == CapturePhase.error);
    return PopScope<void>(
      canPop: canLeaveRoom,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && recording) {
          unawaited(_stopRoomRecording());
        } else if (!didPop && _captureStatus.phase == CapturePhase.armed) {
          unawaited(CaptureService.instance.stop());
        } else if (!didPop && _processing && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Wait for transcription to finish before leaving.'),
            ),
          );
        } else if (!didPop && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Stop the microphone before leaving this room.'),
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.room.isSolo ? 'Solo recording' : 'Room lobby'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (widget.room.isSolo) ...[
                const Icon(
                  Icons.graphic_eq,
                  size: 52,
                  color: Color(0xFF18302C),
                ),
                const SizedBox(height: 24),
                Text(
                  widget.room.host,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Record your podcast or voice notes. No Wi-Fi needed. '
                  'All speech is labelled with your name.',
                  style: TextStyle(color: Color(0xFF66736C), height: 1.5),
                ),
                const SizedBox(height: 24),
              ] else ...[
                Text(
                  'Room code',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.room.roomCode,
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    color: const Color(0xFF18302C),
                    fontWeight: FontWeight.w800,
                    letterSpacing: 5,
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: QrImageView(
                    data: widget.invite.toString(),
                    size: 220,
                    backgroundColor: Colors.white,
                    semanticsLabel: 'Scan to join room ${widget.room.roomCode}',
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Share this QR with guests on the same Wi-Fi or hotspot. '
                  'Everyone in the room should join; nearby voices may be picked up.',
                  style: TextStyle(color: Color(0xFF66736C), height: 1.5),
                ),
                const SizedBox(height: 24),
                Text(
                  'People here (${guests.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final guest in guests)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      guest.isHost ? Icons.star_outline : Icons.person_outline,
                      color: const Color(0xFF18302C),
                    ),
                    title: Text(guest.name),
                    subtitle: Text(
                      guest.isHost
                          ? 'Host'
                          : !guest.connected
                          ? 'Disconnected — upload can resume'
                          : guest.approved
                          ? 'Approved'
                          : 'Waiting for approval',
                    ),
                    trailing: guest.isHost
                        ? null
                        : guest.approved
                        ? IconButton(
                            tooltip: 'Remove ${guest.name}',
                            onPressed: () => widget.room.remove(guest.id),
                            icon: const Icon(Icons.person_remove_outlined),
                          )
                        : IconButton(
                            tooltip: 'Approve ${guest.name}',
                            onPressed: () => widget.room.approve(guest.id),
                            icon: const Icon(Icons.check_circle_outline),
                          ),
                  ),
                const SizedBox(height: 16),
              ],
              if (widget.room.state == RoomState.lobby)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_captureStatus.phase == CapturePhase.starting)
                      const Text('Preparing the microphone service…'),
                    if (_captureStatus.phase == CapturePhase.stopped ||
                        _captureStatus.phase == CapturePhase.error)
                      OutlinedButton(
                        onPressed: _armHostCapture,
                        child: const Text('Prepare microphone'),
                      ),
                    FilledButton(
                      onPressed:
                          (widget.room.isSolo || hasApprovedGuest) &&
                              _captureStatus.phase == CapturePhase.armed
                          ? _startRoomRecording
                          : null,
                      child: const Text('Start recording'),
                    ),
                  ],
                )
              else if (recording)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFC63D32),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _stopRoomRecording,
                  child: const Text('Stop recording'),
                ),
              if (widget.room.state == RoomState.uploading)
                Text(
                  widget.room.isSolo
                      ? 'Audio stays on this phone. Generate an offline English '
                            'transcript, then review, edit, or share it.'
                      : 'Audio stays on this phone. The bundled English model is provisional '
                            'until the Phase 0 comparison is completed. Speaker separation is '
                            'estimated from 100 ms microphone loudness frames; review the transcript.',
                  style: TextStyle(color: Color(0xFF66736C), height: 1.4),
                ),
              if (widget.room.state == RoomState.uploading) ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _processing ? null : _processTranscript,
                  child: Text(
                    _processing
                        ? 'Transcribing…'
                        : 'Transcribe available audio',
                  ),
                ),
                if (_processing)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(value: _progress),
                  ),
                if (_processingError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _processingError!,
                      style: const TextStyle(color: Color(0xFFC63D32)),
                    ),
                  ),
                if (widget.room.localStore != null)
                  FutureBuilder<List<LocalSession>>(
                    future: _sessions,
                    builder: (context, snapshot) {
                      final matches =
                          snapshot.data
                              ?.where(
                                (session) =>
                                    session.id == widget.room.sessionId,
                              )
                              .toList() ??
                          const <LocalSession>[];
                      if (matches.isEmpty || matches.first.state != 'done') {
                        return const SizedBox.shrink();
                      }
                      final current = matches.first;
                      return TextButton(
                        onPressed: () => _viewTranscript(current),
                        child: const Text('Open transcript'),
                      );
                    },
                  ),
              ],
              if (recording)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_captureStatus.microphoneOn)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'The room has started, but this phone microphone is not active.',
                            style: TextStyle(
                              color: Color(0xFFC63D32),
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startRoomRecording() async {
    try {
      if (_captureStatus.phase != CapturePhase.armed) {
        throw StateError('Prepare the microphone before starting the room.');
      }
      await widget.room.start();
      try {
        await CaptureService.instance.beginRecording(
          store: widget.room.localStore!,
          sessionId: widget.room.sessionId,
          participantId: 'host',
          uploadToken: 'host-local-capture',
          hostClockOffsetMicros: 0,
        );
      } on Object {
        await widget.room.stop();
        rethrow;
      }
      if (mounted) setState(() {});
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not start recording: $error')),
        );
      }
    }
  }

  Future<void> _armHostCapture() async {
    final store = widget.room.localStore;
    if (store == null) return;
    try {
      await CaptureService.instance.arm(
        store: store,
        sessionId: widget.room.sessionId,
        participantId: 'host',
        participantConsented: true,
      );
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Microphone is not ready: $error')),
        );
      }
    }
  }

  Future<void> _stopRoomRecording() async {
    _stoppingRoom = true;
    Object? stopError;
    try {
      try {
        await CaptureService.instance.stop();
      } on Object catch (error) {
        stopError = error;
      }
      // Always tell the room to stop, even if a local flush reports an error.
      // This prevents guests continuing to record after the host's stop action.
      await widget.room.stop();
      if (stopError != null) throw stopError;
      if (mounted) setState(() {});
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not stop recording: $error')),
        );
      }
    } finally {
      _stoppingRoom = false;
    }
  }

  void _onCaptureStatus(CaptureStatus status) {
    if (!mounted) return;
    setState(() => _captureStatus = status);
    if (status.phase == CapturePhase.stopped &&
        widget.room.state == RoomState.recording &&
        !_stoppingRoom) {
      unawaited(_stopRoomRecording());
    }
  }

  Future<void> _processTranscript() async {
    final store = widget.room.localStore;
    if (store == null) return;
    setState(() {
      _processing = true;
      _processingError = null;
      _progress = 0;
    });
    TranscriptProcessor? processor;
    try {
      final support = await getApplicationSupportDirectory();
      final engine = await TinyAsrOfflineEngine.create(
        applicationSupportDirectory: support,
      );
      processor = TranscriptProcessor(store: store, engine: engine);
      _processingEvents = processor.progress.listen((value) {
        if (mounted) setState(() => _progress = value.fraction);
      });
      await processor.processSession(widget.room.sessionId);
    } on Object catch (error) {
      if (mounted)
        setState(() => _processingError = 'Transcription failed: $error');
    } finally {
      await _processingEvents?.cancel();
      _processingEvents = null;
      await processor?.close();
      if (mounted) {
        setState(() {
          _processing = false;
          _sessions = store.sessions();
        });
      }
    }
  }

  Future<void> _viewTranscript(LocalSession session) async {
    final support = await getApplicationSupportDirectory();
    if (!mounted || widget.room.localStore == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TranscriptScreen(
          session: session,
          store: widget.room.localStore!,
          sessionsDirectory: Directory('${support.path}/sessions'),
        ),
      ),
    );
  }
}

class GuestRoomScreen extends StatefulWidget {
  const GuestRoomScreen({
    required this.guest,
    required this.store,
    required this.invitation,
    super.key,
  });

  final RoomClient guest;
  final LocalStore store;
  final Uri invitation;

  @override
  State<GuestRoomScreen> createState() => _GuestRoomScreenState();
}

class _GuestRoomScreenState extends State<GuestRoomScreen> {
  StreamSubscription<RoomMessage>? _messages;
  StreamSubscription<GuestRoomState>? _roomStates;
  StreamSubscription<CaptureStatus>? _captureEvents;
  late final ChunkUploader _uploader;
  Future<void> _roomEventQueue = Future<void>.value();
  CaptureStatus _captureStatus = CaptureService.instance.current;
  String? _uploadMessage;
  bool _startHandled = false;

  @override
  void initState() {
    super.initState();
    _uploader = ChunkUploader();
    _captureEvents = CaptureService.instance.status.listen((status) {
      if (!mounted) return;
      setState(() => _captureStatus = status);
      if (widget.guest.canRecord) {
        unawaited(
          widget.guest
              .sendStatus(
                micOn: status.microphoneOn,
                lastChunk: status.lastChunk,
              )
              .catchError((Object _) {}),
        );
      }
    });
    _roomStates = widget.guest.states.listen((state) {
      if (mounted) setState(() {});
      if (state == GuestRoomState.disconnected ||
          state == GuestRoomState.removed) {
        unawaited(_stopCaptureAfterRoomEnded(state));
      }
    });
    _messages = widget.guest.messages.listen(_queueRoomMessage);
    if (widget.guest.canRecord) {
      _queueRoomMessage(const RoomMessage(type: 'start'));
    }
    if (widget.guest.state == GuestRoomState.uploading) {
      unawaited(_uploadPendingChunks());
    }
  }

  void _queueRoomMessage(RoomMessage message) {
    _roomEventQueue = _roomEventQueue
        .then((_) => _handleRoomMessage(message))
        .catchError((Object error, StackTrace stack) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Room action failed: $error')),
            );
          }
        });
  }

  Future<void> _handleRoomMessage(RoomMessage message) async {
    if (message.type == 'approved') {
      final token = widget.guest.uploadToken;
      if (token != null) {
        await widget.store.saveUploadCredentials(
          widget.guest.sessionId,
          widget.guest.participantId,
          token: token,
          roomInvitation: widget.invitation.toString(),
        );
      }
    } else if (message.type == 'start') {
      if (_startHandled) return;
      _startHandled = true;
      try {
        final token = widget.guest.uploadToken;
        if (token == null || !widget.guest.canRecord) {
          throw StateError(
            'Host approval is required to start the microphone.',
          );
        }
        // Approval/start can arrive while the join screen is still opening, so
        // persist the current token here as well as in the approval handler.
        await widget.store.saveUploadCredentials(
          widget.guest.sessionId,
          widget.guest.participantId,
          token: token,
          roomInvitation: widget.invitation.toString(),
        );
        await widget.store.setSessionState(widget.guest.sessionId, 'recording');
        final hostClockOffsetMicros = await widget.guest.synchronizeClock();
        await CaptureService.instance.arm(
          store: widget.store,
          sessionId: widget.guest.sessionId,
          participantId: widget.guest.participantId,
          participantConsented: true,
        );
        await CaptureService.instance.beginRecording(
          store: widget.store,
          sessionId: widget.guest.sessionId,
          participantId: widget.guest.participantId,
          uploadToken: token,
          hostClockOffsetMicros: hostClockOffsetMicros,
        );
      } on Object {
        _startHandled = false;
        rethrow;
      }
    } else if (message.type == 'stop') {
      await CaptureService.instance.stop();
      _startHandled = false;
      await widget.store.setSessionState(widget.guest.sessionId, 'uploading');
      await _uploadPendingChunks();
    } else if (message.type == 'removed') {
      await widget.store.revokeUploadCredentials(
        widget.guest.sessionId,
        widget.guest.participantId,
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _stopCaptureAfterRoomEnded(GuestRoomState state) async {
    if (_captureStatus.phase != CapturePhase.stopped) {
      try {
        await CaptureService.instance.stop();
      } on Object catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Microphone stop failed: $error')),
          );
        }
      }
    }
    if (state == GuestRoomState.disconnected) {
      await widget.store.setParticipantState(
        widget.guest.sessionId,
        widget.guest.participantId,
        connected: false,
      );
    }
  }

  @override
  void dispose() {
    unawaited(_messages?.cancel());
    unawaited(_roomStates?.cancel());
    unawaited(_captureEvents?.cancel());
    _uploader.close();
    super.dispose();
  }

  Future<void> _uploadPendingChunks() async {
    try {
      final token = widget.guest.uploadToken;
      if (token == null) throw StateError('Host approval token is missing.');
      await widget.store.saveUploadCredentials(
        widget.guest.sessionId,
        widget.guest.participantId,
        token: token,
        roomInvitation: widget.invitation.toString(),
      );
      await widget.store.setSessionState(widget.guest.sessionId, 'uploading');
      final result = await _uploader.uploadPending(
        store: widget.store,
        sessionId: widget.guest.sessionId,
        participantId: widget.guest.participantId,
        roomInvitation: widget.invitation,
        token: widget.guest.uploadToken ?? '',
      );
      if (mounted) {
        setState(
          () => _uploadMessage = result.complete
              ? 'All saved audio chunks were acknowledged by the host.'
              : '${result.pending} audio chunks still need an upload.',
        );
      }
    } on Object catch (error) {
      if (mounted)
        setState(
          () =>
              _uploadMessage = 'Upload paused; audio is saved locally. $error',
        );
    }
  }

  Future<void> _leaveRoom() async {
    try {
      await CaptureService.instance.stop();
      if (widget.guest.uploadToken != null) await _uploadPendingChunks();
      await widget.guest.leave();
      await widget.store.setParticipantState(
        widget.guest.sessionId,
        widget.guest.participantId,
        connected: false,
      );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not leave cleanly: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = switch (widget.guest.state) {
      GuestRoomState.waiting => 'Waiting for the host to approve you.',
      GuestRoomState.lobby => 'Approved. Waiting for the host to start.',
      GuestRoomState.recording => 'The host has started the room.',
      GuestRoomState.uploading =>
        'The room has stopped. Uploading saved audio.',
      GuestRoomState.removed => 'The host removed you from this room.',
      GuestRoomState.disconnected => 'Connection to the host was lost.',
    };
    final captureCanPop =
        _captureStatus.phase == CapturePhase.stopped ||
        _captureStatus.phase == CapturePhase.error;
    return PopScope<void>(
      canPop: captureCanPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !captureCanPop) unawaited(_leaveRoom());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Guest room'),
          leading: IconButton(
            tooltip: 'Leave room',
            onPressed: _leaveRoom,
            icon: const Icon(Icons.close),
          ),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),
                Text(status, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                const Text(
                  'Your audio is stored on this phone and sent only to the host on '
                  'the local room network. You can leave at any time.',
                  style: TextStyle(color: Color(0xFF66736C), height: 1.5),
                ),
                if (_uploadMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(_uploadMessage!, style: const TextStyle(height: 1.4)),
                ],
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: _leaveRoom,
                  icon: const Icon(Icons.exit_to_app),
                  label: const Text('Leave room'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SessionHistoryScreen extends StatefulWidget {
  const SessionHistoryScreen({
    required this.store,
    required this.sessionsDirectory,
    super.key,
  });

  final LocalStore store;
  final Directory sessionsDirectory;

  @override
  State<SessionHistoryScreen> createState() => _SessionHistoryScreenState();
}

class _SessionHistoryScreenState extends State<SessionHistoryScreen> {
  late Future<List<LocalSession>> _sessions;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => _sessions = widget.store.sessions();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Transcript history')),
    body: FutureBuilder<List<LocalSession>>(
      future: _sessions,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('Could not load sessions: ${snapshot.error}'),
          );
        }
        final sessions = snapshot.data ?? const <LocalSession>[];
        if (sessions.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'No saved sessions yet. Your recordings will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF66736C), height: 1.5),
              ),
            ),
          );
        }
        return ListView.separated(
          itemCount: sessions.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final session = sessions[index];
            return ListTile(
              title: Text(
                session.roomCode == 'Solo'
                    ? 'Solo recording by ${session.hostName}'
                    : 'Discussion with ${session.hostName}',
              ),
              subtitle: Text(
                '${_dateLabel(session.createdAt)} · ${session.state}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final deleted = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => TranscriptScreen(
                      session: session,
                      store: widget.store,
                      sessionsDirectory: widget.sessionsDirectory,
                    ),
                  ),
                );
                if (deleted == true && mounted) setState(_refresh);
              },
            );
          },
        );
      },
    ),
  );

  String _dateLabel(int milliseconds) {
    final date = DateTime.fromMillisecondsSinceEpoch(milliseconds).toLocal();
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }
}

class TranscriptScreen extends StatefulWidget {
  const TranscriptScreen({
    required this.session,
    required this.store,
    required this.sessionsDirectory,
    super.key,
  });

  final LocalSession session;
  final LocalStore store;
  final Directory sessionsDirectory;

  @override
  State<TranscriptScreen> createState() => _TranscriptScreenState();
}

class _TranscriptScreenState extends State<TranscriptScreen> {
  List<TranscriptSegment> _segments = const [];
  List<LocalParticipant> _participants = const [];
  bool _loading = true;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final segments = await widget.store.transcriptSegments(widget.session.id);
      final participants = await widget.store.participants(widget.session.id);
      if (!mounted) return;
      setState(() {
        _segments = segments;
        _participants = participants;
        _loading = false;
        _loadError = null;
      });
    } on Object catch (error) {
      if (mounted)
        setState(() {
          _loading = false;
          _loadError = error;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Discussion with ${widget.session.hostName}'),
      actions: [
        IconButton(
          tooltip: 'Share transcript as Markdown',
          onPressed: _segments.isEmpty ? null : _share,
          icon: const Icon(Icons.share_outlined),
        ),
        IconButton(
          tooltip: 'Delete session and audio',
          onPressed: _delete,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _loadError != null
        ? Center(child: Text('Could not load transcript: $_loadError'))
        : _segments.isEmpty
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'No transcript lines are saved for this session yet. Finish audio uploads, then transcribe it on the host.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF66736C), height: 1.5),
              ),
            ),
          )
        : ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: _segments.length,
            itemBuilder: (context, index) {
              final segment = _segments[index];
              final participant = _participant(segment.participantId);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_speakerName(segment.participantId)),
                subtitle: Text(
                  '${_time(segment.startMs)}  ${segment.text}',
                  style: const TextStyle(height: 1.5),
                ),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Edit transcript',
                  onSelected: (action) {
                    if (action == 'text') _editText(segment);
                    if (action == 'name' && participant != null) {
                      _editName(participant);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'text',
                      child: Text('Edit text'),
                    ),
                    if (participant != null)
                      const PopupMenuItem(
                        value: 'name',
                        child: Text('Edit speaker name'),
                      ),
                  ],
                ),
              );
            },
          ),
  );

  LocalParticipant? _participant(String id) {
    for (final participant in _participants) {
      if (participant.id == id) return participant;
    }
    return null;
  }

  String _speakerName(String id) => _participant(id)?.name ?? 'Unknown speaker';

  String _time(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _editText(TranscriptSegment segment) async {
    final controller = TextEditingController(text: segment.text);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit transcript line'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save text'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    await widget.store.updateTranscriptText(segment.id!, value);
    await _load();
  }

  Future<void> _editName(LocalParticipant participant) async {
    final controller = TextEditingController(text: participant.name);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit speaker name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save name'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    try {
      await widget.store.updateParticipantName(
        widget.session.id,
        participant.id,
        value,
      );
      await _load();
    } on ArgumentError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Name not saved: $error')));
      }
    }
  }

  Future<void> _share() async {
    final markdown = StringBuffer(
      '# Discussion with ${widget.session.hostName}\n\n',
    );
    for (final segment in _segments) {
      markdown.writeln(
        '- **${_time(segment.startMs)} ${_speakerName(segment.participantId)}:** ${segment.text}',
      );
    }
    await SharePlus.instance.share(
      ShareParams(
        text: markdown.toString(),
        title: 'Discussion transcript',
        subject: 'Discussion transcript',
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this session?'),
        content: const Text(
          'This removes the transcript and all audio saved for this session.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep session'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete session'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await SessionArchive(
        store: widget.store,
        sessionsDirectory: widget.sessionsDirectory,
      ).delete(widget.session.id);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Session was not deleted: $error')),
        );
      }
    }
  }
}
