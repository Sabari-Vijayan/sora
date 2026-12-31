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
import 'src/app_profile.dart';
import 'src/capture_service.dart';
import 'src/design_system.dart';
import 'src/local_network.dart';
import 'src/local_store.dart';
import 'src/live_transcript_processor.dart';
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
    return MaterialApp(
      title: 'Conversation Capture',
      debugShowCheckedModeBanner: false,
      theme: Hearthstone.theme(),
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
      home: const AppEntryScreen(),
    );
  }
}

class AppEntryScreen extends StatefulWidget {
  const AppEntryScreen({super.key});

  @override
  State<AppEntryScreen> createState() => _AppEntryScreenState();
}

class _AppEntryScreenState extends State<AppEntryScreen> {
  final _profiles = AppProfileStore();
  AppProfile? _profile;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final profile = await _profiles.load();
    if (!mounted) return;
    setState(() {
      _profile = profile?.onboardingComplete == true ? profile : null;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: Hearthstone.cocoa),
        ),
      );
    }
    final profile = _profile;
    if (profile == null) {
      return OnboardingScreen(
        onComplete: (completed) => setState(() => _profile = completed),
      );
    }
    return WelcomeScreen(profile: profile);
  }
}

enum _OnboardingStep { welcome, profile, language, permissions, setup, done }

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({required this.onComplete, super.key});

  final ValueChanged<AppProfile> onComplete;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _name = TextEditingController();
  final _profiles = AppProfileStore();
  _OnboardingStep _step = _OnboardingStep.welcome;
  String _language = 'en';
  bool _permissionReady = false;
  bool _preparing = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: HearthstonePage(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundColor: Hearthstone.cocoa,
                child: Icon(Icons.graphic_eq, color: Colors.white),
              ),
              const SizedBox(width: 8),
              const Text(
                'Getting started',
                style: TextStyle(
                  color: Hearthstone.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (_step != _OnboardingStep.welcome &&
                  _step != _OnboardingStep.done)
                Text(
                  '${_step.index} of 4',
                  style: const TextStyle(
                    color: Hearthstone.muted,
                    fontSize: 13,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.04, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey(_step), child: _stepView()),
            ),
          ),
          _actionBar(),
        ],
      ),
    ),
  );

  Widget _stepView() => switch (_step) {
    _OnboardingStep.welcome => _welcomeStep(),
    _OnboardingStep.profile => _profileStep(),
    _OnboardingStep.language => _languageStep(),
    _OnboardingStep.permissions => _permissionsStep(),
    _OnboardingStep.setup => _setupStep(),
    _OnboardingStep.done => _doneStep(),
  };

  Widget _welcomeStep() => ListView(
    key: const ValueKey('onboarding-welcome'),
    children: [
      const SizedBox(height: 32),
      const Text(
        'Make space for every voice.',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 34,
          height: 1.08,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 14),
      const Text(
        'Conversation Capture keeps recordings private and turns them into clear, speaker-labelled transcripts.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 17, height: 1.5),
      ),
      const SizedBox(height: 32),
      const HearthstoneCard(
        color: Hearthstone.sageContainer,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_rounded, color: Hearthstone.sageInk, size: 28),
            SizedBox(height: 12),
            Text(
              'Private by design',
              style: TextStyle(
                color: Hearthstone.sageInk,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Audio and transcripts stay on your phones. There is no account or cloud upload.',
              style: TextStyle(color: Hearthstone.sageInk, height: 1.45),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _profileStep() => ListView(
    key: const ValueKey('onboarding-profile'),
    children: [
      const SizedBox(height: 24),
      const Text(
        'What should we call you?',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 28,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'Your name is used to label your voice in transcripts.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 28),
      TextField(
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: 'Your name',
          hintText: 'For example, Maya Chen',
        ),
      ),
    ],
  );

  Widget _languageStep() => ListView(
    key: const ValueKey('onboarding-language'),
    children: [
      const SizedBox(height: 24),
      const Text(
        'Choose a recognition language.',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 28,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'This version is ready for English. More languages can be added later.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 24),
      DropdownButtonFormField<String>(
        initialValue: _language,
        decoration: const InputDecoration(
          labelText: 'Recognition language',
          helperText: 'English · Ready to use',
        ),
        items: const [DropdownMenuItem(value: 'en', child: Text('English'))],
        onChanged: (value) {
          if (value != null) setState(() => _language = value);
        },
      ),
      const SizedBox(height: 12),
      const HearthstoneCard(
        color: Hearthstone.surfaceLow,
        child: Row(
          children: [
            Icon(Icons.language, color: Hearthstone.muted),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Recognition language can be changed later when another local model is available.',
                style: TextStyle(color: Hearthstone.muted, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _permissionsStep() => ListView(
    key: const ValueKey('onboarding-permissions'),
    children: [
      const SizedBox(height: 24),
      const Text(
        'Give the microphone a safe start.',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 28,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'We need microphone and notification access so recording is visible and can continue when the screen is locked.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 24),
      HearthstoneCard(
        color: _permissionReady
            ? Hearthstone.sageContainer
            : Hearthstone.surfaceLow,
        child: Row(
          children: [
            Icon(
              _permissionReady ? Icons.check_circle : Icons.mic,
              color: _permissionReady ? Hearthstone.sageInk : Hearthstone.cocoa,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _permissionReady
                    ? 'Permissions are ready.'
                    : 'The microphone stays off until you explicitly start recording.',
                style: TextStyle(
                  color: _permissionReady
                      ? Hearthstone.sageInk
                      : Hearthstone.muted,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 14),
        Text(_error!, style: const TextStyle(color: Hearthstone.terracotta)),
      ],
      const SizedBox(height: 18),
      OutlinedButton.icon(
        onPressed: _requestPermissions,
        icon: const Icon(Icons.verified_user),
        label: Text(
          _permissionReady ? 'Check again' : 'Allow microphone access',
        ),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: const StadiumBorder(),
        ),
      ),
    ],
  );

  Widget _setupStep() => ListView(
    key: const ValueKey('onboarding-setup'),
    children: [
      const SizedBox(height: 24),
      const Text(
        'Prepare private transcription.',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 28,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'Conversation Capture will unpack and verify TinyASR on this phone before recording is enabled.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 24),
      HearthstoneCard(
        color: _preparing
            ? Hearthstone.surfaceLow
            : _error == null
            ? Hearthstone.surfaceLow
            : Hearthstone.terracottaContainer,
        child: Row(
          children: [
            if (_preparing)
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Hearthstone.cocoa,
                ),
              )
            else
              Icon(
                _error == null ? Icons.offline_bolt : Icons.error_outline,
                color: _error == null
                    ? Hearthstone.cocoa
                    : Hearthstone.terracotta,
                size: 28,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _preparing
                    ? 'Preparing local models…'
                    : _error == null
                    ? 'TinyASR is ready to prepare.'
                    : _error!,
                style: const TextStyle(color: Hearthstone.muted, height: 1.4),
              ),
            ),
          ],
        ),
      ),
      if (!_preparing)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: OutlinedButton.icon(
            onPressed: _prepareTinyAsr,
            icon: const Icon(Icons.download_done),
            label: Text(_error == null ? 'Prepare TinyASR' : 'Retry setup'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              shape: const StadiumBorder(),
            ),
          ),
        ),
    ],
  );

  Widget _doneStep() => ListView(
    key: const ValueKey('onboarding-done'),
    children: [
      const SizedBox(height: 36),
      const Icon(Icons.check_circle, color: Hearthstone.sage, size: 72),
      const SizedBox(height: 20),
      const Text(
        'You are ready to capture.',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 30,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 12),
      Text(
        '${_name.text.trim()} · English recognition',
        textAlign: TextAlign.center,
        style: const TextStyle(color: Hearthstone.muted, fontSize: 16),
      ),
      const SizedBox(height: 28),
      const PrivacyBanner(),
    ],
  );

  Widget _actionBar() {
    if (_step == _OnboardingStep.done) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _finish,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: const StadiumBorder(),
          ),
          child: const Text('Go to home'),
        ),
      );
    }
    final canContinue = switch (_step) {
      _OnboardingStep.welcome => true,
      _OnboardingStep.profile => true,
      _OnboardingStep.language => _language == 'en',
      _OnboardingStep.permissions => _permissionReady,
      _OnboardingStep.setup => false,
      _OnboardingStep.done => false,
    };
    if (_step == _OnboardingStep.setup) {
      return const SizedBox(height: 56);
    }
    if (_step == _OnboardingStep.permissions && !_permissionReady) {
      return const SizedBox(height: 56);
    }
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: canContinue ? _next : null,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          shape: const StadiumBorder(),
        ),
        child: Text(
          _step == _OnboardingStep.language ? 'Continue' : 'Get started',
        ),
      ),
    );
  }

  void _next() {
    if (_step == _OnboardingStep.profile && _name.text.trim().isEmpty) {
      setState(() => _error = 'Enter your name to continue.');
      return;
    }
    setState(() {
      _step = switch (_step) {
        _OnboardingStep.welcome => _OnboardingStep.profile,
        _OnboardingStep.profile => _OnboardingStep.language,
        _OnboardingStep.language => _OnboardingStep.permissions,
        _OnboardingStep.permissions => _OnboardingStep.setup,
        _OnboardingStep.setup => _OnboardingStep.setup,
        _OnboardingStep.done => _OnboardingStep.done,
      };
      _error = null;
    });
  }

  Future<void> _requestPermissions() async {
    setState(() => _error = null);
    try {
      await CaptureService.instance.ensurePermissions();
      if (mounted) setState(() => _permissionReady = true);
    } on Object catch (error) {
      if (mounted) setState(() => _error = 'Permissions are not ready: $error');
    }
  }

  Future<void> _prepareTinyAsr() async {
    if (!_permissionReady || _preparing) return;
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      final support = await getApplicationSupportDirectory();
      final engine = await TinyAsrOfflineEngine.create(
        applicationSupportDirectory: support,
      );
      await engine.close();
      await _profiles.save(
        AppProfile(
          name: _name.text.trim(),
          language: _language,
          tinyAsrReady: true,
        ),
      );
      if (mounted) {
        setState(() {
          _preparing = false;
          _step = _OnboardingStep.done;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _preparing = false;
          _error = 'TinyASR setup failed: $error';
        });
      }
    }
  }

  void _finish() {
    widget.onComplete(
      AppProfile(
        name: _name.text.trim(),
        language: _language,
        tinyAsrReady: true,
      ),
    );
  }
}

Widget _captureIndicator(CaptureStatus status) {
  final recording = status.phase == CapturePhase.recording;
  final starting = status.phase == CapturePhase.starting;
  final stopping = status.phase == CapturePhase.stopping;
  final color = (recording || starting || stopping)
      ? Hearthstone.terracotta
      : Hearthstone.muted;
  final label = switch (status.phase) {
    CapturePhase.stopped => 'MICROPHONE OFF',
    CapturePhase.starting => 'MICROPHONE STARTING',
    CapturePhase.armed => 'MICROPHONE OFF · WAITING',
    CapturePhase.recording => 'MICROPHONE ON',
    CapturePhase.stopping => 'MICROPHONE STOPPING',
    CapturePhase.error => 'MICROPHONE ERROR',
  };
  return StatusPill(
    label: label,
    icon: Icons.fiber_manual_record,
    color: color,
    foreground: Colors.white,
  );
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({required this.profile, super.key});

  final AppProfile profile;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _name.text = widget.profile.name;
    unawaited(_resumePendingUploads());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned(
          top: -38,
          right: -38,
          child: Container(
            width: 176,
            height: 176,
            decoration: const BoxDecoration(
              color: Hearthstone.sage,
              shape: BoxShape.circle,
            ),
          ),
        ),
        HearthstonePage(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: ListView(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: Hearthstone.cocoa,
                        child: Icon(Icons.graphic_eq, color: Colors.white),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Private audio notes',
                        style: TextStyle(
                          color: Hearthstone.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  IconButton.filled(
                    onPressed: _openHistory,
                    tooltip: 'Transcript history',
                    style: IconButton.styleFrom(
                      backgroundColor: Hearthstone.white,
                      foregroundColor: Hearthstone.ink,
                    ),
                    icon: const Icon(Icons.history),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Text(
                'Hello, ${widget.profile.name}.',
                style: TextStyle(
                  color: Hearthstone.ink,
                  fontSize: 36,
                  height: 1.05,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'What would you like to capture today?',
                style: TextStyle(
                  color: Hearthstone.muted,
                  fontSize: 16,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              const Row(
                children: [
                  Icon(Icons.graphic_eq, size: 28, color: Hearthstone.cocoa),
                  SizedBox(width: 8),
                  Text(
                    'Keep the conversation close',
                    style: TextStyle(
                      color: Hearthstone.cocoa,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              HearthstoneCard(
                color: Hearthstone.white,
                child: Row(
                  children: [
                    const CircleAvatar(
                      backgroundColor: Hearthstone.sageContainer,
                      foregroundColor: Hearthstone.sageInk,
                      child: Icon(Icons.person),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Recording as ${widget.profile.name}',
                        style: const TextStyle(
                          color: Hearthstone.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const StatusPill(
                      label: 'English',
                      icon: Icons.language,
                      color: Hearthstone.sageContainer,
                      foreground: Hearthstone.sageInk,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const PrivacyBanner(),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _busy ? null : _joinByCode,
                icon: const Icon(Icons.dialpad),
                label: const Text('Enter a room code'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _busy ? null : () => _createRoom(solo: true),
                icon: const Icon(Icons.mic),
                label: const Text('Record solo'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  shape: const StadiumBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _createRoom,
                icon: const Icon(Icons.groups),
                label: const Text('Create room'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _joinRoom,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Join a room'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _openHistory,
                icon: const Icon(Icons.arrow_forward),
                label: const Text('View transcript history'),
              ),
            ],
          ),
        ),
      ],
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
        HearthstonePageRoute(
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
        HearthstonePageRoute(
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
    final scanned = await Navigator.of(context).push<String>(
      HearthstonePageRoute(builder: (_) => const ScanInviteScreen()),
    );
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
        HearthstonePageRoute(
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
  StreamSubscription<List<TranscriptSegment>>? _liveTranscriptEvents;
  LiveTranscriptProcessor? _liveTranscript;
  bool _processing = false;
  bool _stoppingRoom = false;
  String? _processingError;
  double _progress = 0;
  Future<List<LocalSession>>? _sessions;
  CaptureStatus _captureStatus = CaptureService.instance.current;
  List<TranscriptSegment> _liveSegments = const [];
  String? _liveTranscriptError;
  int _liveRun = 0;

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
    unawaited(_stopLiveTranscription());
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
    final title = widget.room.isSolo ? 'Solo session' : 'Room lobby';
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
        appBar: recording
            ? null
            : AppBar(
                title: Text(title),
                leading: IconButton(
                  tooltip: 'Close',
                  onPressed: canLeaveRoom ? () => Navigator.pop(context) : null,
                  icon: const Icon(Icons.close),
                ),
              ),
        body: recording
            ? _buildLiveRoom(context, guests)
            : HearthstonePage(
                child: ListView(
                  children: [
                    if (widget.room.isSolo)
                      _buildSoloLobby()
                    else
                      _buildRoomLobby(guests),
                    const SizedBox(height: 24),
                    if (widget.room.state == RoomState.lobby)
                      _buildLobbyActions(hasApprovedGuest),
                    if (widget.room.state == RoomState.uploading)
                      _buildProcessingActions(),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildSoloLobby() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const StatusPill(label: 'Mic off', icon: Icons.mic_off),
      const SizedBox(height: 24),
      Text(
        widget.room.host,
        style: const TextStyle(
          color: Hearthstone.ink,
          fontSize: 30,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'Record a solo thought or voice note. Every spoken word will use your name.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 20),
      const PrivacyBanner(),
    ],
  );

  Widget _buildRoomLobby(List<RoomParticipant> guests) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const StatusPill(label: 'Mic off', icon: Icons.mic_off),
      const SizedBox(height: 20),
      const Text(
        'Invite your room',
        style: TextStyle(
          color: Hearthstone.ink,
          fontSize: 28,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Scan the QR code or enter the room code on each phone.',
        style: TextStyle(color: Hearthstone.muted, fontSize: 15, height: 1.45),
      ),
      const SizedBox(height: 20),
      HearthstoneCard(
        child: Column(
          children: [
            QrImageView(
              data: widget.invite.toString(),
              size: 190,
              backgroundColor: Colors.white,
              semanticsLabel: 'Scan to join room ${widget.room.roomCode}',
            ),
            const SizedBox(height: 12),
            const Text(
              'Room code',
              style: TextStyle(color: Hearthstone.muted, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              widget.room.roomCode,
              style: const TextStyle(
                color: Hearthstone.cocoa,
                fontSize: 28,
                letterSpacing: 5,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      Text(
        'Participants (${guests.length})',
        style: const TextStyle(
          color: Hearthstone.ink,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 8),
      for (final guest in guests)
        HearthstoneCard(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: guest.isHost
                    ? Hearthstone.cocoa
                    : Hearthstone.sageContainer,
                foregroundColor: guest.isHost
                    ? Colors.white
                    : Hearthstone.sageInk,
                child: Icon(guest.isHost ? Icons.star : Icons.person),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      guest.name,
                      style: const TextStyle(
                        color: Hearthstone.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      guest.isHost
                          ? 'Host'
                          : !guest.connected
                          ? 'Disconnected — upload can resume'
                          : guest.approved
                          ? 'Approved'
                          : 'Waiting for approval',
                      style: const TextStyle(
                        color: Hearthstone.muted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (!guest.isHost)
                IconButton(
                  tooltip: guest.approved
                      ? 'Remove ${guest.name}'
                      : 'Approve ${guest.name}',
                  onPressed: () => guest.approved
                      ? widget.room.remove(guest.id)
                      : widget.room.approve(guest.id),
                  icon: Icon(
                    guest.approved
                        ? Icons.person_remove_outlined
                        : Icons.check_circle_outline,
                    color: guest.approved
                        ? Hearthstone.terracotta
                        : Hearthstone.sage,
                  ),
                ),
            ],
          ),
        ),
    ],
  );

  Widget _buildLobbyActions(bool hasApprovedGuest) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_captureStatus.phase == CapturePhase.starting)
        const HearthstoneCard(
          color: Hearthstone.surfaceLow,
          child: Text('Preparing the microphone…'),
        ),
      if (_captureStatus.phase == CapturePhase.stopped ||
          _captureStatus.phase == CapturePhase.error)
        OutlinedButton.icon(
          onPressed: _armHostCapture,
          icon: const Icon(Icons.mic_none),
          label: const Text('Prepare microphone'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            shape: const StadiumBorder(),
          ),
        ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed:
            (widget.room.isSolo || hasApprovedGuest) &&
                _captureStatus.phase == CapturePhase.armed
            ? _startRoomRecording
            : null,
        icon: const Icon(Icons.play_arrow),
        label: const Text('Start recording'),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          shape: const StadiumBorder(),
        ),
      ),
    ],
  );

  Widget _buildLiveRoom(
    BuildContext context,
    List<RoomParticipant> guests,
  ) => Column(
    children: [
      RecordingHeader(
        title: widget.room.isSolo ? 'Solo session' : widget.room.host,
        duration: _captureStatus.microphoneOn ? 'LIVE' : 'STARTING',
        microphoneOn: _captureStatus.microphoneOn,
        subtitle: widget.room.isSolo
            ? 'Private audio note'
            : '${guests.length} people in this room',
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Live transcript',
                  style: TextStyle(
                    color: Hearthstone.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  widget.room.isSolo
                      ? 'Listening'
                      : '${guests.length} speakers',
                  style: const TextStyle(
                    color: Hearthstone.muted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_liveSegments.isEmpty)
              HearthstoneCard(
                color: Hearthstone.surfaceLow,
                child: Row(
                  children: [
                    const Icon(Icons.graphic_eq, color: Hearthstone.sage),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _liveTranscriptError != null
                            ? 'Live transcript is temporarily unavailable. Audio recording continues safely.'
                            : _captureStatus.microphoneOn
                            ? 'Listening for voices. The first words will appear after the next audio passage is ready.'
                            : 'Starting your private recording…',
                        style: const TextStyle(
                          color: Hearthstone.muted,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final segment in _liveSegments.reversed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TranscriptBlock(
                    speaker: _liveSpeakerName(segment.participantId, guests),
                    time: _timeLabel(segment.startMs),
                    text: segment.text,
                    color: Hearthstone.speakerOneContainer,
                    speakerColor: Hearthstone.speakerOne,
                    emphasized: segment == _liveSegments.last,
                  ),
                ),
            if (!widget.room.isSolo) ...[
              const SizedBox(height: 16),
              for (final guest in guests.where((item) => !item.isHost))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TranscriptBlock(
                    speaker: guest.name,
                    time: 'LIVE',
                    text: guest.micOn
                        ? 'Speaking now…'
                        : 'Connected and listening',
                    color: Hearthstone.speakerFourContainer,
                    speakerColor: Hearthstone.speakerFour,
                  ),
                ),
            ],
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        decoration: const BoxDecoration(
          color: Hearthstone.white,
          border: Border(top: BorderSide(color: Hearthstone.outline)),
        ),
        child: Column(
          children: [
            const AudioActivity(),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _stopRoomRecording,
                icon: const Icon(Icons.stop),
                label: const Text('Stop recording'),
                style: FilledButton.styleFrom(
                  backgroundColor: Hearthstone.terracotta,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(56),
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _buildProcessingActions() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Your recording is ready to become a transcript.',
        style: TextStyle(color: Hearthstone.muted, height: 1.45),
      ),
      const SizedBox(height: 14),
      FilledButton.icon(
        onPressed: _processing ? null : _processTranscript,
        icon: const Icon(Icons.auto_awesome),
        label: Text(
          _processing ? 'Preparing transcript…' : 'Prepare transcript',
        ),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          shape: const StadiumBorder(),
        ),
      ),
      if (_processing) ...[
        const SizedBox(height: 14),
        LinearProgressIndicator(
          value: _progress,
          color: Hearthstone.cocoa,
          backgroundColor: Hearthstone.surfaceHigh,
        ),
      ],
      if (_processingError != null) ...[
        const SizedBox(height: 10),
        Text(
          _processingError!,
          style: const TextStyle(color: Hearthstone.terracotta),
        ),
      ],
      if (widget.room.localStore != null)
        FutureBuilder<List<LocalSession>>(
          future: _sessions,
          builder: (context, snapshot) {
            final matches =
                snapshot.data
                    ?.where((session) => session.id == widget.room.sessionId)
                    .toList() ??
                const <LocalSession>[];
            if (matches.isEmpty || matches.first.state != 'done') {
              return const SizedBox.shrink();
            }
            return TextButton.icon(
              onPressed: () => _viewTranscript(matches.first),
              icon: const Icon(Icons.menu_book),
              label: const Text('Open transcript'),
            );
          },
        ),
    ],
  );

  String _liveSpeakerName(String participantId, List<RoomParticipant> guests) {
    if (participantId == 'host') return widget.room.host;
    for (final guest in guests) {
      if (guest.id == participantId) return guest.name;
    }
    return 'Speaker';
  }

  String _timeLabel(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    return '${duration.inMinutes.toString().padLeft(2, '0')}:'
        '${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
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
        unawaited(_startLiveTranscription());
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
      await _stopLiveTranscription();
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

  Future<void> _startLiveTranscription() async {
    final store = widget.room.localStore;
    if (store == null || _liveTranscript != null) return;
    final run = ++_liveRun;
    try {
      final support = await getApplicationSupportDirectory();
      final engine = await TinyAsrOfflineEngine.create(
        applicationSupportDirectory: support,
      );
      if (!mounted ||
          run != _liveRun ||
          widget.room.state != RoomState.recording) {
        await engine.close();
        return;
      }
      final processor = LiveTranscriptProcessor(store: store, engine: engine);
      _liveTranscript = processor;
      _liveTranscriptEvents = processor.updates.listen(
        (segments) {
          if (mounted) setState(() => _liveSegments = segments);
        },
        onError: (Object error, StackTrace _) {
          if (mounted) setState(() => _liveTranscriptError = error.toString());
        },
      );
      await processor.start(widget.room.sessionId);
    } on Object catch (error) {
      await _liveTranscriptEvents?.cancel();
      _liveTranscriptEvents = null;
      await _liveTranscript?.close();
      _liveTranscript = null;
      if (mounted) setState(() => _liveTranscriptError = error.toString());
    }
  }

  Future<void> _stopLiveTranscription() async {
    _liveRun++;
    await _liveTranscriptEvents?.cancel();
    _liveTranscriptEvents = null;
    final processor = _liveTranscript;
    _liveTranscript = null;
    if (processor != null) await processor.close();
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
      HearthstonePageRoute(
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
  StreamSubscription<List<TranscriptSegment>>? _liveTranscriptEvents;
  LiveTranscriptProcessor? _liveTranscript;
  late final ChunkUploader _uploader;
  Future<void> _roomEventQueue = Future<void>.value();
  CaptureStatus _captureStatus = CaptureService.instance.current;
  String? _uploadMessage;
  String? _liveTranscriptError;
  List<TranscriptSegment> _liveSegments = const [];
  int _liveRun = 0;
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
        unawaited(_startLiveTranscription());
      } on Object {
        _startHandled = false;
        rethrow;
      }
    } else if (message.type == 'stop') {
      await CaptureService.instance.stop();
      await _stopLiveTranscription();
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
    await _stopLiveTranscription();
  }

  Future<void> _startLiveTranscription() async {
    if (_liveTranscript != null) return;
    final run = ++_liveRun;
    try {
      final support = await getApplicationSupportDirectory();
      final engine = await TinyAsrOfflineEngine.create(
        applicationSupportDirectory: support,
      );
      if (!mounted ||
          run != _liveRun ||
          widget.guest.state != GuestRoomState.recording) {
        await engine.close();
        return;
      }
      final processor = LiveTranscriptProcessor(
        store: widget.store,
        engine: engine,
      );
      _liveTranscript = processor;
      _liveTranscriptEvents = processor.updates.listen(
        (segments) {
          if (mounted) setState(() => _liveSegments = segments);
        },
        onError: (Object error, StackTrace _) {
          if (mounted) setState(() => _liveTranscriptError = error.toString());
        },
      );
      await processor.start(widget.guest.sessionId);
    } on Object catch (error) {
      await _liveTranscriptEvents?.cancel();
      _liveTranscriptEvents = null;
      await _liveTranscript?.close();
      _liveTranscript = null;
      if (mounted) setState(() => _liveTranscriptError = error.toString());
    }
  }

  Future<void> _stopLiveTranscription() async {
    _liveRun++;
    await _liveTranscriptEvents?.cancel();
    _liveTranscriptEvents = null;
    final processor = _liveTranscript;
    _liveTranscript = null;
    if (processor != null) await processor.close();
  }

  @override
  void dispose() {
    unawaited(_messages?.cancel());
    unawaited(_roomStates?.cancel());
    unawaited(_captureEvents?.cancel());
    unawaited(_stopLiveTranscription());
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
    final recording = widget.guest.state == GuestRoomState.recording;
    return PopScope<void>(
      canPop: captureCanPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !captureCanPop) unawaited(_leaveRoom());
      },
      child: Scaffold(
        appBar: recording
            ? null
            : AppBar(
                title: const Text('Waiting room'),
                leading: IconButton(
                  tooltip: 'Leave room',
                  onPressed: _leaveRoom,
                  icon: const Icon(Icons.close),
                ),
              ),
        body: recording
            ? Column(
                children: [
                  RecordingHeader(
                    title: widget.guest.hostName,
                    duration: _captureStatus.microphoneOn ? 'LIVE' : 'STARTING',
                    microphoneOn: _captureStatus.microphoneOn,
                    subtitle: 'Room recording',
                  ),
                  Expanded(
                    child: HearthstonePage(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                      child: ListView(
                        children: [
                          const Text(
                            'Live transcript',
                            style: TextStyle(
                              color: Hearthstone.ink,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_liveSegments.isEmpty)
                            HearthstoneCard(
                              color: Hearthstone.surfaceLow,
                              child: Text(
                                _liveTranscriptError != null
                                    ? 'Live transcript is temporarily unavailable. Audio recording continues safely.'
                                    : _captureStatus.microphoneOn
                                    ? 'Listening for voices. The first words will appear after the next audio passage is ready.'
                                    : 'Starting your private recording…',
                                style: const TextStyle(
                                  color: Hearthstone.muted,
                                  height: 1.45,
                                ),
                              ),
                            )
                          else
                            for (final segment in _liveSegments.reversed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: TranscriptBlock(
                                  speaker: 'You',
                                  time: _guestTimeLabel(segment.startMs),
                                  text: segment.text,
                                  color: Hearthstone.speakerOneContainer,
                                  speakerColor: Hearthstone.speakerOne,
                                  emphasized: segment == _liveSegments.last,
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : HearthstonePage(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const StatusPill(label: 'Mic off', icon: Icons.mic_off),
                    const SizedBox(height: 28),
                    HearthstoneCard(
                      color: Hearthstone.cocoaContainer,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Room · Hosted by ${widget.guest.hostName}',
                            style: const TextStyle(
                              color: Color(0xFFFFE8DF),
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            status,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    HearthstoneCard(
                      child: Row(
                        children: [
                          const Icon(Icons.person, color: Hearthstone.cocoa),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Joined as ${widget.guest.participantId}',
                              style: const TextStyle(
                                color: Hearthstone.ink,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          StatusPill(
                            label:
                                widget.guest.state ==
                                    GuestRoomState.disconnected
                                ? 'Offline'
                                : 'Connected',
                            icon:
                                widget.guest.state ==
                                    GuestRoomState.disconnected
                                ? Icons.cloud_off
                                : Icons.check_circle,
                            color:
                                widget.guest.state ==
                                    GuestRoomState.disconnected
                                ? Hearthstone.terracottaContainer
                                : Hearthstone.sageContainer,
                            foreground:
                                widget.guest.state ==
                                    GuestRoomState.disconnected
                                ? Hearthstone.terracotta
                                : Hearthstone.sageInk,
                          ),
                        ],
                      ),
                    ),
                    if (_uploadMessage != null) ...[
                      const SizedBox(height: 16),
                      HearthstoneCard(
                        color: Hearthstone.surfaceLow,
                        child: Text(
                          _uploadMessage!,
                          style: const TextStyle(
                            color: Hearthstone.muted,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    const PrivacyBanner(),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _leaveRoom,
                        icon: const Icon(Icons.exit_to_app),
                        label: const Text('Leave room'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  String _guestTimeLabel(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    return '${duration.inMinutes.toString().padLeft(2, '0')}:'
        '${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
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
    body: HearthstonePage(
      child: FutureBuilder<List<LocalSession>>(
        future: _sessions,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(color: Hearthstone.cocoa),
            );
          }
          if (snapshot.hasError) {
            return Center(
              child: Text('Could not load sessions: ${snapshot.error}'),
            );
          }
          final sessions = snapshot.data ?? const <LocalSession>[];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Transcript history',
                    style: TextStyle(
                      color: Hearthstone.ink,
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                decoration: InputDecoration(
                  hintText: 'Search sessions',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  filled: true,
                  fillColor: Hearthstone.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (sessions.isEmpty)
                const Expanded(
                  child: Center(
                    child: HearthstoneCard(
                      color: Hearthstone.surfaceLow,
                      child: Text(
                        'No saved sessions yet.\nYour recordings will appear here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Hearthstone.muted, height: 1.5),
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: sessions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final session = sessions[index];
                      final solo = session.roomCode == 'Solo';
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () async {
                          final deleted = await Navigator.of(context)
                              .push<bool>(
                                HearthstonePageRoute(
                                  builder: (_) => TranscriptScreen(
                                    session: session,
                                    store: widget.store,
                                    sessionsDirectory: widget.sessionsDirectory,
                                  ),
                                ),
                              );
                          if (deleted == true && mounted) setState(_refresh);
                        },
                        child: HearthstoneCard(
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: solo
                                    ? Hearthstone.speakerTwoContainer
                                    : Hearthstone.sageContainer,
                                foregroundColor: solo
                                    ? Hearthstone.speakerTwo
                                    : Hearthstone.sageInk,
                                child: Icon(solo ? Icons.person : Icons.groups),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      solo
                                          ? 'Solo recording by ${session.hostName}'
                                          : 'Discussion with ${session.hostName}',
                                      style: const TextStyle(
                                        color: Hearthstone.ink,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${_dateLabel(session.createdAt)} · ${session.state}',
                                      style: const TextStyle(
                                        color: Hearthstone.muted,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.chevron_right,
                                color: Hearthstone.muted,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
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
    body: _loading
        ? const Center(
            child: CircularProgressIndicator(color: Hearthstone.cocoa),
          )
        : HearthstonePage(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                  decoration: const BoxDecoration(
                    color: Hearthstone.cocoaContainer,
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(24),
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(context),
                              style: IconButton.styleFrom(
                                backgroundColor: Hearthstone.cocoa,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.arrow_back),
                            ),
                            const Spacer(),
                            FilledButton.icon(
                              onPressed: _segments.isEmpty ? null : _share,
                              icon: const Icon(Icons.ios_share, size: 17),
                              label: const Text('Share'),
                              style: FilledButton.styleFrom(
                                backgroundColor: Hearthstone.cocoa,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                shape: const StadiumBorder(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: _delete,
                              tooltip: 'Delete session',
                              style: IconButton.styleFrom(
                                backgroundColor: Hearthstone.cocoa,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.more_vert),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          widget.session.roomCode == 'Solo'
                              ? 'Solo recording by ${widget.session.hostName}'
                              : 'Discussion with ${widget.session.hostName}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 25,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_dateLabel(widget.session.createdAt)} · Saved on device',
                          style: const TextStyle(
                            color: Color(0xFFFFE8DF),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _loadError != null
                      ? Center(
                          child: Text('Could not load transcript: $_loadError'),
                        )
                      : _segments.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'No transcript lines are saved for this session yet. Finish processing the audio, then return here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Hearthstone.muted,
                                height: 1.5,
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
                          children: [
                            TextField(
                              decoration: InputDecoration(
                                hintText: 'Search within transcript',
                                prefixIcon: const Icon(Icons.search),
                                isDense: true,
                                filled: true,
                                fillColor: Hearthstone.white,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            for (final segment in _segments)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: GestureDetector(
                                  onLongPress: () => _showEditMenu(segment),
                                  child: TranscriptBlock(
                                    speaker: _speakerName(
                                      segment.participantId,
                                    ),
                                    time: _time(segment.startMs),
                                    text: segment.text,
                                    color: _speakerBackground(
                                      segment.participantId,
                                    ),
                                    speakerColor: _speakerColor(
                                      segment.participantId,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
  );

  Color _speakerColor(String id) {
    final index = _participants.indexWhere((item) => item.id == id);
    return switch (index % 4) {
      1 => Hearthstone.speakerTwo,
      2 => Hearthstone.speakerThree,
      3 => Hearthstone.speakerFour,
      _ => Hearthstone.speakerOne,
    };
  }

  Color _speakerBackground(String id) {
    final index = _participants.indexWhere((item) => item.id == id);
    return switch (index % 4) {
      1 => Hearthstone.speakerTwoContainer,
      2 => Hearthstone.speakerThreeContainer,
      3 => Hearthstone.speakerFourContainer,
      _ => Hearthstone.speakerOneContainer,
    };
  }

  Future<void> _showEditMenu(TranscriptSegment segment) async {
    final participant = _participant(segment.participantId);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Edit transcript text'),
              onTap: () => Navigator.pop(sheetContext, 'text'),
            ),
            if (participant != null)
              ListTile(
                leading: const Icon(Icons.person),
                title: const Text('Edit speaker name'),
                onTap: () => Navigator.pop(sheetContext, 'name'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'text') await _editText(segment);
    if (action == 'name' && participant != null) await _editName(participant);
  }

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

  String _dateLabel(int milliseconds) {
    final date = DateTime.fromMillisecondsSinceEpoch(milliseconds).toLocal();
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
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
