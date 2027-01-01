import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/link_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_profiles.dart';

class _Core extends Mock implements CoreHandlerInterface {}

Proxy _p(String name) => Proxy(name: name, type: 'Vless');

Group _g(
  String name,
  GroupType type,
  List<String> all, {
  String? now,
  bool? hidden,
}) => Group(
  name: name,
  type: type,
  all: [for (final n in all) _p(n)],
  now: now,
  hidden: hidden,
);

/// The groups the core lists for the live subscription since 17-11.
List<Group> _bridged({
  String autoNow = 'Auto direct',
  String deNow = 'DE Reality',
}) => [
  _g('Mgla', GroupType.Selector, ['Auto', 'Mgla DE'], now: 'Mgla DE'),
  _g('Auto', GroupType.Fallback, [
    'Auto direct',
    'DE Reality via RU',
  ], now: autoNow),
  _g(
    'Auto direct',
    GroupType.URLTest,
    ['DE Reality'],
    now: 'DE Reality',
    hidden: true,
  ),
  _g('Mgla DE', GroupType.Fallback, [
    'DE Reality',
    'DE Reality via RU',
  ], now: deNow),
];

void main() {
  test('the check sees url-test and fallback groups, hidden ones too', () {
    final groups = linkGroups(_bridged());
    expect(groups.keys, unorderedEquals(['Auto', 'Auto direct', 'Mgla DE']));
    expect(groups['Auto']!.pick, LinkPick.fallback);
    expect(groups['Auto']!.members, ['Auto direct', 'DE Reality via RU']);
    expect(groups['Auto direct']!.pick, LinkPick.urlTest);
    expect(groups['Mgla DE']!.members, ['DE Reality', 'DE Reality via RU']);
  });

  test('the main selector is the select group that offers Auto', () {
    expect(linkMainGroup(_bridged())?.name, 'Mgla');
    expect(
      linkMainGroup([
        _g('Other', GroupType.Selector, ['X']),
      ]),
      isNull,
    );
  });

  test('two numbered bridges behind hidden groups are «via Russia» too', () {
    // The subscription since 16-12: the bridges sit in hidden url-test groups.
    final groups = [
      _g('Mgla', GroupType.Selector, ['Auto', 'Mgla DE'], now: 'Auto'),
      _g('Auto', GroupType.Fallback, [
        'Auto direct',
        'Auto bridges',
      ], now: 'Auto bridges'),
      _g(
        'Auto bridges',
        GroupType.URLTest,
        ['Mgla DE Reality via RU2', 'Mgla DE Reality via RU3'],
        now: 'Mgla DE Reality via RU3',
        hidden: true,
      ),
      _g('Mgla DE', GroupType.Fallback, [
        'Mgla DE Reality',
        'Mgla DE via bridges',
      ], now: 'Mgla DE Reality'),
    ];
    expect(linkGoesViaBridge(groups, 'Mgla', const {'Mgla': 'Auto'}), isTrue);
    expect(
      linkGoesViaBridge(groups, 'Mgla', const {'Mgla': 'Mgla DE'}),
      isFalse,
    );
  });

  test('«via Russia» is read from where the picks really end', () {
    const chose = {'Mgla': 'Mgla DE'};
    expect(linkGoesViaBridge(_bridged(), 'Mgla', chose), isFalse);
    expect(
      linkGoesViaBridge(_bridged(deNow: 'DE Reality via RU'), 'Mgla', chose),
      isTrue,
    );
    const auto = {'Mgla': 'Auto'};
    expect(linkGoesViaBridge(_bridged(), 'Mgla', auto), isFalse);
    expect(
      linkGoesViaBridge(_bridged(autoNow: 'DE Reality via RU'), 'Mgla', auto),
      isTrue,
    );
  });

  group('a server that left the subscription', () {
    test('is found in url-test and fallback groups only', () {
      expect(
        staleLinkPicks(_bridged(), const {
          'Mgla': 'Mgla PL',
          'Auto': 'DE Reality via RU',
          'Auto direct': '',
          'Mgla DE': 'DE Reality via RU1',
          'Someone else': 'X',
        }),
        ['Mgla DE'],
      );
      expect(staleLinkPicks(_bridged(), const {}), isEmpty);
    });

    test('a group that lists nothing yet keeps its pick', () {
      expect(
        staleLinkPicks(
          [_g('Auto', GroupType.Fallback, const [])],
          const {'Auto': 'DE Reality'},
        ),
        isEmpty,
      );
    });

    group('the check lets the group choose by itself again', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      late _Core core;

      setUpAll(() async {
        registerFallbackValue(
          const ChangeProxyParams(groupName: 'G', proxyName: 'P'),
        );
        await AppLocalizations.load(const Locale('en'));
      });

      Future<ProviderContainer> checked(Map<String, String> picks) async {
        core = _Core();
        when(() => core.changeProxy(any())).thenAnswer((_) async => '');
        when(core.closeConnections).thenAnswer((_) async => true);
        when(core.resetConnections).thenAnswer((_) async => true);
        when(
          () => core.asyncTestDelay(any(), any()),
        ).thenAnswer((i) async => const Delay(name: 'x', url: 'y', value: 70));
        when(core.getProxies).thenThrow(StateError('not asked here'));
        final container = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
            profilesProvider.overrideWith(
              () => TestProfiles([
                Profile(
                  id: 1,
                  autoUpdateDuration: Duration.zero,
                  url:
                      '$subscriptionSite${subscriptionPath}9ac0394dfc2f68b5846e7ac4',
                  selectedMap: picks,
                ),
              ]),
            ),
            currentProfileIdProvider.overrideWithBuild((_, _) => 1),
            isStartProvider.overrideWithValue(true),
          ],
        );
        addTearDown(container.dispose);
        container.read(groupsProvider.notifier).value = _bridged();
        await container.read(linkCheckProvider.notifier).check();
        return container;
      }

      Iterable<ChangeProxyParams> changes() => verify(
        () => core.changeProxy(captureAny()),
      ).captured.cast<ChangeProxyParams>();

      test(
        'a vanished pick is cleared in the core and in the profile',
        () async {
          final container = await checked(const {
            'Mgla': 'Mgla DE',
            'Mgla DE': 'DE Reality via RU1',
          });
          expect(changes(), [
            const ChangeProxyParams(groupName: 'Mgla DE', proxyName: ''),
          ]);
          expect(container.read(currentProfileProvider)!.selectedMap, {
            'Mgla': 'Mgla DE',
            'Mgla DE': '',
          });
        },
      );

      test('a pick the subscription still has is left alone', () async {
        final container = await checked(const {
          'Mgla': 'Mgla DE',
          'Mgla DE': 'DE Reality via RU',
        });
        verifyNever(() => core.changeProxy(any()));
        expect(
          container.read(currentProfileProvider)!.selectedMap['Mgla DE'],
          'DE Reality via RU',
        );
      });
    });
  });
}
