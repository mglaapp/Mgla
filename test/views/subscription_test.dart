import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:fl_clash/views/subscription_pay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

/// Экран подписки и экран возврата доступа.
///
/// ЧТО ЗДЕСЬ ВАЖНО ПРОВЕРИТЬ, А ЧТО НЕТ. Разбор ответов сервера проверяется отдельно
/// (test/models/account_test.dart) и без сети. Здесь — ровно те решения владельца, которые
/// живут в разметке и иначе проверяются только глазами: порядок способов возврата доступа и
/// таймер на кнопке подтверждения.
ProviderContainer _containerFor(
  WidgetTester tester, {
  List<Profile> profiles = const [],
  Size size = const Size(1000, 1400),
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [profilesProvider.overrideWith(() => TestProfiles(profiles))],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  return container;
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  final container = _containerFor(tester);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: child),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('без профиля экран предлагает завести аккаунт, а не только ключ', (
    tester,
  ) async {
    await _pump(tester, const SubscriptionView());

    final context = tester.element(find.byType(SubscriptionView));
    final l = context.appLocalizations;

    // Человек, поставивший приложение до покупки, обязан видеть выход отсюда: до 16-09 он
    // упирался в поле, которое просит то, чего у него нет.
    expect(find.text(l.createAccount), findsOneWidget);
    expect(find.text(l.accessKey), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('возврат доступа: почта, телеграм, и только потом ссылка входа', (
    tester,
  ) async {
    await _pump(
      tester,
      const RecoveryView(
        accessKey: '9ac0394dfc2f68b5846e7ac4',
        loginUrl: 'https://mgla.app/login/TOKEN',
      ),
    );

    final context = tester.element(find.byType(RecoveryView));
    final l = context.appLocalizations;

    // Порядок — решение владельца, а не оформление: пока ссылка стояла первой, она читалась
    // как основной способ, а она равна паролю и теряется вместе с устройством.
    final email = tester.getTopLeft(find.text(l.bindEmail).first).dy;
    final telegram = tester.getTopLeft(find.text(l.bindTelegram).first).dy;
    final link = tester.getTopLeft(find.text(l.loginLinkTitle).first).dy;
    expect(email, lessThan(telegram));
    expect(telegram, lessThan(link));

    // Предупреждение стоит ДО того, как ссылку показали.
    expect(find.text(l.loginLinkWarning), findsOneWidget);
    expect(find.text('https://mgla.app/login/TOKEN'), findsNothing);
  });

  testWidgets('кнопка «я сохранил» недоступна, пока идёт отсчёт', (
    tester,
  ) async {
    await _pump(
      tester,
      const RecoveryView(
        accessKey: '9ac0394dfc2f68b5846e7ac4',
        loginUrl: 'https://mgla.app/login/TOKEN',
      ),
    );

    final context = tester.element(find.byType(RecoveryView));
    final l = context.appLocalizations;

    await tester.tap(find.widgetWithText(TextButton, l.showLink));
    await tester.pump();

    expect(find.text('https://mgla.app/login/TOKEN'), findsOneWidget);

    // Кнопка, доступная сразу, нажимается ДО чтения: человек подтверждает, что понял про
    // пароль, не прочитав про пароль. Поэтому здесь проверяется именно НЕДОСТУПНОСТЬ.
    // .first намеренно: textContaining находит и Text, и его RichText, поэтому кнопка
    // приезжает в списке дважды. Это одна и та же кнопка, а не две разные.
    FilledButton confirm() => tester.widget<FilledButton>(
      find
          .ancestor(
            of: find.textContaining(l.savedIt),
            matching: find.byType(FilledButton),
          )
          .first,
    );
    expect(confirm().onPressed, isNull, reason: 'отсчёт ещё идёт');

    await tester.pump(const Duration(seconds: 2));
    expect(confirm().onPressed, isNull, reason: 'двух секунд мало');

    await tester.pump(const Duration(seconds: 3));
    expect(confirm().onPressed, isNotNull, reason: 'отсчёт кончился');
    expect(tester.takeException(), isNull);
  });

  testWidgets('без ссылки входа раздела ссылки нет вовсе', (tester) async {
    // Сервер отдаёт ссылку только при создании аккаунта. На этот экран, открытый позже, её
    // нет — и показывать пустой раздел честнее не было бы.
    await _pump(
      tester,
      const RecoveryView(accessKey: '9ac0394dfc2f68b5846e7ac4'),
    );

    final context = tester.element(find.byType(RecoveryView));
    final l = context.appLocalizations;

    expect(find.text(l.bindEmail), findsWidgets);
    expect(find.text(l.loginLinkTitle), findsNothing);
    expect(find.text(l.showLink), findsNothing);
  });

  test('доступ появился = был ответ «не оплачен», стал «оплачен» (10-11)', () {
    AccountStatus st(bool active) => AccountStatus(
      key: 'k',
      active: active,
      blocked: false,
      expiresAt: null,
      daysLeft: null,
      usedGb: null,
      quotaGb: null,
      plans: const [],
      usdtEnabled: false,
      cardEnabled: false,
    );
    expect(accessJustAppeared(st(false), st(true)), isTrue);
    expect(
      accessJustAppeared(null, st(true)),
      isFalse,
      reason: 'первый ответ — не переход',
    );
    expect(accessJustAppeared(st(true), st(true)), isFalse);
    expect(accessJustAppeared(st(false), st(false)), isFalse);
    expect(accessJustAppeared(st(false), null), isFalse);
  });

  for (final (name, link, ways) in const [
    ('ничего не привязано', {'telegram': false}, null),
    ('привязан телеграм', {'telegram': true}, 'Telegram'),
    ('привязана почта', {'telegram': false, 'email_linked': true}, 'почта'),
    (
      'и то и другое',
      {'telegram': true, 'email_linked': true},
      'почта, Telegram',
    ),
  ]) {
    testWidgets('«Как вернуть доступ»: $name', (tester) async {
      const key = '9ac0394dfc2f68b5846e7ac4';
      final status = AccountStatus.fromJson({
        'key': key,
        'active': true,
        'expires_at': '2027-01-29T09:00:00+00:00',
        'checkout': {
          'rub_methods': ['sbp'],
          ...link,
          'offers': [
            {'code': '1m', 'dev': 5, 'quota_gb': 75, 'days': 30, 'price': 199},
          ],
        },
      })!;
      final container = _containerFor(
        tester,
        profiles: [
          Profile.normal(
            label: 'p',
            url: '$subscriptionSite$subscriptionPath$key',
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('ru'),
            child: SubscriptionView(
              fetchStatus: (_) async => Result.success(status),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(SubscriptionView)).appLocalizations;
      final shown = ways == null
          ? l.recoverAccessTip
          : l.recoverAccessLinked(ways);
      expect(find.textContaining('29 янв. 2027'), findsOneWidget);
      expect(find.text(shown), findsOneWidget);

      await tester.tap(find.text(l.recoverAccess));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(RecoveryView),
          matching: find.text(shown),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'бесплатный пробный (10-11): «3 дня бесплатно», без цены и без «оплата картой»',
    (tester) async {
      const key = '9ac0394dfc2f68b5846e7ac4';
      final container = _containerFor(
        tester,
        profiles: [
          Profile.normal(
            label: 'p',
            url: '$subscriptionSite$subscriptionPath$key',
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            child: SubscriptionView(
              fetchStatus: (_) async => Result.success(
                const AccountStatus(
                  key: key,
                  active: false,
                  blocked: false,
                  expiresAt: null,
                  daysLeft: null,
                  usedGb: null,
                  quotaGb: null,
                  plans: [],
                  usdtEnabled: false,
                  cardEnabled: true,
                  trial: TrialOffer(price: '0', days: 3, free: true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(SubscriptionView)).appLocalizations;
      final line = l.trialFreeOffer(l.daysCount(3));
      expect(find.text(line), findsOneWidget);
      expect(
        find.textContaining('₽'),
        findsNothing,
        reason: 'было «3 дня за 0 ₽»',
      );
      expect(find.text(l.trialFreeDesc), findsOneWidget);
      expect(find.text(l.trialDesc), findsNothing);
      expect(find.text(l.trialButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('промокод: отказ словами в окне, принятый — неделя по коду', (
    tester,
  ) async {
    const key = '9ac0394dfc2f68b5846e7ac4';
    final container = _containerFor(
      tester,
      profiles: [
        Profile.normal(
          label: 'p',
          url: '$subscriptionSite$subscriptionPath$key',
        ),
      ],
    );
    AccountStatus status(TrialOffer trial) => AccountStatus(
      key: key,
      active: false,
      blocked: false,
      expiresAt: null,
      daysLeft: null,
      usedGb: null,
      quotaGb: null,
      plans: const [],
      usdtEnabled: false,
      cardEnabled: true,
      trial: trial,
    );
    final asked = <String>[];
    Future<Result<AccountStatus>> redeem(String k, String code) async {
      asked.add(code);
      return code == 'OMNI'
          ? Result.success(
              status(const TrialOffer(price: '19', days: 7, promo: 'OMNI')),
            )
          : Result.error('promo_unknown');
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: SubscriptionView(
            fetchStatus: (_) async =>
                Result.success(status(const TrialOffer(price: '19', days: 3))),
            redeemPromo: redeem,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(SubscriptionView)).appLocalizations;

    await tester.tap(find.text(l.havePromoCode));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('promo-field')), 'NOPE');
    await tester.tap(find.text(l.promoApply));
    await tester.pumpAndSettle();
    expect(find.text(l.promoErrUnknown), findsOneWidget);
    expect(find.byType(PromoDialog), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('promo-field')), 'OMNI');
    await tester.tap(find.text(l.promoApply));
    await tester.pumpAndSettle();
    expect(find.byType(PromoDialog), findsNothing);
    expect(asked, ['NOPE', 'OMNI']);
    expect(find.textContaining(l.trialPromo('OMNI')), findsOneWidget);
    expect(find.text(l.havePromoCode), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('уведомление «VPN выключился» (Ф3, 07-12)', () {
    const key = '9ac0394dfc2f68b5846e7ac4';
    const year = Plan(
      code: '12m',
      days: 365,
      usd: 11.85,
      title: 'Год со скидкой −50%',
      price: 995,
      cur: 'rub',
    );
    const small = Plan(
      code: '1msx2',
      days: 30,
      usd: 1.54,
      title: 'Месяц · 75 ГБ · 2 устройства',
      price: 129,
      cur: 'rub',
    );
    const fullYear = Plan(
      code: '12m',
      days: 365,
      usd: 23.69,
      title: '12 месяцев',
      price: 1990,
      cur: 'rub',
    );
    const notice = AccountNotice(
      id: 'off:1',
      kind: 'off',
      text:
          'VPN Mgla выключился — пробный период закончился.\n\nОплата по СБП.',
      buttons: [
        NoticeButton(text: 'Месяц · 75 ГБ · 2 устройства — 129 ₽', plan: small),
        NoticeButton(
          text: 'Год со скидкой −50% — 995 ₽',
          plan: year,
          promo: 'MGLA50',
        ),
        NoticeButton(text: 'Другие тарифы'),
      ],
    );
    AccountStatus status({AccountNotice? n = notice}) => AccountStatus(
      key: key,
      active: false,
      blocked: false,
      expiresAt: null,
      daysLeft: null,
      usedGb: null,
      quotaGb: null,
      plans: const [fullYear],
      usdtEnabled: false,
      cardEnabled: true,
      notice: n,
    );

    Future<List<String>> pumpWith(
      WidgetTester tester, {
      required bool promoOk,
    }) async {
      dismissedNotices.clear();
      final container = _containerFor(
        tester,
        profiles: [
          Profile.normal(
            label: 'p',
            url: '$subscriptionSite$subscriptionPath$key',
          ),
        ],
      );
      final asked = <String>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            child: SubscriptionView(
              fetchStatus: (_) async => Result.success(status()),
              redeemPromo: (k, code) async {
                asked.add(code);
                return promoOk
                    ? Result.success(status(n: null))
                    : Result.error('discount_used');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return asked;
    }

    testWidgets('баннер над сроком: заголовок, тарифы кнопками', (
      tester,
    ) async {
      await pumpWith(tester, promoOk: true);
      final l = tester.element(find.byType(SubscriptionView)).appLocalizations;
      expect(
        find.text('VPN Mgla выключился — пробный период закончился.'),
        findsOneWidget,
      );
      expect(find.text('Оплата по СБП.'), findsOneWidget);
      expect(find.text('Год со скидкой −50% — 995 ₽'), findsOneWidget);
      final banner = tester.getTopLeft(
        find.byKey(const ValueKey('account-notice')),
      );
      final access = tester.getTopLeft(find.text(l.accessNotPaid).first);
      expect(banner.dy, lessThan(access.dy), reason: 'баннер выше срока');
      expect(tester.takeException(), isNull);
    });

    testWidgets('год −50%: сперва промокод MGLA50, потом оплата за 995 ₽', (
      tester,
    ) async {
      final asked = await pumpWith(tester, promoOk: true);
      await tester.tap(find.text('Год со скидкой −50% — 995 ₽'));
      await tester.pumpAndSettle();
      expect(asked, ['MGLA50']);
      final view = tester.widget<PaymentMethodView>(
        find.byType(PaymentMethodView),
      );
      expect(view.plan.code, '12m');
      expect(view.plan.price, 995);
      expect(view.accessKey, key);
    });

    testWidgets('скидка не закрепилась: оплата по полной цене, а не 995 ₽', (
      tester,
    ) async {
      final asked = await pumpWith(tester, promoOk: false);
      await tester.tap(find.text('Год со скидкой −50% — 995 ₽'));
      await tester.pumpAndSettle();
      expect(asked, ['MGLA50']);
      final view = tester.widget<PaymentMethodView>(
        find.byType(PaymentMethodView),
      );
      expect(view.plan.price, 1990);
    });

    testWidgets('месяц без промокода: сразу оплата этого тарифа', (
      tester,
    ) async {
      final asked = await pumpWith(tester, promoOk: true);
      await tester.tap(find.text('Месяц · 75 ГБ · 2 устройства — 129 ₽'));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      final view = tester.widget<PaymentMethodView>(
        find.byType(PaymentMethodView),
      );
      expect(view.plan.code, '1msx2');
      expect(view.plan.price, 129);
    });

    testWidgets('закрыть — баннер пропадает, срок и тарифы остаются', (
      tester,
    ) async {
      await pumpWith(tester, promoOk: true);
      final l = tester.element(find.byType(SubscriptionView)).appLocalizations;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('account-notice')),
          matching: find.byTooltip(l.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-notice')), findsNothing);
      expect(find.text('12 месяцев'), findsOneWidget);
      expect(dismissedNotices, contains('off:1'));
      dismissedNotices.clear();
    });

    testWidgets('«Другие тарифы» остаётся на экране, оплату не открывает', (
      tester,
    ) async {
      await pumpWith(tester, promoOk: true);
      await tester.tap(find.text('Другие тарифы'));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentMethodView), findsNothing);
      expect(find.text('12 месяцев'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
