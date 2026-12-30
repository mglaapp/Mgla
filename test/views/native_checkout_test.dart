import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:fl_clash/views/subscription_pay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

AccountStatus _account({
  String key = 'k',
  String expires = '2027-01-05',
  bool linked = true,
}) {
  return AccountStatus.fromJson({
    'key': key,
    'expires_at': expires,
    'active': true,
    'methods': {'card': true, 'skins': true},
    'checkout': {
      'rub_methods': ['sbp', 'card'],
      'telegram': linked,
      'manual_skins': true,
      'offers': [
        for (final gb in [75, 300, null])
          for (final dev in [if (gb == 75) 2, 5, 10, 15])
            for (final days in [30, 90, 365])
              {
                'code': '$gb-$dev-$days',
                'dev': dev,
                'quota_gb': gb,
                'days': days,
                'price': 129,
                'rub': 129,
                'cur': 'rub',
                'usd': 1.5,
                'stars': 139,
                'balance_price': 129,
                if (days == 365) 'lava': 12.5,
              },
      ],
    },
  })!;
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 360,
}) async {
  tester.view.physicalSize = Size(width, 850);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(locale: const Locale('ru'), child: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('Waiting for the first connection is not a paid extension', () {
    final waiting = AccountStatus.fromJson({
      'key': 'k',
      'expires_at': '2027-02-01',
      'active': true,
      'trial_waiting': true,
    })!;
    expect(waiting.extendedSince(_account()), isFalse);
    expect(
      TrialOffer.fromJson({'days': 2, 'free': true, 'retry': true})!.retry,
      isTrue,
    );
  });

  testWidgets('Claim a trial by verified email without Telegram', (
    tester,
  ) async {
    var verified = false;
    await _pump(
      tester,
      RecoveryView(
        accessKey: 'k',
        forTrial: true,
        sendEmail: (key, email) async {
          expect(key, 'k');
          expect(email, 'qa@example.org');
          return Result.success(1);
        },
        fetchStatus: (key) async => Result.success(
          AccountStatus.fromJson({
            'key': key,
            'active': false,
            'trial_offer': {
              'days': 3,
              'free': true,
              'email_trial': true,
              'need_tg': !verified,
              if (verified) 'via': 'email',
            },
          })!,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'qa@example.org');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Я подтвердил почту'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Подтверждения пока нет'), findsOneWidget);
    verified = true;
    await tester.tap(find.text('Я подтвердил почту'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Почта подтверждена'), findsOneWidget);
    expect(find.text('3 дня бесплатно'), findsOneWidget);
  });

  test(
    'An existing subscription or a different account cannot confirm a renewal',
    () {
      final before = _account();
      expect(before.plans, hasLength(30));
      expect(_account().extendedSince(before), isFalse);
      expect(
        _account(key: 'other', expires: '2027-02-01').extendedSince(before),
        isFalse,
      );
      expect(_account(expires: '2027-02-01').extendedSince(before), isTrue);
    },
  );
  for (final width in [320.0, 960.0]) {
    testWidgets('Plan buttons adapt to width $width and keep the chosen term', (
      tester,
    ) async {
      Plan? selection;
      await _pump(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: PlanSelector(
              status: _account(),
              onSelect: (p) => selection = p,
            ),
          ),
        ),
        width: width,
      );
      expect(
        tester.getCenter(find.text('75 ГБ')).dy,
        lessThan(tester.getCenter(find.text('2')).dy),
      );
      final first = tester.getCenter(find.text('1 месяц'));
      final last = tester.getCenter(find.text('12 месяцев'));
      if (width > 600) {
        expect(last.dy, first.dy);
        expect(last.dx, greaterThan(first.dx));
      } else {
        expect(last.dy, greaterThan(first.dy));
      }
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded).last);
      expect(selection?.code, '75-2-365');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Changing traffic also selects an available device limit', (
    tester,
  ) async {
    Plan? selected;
    await _pump(
      tester,
      Scaffold(
        body: PlanSelector(status: _account(), onSelect: (p) => selected = p),
      ),
    );
    await tester.tap(find.text('1 месяц'));
    expect(selected?.code, '75-2-30');
    await tester.tap(find.text('300 ГБ'));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);
    await tester.tap(find.text('10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12 месяцев'));
    expect(selected?.code, '300-10-365');
    await tester.tap(find.text('Безлимит'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 месяца'));
    expect(selected?.code, 'null-10-90');
  });
  testWidgets(
    'Only available methods are shown and manual trades are labelled',
    (tester) async {
      final status = _account(linked: false);
      await _pump(
        tester,
        PaymentMethodView(
          status: status,
          plan: status.plans.first,
          accessKey: 'k',
        ),
        width: 1024,
      );
      expect(find.textContaining('Иностранная карта'), findsNothing);
      expect(find.textContaining('Карта РФ ·'), findsOneWidget);
      expect(find.textContaining('привяжите Telegram'), findsWidgets);
      expect(find.text('Оставить заявку'), findsOneWidget);
    },
  );
  testWidgets(
    'SBP opens the chosen plan and checks the existing account when resumed',
    (tester) async {
      final status = _account();
      final plan = status.plans[2];
      var checks = 0;
      String? action;
      Uri? opened;
      await _pump(
        tester,
        PaymentMethodView(
          status: status,
          plan: plan,
          accessKey: 'k',
          fetchStatus: (key) async {
            checks++;
            return Result.success(status);
          },
          startPayment: (key, p, method, price) async {
            action = '$key ${p.code} $method ${price.toInt()}';
            return Result.success('https://bank.test/order');
          },
          openLink: (url) async {
            opened = url;
            return true;
          },
        ),
        width: 320,
      );
      expect(find.textContaining('Иностранная карта'), findsOneWidget);
      expect(find.textContaining('Звёзды Telegram'), findsOneWidget);
      expect(find.textContaining('С баланса'), findsOneWidget);
      await tester.tap(find.textContaining('СБП ·'));
      await tester.pumpAndSettle();
      expect(action, 'k 75-2-365 sbp 129');
      expect(opened?.host, 'bank.test');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(checks, greaterThan(0));
      await tester.tap(find.text('Проверить подписку'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Срок пока не изменился'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
