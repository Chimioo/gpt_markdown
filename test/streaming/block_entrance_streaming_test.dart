/// A block entrance has to animate the block a reader will actually see.
///
/// The entrance plays once, when a block first appears; blocks that keep
/// gaining content while open — fenced code blocks and pipe tables — ease to
/// each new height via [AnimatedSize] without replaying the entrance.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(String text) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 600,
      child: GptMarkdown(
        text,
        animation: GptMarkdownAnimation.fade,
        blockAnimation: GptMarkdownBlockAnimation.fadeIn,
        blockAnimationDuration: const Duration(milliseconds: 600),
        charactersPerSecond: 600,
      ),
    ),
  ),
);

String _visible(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join(' ');

Future<void> _stream(WidgetTester tester, String source, int step) async {
  for (var n = step; n < source.length + step; n += step) {
    await tester.pumpWidget(
      _app(source.substring(0, n.clamp(0, source.length))),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  testWidgets('a table streams in row by row as soon as its delimiter lands', (
    tester,
  ) async {
    await tester.pumpWidget(_app(''));

    // Header alone waits for its delimiter row so it never flashes as prose.
    await tester.pumpWidget(_app('Results:\n\n| Model | Score |\n'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(Table), findsNothing);
    expect(_visible(tester), isNot(contains('Model')));

    // Delimiter row lands: the table enters immediately without waiting for
    // the rest of the rows or the quiet-stream timer.
    await tester.pumpWidget(_app('Results:\n\n| Model | Score |\n|---|---|\n'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(Table), findsOneWidget);
    expect(_visible(tester), contains('Model'));

    final entranceState = tester.state(find.byType(GptMarkdownBlockEntrance));

    // Partial body row is held until its newline arrives.
    await tester.pumpWidget(
      _app('Results:\n\n| Model | Score |\n|---|---|\n| Small | 71'),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(_visible(tester), isNot(contains('Small')));

    // First body row finishes: appears immediately and reuses the same
    // entrance state (no replay).
    await tester.pumpWidget(
      _app('Results:\n\n| Model | Score |\n|---|---|\n| Small | 71.2 |\n'),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(_visible(tester), contains('Small'));
    expect(
      identical(
        entranceState,
        tester.state(find.byType(GptMarkdownBlockEntrance)),
      ),
      isTrue,
    );

    // Second body row finishes: appears immediately too.
    await tester.pumpWidget(
      _app(
        'Results:\n\n| Model | Score |\n|---|---|\n| Small | 71.2 |\n'
        '| Large | 84.9 |\n',
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(_visible(tester), contains('Large'));
    expect(
      identical(
        entranceState,
        tester.state(find.byType(GptMarkdownBlockEntrance)),
      ),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a fence label never shows half its language', (tester) async {
    const source = 'Example:\n\n```dart\nvar x = 1;\n```';
    await tester.pumpWidget(_app(''));
    for (var n = 1; n <= source.length; n++) {
      await tester.pumpWidget(_app(source.substring(0, n)));
      await tester.pump(const Duration(milliseconds: 30));
      final text = _visible(tester);
      for (final partial in ['Code ', ' d ', ' da ', ' dar ']) {
        expect(
          ' $text '.contains(partial) && !text.contains('dart'),
          isFalse,
          reason: 'at "${source.substring(0, n)}"',
        );
      }
    }
    expect(_visible(tester), contains('dart'));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a closing fence never flashes as a stray backtick', (
    tester,
  ) async {
    const source = '```dart\nvar x = 1;\n```';
    await tester.pumpWidget(_app(''));
    await _stream(tester, source, 1);
    // While the closer arrives, `var x = 1;` is never followed by a backtick.
    await tester.pumpWidget(_app('```dart\nvar x = 1;\n`'));
    await tester.pump(const Duration(milliseconds: 30));
    expect(_visible(tester), isNot(contains('`')));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a block that keeps growing eases to its new height', (
    tester,
  ) async {
    await tester.pumpWidget(_app(''));
    await _stream(tester, '```dart\nline one\n', 4);
    await tester.pump(const Duration(seconds: 1));
    final before = tester.getSize(find.byType(GptMarkdown)).height;
    await tester.pumpWidget(_app('```dart\nline one\nline two\n'));
    await tester.pump(const Duration(milliseconds: 16));
    final during = tester.getSize(find.byType(GptMarkdown)).height;
    await tester.pump(const Duration(milliseconds: 400));
    final after = tester.getSize(find.byType(GptMarkdown)).height;
    expect(after, greaterThan(before));
    // Part-way there one frame after the line landed — not a step.
    expect(during, greaterThan(before));
    expect(during, lessThan(after));
    await tester.pump(const Duration(seconds: 2));
  });

  group('table streaming', () {
    Widget plain(String text, {GptMarkdownBlockAnimation? block}) =>
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              child: GptMarkdown(
                text,
                animation: GptMarkdownAnimation.fade,
                blockAnimation: block ?? GptMarkdownBlockAnimation.growIn,
                charactersPerSecond: 600,
              ),
            ),
          ),
        );
    const table = '| A | B |\n|---|---|\n| 1 | 2 |\n';

    testWidgets('grows smoothly row by row with block animation enabled', (
      tester,
    ) async {
      await tester.pumpWidget(plain(''));
      await tester.pumpWidget(plain(table));
      await tester.pump(const Duration(seconds: 1));
      expect(_visible(tester), contains('A'));
      expect(_visible(tester), contains('2'));

      final before = tester.getSize(find.byType(GptMarkdown)).height;
      await tester.pumpWidget(plain('$table| 3 | 4 |\n'));
      await tester.pump(const Duration(milliseconds: 16));
      final during = tester.getSize(find.byType(GptMarkdown)).height;
      await tester.pump(const Duration(milliseconds: 400));
      final after = tester.getSize(find.byType(GptMarkdown)).height;

      expect(_visible(tester), contains('4'));
      expect(after, greaterThan(before));
      expect(during, greaterThan(before));
      expect(during, lessThan(after));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('streams immediately without waiting for trailing text', (
      tester,
    ) async {
      for (final block in [
        GptMarkdownBlockAnimation.growIn,
        GptMarkdownBlockAnimation.fadeIn,
        GptMarkdownBlockAnimation.none,
      ]) {
        await tester.pumpWidget(plain('', block: block));
        await tester.pumpWidget(plain(table, block: block));
        await tester.pump(const Duration(milliseconds: 200));
        expect(_visible(tester), contains('A'), reason: block.name);
        expect(_visible(tester), contains('2'), reason: block.name);
        await tester.pump(const Duration(seconds: 2));
      }
    });

    testWidgets('leaves a quoted table alone', (tester) async {
      await tester.pumpWidget(plain(''));
      await tester.pumpWidget(plain('> | A | B |\n> |---|---|\n> | 1 | 2 |'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_visible(tester), contains('2'));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('streams HTML table rows before closing tag arrives', (
      tester,
    ) async {
      await tester.pumpWidget(plain(''));
      await tester.pumpWidget(
        plain('<table>\n<tr><th>Step</th><th>Cost</th></tr>\n'),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GptMarkdownBlockEntrance), findsOneWidget);
      expect(_visible(tester), contains('Step'));

      await tester.pumpWidget(
        plain(
          '<table>\n<tr><th>Step</th><th>Cost</th></tr>\n'
          '<tr><td>Walk</td><td>O(n)</td></tr>\n',
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(_visible(tester), contains('Walk'));
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
