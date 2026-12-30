import 'package:flutter/foundation.dart';

/// Ответы нашего API (`mgla.app/api/v1`): подписка, тарифы, счёт на оплату.
///
/// Без freezed намеренно. Кодогенерация на четырёх простых классах не экономит ничего, а диф
/// против живого апстрима держим узким — это главное правило форка.
///
/// Разбор везде ЗАЩИТНЫЙ: `null` вместо исключения. Ответ приходит по сети, и приложение,
/// падающее на неожиданном поле, ломается в единственный момент, когда человек платит деньги.
@immutable
class Plan {
  final String code;
  final int days;

  /// Сколько тариф значит в учёте сервера, в долларах. Старый сервер (до 14-10) знал только его.
  final double usd;
  final String title;

  /// Цена, которую человек видит и платит, в валюте [cur]: на русском 249 ₽, иначе $3.49.
  /// null — сервер старый и цены в валюте не прислал: показываем [usd] в долларах, как раньше.
  final double? price;

  /// 'rub' | 'usd' — валюта [price] (запрос несёт cur по языку приложения, 14-10).
  final String cur;

  final int? devices;
  final int? traffic;
  final double? rub;
  final int? stars;
  final double? lava;
  final double? balancePrice;

  const Plan({
    this.devices,
    this.traffic,
    this.rub,
    this.stars,
    this.lava,
    this.balancePrice,

    required this.code,
    required this.days,
    required this.usd,
    required this.title,
    this.price,
    this.cur = 'usd',
  });

  bool get isRub => cur == 'rub' && price != null;

  /// Цена для показа: «249 ₽» или «$3.49».
  String get priceText =>
      isRub ? formatRub(price!) : '\$${(price ?? usd).toStringAsFixed(2)}';

  /// Цена для оплаты скинами: OmniSkin считает предметы в долларах, поэтому у рублёвого тарифа
  /// рядом стоит его долларовая сумма — «249 ₽ ($2.96)», как на сайте.
  String get skinsPriceText =>
      isRub ? '$priceText (\$${usd.toStringAsFixed(2)})' : priceText;

  static Plan? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code'];
    final days = json['days'];
    if (code is! String || days is! int) return null;
    final cur = json['cur'];
    return Plan(
      devices: json['dev'] is num ? (json['dev'] as num).toInt() : null,
      traffic: json['quota_gb'] is num
          ? (json['quota_gb'] as num).toInt()
          : null,
      rub: json['rub'] is num ? (json['rub'] as num).toDouble() : null,
      stars: json['stars'] is num ? (json['stars'] as num).toInt() : null,
      lava: json['lava'] is num ? (json['lava'] as num).toDouble() : null,
      balancePrice: json['balance_price'] is num
          ? (json['balance_price'] as num).toDouble()
          : null,
      code: code,
      days: days,
      usd: (json['usd'] as num?)?.toDouble() ?? 0,
      title: json['title'] is String ? json['title'] as String : code,
      price: (json['price'] as num?)?.toDouble(),
      cur: cur is String && cur == 'rub' ? 'rub' : 'usd',
    );
  }

  static List<Plan> listFrom(Object? json) {
    if (json is! List) return const [];
    return [for (final item in json) ?Plan.fromJson(item)];
  }
}

