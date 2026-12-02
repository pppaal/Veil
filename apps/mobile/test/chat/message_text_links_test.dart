import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/safety/links.dart';
import 'package:veil_mobile/src/core/safety/signals.dart';
import 'package:veil_mobile/src/core/safety/text_normalizer.dart';
import 'package:veil_mobile/src/features/chat/presentation/message_text.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';

// A message's links are found only in the part the scam checker reads, the
// checker reads every one of them, and finding them stays fast on a text
// built to be slow.

Widget _app(String text) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: MessageText(text: text, style: const TextStyle(), linkColor: Colors.blue, onLinkTap: (_) {}),
        ),
      ),
    );

List<TextSpan> _linkSpans(WidgetTester tester) {
  final rich = tester.widget<RichText>(find.byType(RichText).first);
  final spans = <TextSpan>[];
  rich.text.visitChildren((span) {
    if (span is TextSpan && span.recognizer != null) spans.add(span);
    return true;
  });
  return spans;
}

void main() {
  testWidgets('a link after the part the checker reads is plain text', (tester) async {
    final filler = 'a ' * (maxCheckedLength ~/ 2);
    await tester.pumpWidget(_app('https://naver.com/a $filler https://evil.xyz/pay'));
    final spans = _linkSpans(tester);
    expect(spans.map((s) => s.text), ['https://naver.com/a']);

    // A link the cut runs through is not tappable either.
    final cutText = '${'a' * (maxCheckedLength - 12)} https://evil.xyz/pay';
    await tester.pumpWidget(_app(cutText));
    expect(_linkSpans(tester), isEmpty);
  });

  testWidgets('padding that shows nothing does not push a link out of the part the checker reads', (tester) async {
    await tester.pumpWidget(_app('${'\u200b' * 5000}https://evil.xyz/pay'));
    expect(_linkSpans(tester).map((s) => s.text), ['https://evil.xyz/pay']);
    await tester.pumpWidget(_app('${'\u3164' * 2000}${' ' * 3000}https://evil.xyz/pay'));
    expect(_linkSpans(tester).map((s) => s.text), ['https://evil.xyz/pay']);

    // The cut is counted on what shows: 4000 units of text after the padding
    // still leave a later link plain, and so does a cut through a link.
    await tester.pumpWidget(_app('${'\u200b' * 3000}${'a ' * (maxCheckedLength ~/ 2)}https://evil.xyz/pay'));
    expect(_linkSpans(tester), isEmpty);
    await tester.pumpWidget(_app('${'\u200b' * 3000}${'a' * (maxCheckedLength - 12)} https://evil.xyz/pay'));
    expect(_linkSpans(tester), isEmpty);
  });

  // A character that shows nothing (a control character, a zero-width
  // space) ends a word in the message as drawn, while the checker once read
  // links only from the text with it taken out: the link drawn here opened
  // with no risk line. The last five draw a link with the host and path of
  // one the checker read without it, but another port, a login, an escaped
  // host or a port too long to be one: once it was taken as read already.
  testWidgets('every link drawn is a link the checker reads', (tester) async {
    const texts = [
      'Visit\u0001https://bit.ly/3abcde',
      'Visit\u200bhttps://bit.ly/3abcde',
      'x\u200bbit.ly/3abcde',
      'Login now\u0001https://203.0.113.5/kb',
      'Your parcel is held, pay the fee:Step2\u0001https://bit.ly/3abcde',
      'Your parcel app: https://parcel-track.top/app.apk\u0001now',
      'Hi\u0001https://kakaobank-login.xyz',
      'USPS: pay the fee at https://www.usps.com/\u0001parcel-fee.xyz',
      'See https://example.com or x\u0001https://example.com:8080',
      'Hi https://example.com and x\u0001https://user@example.com',
      'Visit https://example.com:44\u00013',
      'See https://example.com or x\u0001https://ex%61mple.com',
      'See https://example.com or x\u0001https://example.com:99999999999999999999',
    ];
    for (final text in texts) {
      final drawn = <FoundLink>[];
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessageText(text: text, style: const TextStyle(), linkColor: Colors.blue, onLinkTap: drawn.add),
      ));
      for (final span in _linkSpans(tester)) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      expect(drawn, isNotEmpty, reason: text);
      final signals = detectSignals(text);
      for (final link in drawn) {
        final why = '$link in "$text": $signals';
        expect(signals.has(Signal.link), isTrue, reason: why);
        if (isShortLink(link)) expect(signals.has(Signal.shortener), isTrue, reason: why);
        if (hasRiskyHost(link)) expect(signals.has(Signal.riskyHost), isTrue, reason: why);
        if (isLookalikeHost(link.host)) expect(signals.has(Signal.lookalikeDomain), isTrue, reason: why);
        if (isAppFileLink(link)) expect(signals.has(Signal.apk), isTrue, reason: why);
        if (!isOfficialLink(link)) expect(signals.has(Signal.officialDomain), isFalse, reason: why);
      }
    }
  });

  testWidgets('a long text of addresses that name no host builds quickly', (tester) async {
    final watch = Stopwatch()..start();
    await tester.pumpWidget(_app('https:///' * 11000));
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)), reason: '${watch.elapsedMilliseconds} ms');
    expect(_linkSpans(tester), isEmpty);
  });
}
