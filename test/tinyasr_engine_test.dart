import 'package:conversation_capture/src/tinyasr_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TinyASR word output preserves text joins and word boundaries', () {
    final result = parseTinyAsrWordJson(
      '[{"text":"Hello,","start":0.12,"end":0.48},'
      '{"text":"world!","start":0.51,"end":0.92}]',
    );

    expect(result.text, 'Hello, world!');
    expect(result.tokens, ['Hello,', 'world!']);
    expect(result.timestamps, [0.12, 0.51]);
    expect(result.endTimestamps, [0.48, 0.92]);
  });

  test('TinyASR joins words marked as written without a space', () {
    final result = parseTinyAsrWordJson(
      '[{"text":"中","start":0.0,"end":0.2},'
      '{"text":"文","start":0.2,"end":0.4,"join":true}]',
    );

    expect(result.text, '中文');
  });
}