/// «249 ₽», «1 990 ₽», «24,90 ₽» — как money.fmt_rub на сервере: копейки только когда они есть,
/// разделители — неразрывный пробел, чтобы строка не рвалась между числом и знаком.
String formatRub(double value) {
  final kop = (value.abs() * 100).round();
  final digits = '${kop ~/ 100}';
  final rest = kop % 100;
  final buf = StringBuffer(value < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  if (rest != 0) buf.write(',${'$rest'.padLeft(2, '0')}');
  buf.write(' ₽');
  return buf.toString();
}

/// Состояние доступа: ровно то, что человек и так видит в подписке.
@immutable
class AccountStatus {
  final String key;
  final bool active;
  final bool blocked;
  final DateTime? expiresAt;
  final int? daysLeft;
  final double? usedGb;
  final double? quotaGb;
  final List<Plan> plans;

  /// Способ, который целиком помещается в приложение: платим напрямую, посредника нет.
  final bool usdtEnabled;

  /// Карта. Страница оплаты принадлежит платёжной системе и открывается у неё — в приложении
  /// помещается только кнопка. Показывается, лишь когда сервер подтвердил, что платёжка
  /// настроена: кнопка, ведущая в никуда, стоит дороже отсутствующей.
  final bool cardEnabled;

  /// Монеты напрямую (сервер с 05-10): весь счёт помещается в приложение, как USDT.
  final bool coinsEnabled;

  /// Скины из Steam через OmniSkin (сервер с 06-10): как карта — страница оплаты чужая
  /// (там вход через Steam и обмен с ботом), приложение её только открывает.
  final bool skinsEnabled;

  /// Каталог монет: монета -> сети. Пусто у старого сервера — тогда остаётся путь USDT.
  final List<CoinGroup> coins;

  final TrialOffer? trial;

  /// «Итог пробного» / «VPN выключился» с тарифами (сервер с 07-12, Ф3 конверсии). null — показывать нечего.
  final AccountNotice? notice;

  final List<String>? rubMethods;
  final bool telegramLinked;
  final bool trialWaiting;
  final bool? emailLinked;
  final int? deviceLimit;
  final String? accessKind;
  bool get isTrial => trialWaiting || accessKind == 'trial';
  bool get trialEnded => !active && accessKind == 'trial_ended';
  final bool manualSkins;
  final String? currentPlan;

  bool get hasCatalog => rubMethods != null;

  bool extendedSince(AccountStatus previous) {
    if (key != previous.key || !active || trialWaiting) return false;
    final before = previous.expiresAt;
    final after = expiresAt;
    return !previous.active ||
        (after != null && before != null && after.isAfter(before));
  }

  const AccountStatus({
    this.rubMethods,
    this.telegramLinked = false,
    this.trialWaiting = false,
    this.emailLinked,
    this.deviceLimit,
    this.accessKind,
    this.manualSkins = false,
    this.currentPlan,
    required this.key,
    required this.active,
    required this.blocked,
    required this.expiresAt,
    required this.daysLeft,
    required this.usedGb,
    required this.quotaGb,
    required this.plans,
    required this.usdtEnabled,
    required this.cardEnabled,
    this.coinsEnabled = false,
    this.coins = const [],
    this.skinsEnabled = false,
    this.trial,
    this.notice,
  });

  static AccountStatus? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    if (key is! String || key.isEmpty) return null;
    final methods = json['methods'];
    final expire = json['expires_at'];
    final checkout = json['checkout'];
    final offers = checkout is Map
        ? Plan.listFrom(
            checkout['offers'],
          ).where((p) => p.devices != null && p.price != null).toList()
        : const <Plan>[];
    final catalog =
        checkout is Map && checkout['rub_methods'] is List && offers.isNotEmpty
        ? checkout
        : null;
    final plans = catalog == null ? Plan.listFrom(json['plans']) : offers;
    return AccountStatus(
      rubMethods: (catalog?['rub_methods'] as List?)
          ?.whereType<String>()
          .toList(),
      manualSkins: catalog?['manual_skins'] == true,
      trialWaiting: json['trial_waiting'] == true,
      emailLinked: catalog?['email_linked'] is bool
          ? catalog!['email_linked'] as bool
          : null,
      deviceLimit: catalog?['device_limit'] is int
          ? catalog!['device_limit'] as int
          : null,
      accessKind: catalog?['access_kind'] is String
          ? catalog!['access_kind'] as String
          : null,
      telegramLinked: catalog?['telegram'] == true,
      currentPlan: catalog?['current'] is String
          ? catalog!['current'] as String
          : null,
      key: key,
      active: json['active'] == true,
      blocked: json['blocked'] == true,
      expiresAt: expire is String ? DateTime.tryParse(expire) : null,
      daysLeft: json['days_left'] is int ? json['days_left'] as int : null,
      usedGb: (json['used_gb'] as num?)?.toDouble(),
      quotaGb: (json['quota_gb'] as num?)?.toDouble(),
      plans: plans,
      usdtEnabled: methods is Map && methods['usdt'] == true,
      cardEnabled: methods is Map && methods['card'] == true,
      coinsEnabled: methods is Map && methods['coins'] == true,
      skinsEnabled: methods is Map && methods['skins'] == true,
      coins: CoinGroup.listFrom(json['coins_catalog']),
      trial: TrialOffer.fromJson(json['trial_offer']),
      notice: AccountNotice.fromJson(json['notice'], plans),
    );
  }
}

