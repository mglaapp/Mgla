import 'package:fl_clash/models/account.dart';
import 'package:test/test.dart';

/// Поле notice статуса (Ф3 конверсии, 07-12): «итог пробного» / «VPN выключился» с тарифами — тот же,
/// что в боте, кабинете и мини-приложении. Форма — omnivpn bot_funnel.notice_api.
Map<String, Object?> _p(
  String code,
  int days,
  num price, {
  String title = '',
  int? disc,
}) => {
  'code': code,
  'days': days,
  'usd': price / 84,
  'price': price,
  'cur': 'rub',
  'title': title,
  'disc': ?disc,
};

Map<String, Object?> _notice({bool withPlans = true}) => {
  'id': 'off:202612101941',
  'kind': 'off',
  'text':
      'VPN Mgla выключился — пробный период закончился.\n\n'
      'Включить обратно можно за минуту: оплата по СБП.',
  'buttons': [
    {
      'text': 'Месяц · 300 ГБ · 5 устройств — 249 ₽',
      'plan': '1m',
      if (withPlans)
        'p': _p('1m', 30, 249, title: 'Месяц · 300 ГБ · 5 устройств'),
    },
    {
      'text': 'Месяц · 75 ГБ · 2 устройства — 129 ₽',
      'plan': '1msx2',
      if (withPlans)
        'p': _p('1msx2', 30, 129, title: 'Месяц · 75 ГБ · 2 устройства'),
    },
    {
      'text': 'Год со скидкой −50% — 995 ₽',
      'plan': '12m',
      'promo': 'MGLA50',
      if (withPlans)
        'p': _p('12m', 365, 995, title: 'Год со скидкой −50%', disc: 50),
    },
    {'text': 'Другие тарифы', 'action': 'plans'},
  ],
};

void main() {
  group('AccountNotice', () {
    test(
      'ответ сервера разбирается целиком: тарифы, промокод года, «Другие тарифы»',
      () {
        final n = AccountNotice.fromJson(_notice());
        expect(n, isNotNull);
        expect(n!.id, 'off:202612101941');
        expect(n.kind, 'off');
        expect(n.title, 'VPN Mgla выключился — пробный период закончился.');
        expect(n.body, startsWith('Включить обратно'));
        expect(n.buttons, hasLength(4));
        expect(
          [for (final b in n.planButtons) b.plan!.code],
          ['1m', '1msx2', '12m'],
        );
        final year = n.buttons[2];
        expect(year.promo, 'MGLA50');
        expect(year.plan!.price, 995);
        expect(year.plan!.days, 365);
        expect(year.plan!.isRub, isTrue);
        expect(year.plan!.title, 'Год со скидкой −50%');
        expect(n.buttons[1].plan!.price, 129);
        expect(n.buttons.last.showsPlans, isTrue);
        expect(n.buttons.last.text, 'Другие тарифы');
      },
    );

    test(
      'сервер без «p» (Ф2): тариф из общего списка, неизвестный код — без кнопки',
      () {
        const plans = [
          Plan(code: '1m', days: 30, usd: 2.96, title: '1 месяц', price: 249),
          Plan(code: '12m', days: 365, usd: 23.69, title: '12 месяцев'),
        ];
        final n = AccountNotice.fromJson(_notice(withPlans: false), plans);
        expect(n, isNotNull);
        expect([for (final b in n!.planButtons) b.plan!.code], ['1m', '12m']);
        expect(n.buttons.first.plan!.price, 249);
        expect(n.buttons.last.showsPlans, isTrue);
      },
    );

    test(
      'ни одного тарифа — уведомления нет: одни «Другие тарифы» не предложение',
      () {
        expect(AccountNotice.fromJson(_notice(withPlans: false)), isNull);
      },
    );

    test('мусор не роняет и не выдумывает уведомление', () {
      for (final raw in <Object?>[
        null,
        'строка',
        <String, Object?>{},
        {'id': '', 'text': 'x', 'buttons': []},
        {'id': 'sum:1', 'text': '', 'buttons': []},
        {'id': 'sum:1', 'text': 'x', 'buttons': 'нет'},
        {
          'id': 'sum:1',
          'text': 'x',
          'buttons': [
            {'text': '', 'plan': '1m'},
            {'text': 'без кода'},
            'строка',
          ],
        },
      ]) {
        expect(AccountNotice.fromJson(raw), isNull, reason: '$raw');
      }
    });

    test('текст без пустой строки: всё — заголовок, пояснения нет', () {
      final n = AccountNotice.fromJson({
        ..._notice(),
        'text': 'Пробный закончится сегодня в 21:00 по Москве.',
      });
      expect(n!.title, 'Пробный закончится сегодня в 21:00 по Москве.');
      expect(n.body, isEmpty);
    });
  });

  group('AccountStatus.notice', () {
    test('статус с notice несёт его, без — null', () {
      final base = {'key': 'abc0394dfc2f68b5', 'active': false};
      expect(AccountStatus.fromJson(base)!.notice, isNull);
      expect(AccountStatus.fromJson({...base, 'notice': null})!.notice, isNull);
      final st = AccountStatus.fromJson({...base, 'notice': _notice()});
      expect(st!.notice?.planButtons, hasLength(3));
    });
  });
}
