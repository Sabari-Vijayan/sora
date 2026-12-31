import 'package:conversation_capture/main.dart';
import 'package:conversation_capture/src/app_profile.dart';
import 'package:conversation_capture/src/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp, TextField;

void main() {
  testWidgets('first launch requires onboarding before recording', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Hearthstone.theme(),
        home: OnboardingScreen(onComplete: (_) {}),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Make space for every voice.'), findsOneWidget);
    expect(find.text('Record solo'), findsNothing);
    expect(find.text('Get started'), findsOneWidget);

    await tester.tap(find.text('Get started'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.tap(find.text('Get started').last);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Choose a recognition language.'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Give the microphone a safe start.'), findsOneWidget);
    expect(find.text('Record solo'), findsNothing);
  });

  testWidgets('completed onboarding home offers recording modes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Hearthstone.theme(),
        home: const WelcomeScreen(
          profile: AppProfile(name: 'Ada', language: 'en', tinyAsrReady: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Record solo'), findsOneWidget);
    expect(find.text('Create room'), findsOneWidget);
    expect(find.text('Enter a room code'), findsOneWidget);
    expect(find.textContaining('stays on the phones'), findsOneWidget);
  });
}