/// Кнопка уведомления: тариф к оплате ([plan], с промокодом [promo] — его закрепляют перед оплатой)
/// или «Другие тарифы» ([plan] == null).
@immutable
class NoticeButton {
  final String text;
  final Plan? plan;
  final String? promo;

  const NoticeButton({required this.text, this.plan, this.promo});

  bool get showsPlans => plan == null;
}

/// Уведомление статуса: тот же «итог пробного» / «VPN выключился», что в боте, кабинете и мини-приложении.
///
/// Тариф кнопки приезжает целиком (поле «p»): в общем списке тарифов нет ни «75 ГБ + 2 устройства»,
/// ни цены года со скидкой. Сервер Ф2 (до 07-12) слал только код — тогда тариф ищется в [plans], а
/// кнопка с кодом, которого там нет, не показывается: кнопка без цены хуже отсутствующей.
@immutable
class AccountNotice {
  /// Меняется со сроком: закрытое уведомление не прячет следующее.
  final String id;

  /// 'sum' — пробный скоро кончится, 'off' — уже кончился.
  final String kind;
  final String text;
  final List<NoticeButton> buttons;

  const AccountNotice({
    required this.id,
    required this.kind,
    required this.text,
    required this.buttons,
  });

  /// Первый абзац — заголовок, остальное — пояснение (сервер делит их пустой строкой).
  String get title => text.split('\n\n').first.trim();

  String get body {
    final i = text.indexOf('\n\n');
    return i < 0 ? '' : text.substring(i + 2).trim();
  }

  List<NoticeButton> get planButtons => [
    for (final b in buttons)
      if (!b.showsPlans) b,
  ];

  static AccountNotice? fromJson(Object? json, [List<Plan> plans = const []]) {
    if (json is! Map) return null;
    final id = json['id'];
    final text = json['text'];
    if (id is! String || id.isEmpty || text is! String || text.isEmpty) {
      return null;
    }
    final kind = json['kind'];
    final buttons = <NoticeButton>[];
    final raw = json['buttons'];
    for (final item in raw is List ? raw : const []) {
      if (item is! Map) continue;
      final label = item['text'];
      if (label is! String || label.isEmpty) continue;
      if (item['action'] == 'plans') {
        buttons.add(NoticeButton(text: label));
        continue;
      }
      final code = item['plan'];
      if (code is! String || code.isEmpty) continue;
      final plan =
          Plan.fromJson(item['p']) ??
          plans.where((p) => p.code == code).firstOrNull;
      if (plan == null) continue;
      final promo = item['promo'];
      buttons.add(
        NoticeButton(
          text: label,
          plan: plan,
          promo: promo is String && promo.isNotEmpty ? promo : null,
        ),
      );
    }
    if (!buttons.any((b) => !b.showsPlans)) return null;
    return AccountNotice(
      id: id,
      kind: kind is String ? kind : '',
      text: text,
      buttons: buttons,
    );
  }
}

/// Способ получения пробного определяет сервер для текущего аккаунта.
/// [free] (10-11, VPN_TRIAL_FREE / Новый год): дни выдаются сразу, без кассы.
@immutable
class TrialOffer {
  final String price;
  final int days;
  final String? promo;
  final bool needTelegram;
  final bool emailTrial;
  final bool verifiedEmail;
  final bool retry;
  final bool free;

