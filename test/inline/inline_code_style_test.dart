import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/custom_widgets/bidi_rich_text.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

/// Captures every [RRect] drawn when painting [renderObject] at [Offset.zero].
List<RRect> recordedRRects(RenderObject renderObject) {
  final recorder = ui.PictureRecorder();
  final rrects = <RRect>[];
  final canvas = _RRectRecordingCanvas(Canvas(recorder), rrects);
  final context = _RecordingPaintingContext(
    ContainerLayer(),
    renderObject.paintBounds,
    canvas,
  );
  renderObject.paint(context, Offset.zero);
  recorder.endRecording();
  return rrects;
}

class _RecordingPaintingContext extends PaintingContext {
  _RecordingPaintingContext(super.containerLayer, super.estimatedBounds, this._canvas);
  final Canvas _canvas;

  @override
  Canvas get canvas => _canvas;
}

class _RRectRecordingCanvas implements Canvas {
  _RRectRecordingCanvas(this._inner, this.rrects);

  final Canvas _inner;
  final List<RRect> rrects;

  @override
  void drawRRect(RRect rrect, Paint paint) {
    rrects.add(rrect);
    _inner.drawRRect(rrect, paint);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> pump(
  WidgetTester tester,
  String markdown, {
  InlineCodeStyle? inlineCodeStyle,
  GptMarkdownThemeData? theme,
  double width = 600,
  InlineCodeBuilder? inlineCodeBuilder,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: [
          theme ?? GptMarkdownThemeData(brightness: Brightness.light),
        ],
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: GptMarkdown(
              markdown,
              inlineCodeStyle: inlineCodeStyle,
              inlineCodeBuilder: inlineCodeBuilder,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The paragraph render object that carries the inline-code decoration.
RenderBidiParagraph paragraphOf(WidgetTester tester) {
  return tester.renderObject<RenderBidiParagraph>(
    find.byWidgetPredicate((w) => w is BidiRichText).first,
  );
}

/// Every span in the rendered paragraphs, flattened.
List<InlineSpan> allSpans(WidgetTester tester) {
  final spans = <InlineSpan>[];
  void visit(InlineSpan span) {
    spans.add(span);
    if (span is TextSpan) {
      span.children?.forEach(visit);
    }
  }

  for (final rt in tester.widgetList<RichText>(
    find.byWidgetPredicate((w) => w is RichText),
  )) {
    visit(rt.text);
  }
  return spans;
}

void main() {
  group('inline code spans', () {
    testWidgets('is a TextSpan, not a placeholder', (tester) async {
      await pump(tester, 'run `flutter test` now');
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      expect(code.text, 'flutter test');
      expect(allSpans(tester).whereType<WidgetSpan>(), isEmpty);
    });

    testWidgets('uses the bundled monospace family by default', (tester) async {
      await pump(tester, 'run `code` now');
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      expect(code.style?.fontFamily, 'packages/gpt_markdown/JetBrainsMono');
    });

    testWidgets('stays in the same paragraph as the surrounding text', (
      tester,
    ) async {
      await pump(tester, 'before `code` after');
      final paragraph = paragraphOf(tester);
      expect(paragraph.text.toPlainText(), 'before code after');
    });

    testWidgets('renders inside a link label', (tester) async {
      // Would have been a nested WidgetSpan under a widget-returning builder
      // — the block/buzz#6124 failure.
      await pump(tester, 'see [`code`](https://example.com) here');
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      expect(code.text, 'code');
    });

    testWidgets('inlineCodeBuilder replaces the default span', (tester) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeBuilder: (context, code, style, codeStyle) =>
            TextSpan(text: 'BUILT:$code', style: style),
      );
      expect(allSpans(tester).whereType<CodeTextSpan>(), isEmpty);
      expect(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('BUILT:code'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a builder can keep the painted chip', (tester) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeBuilder: (context, code, style, codeStyle) => CodeTextSpan(
          text: code.toUpperCase(),
          codeStyle: codeStyle.copyWith(borderWidth: 0),
          style: style,
        ),
      );
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      expect(code.text, 'CODE');
      // Outline dropped by the builder, so one fill RRect and no stroke.
      expect(paragraphOf(tester), paintsExactlyCountTimes(#drawRRect, 1));
    });

    testWidgets('baselineWidgetSpan aligns a widget on the text baseline', (
      tester,
    ) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeBuilder: (context, code, style, codeStyle) =>
            baselineWidgetSpan(Text('W:$code', style: style)),
      );
      final span = allSpans(tester).whereType<WidgetSpan>().single;
      expect(span.alignment, PlaceholderAlignment.baseline);
      expect(span.baseline, TextBaseline.alphabetic);
      expect(find.text('W:code'), findsOneWidget);
    });
  });

  group('chip painting', () {
    testWidgets('paints a fill and an outline on one line', (tester) async {
      await pump(tester, 'run `code` now');
      // One fragment: one fill RRect + one stroke RRect.
      expect(paragraphOf(tester), paintsExactlyCountTimes(#drawRRect, 2));
    });

    testWidgets('paints one chip per line when the code wraps', (tester) async {
      await pump(
        tester,
        'x `aaaaaaaaaa bbbbbbbbbb cccccccccc dddddddddd eeeeeeeeee` y',
        width: 160,
        inlineCodeStyle: const InlineCodeStyle(borderWidth: 0),
      );
      final paragraph = paragraphOf(tester);
      // The code run breaks over five lines at this width.
      expect(paragraph.size.height, greaterThan(100));
      // Border disabled, so each line fragment contributes exactly one RRect.
      expect(paragraph, paintsExactlyCountTimes(#drawRRect, 5));
    });

    testWidgets('paints a single chip when the same code fits one line', (
      tester,
    ) async {
      await pump(
        tester,
        'x `aaaaaaaaaa bbbbbbbbbb cccccccccc dddddddddd eeeeeeeeee` y',
        width: 2000,
        inlineCodeStyle: const InlineCodeStyle(borderWidth: 0),
      );
      expect(paragraphOf(tester), paintsExactlyCountTimes(#drawRRect, 1));
    });

    testWidgets('draws nothing extra when there is no inline code', (
      tester,
    ) async {
      await pump(tester, 'just ordinary text');
      expect(find.byWidgetPredicate((w) => w is BidiRichText), findsNothing);
    });

    testWidgets('an outline can be switched off', (tester) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeStyle: const InlineCodeStyle(borderWidth: 0),
      );
      expect(paragraphOf(tester), paintsExactlyCountTimes(#drawRRect, 1));
    });

    testWidgets('a fill can be switched off', (tester) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeStyle: const InlineCodeStyle(
          backgroundColor: Colors.transparent,
        ),
      );
      expect(paragraphOf(tester), paintsExactlyCountTimes(#drawRRect, 1));
    });
  });

  group('customisation', () {
    testWidgets('widget-level style overrides the theme', (tester) async {
      await pump(
        tester,
        'run `code` now',
        inlineCodeStyle: const InlineCodeStyle(
          fontFamily: 'GeistMono',
          color: Color(0xFFE01E5A),
          fontSizeFactor: 1.0,
        ),
      );
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      // A caller-supplied family is not looked up inside this package.
      expect(code.style?.fontFamily, 'GeistMono');
      expect(code.style?.color, const Color(0xFFE01E5A));
    });

    testWidgets('theme-level style applies without a widget parameter', (
      tester,
    ) async {
      await pump(
        tester,
        'run `code` now',
        theme: GptMarkdownThemeData(
          brightness: Brightness.light,
          inlineCode: const InlineCodeStyle(color: Color(0xFF00AA00)),
        ),
      );
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      expect(code.style?.color, const Color(0xFF00AA00));
      // Unset fields still come from the colour scheme.
      expect(code.style?.fontFamily, 'packages/gpt_markdown/JetBrainsMono');
    });

    testWidgets('a legacy highlightColor becomes the chip fill', (
      tester,
    ) async {
      const legacy = Color(0x33FF0000);
      await pump(
        tester,
        'run `code` now',
        theme: GptMarkdownThemeData(
          brightness: Brightness.light,
          highlightColor: legacy,
        ),
      );
      expect(paragraphOf(tester), paints..rrect(color: legacy));
    });

    testWidgets('font size scales with the surrounding text', (tester) async {
      await pump(
        tester,
        '# heading with `code`',
        inlineCodeStyle: const InlineCodeStyle(fontSizeFactor: 0.5),
      );
      final code = allSpans(tester).whereType<CodeTextSpan>().single;
      final headingSize = GptMarkdownThemeData(
        brightness: Brightness.light,
      ).h1?.fontSize;
      expect(code.style?.fontSize, closeTo(headingSize! * 0.5, 0.01));
    });

    test('InlineCodeStyle.margin supports merge, copyWith, lerp, resolve, and equality', () {
      const a = InlineCodeStyle(margin: EdgeInsets.symmetric(horizontal: 2));
      const b = InlineCodeStyle(margin: EdgeInsets.symmetric(horizontal: 6));
      const other = InlineCodeStyle(borderWidth: 2);

      expect(a.merge(other).margin, const EdgeInsets.symmetric(horizontal: 2));
      expect(other.merge(a).margin, const EdgeInsets.symmetric(horizontal: 2));
      expect(a.copyWith(margin: b.margin), b);
      expect(
        InlineCodeStyle.lerp(a, b, 0.5)?.margin,
        const EdgeInsets.symmetric(horizontal: 4),
      );
      expect(
        const InlineCodeStyle().resolve(const ColorScheme.light()).margin,
        EdgeInsets.zero,
      );
      expect(a == b, isFalse);
      expect(a == const InlineCodeStyle(margin: EdgeInsets.symmetric(horizontal: 2)), isTrue);
      expect(
        a.hashCode,
        const InlineCodeStyle(margin: EdgeInsets.symmetric(horizontal: 2)).hashCode,
      );
    });
  });

  group('horizontal spacing', () {
    testWidgets('horizontal padding pushes adjacent glyphs apart without overlap', (
      tester,
    ) async {
      await pump(
        tester,
        'A`code`B',
        inlineCodeStyle: const InlineCodeStyle(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          borderWidth: 0,
        ),
      );

      final paragraph = paragraphOf(tester);
      final run = paragraph.inlineCodeRuns.single;
      final plainLength = paragraph.text.toPlainText().length;

      final leftChar = paragraph
          .getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1))
          .single;
      final codeBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.start, extentOffset: run.end),
          )
          .single;
      final rightChar = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: plainLength - 1, extentOffset: plainLength),
          )
          .single;

      expect(codeBox.left - leftChar.right, closeTo(6.0, 0.5));
      expect(rightChar.left - codeBox.right, closeTo(6.0, 0.5));

      // Painted chip edge sits flush with the neighbor glyph boxes, never overlapping.
      expect(codeBox.left - 6.0, greaterThanOrEqualTo(leftChar.right - 0.5));
      expect(codeBox.right + 6.0, lessThanOrEqualTo(rightChar.left + 0.5));
    });

    testWidgets('horizontal margin adds outer breathing room beyond padding', (
      tester,
    ) async {
      await pump(
        tester,
        'A`code`B',
        inlineCodeStyle: const InlineCodeStyle(
          padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          margin: EdgeInsets.symmetric(horizontal: 3),
          borderWidth: 0,
        ),
      );

      final paragraph = paragraphOf(tester);
      final run = paragraph.inlineCodeRuns.single;
      final plainLength = paragraph.text.toPlainText().length;

      final leftChar = paragraph
          .getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1))
          .single;
      final codeBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.start, extentOffset: run.end),
          )
          .single;
      final rightChar = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: plainLength - 1, extentOffset: plainLength),
          )
          .single;

      expect(codeBox.left - leftChar.right, closeTo(8.0, 0.5));
      expect(rightChar.left - codeBox.right, closeTo(8.0, 0.5));

      // Painted chip extends by padding (5), leaving 3px margin to neighbors.
      expect(codeBox.left - 5.0 - leftChar.right, closeTo(3.0, 0.5));
      expect(rightChar.left - (codeBox.right + 5.0), closeTo(3.0, 0.5));
    });

    testWidgets('horizontal spacers do not alter single-line paragraph height', (
      tester,
    ) async {
      await pump(tester, 'before `code` after');
      final baseHeight = paragraphOf(tester).size.height;

      await pump(
        tester,
        'before `code` after',
        inlineCodeStyle: const InlineCodeStyle(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          margin: EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        ),
      );
      expect(paragraphOf(tester).size.height, closeTo(baseHeight, 0.01));
    });

    testWidgets('wrapped inline code with horizontal spacing wraps cleanly inside bounds', (
      tester,
    ) async {
      await pump(
        tester,
        'x `aaaaaaaaaa bbbbbbbbbb cccccccccc dddddddddd eeeeeeeeee` y',
        width: 180,
        inlineCodeStyle: const InlineCodeStyle(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          margin: EdgeInsets.symmetric(horizontal: 2),
          borderWidth: 0,
        ),
      );

      final paragraph = paragraphOf(tester);
      expect(paragraph.size.height, greaterThan(80));
      final run = paragraph.inlineCodeRuns.single;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: run.start, extentOffset: run.end),
      );
      expect(boxes.length, greaterThanOrEqualTo(3));

      final rrects = recordedRRects(paragraph);
      expect(rrects, hasLength(boxes.length));
      for (var i = 0; i < rrects.length; i++) {
        expect(rrects[i].left, greaterThanOrEqualTo(0.0));
        expect(
          rrects[i].right,
          lessThanOrEqualTo(
            (boxes[i].right > paragraph.size.width
                    ? boxes[i].right
                    : paragraph.size.width) +
                0.01,
          ),
        );
      }
    });

    testWidgets('chip horizontal padding never bleeds into negative x at paragraph edge', (
      tester,
    ) async {
      await pump(
        tester,
        '`code`',
        inlineCodeBuilder: (context, code, style, codeStyle) => CodeTextSpan(
          text: code,
          codeStyle: codeStyle.copyWith(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            borderWidth: 0,
          ),
          style: style,
        ),
      );

      final paragraph = paragraphOf(tester);
      final run = paragraph.inlineCodeRuns.single;
      final codeBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.start, extentOffset: run.end),
          )
          .single;
      final rrects = recordedRRects(paragraph);
      expect(rrects, hasLength(1));
      expect(rrects.single.left, greaterThanOrEqualTo(0.0));
      // The +8px right padding is clamped back to the paragraph/glyph edge.
      expect(rrects.single.right, lessThan(codeBox.right + 1.0));
    });

    testWidgets('horizontal spacing remains non-overlapping under text scaling', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: [GptMarkdownThemeData(brightness: Brightness.light)],
          ),
          home: Scaffold(
            body: Center(
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
                child: const SizedBox(
                  width: 600,
                  child: GptMarkdown(
                    'A`code`B',
                    inlineCodeStyle: InlineCodeStyle(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      margin: EdgeInsets.symmetric(horizontal: 3),
                      borderWidth: 0,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paragraph = paragraphOf(tester);
      final plainLength = paragraph.text.toPlainText().length;
      final leftChar = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .single;
      final rightChar = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: plainLength - 1,
              extentOffset: plainLength,
            ),
          )
          .single;
      final chip = recordedRRects(paragraph).single;

      expect(chip.left, greaterThanOrEqualTo(leftChar.right + 2.5));
      expect(chip.right, lessThanOrEqualTo(rightChar.left - 2.5));
    });

    testWidgets('asymmetric spacing respects RTL text direction', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: [GptMarkdownThemeData(brightness: Brightness.light)],
          ),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: GptMarkdown(
                  'مرحبا`code`عالم',
                  textDirection: TextDirection.rtl,
                  inlineCodeStyle: InlineCodeStyle(
                    padding: EdgeInsets.only(left: 10, right: 2, top: 1, bottom: 1),
                    margin: EdgeInsets.only(left: 4, right: 1),
                    borderWidth: 0,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paragraph = paragraphOf(tester);
      final run = paragraph.inlineCodeRuns.single;
      final plainLength = paragraph.text.toPlainText().length;
      // In RTL, logical prefix 'مرحبا' sits visually to the RIGHT of `code`,
      // and logical suffix 'عالم' sits visually to the LEFT of `code`.
      final prefixBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: run.start - 1),
          )
          .first;
      final codeBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.start, extentOffset: run.end),
          )
          .single;
      final suffixBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.end + 1, extentOffset: plainLength),
          )
          .first;

      // Visual left gap (between suffix on left and code): left padding (10) + left margin (4) = 14.
      expect(codeBox.left - suffixBox.right, closeTo(14.0, 1.0));
      // Visual right gap (between code and prefix on right): right padding (2) + right margin (1) = 3.
      expect(prefixBox.left - codeBox.right, closeTo(3.0, 1.0));
    });

    testWidgets('link containing spaced inline code remains tappable', (
      tester,
    ) async {
      String? tappedUrl;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: [GptMarkdownThemeData(brightness: Brightness.light)],
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: GptMarkdown(
                  'see [`code`](https://example.com) here',
                  inlineCodeStyle: const InlineCodeStyle(
                    padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    margin: EdgeInsets.symmetric(horizontal: 2),
                  ),
                  onLinkTap: (url, _) => tappedUrl = url,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paragraph = paragraphOf(tester);
      final run = paragraph.inlineCodeRuns.single;
      final codeBox = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: run.start, extentOffset: run.end),
          )
          .single;
      final globalCenter = paragraph.localToGlobal(codeBox.toRect().center);
      await tester.tapAt(globalCenter);
      await tester.pumpAndSettle();

      expect(tappedUrl, 'https://example.com');
    });

    testWidgets('SelectionArea copies text cleanly without placeholder characters', (
      tester,
    ) async {
      String? selectedText;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: [GptMarkdownThemeData(brightness: Brightness.light)],
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: SelectionArea(
                  onSelectionChanged: (content) =>
                      selectedText = content?.plainText,
                  child: const GptMarkdown(
                    'before`code`after',
                    inlineCodeStyle: InlineCodeStyle(
                      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      margin: EdgeInsets.symmetric(horizontal: 2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final region = tester.state<SelectableRegionState>(
        find.byType(SelectableRegion),
      );
      region.selectAll();
      await tester.pumpAndSettle();

      expect(selectedText, 'beforecodeafter');
    });

    testWidgets('streaming reveal keeps inline code chip with horizontal spacing', (
      tester,
    ) async {
      final spans = <InlineSpan>[
        const TextSpan(text: 'run '),
        TextSpan(
          children: <InlineSpan>[
            const WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: SizedBox(width: 7, height: 0),
            ),
            CodeTextSpan(
              text: 'flutter test',
              codeStyle: const InlineCodeStyle(
                padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                margin: EdgeInsets.symmetric(horizontal: 2),
              ).resolve(const ColorScheme.light()),
            ),
            const WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: SizedBox(width: 7, height: 0),
            ),
          ],
        ),
        const TextSpan(text: ' now'),
      ];

      // Mid-reveal inside the code text: leading spacer + partial CodeTextSpan.
      final mid = applyReveal(
        spans: spans,
        revealed: 10,
        effect: GptMarkdownAnimation.fade,
        progressFor: (_) => 0.5,
        defaultColor: Colors.black,
      );
      final runs = collectInlineCodeRuns(TextSpan(children: mid));
      expect(runs, hasLength(1));
      expect(runs.single.start, 5); // 4 ('run ') + 1 (leading WidgetSpan)
      expect(runs.single.end, 10);
    });
  });
}
