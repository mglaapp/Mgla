import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/access_key.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _key = '9ac0394dfc2f68b5846e7ac4';
const _other = '1bc0394dfc2f68b5846e7ac4';
const _login = 'https://mgla.app/login/TOKEN';

String _url(String key) => '$subscriptionSite$subscriptionPath$key';

Profile _profile(String key) => Profile.normal(label: 'p', url: _url(key));

AccountStatus _status({
  String key = _key,
  bool active = true,
  String expires = '2027-02-01',
  Map<String, Object>? trial,
}) => AccountStatus.fromJson({
  'key': key,
  'active': active,
  if (active) 'expires_at': expires,
  if (active) 'days_left': 33,
  'trial_offer': ?trial,
})!;

class _Actions extends ProfilesAction {
  final List<bool> answers;
  final added = <String>[];
  final updated = <String>[];

  _Actions([this.answers = const []]);

  @override
  Future<bool> addAccountProfile(String url) async {
    final ok = answers[added.length];
    added.add(url);
    if (ok) {
      ref
          .read(profilesProvider.notifier)
          .put(Profile.normal(label: 'p', url: url));
    }
    return ok;
  }

  @override
  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
  }) async => updated.add(profile.url);
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget child, {
  List<Profile> profiles = const [],
  ProfilesAction? actions,
}) async {
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(() => TestProfiles(profiles)),
      profilesActionProvider.overrideWith(() => actions ?? _Actions()),
    ],
  );
  addTearDown(container.dispose);
  container.read(viewSizeProvider.notifier).value = tester.view.physicalSize;
  globalState.container = container;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(locale: const Locale('ru'), child: child),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

AppLocalizations _l(WidgetTester tester) =>
    tester.element(find.byType(Scaffold).first).appLocalizations;

final _pending = find.byKey(const ValueKey('account-pending'));
final _lost = find.byKey(const ValueKey('profile-lost'));

class _Down implements HttpClientAdapter {
  var asked = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    asked++;
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionTimeout,
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Как карточка на главной: пропадает вместе со своей кнопкой, едва появился профиль.
class _Start extends ConsumerWidget {
  final Future<Result<NewAccount>> Function() create;

  const _Start(this.create);

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: ref.watch(profilesProvider).isEmpty
        ? _StartButton(create)
        : const Text('home'),
  );
}

class _StartButton extends ConsumerWidget {
  final Future<Result<NewAccount>> Function() create;

  const _StartButton(this.create);

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    onPressed: () => createAccountFlow(context, ref, create: create),
    child: const Text('start'),
  );
}

