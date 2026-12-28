import 'package:conversation_capture/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;

void main() {
  testWidgets('welcome screen explains local recording and offers both roles',
      (tester) async {
    await tester.pumpWidget(const ConversationCaptureApp());

    expect(find.text('Create room'), findsOneWidget);
    expect(find.text('Enter a room code'), findsOneWidget);
    expect(find.textContaining('stays on the phones'), findsOneWidget);
  });

  testWidgets('typed joining prompts for a room code',
      (tester) async {
    await tester.pumpWidget(const ConversationCaptureApp());
    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.tap(find.text('Enter a room code'));
    await tester.pumpAndSettle();

    expect(find.text('Enter room code'), findsOneWidget);
    expect(find.text('Find room'), findsOneWidget);
  });
}