  const TrialOffer({
    required this.price,
    required this.days,
    this.promo,
    this.needTelegram = false,
    this.emailTrial = false,
    this.verifiedEmail = false,
    this.retry = false,
    this.free = false,
  });

  static TrialOffer? fromJson(Object? json) {
    if (json is! Map) return null;
    final price = switch (json['rub']) {
      final String text when text.isNotEmpty => text,
      final num value when value > 0 =>
        value == value.roundToDouble() ? '${value.round()}' : '$value',
      _ => null,
    };
    final days = json['days'];
    final free = json['free'] == true;
    if ((price == null && !free) || days is! int || days <= 0) return null;
    final promo = json['promo'];
    return TrialOffer(
      price: price ?? '0',
      days: days,
      promo: promo is String && promo.isNotEmpty ? promo : null,
      needTelegram: json['need_tg'] == true,
      emailTrial: free && json['email_trial'] == true,
      verifiedEmail: free && json['via'] == 'email',
      retry: free && (json['retry'] == true || json['rearm'] == true),
      free: free,
    );
  }
}

/// Ответ /api/v1/pay/trial: бесплатный пробный выдан сразу ([granted]) или страница оплаты ([url]).
@immutable
class TrialStart {
  final bool granted;
  final String? url;

  const TrialStart({this.granted = false, this.url});

  static TrialStart? fromJson(Map<String, dynamic> json) {
    if (json['granted'] == true) return const TrialStart(granted: true);
    final url = json['url'];
    return url is String && url.isNotEmpty ? TrialStart(url: url) : null;
  }
}

/// Сервер из GET /api/v1/servers; [available] = false — «Загружен», выбрать нельзя (08-10).
@immutable
class ServerInfo {
  final String id;
  final String cc;
  final Map<String, String> names;
  final bool available;

  /// Имя группы этого сервера в подписке («Mgla DE», с 03-11 при нескольких узлах): выбор сервера
  /// = выбор этого имени в главной группе. null — сайт групп не отдаёт (узел один), выбирать нечего.
  final String? group;

  const ServerInfo({
    required this.id,
    required this.cc,
    required this.names,
    required this.available,
    this.group,
  });

  String nameFor(String languageCode) =>
      names[languageCode] ?? names['en'] ?? cc.toUpperCase();

  static List<ServerInfo> listFrom(Object? json) {
    if (json is! List) return const [];
    final out = <ServerInfo>[];
    for (final item in json) {
      if (item is! Map) continue;
      final id = item['id'];
      final cc = item['cc'];
      if (id is! String || id.isEmpty || cc is! String || cc.length != 2) {
        continue;
      }
      final group = item['group'];
      final names = <String, String>{};
      final raw = item['name'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          final value = entry.value;
          if (entry.key is String && value is String && value.isNotEmpty) {
            names[entry.key as String] = value;
          }
        }
      }
      out.add(
        ServerInfo(
          id: id,
          cc: cc.toLowerCase(),
          names: names,
          available: item['status'] == 'ok',
          group: group is String && group.isNotEmpty ? group : null,
        ),
      );
    }
    return out;
  }
}

/// Только что заведённый аккаунт.
@immutable
class NewAccount {
  final String key;
  final String subUrl;

  /// Ссылка входа на сайт. Приходит ОДИН раз, при создании, и нигде не сохраняется: она равна
  /// паролю. Показать её человеку обязаны сразу — иначе он не узнает о ней никогда, а без неё
  /// на сайт с другого устройства уже не войти.
  final String loginUrl;
  final TrialOffer? trial;

  const NewAccount({
    required this.key,
    required this.subUrl,
    required this.loginUrl,
    this.trial,
  });

  static NewAccount? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final subUrl = json['sub_url'];
    if (key is! String || key.isEmpty || subUrl is! String) return null;
    return NewAccount(
      trial: TrialOffer.fromJson(json['trial_offer']),
      key: key,
      subUrl: subUrl,
      loginUrl: json['login_url'] is String ? json['login_url'] as String : '',
    );
  }
}