void main() {
  group('экран подписки при живом ключе', () {
    testWidgets('связь пропала: повтор вместо «Создать аккаунт»', (
      tester,
    ) async {
      final answers = [
        Result<AccountStatus>.error('network'),
        Result.success(_status()),
      ];
      await _pump(
        tester,
        SubscriptionView(fetchStatus: (_) async => answers.removeAt(0)),
        profiles: [_profile(_key)],
      );
      await tester.pumpAndSettle();
      final l = _l(tester);
      expect(_pending, findsOneWidget);
      expect(find.text(l.errNetwork), findsOneWidget);
      expect(find.text(l.createAccount), findsNothing);
      expect(find.byType(AccessKeyButton), findsNothing);

      await tester.tap(find.text(l.trialAgain));
      await tester.pumpAndSettle();
      expect(_pending, findsNothing);
      expect(find.text(l.accessPaidUntil), findsOneWidget);
      expect(find.textContaining('1 февр. 2027'), findsOneWidget);
      expect(find.text(l.errNetwork), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('пока ответа нет, второй аккаунт не предлагается', (
      tester,
    ) async {
      final answer = Completer<Result<AccountStatus>>();
      await _pump(
        tester,
        SubscriptionView(fetchStatus: (_) => answer.future),
        profiles: [_profile(_key)],
      );
      final l = _l(tester);
      expect(find.text(l.loading), findsOneWidget);
      expect(find.text(l.createAccount), findsNothing);
      expect(find.text(l.trialAgain), findsNothing);

      answer.complete(Result.success(_status()));
      await tester.pumpAndSettle();
      expect(_pending, findsNothing);
      expect(find.textContaining('1 февр. 2027'), findsOneWidget);
    });

    testWidgets('ошибка после удачного ответа не стирает срок', (tester) async {
      final answers = [
        Result.success(_status()),
        Result<AccountStatus>.error('network'),
      ];
      await _pump(
        tester,
        SubscriptionView(fetchStatus: (_) async => answers.removeAt(0)),
        profiles: [_profile(_key)],
      );
      await tester.pumpAndSettle();
      final l = _l(tester);
      await tester.tap(find.byTooltip(l.sync));
      await tester.pumpAndSettle();
      expect(answers, isEmpty);
      expect(find.textContaining('1 февр. 2027'), findsOneWidget);
      expect(find.text(l.errNetwork), findsOneWidget);
      expect(_pending, findsNothing);
    });

    testWidgets('запоздавший ответ по прежнему ключу не показывается', (
      tester,
    ) async {
      final slow = Completer<Result<AccountStatus>>();
      final container = await _pump(
        tester,
        SubscriptionView(
          fetchStatus: (key) async => key == _key
              ? await slow.future
              : Result.success(_status(key: key, expires: '2027-06-01')),
        ),
        profiles: [_profile(_key)],
      );
      (container.read(profilesProvider.notifier) as TestProfiles).replace([
        _profile(_other),
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 июн. 2027'), findsOneWidget);

      slow.complete(Result.success(_status()));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 июн. 2027'), findsOneWidget);
      expect(find.textContaining('1 февр. 2027'), findsNothing);
    });

    testWidgets('ключ не найден: можно ввести другой', (tester) async {
      await _pump(
        tester,
        SubscriptionView(fetchStatus: (_) async => Result.error('unknown_key')),
        profiles: [_profile(_key)],
      );
      await tester.pumpAndSettle();
      final l = _l(tester);
      expect(find.text(l.errUnknownKey), findsOneWidget);
      expect(find.byType(AccessKeyButton), findsOneWidget);
      expect(find.text(l.createAccount), findsNothing);
    });
  });

  group('новый аккаунт', () {
    var created = 0;
    Future<Result<NewAccount>> create() async {
      created++;
      return Result.success(
        NewAccount(
          key: _key,
          subUrl: _url(_key),
          loginUrl: _login,
          trial: const TrialOffer(
            price: '0',
            days: 3,
            free: true,
            needTelegram: true,
            emailTrial: true,
          ),
        ),
      );
    }

    setUp(() => created = 0);

    testWidgets('кнопка пропала вместе с карточкой, а экран открылся', (
      tester,
    ) async {
      final actions = _Actions([true]);
      final container = await _pump(tester, _Start(create), actions: actions);
      container
          .read(currentPageLabelProvider.notifier)
          .toPage(PageLabel.profiles);
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      final view = tester.widget<RecoveryView>(find.byType(RecoveryView));
      expect(view.accessKey, _key);
      expect(view.loginUrl, _login);
      expect(actions.added, [_url(_key)]);
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      final l = _l(tester);
      expect(find.text('3 дня бесплатно'), findsOneWidget);
      expect(find.text(l.trialContact), findsOneWidget);
      expect(tester.getTopLeft(find.text(l.trialContact)).dx, greaterThan(16));
      expect(find.text(l.trialPeriod), findsOneWidget);
      expect(find.text(l.sendLetter), findsOneWidget);
      expect(_lost, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('профиль не загрузился: повтор с тем же адресом', (
      tester,
    ) async {
      final actions = _Actions([false, false, true]);
      await _pump(tester, _Start(create), actions: actions);
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      final l = _l(tester);
      expect(_lost, findsOneWidget);
      expect(find.text(l.loginLinkTitle), findsWidgets);

      final again = find.descendant(
        of: _lost,
        matching: find.text(l.trialAgain),
      );
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(_lost, findsOneWidget);
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(_lost, findsNothing);
      expect(actions.added, List.filled(3, _url(_key)));
      expect(created, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('загрузка профиля: сбой не уводит с экрана', (tester) async {
      final before = request.subscriptionDio.httpClientAdapter;
      addTearDown(() => request.subscriptionDio.httpClientAdapter = before);
      final down = _Down();
      request.subscriptionDio.httpClientAdapter = down;
      final own = _profile(_other);
      final container = await _pump(
        tester,
        const Scaffold(body: Text('here')),
        profiles: [own],
        actions: ProfilesAction(),
      );
      final page = container.read(currentPageLabelProvider);
      final action = container.read(profilesActionProvider.notifier);

      expect(await action.addAccountProfile(own.url), isTrue);
      expect(down.asked, 0);

      final added = action.addAccountProfile(_url(_key));
      await tester.pump(const Duration(seconds: 1));
      expect(await added, isFalse);
      expect(down.asked, greaterThan(0));
      expect(container.read(profilesProvider), [own]);
      expect(container.read(currentPageLabelProvider), page);
      expect(find.text('here'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('отказ сервера: человек остаётся на месте', (tester) async {
      final actions = _Actions();
      await _pump(
        tester,
        _Start(() async => Result.error('too_many')),
        actions: actions,
      );
      await tester.tap(find.text('start'));
      await tester.pump();
      expect(find.byType(RecoveryView), findsNothing);
      expect(find.text('start'), findsOneWidget);
      expect(actions.added, isEmpty);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });
  });

  group('возврат из Telegram', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    const offer = {'days': 3, 'free': true, 'email_trial': true};

    void resume(WidgetTester tester) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    Future<(_Actions, List<String>)> open(
      WidgetTester tester,
      AccountStatus Function() status,
    ) async {
      final opened = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'launch') {
          opened.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final actions = _Actions();
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => BaseNavigator.push(
                context,
                RecoveryView(
                  accessKey: _key,
                  fetchStatus: (_) async => Result.success(status()),
                  bindTelegram: (key) async =>
                      Result.success('https://t.me/mgla_vpn_bot?start=$key'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        profiles: [_profile(_key)],
        actions: actions,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final l = _l(tester);
      await tester.tap(find.text(l.confirm));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.go));
      await tester.pumpAndSettle();
      return (actions, opened);
    }

    testWidgets('привязал: пробный предлагается сразу', (tester) async {
      var linked = false;
      final (_, opened) = await open(
        tester,
        () => _status(active: false, trial: {...offer, 'need_tg': !linked}),
      );
      expect(opened, ['https://t.me/mgla_vpn_bot?start=$_key']);

      resume(tester);
      await tester.pumpAndSettle();
      expect(find.text('3 дня бесплатно'), findsNothing);

      linked = true;
      resume(tester);
      await tester.pumpAndSettle();
      expect(find.text(_l(tester).homeLinked), findsOneWidget);
      expect(find.text('3 дня бесплатно'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('доступ уже выдан ботом: экран закрывается', (tester) async {
      final (actions, _) = await open(tester, _status);
      resume(tester);
      await tester.pumpAndSettle();
      expect(find.byType(RecoveryView), findsNothing);
      expect(actions.updated, [_url(_key)]);
      expect(tester.takeException(), isNull);
    });
  });
}
