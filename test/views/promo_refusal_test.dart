import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/theme.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/status_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:fl_clash/views/subscription_pay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Код скидки из уведомления не принят: причина видна, а цена честная (1 января 2027). До этого
/// приложение молча открывало оплату по полной цене.
const _key = '9ac0394dfc2f68b5846e7ac4';

const _year = Plan(
  code: '12m',
  days: 365,
  usd: 29.99,
  title: '12 месяцев',
  price: 1990,
  cur: 'rub',
);

const _button = NoticeButton(
  text: 'Год со скидкой',
  plan: Plan(
    code: '12m',
    days: 365,
    usd: 14.99,
    title: '12 месяцев',
    price: 995,
    cur: 'rub',
  ),
  promo: 'NY27',
);

const _status = AccountStatus(
  key: _key,
  active: false,
  blocked: false,
  expiresAt: null,
  daysLeft: null,
  usedGb: null,
  quotaGb: null,
  plans: [_year],
  usdtEnabled: false,
  cardEnabled: true,
);

Future<AppLocalizations> _press(WidgetTester tester, String refusal) async {
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = const Size(1000, 1400);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        builder: (context, child) {
          globalState.measure = Measure.of(context, 1);
          globalState.theme = CommonTheme.of(context, 1);
          return StatusManager(child: child!);
        },
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openNoticePlan(
                context,
                _status,
                _button,
                _key,
                redeem: (_, _) async => Result.error(refusal),
              ),
              child: const Text('pay'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final l = tester.element(find.text('pay')).appLocalizations;
  await tester.tap(find.text('pay'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return l;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('срок скидки вышел: причина на экране, оплата по полной цене', (
    tester,
  ) async {
    final l = await _press(tester, 'discount_expired');
    expect(find.text(l.promoErrOff), findsOneWidget);
    expect(
      tester
          .widget<PaymentMethodView>(find.byType(PaymentMethodView))
          .plan
          .price,
      1990,
    );
    await _settle(tester);
  });

  testWidgets('связь пропала: говорим об этом и полную цену не открываем', (
    tester,
  ) async {
    final l = await _press(tester, 'network');
    expect(find.text(l.errNetwork), findsOneWidget);
    expect(find.byType(PaymentMethodView), findsNothing);
    await _settle(tester);
  });

  test('отказ по коду скидки не выдаётся за сбой связи', () async {
    final l = await AppLocalizations.load(const Locale('ru'));
    expect(serverErrorText(l, 'discount_expired'), l.promoErrOff);
    expect(serverErrorText(l, 'discount_used'), l.promoErrUsed);
    expect(serverErrorText(l, 'discount_not_yet'), l.promoErrNotYet);
    expect(serverErrorText(l, 'network'), l.errNetwork);
    expect(
      [
        'promo_off',
        'discount_used',
        'network',
        'too_many',
        'bad_response',
      ].map(promoRefused),
      [true, true, false, false, false],
    );
  });
}