/// Счёт на оплату USDT.
@immutable
class UsdtInvoice {
  final String address;

  /// Сумма СТРОКОЙ и уже подрезанная: по ней идёт сверка с блокчейном. Округление на нашей
  /// стороне означало бы «перевёл не столько — доступ не включился».
  final String amount;
  final String network;
  final String qrPayload;

  /// Картинка QR, собранная СЕРВЕРОМ. Пусто — библиотеки на ноде нет; тогда экран показывает
  /// адрес и сумму, и это рабочий путь, а не поломка.
  final String qrSvg;
  final int minutesLeft;

  const UsdtInvoice({
    required this.address,
    required this.amount,
    required this.network,
    required this.qrPayload,
    required this.qrSvg,
    required this.minutesLeft,
  });

  static UsdtInvoice? fromJson(Object? json) {
    if (json is! Map) return null;
    final address = json['address'];
    final amount = json['amount'];
    if (address is! String || address.isEmpty || amount is! String) return null;
    return UsdtInvoice(
      address: address,
      amount: amount,
      network: json['network'] is String
          ? json['network'] as String
          : 'TRON (TRC-20)',
      qrPayload: json['qr_payload'] is String
          ? json['qr_payload'] as String
          : '',
      qrSvg: json['qr_svg'] is String ? json['qr_svg'] as String : '',
      minutesLeft: json['minutes_left'] is int
          ? json['minutes_left'] as int
          : 0,
    );
  }
}

/// Сеть одной монеты: код счёта на сервере («usdt_trc20») и подпись («TRON (TRC-20)»).
@immutable
class CoinNet {
  final String code;
  final String network;

  /// Имя картинки СЕТИ из assets/coins. Картинки лежат в приложении: тянуть их с сервера там,
  /// где сеть режут, значит показать пустые квадраты.
  final String icon;

  /// BNB: бесплатного списка входящих переводов нет — человек вставляет хеш транзакции сам.
  final bool byHash;

  const CoinNet({
    required this.code,
    required this.network,
    required this.icon,
    required this.byHash,
  });

  static CoinNet? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code'];
    if (code is! String || code.isEmpty) return null;
    final net = json['net'];
    final icon = json['icon'];
    return CoinNet(
      code: code,
      network: net is String && net.isNotEmpty ? net : code,
      icon: icon is String ? icon : '',
      byHash: json['by_hash'] == true,
    );
  }
}

/// Монета в каталоге: одна строка, сети внутри (USDT в шести сетях — это «USDT», а не шесть
/// кнопок). Порядок и названия задаёт сервер — те же, что на сайте.
@immutable
class CoinGroup {
  final String sym;
  final String name;
  final String icon;

  /// Популярные показываются сразу, остальные — под «Ещё».
  final bool popular;
  final List<CoinNet> nets;

  const CoinGroup({
    required this.sym,
    required this.name,
    required this.icon,
    required this.popular,
    required this.nets,
  });

  static CoinGroup? fromJson(Object? json) {
    if (json is! Map) return null;
    final sym = json['sym'];
    if (sym is! String || sym.isEmpty) return null;
    final raw = json['nets'];
    final nets = raw is List
        ? [for (final item in raw) ?CoinNet.fromJson(item)]
        : <CoinNet>[];
    // Монета без единой сети — это кнопка, ведущая в никуда.
    if (nets.isEmpty) return null;
    final name = json['name'];
    final icon = json['icon'];
    return CoinGroup(
      sym: sym,
      name: name is String && name.isNotEmpty ? name : sym,
      icon: icon is String ? icon : '',
      popular: json['popular'] == true,
      nets: nets,
    );
  }

  static List<CoinGroup> listFrom(Object? json) {
    if (json is! List) return const [];
    return [for (final item in json) ?CoinGroup.fromJson(item)];
  }
}

/// Счёт на оплату монетой: то же, что страница счёта на сайте.
@immutable
class CryptoInvoice {
  final int id;
  final String coin;
  final String sym;
  final String network;
  final String coinIcon;
  final String netIcon;
  final String address;

