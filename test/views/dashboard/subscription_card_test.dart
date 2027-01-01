import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/widgets/subscription_card.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:fl_clash/views/subscription_pay.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Плитка подписки на панели (решение владельца 06-10): срок одной строкой и компактная
/// «Продлить». Сервер подменён: здесь разметка и дорога к оплате, разбор ответа сервера — в
/// test/models/account_test.dart.
const _key = '9ac0394dfc2f68b5846e7ac4';
const _ourUrl = '$subscriptionSite$subscriptionPath$_key';

const _plans = [
  Plan(code: '1m', days: 30, usd: 3.49, title: '1 month'),
  Plan(code: '3m', days: 90, usd: 8.99, title: '3 months'),
];

AccountStatus _status({
  bool active = true,
  int? daysLeft = 20,
  List<Plan> plans = _plans,
  TrialOffer? trial,
  AccountNotice? notice,
  DateTime? until,
}) {
  return AccountStatus(
    key: _key,
    active: active,
    blocked: false,
    expiresAt: active ? until ?? DateTime.utc(2026, 11, 12) : null,
    daysLeft: active ? daysLeft : null,
    usedGb: null,
    quotaGb: null,
    plans: plans,
    usdtEnabled: true,
    cardEnabled: true,
    trial: trial,
    notice: notice,
  );
}

const _notice = AccountNotice(
  id: 'sum:1',
  kind: 'sum',
  text: 'Trial ends today at 21:00.\n\nPick a plan to keep it working.',
  buttons: [
    NoticeButton(
      text: 'Month · 75 GB · 2 devices — \$1.79',
      plan: Plan(code: '1msx2', days: 30, usd: 1.79, title: 'Month · 75 GB'),
    ),
    NoticeButton(text: 'Other plans'),
  ],
);

const _trial = TrialOffer(price: '19', days: 3);

class _Server {
  final Result<AccountStatus> answer;
  final asked = <String>[];

  _Server(this.answer);

