import 'dart:async';

import 'package:fl_clash/common/link_check.dart';

/// The app tells the site how switching the VPN on went (02-12): «on» when the person pressed
/// «Connect», then the verdict of the link check. Without it a key in the app and zero traffic
/// looked the same whether nobody pressed the button or the provider cut every server (u538,
/// 28-11: forty minutes of tries, not a byte, and no way to tell why). The site keeps only a
/// string from a closed pattern (omnivpn steps.VPN_RE): `on` or
/// `ok|switched|failed[:<cc>][:via][:awg]`.
const linkReportOn = 'on';

/// `ok:de`, `ok:de:via`, `switched:nl`, `failed:gb`, `ok:de:awg`; '' while nothing is decided.
String linkReportState(LinkVerdict verdict, String? leaf) {
  final status = switch (verdict.status) {
    LinkStatus.ok => 'ok',
    LinkStatus.switched => 'switched',
    LinkStatus.failed => 'failed',
    LinkStatus.idle || LinkStatus.checking => null,
  };
  if (status == null) return '';
  final cc = linkLeafCountry(leaf);
  return [
    status,
    if (cc != null) cc,
    if (verdict.via) 'via',
    if (leaf != null && leaf.contains('AmneziaWG')) 'awg',
  ].join(':');
}

final _countryWord = RegExp(r'(?:^|\s)([A-Z]{2})(?=\s|$)');

/// The server's country from its name in our subscription: `Mgla DE Reality`,
/// `Mgla DE AmneziaWG`, `Mgla DE Reality via RU` -> `de` (the bridge mark is not a country).
String? linkLeafCountry(String? leaf) {
  if (leaf == null) return null;
  final name = isBridgeProxy(leaf)
      ? leaf.substring(0, leaf.length - bridgeProxyMark.length)
      : leaf;
  return _countryWord.firstMatch(name)?.group(1)?.toLowerCase();
}

/// Delivers the states one at a time. A state that did not get through waits and goes with the
/// next [flush]: a check that failed usually could not reach the site either, and the way out is
/// to send it once the VPN is off and the network is direct again. A newer state replaces the one
/// waiting. The same verdict is not sent twice in a row; «on» is, once per press.
class LinkReporter {
  final Future<bool> Function(String key, String state) send;

  LinkReporter({required this.send});

  String? _pendingKey;
  String? _pending;
  String? _sentKey;
  String? _sent;
  Future<void>? _busy;

  String? get pending => _pending;

  Future<void> offer(String key, String state) {
    if (key.isEmpty || state.isEmpty) return Future.value();
    if (state != linkReportOn && key == _sentKey && state == _sent) {
      return Future.value();
    }
    _pendingKey = key;
    _pending = state;
    return flush();
  }

  Future<void> flush() {
    final running = _busy;
    if (running != null) return running;
    if (_pending == null) return Future.value();
    final done = _deliver();
    _busy = done;
    return done.whenComplete(() => _busy = null);
  }

  Future<void> _deliver() async {
    while (_pending != null) {
      final key = _pendingKey!;
      final state = _pending!;
      var ok = false;
      try {
        ok = await send(key, state);
      } catch (_) {
        ok = false;
      }
      if (!ok) return;
      _sentKey = key;
      _sent = state;
      if (_pendingKey == key && _pending == state) {
        _pendingKey = null;
        _pending = null;
      }
    }
  }
}