  /// Сумма СТРОКОЙ и уже подрезанная: по ней идёт сверка с блокчейном до последнего знака.
  final String amount;
  final bool byHash;
  final bool paid;
  final String qrSvg;
  final int minutesLeft;

  const CryptoInvoice({
    required this.id,
    required this.coin,
    required this.sym,
    required this.network,
    required this.coinIcon,
    required this.netIcon,
    required this.address,
    required this.amount,
    required this.byHash,
    required this.paid,
    required this.qrSvg,
    required this.minutesLeft,
  });

  static CryptoInvoice? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final address = json['address'];
    final amount = json['amount'];
    final coin = json['coin'];
    if (id is! int ||
        coin is! String ||
        address is! String ||
        address.isEmpty ||
        amount is! String ||
        amount.isEmpty) {
      return null;
    }
    String text(String field) =>
        json[field] is String ? json[field] as String : '';
    return CryptoInvoice(
      id: id,
      coin: coin,
      sym: text('sym').isEmpty ? coin.toUpperCase() : text('sym'),
      network: text('network'),
      coinIcon: text('coin_icon'),
      netIcon: text('net_icon'),
      address: address,
      amount: amount,
      byHash: json['by_hash'] == true,
      paid: json['status'] == 'paid',
      qrSvg: text('qr_svg'),
      minutesLeft: json['minutes_left'] is int
          ? json['minutes_left'] as int
          : 0,
    );
  }
}

/// Ответ «я оплатил» по монете: зачтён ли СЧЁТ и что теперь с доступом.
@immutable
class CryptoCheck {
  final bool paid;
  final AccountStatus? status;

  /// Почему хеш не зачтён (BNB): код, а не текст — языков в приложении четыре.
  final String? reason;

  const CryptoCheck({required this.paid, required this.status, this.reason});

  static CryptoCheck? fromJson(Object? json) {
    if (json is! Map) return null;
    final reason = json['reason'];
    return CryptoCheck(
      paid: json['paid'] == true,
      status: AccountStatus.fromJson(json),
      reason: reason is String && reason.isNotEmpty ? reason : null,
    );
  }
}

/// A sign-in code the TV shows; [secret] never leaves the TV and is what collects the key.
@immutable
class TvLoginStart {
  final String code;
  final String codeText;
  final String secret;
  final String url;
  final String qrSvg;
  final int expiresIn;
  final int pollEvery;

  const TvLoginStart({
    required this.code,
    required this.codeText,
    required this.secret,
    required this.url,
    required this.qrSvg,
    required this.expiresIn,
    required this.pollEvery,
  });

  static TvLoginStart? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code'];
    final secret = json['secret'];
    final url = json['url'];
    if (code is! String ||
        code.isEmpty ||
        secret is! String ||
        url is! String) {
      return null;
    }
    final codeText = json['code_text'];
    final expiresIn = json['expires_in'];
    final pollEvery = json['poll_every'];
    return TvLoginStart(
      code: code,
      codeText: codeText is String && codeText.isNotEmpty ? codeText : code,
      secret: secret,
      url: url,
      qrSvg: json['qr_svg'] is String ? json['qr_svg'] as String : '',
      expiresIn: expiresIn is int && expiresIn > 0 ? expiresIn : 600,
      pollEvery: pollEvery is int && pollEvery > 0 ? pollEvery : 3,
    );
  }
}

/// `wait`, `done` (with [key]), `expired` or `bad`.
@immutable
class TvPoll {
  final String state;
  final String? key;

  const TvPoll({required this.state, this.key});

  bool get done => state == 'done' && key != null;

  static TvPoll? fromJson(Object? json) {
    if (json is! Map) return null;
    final state = json['state'];
    if (state is! String || state.isEmpty) return null;
    final key = json['key'];
    return TvPoll(
      state: state,
      key: key is String && key.isNotEmpty ? key : null,
    );
  }
}
