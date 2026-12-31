import 'package:material_ui/material_ui.dart';

/// Hearthstone Audio visual language from the supplied Conversation Capture
/// design files. Behaviour remains in the existing room/capture services; this
/// file only contains presentation tokens and reusable widgets.
abstract final class Hearthstone {
  static const cream = Color(0xFFFCF9F4);
  static const white = Color(0xFFFFFFFF);
  static const cocoa = Color(0xFF613927);
  static const cocoaContainer = Color(0xFF7C503C);
  static const ink = Color(0xFF1C1C19);
  static const muted = Color(0xFF51443F);
  static const outline = Color(0xFFD6C3BB);
  static const surfaceLow = Color(0xFFF6F3EE);
  static const surfaceHigh = Color(0xFFEBE8E3);
  static const sage = Color(0xFF2B6B39);
  static const sageContainer = Color(0xFFDFF4E2);
  static const sageInk = Color(0xFF164A22);
  static const terracotta = Color(0xFFC93B2B);
  static const terracottaContainer = Color(0xFFFFE8E5);
  static const speakerOne = Color(0xFF2B6B39);
  static const speakerOneContainer = Color(0xFFE4F4E7);
  static const speakerTwo = Color(0xFF875200);
  static const speakerTwoContainer = Color(0xFFFFEEDF);
  static const speakerThree = Color(0xFF613927);
  static const speakerThreeContainer = Color(0xFFFFEDE7);
  static const speakerFour = Color(0xFF2B5B7A);
  static const speakerFourContainer = Color(0xFFE4F1FA);

  static ThemeData theme() {
    final scheme = ColorScheme.light(
      primary: cocoa,
      onPrimary: white,
      primaryContainer: cocoaContainer,
      onPrimaryContainer: const Color(0xFFFFE8DF),
      secondary: sage,
      onSecondary: white,
      secondaryContainer: sageContainer,
      onSecondaryContainer: sageInk,
      tertiary: const Color(0xFF623A00),
      onTertiary: white,
      tertiaryContainer: speakerTwoContainer,
      onTertiaryContainer: const Color(0xFF482900),
      error: const Color(0xFFBA1A1A),
      onError: white,
      errorContainer: const Color(0xFFFFDAD6),
      onErrorContainer: const Color(0xFF93000A),
      surface: cream,
      onSurface: ink,
      surfaceContainerLowest: white,
      surfaceContainerLow: surfaceLow,
      surfaceContainer: const Color(0xFFF0EDE9),
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: const Color(0xFFE5E2DD),
      outline: const Color(0xFF83746E),
      outlineVariant: outline,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: cream,
      useMaterial3: true,
      fontFamily: 'Instrument Sans',
      appBarTheme: const AppBarTheme(
        backgroundColor: cream,
        foregroundColor: ink,
        elevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: cocoa, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: cocoa,
        contentTextStyle: const TextStyle(color: white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class HearthstonePage extends StatelessWidget {
  const HearthstonePage({
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 24, 20, 32),
    super.key,
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(padding: padding, child: child),
  );
}

class HearthstonePageRoute<T> extends PageRouteBuilder<T> {
  HearthstonePageRoute({required WidgetBuilder builder})
    : super(
        pageBuilder: (context, animation, secondaryAnimation) =>
            builder(context),
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.04, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      );
}

class HearthstoneCard extends StatelessWidget {
  const HearthstoneCard({
    required this.child,
    this.color = Hearthstone.white,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    super.key,
  });

  final Widget child;
  final Color color;
  final EdgeInsets padding;
  final EdgeInsets? margin;

  @override
  Widget build(BuildContext context) => Container(
    margin: margin,
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Hearthstone.outline),
    ),
    child: child,
  );
}

class PrivacyBanner extends StatelessWidget {
  const PrivacyBanner({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: Hearthstone.sageContainer,
      borderRadius: BorderRadius.circular(16),
    ),
    child: const Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.lock_rounded, size: 18, color: Hearthstone.sageInk),
        SizedBox(width: 8),
        Flexible(
          child: Text(
            'Your audio stays on the phones.',
            style: TextStyle(
              color: Hearthstone.sageInk,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    required this.label,
    required this.icon,
    this.color = Hearthstone.surfaceHigh,
    this.foreground = Hearthstone.muted,
    super.key,
  });

  final String label;
  final IconData icon;
  final Color color;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: foreground),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class RecordingHeader extends StatelessWidget {
  const RecordingHeader({
    required this.title,
    required this.duration,
    required this.microphoneOn,
    this.subtitle,
    super.key,
  });

  final String title;
  final String duration;
  final bool microphoneOn;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
    decoration: const BoxDecoration(
      color: Hearthstone.cocoaContainer,
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const StatusPill(
              label: 'Recording',
              icon: Icons.fiber_manual_record,
              color: Hearthstone.terracotta,
              foreground: Hearthstone.white,
            ),
            StatusPill(
              label: microphoneOn ? 'Microphone on' : 'Microphone off',
              icon: microphoneOn ? Icons.mic : Icons.mic_off,
              color: Hearthstone.sageContainer,
              foreground: Hearthstone.sageInk,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Hearthstone.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        color: Color(0xFFFFE8DF),
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
            ),
            Text(
              duration,
              style: const TextStyle(
                color: Hearthstone.white,
                fontSize: 24,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Row(
          children: [
            Icon(Icons.lock_rounded, size: 15, color: Color(0xFFFFE8DF)),
            SizedBox(width: 6),
            Text(
              'Your audio stays on your device',
              style: TextStyle(color: Color(0xFFFFE8DF), fontSize: 13),
            ),
          ],
        ),
      ],
    ),
  );
}

class TranscriptBlock extends StatelessWidget {
  const TranscriptBlock({
    required this.speaker,
    required this.time,
    required this.text,
    this.color = Hearthstone.speakerOneContainer,
    this.speakerColor = Hearthstone.speakerOne,
    this.emphasized = false,
    super.key,
  });

  final String speaker;
  final String time;
  final String text;
  final Color color;
  final Color speakerColor;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(16),
      border: emphasized
          ? Border.all(color: speakerColor.withValues(alpha: 0.45), width: 2)
          : null,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              speaker,
              style: TextStyle(
                color: speakerColor,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            Text(
              time,
              style: const TextStyle(
                color: Hearthstone.muted,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          text,
          style: const TextStyle(
            color: Hearthstone.ink,
            fontSize: 16,
            height: 1.45,
          ),
        ),
      ],
    ),
  );
}

class AudioActivity extends StatefulWidget {
  const AudioActivity({super.key});

  @override
  State<AudioActivity> createState() => _AudioActivityState();
}

class _AudioActivityState extends State<AudioActivity>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (_, __) => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: List.generate(5, (index) {
        final amount = 0.35 + ((_controller.value + index * 0.17) % 0.65);
        return Container(
          width: 4,
          height: 12 + 22 * amount,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: Hearthstone.white,
            borderRadius: BorderRadius.circular(99),
          ),
        );
      }),
    ),
  );
}
