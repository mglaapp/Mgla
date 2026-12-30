import 'dart:async';

import 'package:fl_clash/common/link_check.dart';
import 'package:fl_clash/common/link_report.dart';
import 'package:flutter_test/flutter_test.dart';

/// The site keeps only what matches omnivpn steps.VPN_RE; the same pattern here, so a state the
/// app makes up and the site throws away fails this test, not a person's statistics.
final _siteRe = RegExp(
  r'^(?:on|(?:ok|switched|failed)(?::[a-z]{2})?(?::via)?(?::awg)?)$',
);

/// A send that always gets through and writes down what went.
Future<bool> Function(String, String) _into(
  List<String> sent, {
  bool key = false,
}) => (k, s) async {
  sent.add(key ? '$k $s' : s);
  return true;
};

void main() {
  group('state', () {
    test('verdicts become the strings the site accepts', () {
      final cases = {
        linkReportState(const LinkVerdict(LinkStatus.ok), 'Mgla DE Reality'):
            'ok:de',
        linkReportState(
          const LinkVerdict(LinkStatus.ok, via: true),
          'Mgla DE Reality via RU',
        ): 'ok:de:via',
        linkReportState(
          const LinkVerdict(LinkStatus.switched, via: true),
          'Mgla LV Reality via RU3',
        ): 'switched:lv:via',
        linkReportState(
          const LinkVerdict(LinkStatus.switched),
          'Mgla NL XHTTP 2',
        ): 'switched:nl',
        linkReportState(
          const LinkVerdict(LinkStatus.failed),
          'Mgla GB Reality',
        ): 'failed:gb',
        linkReportState(const LinkVerdict(LinkStatus.ok), 'Mgla LV AmneziaWG'):
            'ok:lv:awg',
        linkReportState(const LinkVerdict(LinkStatus.failed), null): 'failed',
        linkReportState(const LinkVerdict(LinkStatus.ok), 'Auto'): 'ok',
      };
      cases.forEach((got, want) => expect(got, want));
      for (final s in [...cases.keys, linkReportOn]) {
        expect(_siteRe.hasMatch(s), isTrue, reason: s);
      }
    });

    test('nothing to tell while idle or checking', () {
      expect(
        linkReportState(const LinkVerdict(LinkStatus.idle), 'Mgla DE Reality'),
        '',
      );
      expect(
        linkReportState(
          const LinkVerdict(LinkStatus.checking),
          'Mgla DE Reality',
        ),
        '',
      );
    });

    test('the bridge mark is not a country', () {
      expect(linkLeafCountry('Mgla DE Reality via RU'), 'de');
      expect(linkLeafCountry('Mgla SE XHTTP via RU2'), 'se');
      expect(linkLeafCountry('Mgla Reality via RU'), isNull);
      expect(linkLeafCountry('Mgla Reality via RU3'), isNull);
      expect(linkLeafCountry('Mgla de Reality'), isNull);
      expect(linkLeafCountry('DIRECT'), isNull);
    });
  });

  group('reporter', () {
    test('delivers once; the same verdict again is not sent', () async {
      final sent = <String>[];
      final r = LinkReporter(send: _into(sent, key: true));
      await r.offer('K', 'ok:de');
      await r.offer('K', 'ok:de');
      await r.offer('K', 'failed:de');
      expect(sent, ['K ok:de', 'K failed:de']);
      expect(r.pending, isNull);
    });

    test('«on» goes every press', () async {
      final sent = <String>[];
      final r = LinkReporter(send: _into(sent));
      await r.offer('K', linkReportOn);
      await r.offer('K', linkReportOn);
      expect(sent, ['on', 'on']);
    });

    test('a state that did not get through waits for the next flush', () async {
      var up = false;
      final sent = <String>[];
      final r = LinkReporter(
        send: (k, s) async {
          if (!up) return false;
          sent.add(s);
          return true;
        },
      );
      await r.offer('K', 'failed:de');
      expect(sent, isEmpty);
      expect(r.pending, 'failed:de');
      await r.flush();
      expect(sent, isEmpty, reason: 'still no network');
      up = true;
      await r.flush();
      expect(sent, ['failed:de']);
      expect(r.pending, isNull);
    });

    test('control: without a flush the waiting state never goes', () async {
      var up = false;
      final sent = <String>[];
      final r = LinkReporter(
        send: (k, s) async {
          if (!up) return false;
          sent.add(s);
          return true;
        },
      );
      await r.offer('K', 'failed:de');
      up = true;
      expect(sent, isEmpty);
      expect(r.pending, 'failed:de');
    });

    test('a newer state replaces the one waiting', () async {
      var up = false;
      final sent = <String>[];
      final r = LinkReporter(
        send: (k, s) async {
          if (!up) return false;
          sent.add(s);
          return true;
        },
      );
      await r.offer('K', 'failed:de');
      await r.offer('K', 'ok:nl:via');
      up = true;
      await r.flush();
      expect(sent, ['ok:nl:via']);
    });

    test('a throwing send counts as not delivered', () async {
      final r = LinkReporter(
        send: (k, s) async => throw StateError('no network'),
      );
      await r.offer('K', 'ok:de');
      expect(r.pending, 'ok:de');
    });

    test(
      'a state offered while one is on the way goes right after it',
      () async {
        final gate = Completer<void>();
        final sent = <String>[];
        final r = LinkReporter(
          send: (k, s) async {
            if (sent.isEmpty) await gate.future;
            sent.add(s);
            return true;
          },
        );
        final first = r.offer('K', linkReportOn);
        final second = r.offer('K', 'ok:de');
        gate.complete();
        await Future.wait([first, second]);
        expect(sent, ['on', 'ok:de']);
        expect(r.pending, isNull);
      },
    );

    test(
      'another key is another person: the same verdict goes again',
      () async {
        final sent = <String>[];
        final r = LinkReporter(send: _into(sent, key: true));
        await r.offer('A', 'ok:de');
        await r.offer('B', 'ok:de');
        expect(sent, ['A ok:de', 'B ok:de']);
      },
    );

    test('empty key or state is not sent', () async {
      final sent = <String>[];
      final r = LinkReporter(send: _into(sent));
      await r.offer('', 'ok:de');
      await r.offer('K', '');
      expect(sent, isEmpty);
    });
  });
}