  Future<Result<AccountStatus>> call(String key) async {
    asked.add(key);
    return answer;
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required String url,
  required _Server server,
  double width = 1000,
  Locale? locale,
}) async {
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final profile = Profile.normal(label: 'p', url: url);
  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SubscriptionCard(fetchStatus: server.call),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AppLocalizations _l(WidgetTester tester) =>
    tester.element(find.byType(SubscriptionCard)).appLocalizations;

Color? _lineColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

Finder _button(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is FilledButton &&
      widget.child is Text &&
      (widget.child! as Text).data == label,
);

void main() {
  testWidgets('оплачено: срок одной строкой и компактная «Продлить»', (
    tester,
  ) async {
    final server = _Server(Result.success(_status()));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    expect(server.asked, [_key]);
    expect(find.text(l.subscription), findsOneWidget);
    expect(
      find.text(l.subscriptionUntilDays('20', '11/12/2026')),
      findsOneWidget,
    );
    expect(find.byTooltip(l.renewSubscription), findsOneWidget);
    expect(find.byType(IconButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('последние часы: дата вместо «0 дн.»', (tester) async {
    final server = _Server(Result.success(_status(daysLeft: 0)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);
    final line = l.subscriptionUntil('11/12/2026');

    expect(find.text(line), findsOneWidget);
    expect(find.text(l.subscriptionUntilDays('0', '11/12/2026')), findsNothing);
    expect(_lineColor(tester, line), MglaPalette.warn);
  });

  testWidgets('высота как у соседних плиток — одна строка сетки', (
    tester,
  ) async {
    final server = _Server(Result.success(_status()));
    await _pump(tester, url: _ourUrl, server: server);

    expect(
      tester.getSize(find.byType(SubscriptionCard)).height,
      getWidgetHeight(1),
    );
  });

  testWidgets('узкая плитка (телефон, 4 клетки из 8): без переполнения', (
    tester,
  ) async {
    final server = _Server(Result.success(_status(daysLeft: 342)));
    await _pump(tester, url: _ourUrl, server: server, width: 150);

    expect(tester.takeException(), isNull);
    expect(find.byTooltip(_l(tester).renewSubscription), findsOneWidget);
  });

  final soon = _status(
    daysLeft: 28,
    until: DateTime.utc(DateTime.now().year, 1, 29),
  );

  testWidgets('дата в этом году словами', (tester) async {
    await _pump(
      tester,
      url: _ourUrl,
      server: _Server(Result.success(soon)),
      locale: const Locale('ru'),
    );
    expect(find.text('28 дн. · до 29 янв.'), findsOneWidget);
  });

  testWidgets('на узкой плитке остаётся одна дата, зато целиком', (
    tester,
  ) async {
    await _pump(
      tester,
      url: _ourUrl,
      server: _Server(Result.success(soon)),
      width: 190,
      locale: const Locale('ru'),
    );
    final short = find.text('до 29 янв.');
    expect(short, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: short, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('срок кончается: строка и кнопка цвета предупреждения', (
    tester,
  ) async {
    final server = _Server(Result.success(_status(daysLeft: 2)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    expect(
      _lineColor(tester, l.subscriptionUntilDays('2', '11/12/2026')),
      MglaPalette.warn,
    );
    final button = tester.widget<IconButton>(find.byType(IconButton));
    expect(button.tooltip, l.renewSubscription);
    expect(button.style?.backgroundColor?.resolve(const {}), MglaPalette.warn);
    expect(
      find.descendant(
        of: find.byType(IconButton),
        matching: find.byIcon(Icons.autorenew),
      ),
      findsOneWidget,
    );
  });

  testWidgets('«Продлить»: выбор срока, потом экран выбора способа оплаты', (
    tester,
  ) async {
    final server = _Server(Result.success(_status()));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.byTooltip(l.renewSubscription));
    await tester.pumpAndSettle();
    expect(find.text(l.choosePlan), findsOneWidget);
    expect(find.byType(PaymentMethodView), findsNothing);

    await tester.tap(find.text('3 months'));
    await tester.pumpAndSettle();
    final view = tester.widget<PaymentMethodView>(
      find.byType(PaymentMethodView),
    );
    expect(view.plan.code, '3m');
    expect(view.accessKey, _key);
  });

  testWidgets(
    'уведомление (Ф3): «Продлить» открывает его тарифы, а не общий список',
    (tester) async {
      dismissedNotices.clear();
      final server = _Server(
        Result.success(_status(daysLeft: 0, notice: _notice)),
      );
      await _pump(tester, url: _ourUrl, server: server);
      final l = _l(tester);

      await tester.tap(find.byTooltip(l.renewSubscription));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notice-dialog')), findsOneWidget);
      expect(find.text('Trial ends today at 21:00.'), findsOneWidget);
      expect(find.text(l.choosePlan), findsNothing);
      expect(find.text('3 months'), findsNothing);

      await tester.tap(find.text('Month · 75 GB · 2 devices — \$1.79'));
      await tester.pumpAndSettle();
      final view = tester.widget<PaymentMethodView>(
        find.byType(PaymentMethodView),
      );
      expect(view.plan.code, '1msx2');
    },
  );

  testWidgets('уведомление: «Другие тарифы» ведёт на экран подписки', (
    tester,
  ) async {
    dismissedNotices.clear();
    final server = _Server(
      Result.success(_status(daysLeft: 0, notice: _notice)),
    );
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.byTooltip(l.renewSubscription));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other plans'));
    await tester.pumpAndSettle();
    expect(find.byType(SubscriptionView), findsOneWidget);
    expect(find.byType(PaymentMethodView), findsNothing);
  });

  testWidgets('закрытое уведомление — снова обычный выбор срока', (
    tester,
  ) async {
    dismissedNotices
      ..clear()
      ..add('sum:1');
    final server = _Server(Result.success(_status(notice: _notice)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.byTooltip(l.renewSubscription));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notice-dialog')), findsNothing);
    expect(find.text(l.choosePlan), findsOneWidget);
    dismissedNotices.clear();
  });

  testWidgets('один тариф — к оплате без вопроса о сроке', (tester) async {
    final server = _Server(
      Result.success(
        _status(
          plans: const [
            Plan(code: '1m', days: 30, usd: 3.49, title: '1 month'),
          ],
        ),
      ),
    );
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.byTooltip(l.renewSubscription));
    await tester.pumpAndSettle();
    expect(find.text(l.choosePlan), findsNothing);
    expect(find.byType(PaymentMethodView), findsOneWidget);
  });

  testWidgets('не оплачено: «Доступ не оплачен» и «Оформить подписку»', (
    tester,
  ) async {
    final server = _Server(Result.success(_status(active: false)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    expect(find.text(l.accessNotPaid), findsOneWidget);
    expect(find.byTooltip(l.getSubscription), findsOneWidget);
    expect(find.byTooltip(l.renewSubscription), findsNothing);
  });

  testWidgets('бесплатный пробный (10-11): «3 дня бесплатно», без «за 0 ₽»', (
    tester,
  ) async {
    final server = _Server(
      Result.success(
        _status(
          active: false,
          trial: const TrialOffer(price: '0', days: 3, free: true),
        ),
      ),
    );
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);
    expect(find.text(l.trialFreeOffer(l.daysCount(3))), findsOneWidget);
    expect(find.textContaining('₽'), findsNothing);
    expect(find.byTooltip(l.trialButton), findsOneWidget);
  });

  testWidgets(
    'не оплачено, пробный доступен: «3 дня за 19 ₽» и «Попробовать»',
    (tester) async {
      final server = _Server(
        Result.success(_status(active: false, trial: _trial)),
      );
      await _pump(tester, url: _ourUrl, server: server);
      final l = _l(tester);
      final line = l.trialOffer(l.daysCount(3), '19');

      expect(line, contains('19 ₽'));
      expect(find.text(line), findsOneWidget);
      expect(find.text(l.accessNotPaid), findsNothing);
      expect(find.byTooltip(l.trialButton), findsOneWidget);
      expect(find.byTooltip(l.getSubscription), findsNothing);
      final context = tester.element(find.byType(SubscriptionCard));
      expect(_lineColor(tester, line), context.colorScheme.primary);
    },
  );

  testWidgets('пробный на узкой плитке: без переполнения', (tester) async {
    final server = _Server(
      Result.success(_status(active: false, trial: _trial)),
    );
    await _pump(tester, url: _ourUrl, server: server, width: 150);

    expect(tester.takeException(), isNull);
    expect(find.byTooltip(_l(tester).trialButton), findsOneWidget);
  });

  testWidgets('оплачено: предложение пробного на плитке не показывается', (
    tester,
  ) async {
    final server = _Server(Result.success(_status(trial: _trial)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    expect(find.byTooltip(l.trialButton), findsNothing);
    expect(find.byTooltip(l.renewSubscription), findsOneWidget);
  });

  testWidgets('пробный без телеграма: плитка ведёт в подписку с объяснением', (
    tester,
  ) async {
    final server = _Server(
      Result.success(
        _status(
          active: false,
          trial: const TrialOffer(
            price: '19',
            days: 7,
            promo: 'ANNA',
            needTelegram: true,
          ),
        ),
      ),
    );
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.byTooltip(l.trialButton));
    await tester.pumpAndSettle();
    expect(find.byType(SubscriptionView), findsOneWidget);
    expect(find.text(l.trialPeriod), findsOneWidget);
    expect(
      find.text(
        '${l.trialOffer(l.daysCount(7), '19')} · ${l.trialPromo('ANNA')}',
      ),
      findsOneWidget,
    );
    expect(find.text(l.trialNeedTelegram), findsOneWidget);
    expect(_button(l.bindTelegram), findsOneWidget);
    expect(_button(l.trialButton), findsNothing);
    expect(server.asked, [_key, _key]);
  });

  testWidgets(
    'подписка с пробным, телеграм есть: «Попробовать», без промокода',
    (tester) async {
      final server = _Server(
        Result.success(_status(active: false, trial: _trial)),
      );
      await _pump(tester, url: _ourUrl, server: server);
      final l = _l(tester);

      await tester.tap(find.text(l.trialOffer(l.daysCount(3), '19')));
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionView), findsOneWidget);
      expect(find.text(l.trialDesc), findsOneWidget);
      expect(_button(l.trialButton), findsOneWidget);
      expect(find.text(l.trialNeedTelegram), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('подписка без пробного: раздела пробного нет', (tester) async {
    final server = _Server(Result.success(_status(active: false)));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    await tester.tap(find.text(l.accessNotPaid));
    await tester.pumpAndSettle();
    expect(find.byType(SubscriptionView), findsOneWidget);
    expect(find.text(l.trialPeriod), findsNothing);
  });

  testWidgets('чужой профиль: сервер не спрашивается, есть «Создать аккаунт»', (
    tester,
  ) async {
    final server = _Server(Result.success(_status()));
    await _pump(tester, url: 'https://example.com/sub/$_key', server: server);
    final l = _l(tester);

    expect(server.asked, isEmpty);
    expect(find.text(l.noAccountShort), findsOneWidget);
    expect(find.byTooltip(l.createAccount), findsOneWidget);
    expect(find.byTooltip(l.renewSubscription), findsNothing);
  });

  testWidgets('сервер недоступен: «Нет связи» и «Обновить», без падения', (
    tester,
  ) async {
    final server = _Server(Result.error('network'));
    await _pump(tester, url: _ourUrl, server: server);
    final l = _l(tester);

    expect(find.text(l.offlineShort), findsOneWidget);
    expect(find.byTooltip(l.renewSubscription), findsNothing);

    await tester.tap(find.byTooltip(l.sync));
    await tester.pumpAndSettle();
    expect(server.asked, [_key, _key]);
    expect(tester.takeException(), isNull);
  });
}
