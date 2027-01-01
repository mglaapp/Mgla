import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:url_launcher/url_launcher.dart';

String planTerm(AppLocalizations l, Plan plan) => switch (plan.days) {
  30 => l.planMonth,
  90 => l.planQuarter,
  365 => l.planYear,
  _ => plan.title,
};

class PaymentMethodView extends ConsumerStatefulWidget {
  final AccountStatus status;
  final Plan plan;
  final String accessKey;

  final Future<bool> Function(BuildContext)? onUsdt;
  final Future<Result<AccountStatus>> Function(String)? fetchStatus;
  final Future<Result<String>> Function(String, Plan, String, num)?
  startPayment;
  final Future<bool> Function(Uri)? openLink;

  const PaymentMethodView({
    this.onUsdt,
    this.fetchStatus,
    this.startPayment,
    this.openLink,
    super.key,
    required this.status,
    required this.plan,
    required this.accessKey,
  });

  @override
  ConsumerState<PaymentMethodView> createState() => _PaymentMethodViewState();
}

class _PaymentMethodViewState extends ConsumerState<PaymentMethodView> {
  /// С какой ширины способы встают в ряд, как на сайте (просьба владельца 06-10).
  static const _rowBreakpoint = 900.0;

  bool _busy = false;
  bool _showRest = false;

  late final AppLifecycleListener _lifecycle;
  late bool _linked = widget.status.telegramLinked;
  Timer? _retry;
  int _remaining = 0;
  bool _waiting = false;
  bool _checking = false;
  bool _binding = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_check()),
      onHide: () => _retry?.cancel(),
    );
  }

  @override
  void dispose() {
    _retry?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check({bool manual = false}) async {
    if (!_waiting || _checking || _busy) return;
    _retry?.cancel();
    setState(() => _checking = true);
    try {
      final result = await (widget.fetchStatus ?? request.accountStatus)(
        widget.accessKey,
      );
      if (!mounted || !_waiting || ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final status = result.data;
      final l = context.appLocalizations;
      if (status != null && status.extendedSince(widget.status)) {
        _waiting = false;
        dialogs.showNotifier(l.payUpdated, level: MessageLevel.info);
        Navigator.of(context).pop(true);
      } else if (_binding && status?.telegramLinked == true) {
        setState(() {
          _linked = true;
          _waiting = false;
          _binding = false;
          _hint = null;
        });
      } else if (manual) {
        setState(
          () => _hint = result.isError
              ? l.errNetwork
              : (_binding ? l.payBindHint : l.payWaiting),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _checking = false);
        _schedule();
      }
    }
  }

  void _schedule() {
    _retry?.cancel();
    if (!_waiting || _remaining <= 0) return;
    _retry = Timer(const Duration(seconds: 5), () {
      _remaining--;
      unawaited(_check());
    });
  }

  Future<void> _start(String method, num expected) async {
    if (_busy || _checking) return;
    setState(() => _busy = true);
    try {
      final bind =
          !_linked &&
          (method == 'stars' ||
              (method == 'skins' && widget.status.manualSkins));
      final result = bind
          ? await request.bindTelegram(widget.accessKey)
          : await (widget.startPayment ?? request.startPayment)(
              widget.accessKey,
              widget.plan,
              method,
              expected,
            );
      if (!mounted) return;
      if (result.isError) return complainPayment(context, result.message);
      final uri = Uri.tryParse(result.data!);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        return complainPayment(context, 'method_off');
      }
      final opened =
          await (widget.openLink?.call(uri) ??
              launchUrl(uri, mode: LaunchMode.externalApplication));
      if (!mounted) return;
      if (!opened) return complainPayment(context, 'method_off');
      setState(() {
        _binding = bind;
        _waiting = true;
        _remaining = 12;
        _hint = bind ? context.appLocalizations.payBindHint : null;
      });
      _schedule();
    } catch (_) {
      if (mounted) complainPayment(context, 'method_off');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _usdt() async {
    setState(() => _busy = true);
    try {
      final paid = await widget.onUsdt!(context);
      if (paid && mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Карта уходит в браузер целиком: страница оплаты принадлежит платёжной системе.
  Future<void> _payCard() async {
    setState(() => _busy = true);
    final result = await request.createCardPayment(
      widget.accessKey,
      widget.plan.code,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.isError) return complainPayment(context, result.message);
    await dialogs.openUrl(result.data!);
  }

  /// Скины — тоже в браузер: страница OmniSkin, там вход через Steam и обмен с ботом. Тариф
  /// включится, когда обмен примут; статус экран подписки перечитает при возврате.
  Future<void> _paySkins() async {
    setState(() => _busy = true);
    final result = await request.createSkinsPayment(
      widget.accessKey,
      widget.plan.code,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.isError) return complainPayment(context, result.message);
    await dialogs.openUrl(result.data!);
  }

  Future<void> _payCoin(CoinNet net) async {
    _retry?.cancel();
    setState(() => _busy = true);
    final result = await request.createCryptoInvoice(
      widget.accessKey,
      widget.plan.code,
      net.code,
      expected: widget.status.hasCatalog ? widget.plan.price : null,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.isError) return complainPayment(context, result.message);
    final paid = await BaseNavigator.push<bool>(
      context,
      CryptoPayView(invoice: result.data!, accessKey: widget.accessKey),
    );
    if (paid == true && mounted) {
      Navigator.of(context).pop(true);
    } else if (mounted) {
      _schedule();
    }
  }

  /// Монета с одной сетью — сразу счёт; с несколькими — короткий выбор сети.
  Future<void> _pickCoin(CoinGroup group) async {
    if (group.nets.length == 1) return _payCoin(group.nets.first);
    final net = await showDialog<CoinNet>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Row(
          children: [
            CoinIcon(group.icon, size: 26),
            const SizedBox(width: 10),
            Text(group.sym),
          ],
        ),
        children: [
          for (final net in group.nets)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(net),
              child: Row(
                children: [
                  CoinIcon(net.icon, size: 22),
                  const SizedBox(width: 12),
                  Expanded(child: Text(net.network)),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
        ],
      ),
    );
    if (net != null && mounted) await _payCoin(net);
  }

  /// Одна форма для всех способов: заголовок, значки, пара строк и кнопка обычного размера
  /// снизу. Растянутая во всю ширину кнопка при двух строках текста выглядела плакатом
  /// (скрин владельца 06-10). В ряду (fill) кнопки выравниваются по низу.
  Widget _method({
    required String title,
    List<Widget> chips = const [],
    required String text,
    required Widget action,
    Widget? extra,
    bool accent = false,
    required bool fill,
  }) {
    final scheme = context.colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accent ? scheme.primary : scheme.outlineVariant,
          width: accent ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Text(title, style: context.textTheme.titleMedium?.toBold),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: chips),
          ],
          const SizedBox(height: 10),
          Text(
            text,
            style: context.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          ?extra,
          if (fill) const Spacer() else const SizedBox(height: 16),
          if (fill) const SizedBox(height: 16),
          action,
        ],
      ),
    );
  }

  bool get _usdtAvailable =>
      widget.onUsdt != null &&
      widget.status.usdtEnabled &&
      (!widget.status.coinsEnabled ||
          !widget.status.coins.any(
            (g) => g.nets.any((n) => n.code == 'usdt_trc20'),
          ));

  bool get _direct =>
      widget.status.hasCatalog &&
      (widget.status.rubMethods!.isNotEmpty ||
          widget.plan.lava != null ||
          widget.plan.stars != null ||
          widget.plan.balancePrice != null ||
          _usdtAvailable);

  Widget _directBlock(bool fill) {
    final l = context.appLocalizations;
    final plan = widget.plan;
    final methods = widget.status.rubMethods!;
    final rub = plan.rub;
    final lava = plan.lava;
    final stars = plan.stars;
    final credit = plan.balancePrice;
    final disabled = _busy || _checking;
    Widget button(
      String method,
      String label,
      num price, {
      bool primary = false,
    }) {
      final onTap = disabled ? null : () => _start(method, price);
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: primary
            ? FilledButton(onPressed: onTap, child: Text(label))
            : OutlinedButton(onPressed: onTap, child: Text(label)),
      );
    }

    return _method(
      title: l.payMethodsTitle,
      accent: true,
      fill: fill,
      text: l.payExternalInfo,
      action: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rub != null && methods.contains('sbp'))
            button(
              'sbp',
              '${l.paySbpDirect} · ${formatRub(rub)}',
              rub,
              primary: true,
            ),
          if (rub != null && methods.contains('card'))
            button('card', '${l.payRuCard} · ${formatRub(rub)}', rub),
          if (lava != null)
            button(
              'lava',
              '${l.payIntlCard} · \$${lava.toStringAsFixed(2)}',
              lava,
            ),
          if (stars != null)
            button('stars', '${l.payStarsDirect} · $stars ★', stars),
          if (stars != null && !_linked)
            Text(l.payBindHint, style: context.textTheme.bodySmall),
          if (credit != null)
            button(
              'balance',
              '${l.payCredit} · ${plan.isRub ? formatRub(credit) : '\$${credit.toStringAsFixed(2)}'}',
              credit,
            ),
          if (_usdtAvailable)
            OutlinedButton(
              onPressed: disabled ? null : _usdt,
              child: Text(l.payUsdt),
            ),
        ],
      ),
    );
  }

  Widget _cardBlock(bool fill) {
    final l = context.appLocalizations;
    return _method(
      title: l.payCardSbp,
      accent: true,
      fill: fill,
      chips: const [
        _Chip('МИР', background: Color(0xFF0F754E)),
        _Chip('СБП', background: Color(0xFF5B57A2)),
        _Chip('Visa'),
        _Chip('Mastercard'),
      ],
      text: l.payCardSbpDesc,
      action: FilledButton.icon(
        onPressed: _busy ? null : _payCard,
        icon: const Icon(Icons.credit_card, size: 18),
        label: Text(l.payCardSbpButton),
      ),
    );
  }

  Widget _skinsBlock(bool fill) {
    final l = context.appLocalizations;
    return _method(
      title: l.paySkins,
      fill: fill,
      chips: const [_Chip('CS2'), _Chip('Dota 2'), _Chip('Rust'), _Chip('TF2')],
      text: widget.status.manualSkins
          ? '${l.payManualInfo(widget.plan.skinsPriceText)}${_linked ? '' : ' ${l.payBindHint}'}'
          : l.paySkinsDesc(widget.plan.skinsPriceText),
      action: OutlinedButton.icon(
        onPressed: _busy || _checking
            ? null
            : widget.status.hasCatalog
            ? () => _start('skins', widget.plan.price!)
            : _paySkins,
        icon: const Icon(Icons.inventory_2_outlined, size: 18),
        label: Text(
          widget.status.manualSkins ? l.payRequest : l.paySkinsButton,
        ),
      ),
    );
  }

  /// Плитка монеты: значок, тикер и одна короткая строка — сеть или «6 сетей».
  Widget _coinTile(CoinGroup group, double width) {
    final l = context.appLocalizations;
    final scheme = context.colorScheme;
    final single = group.nets.length == 1;
    return SizedBox(
      width: width,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy ? null : () => _pickCoin(group),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                CoinIcon(group.icon, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.sym,
                        style: context.textTheme.titleSmall?.toBold,
                      ),
                      Text(
                        single
                            ? group.nets.first.network
                            : l.networksCount(group.nets.length),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!single)
                  Icon(
                    Icons.expand_more,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// [inner] — ширина содержимого карточки: плитки считаются от неё заранее. LayoutBuilder тут
  /// нельзя — в ряду карточки меряются IntrinsicHeight, а LayoutBuilder своих размеров не отдаёт.
  Widget _cryptoBlock(List<CoinGroup> coins, bool fill, double inner) {
    final l = context.appLocalizations;
    final top = coins.where((group) => group.popular).toList();
    final rest = coins.where((group) => !group.popular).toList();
    final shown = [
      ...(top.isEmpty ? rest : top),
      if (_showRest && top.isNotEmpty) ...rest,
    ];
    const gap = 8.0;
    final cols = (inner / 150).floor().clamp(1, 3);
    final width = ((inner - gap * (cols - 1)) / cols).floorToDouble();
    final grid = Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [for (final group in shown) _coinTile(group, width)],
    );
    return _method(
      title: l.cryptocurrency,
      fill: fill,
      text: l.cryptoDesc,
      extra: Padding(padding: const EdgeInsets.only(top: 14), child: grid),
      action: top.isNotEmpty && rest.isNotEmpty
          ? TextButton.icon(
              onPressed: () => setState(() => _showRest = !_showRest),
              icon: Icon(_showRest ? Icons.expand_less : Icons.expand_more),
              label: Text(
                _showRest
                    ? l.moreCoins
                    : '${l.moreCoins}: ${rest.map((group) => group.sym).join(', ')}',
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final status = widget.status;
    final coins = status.coinsEnabled ? status.coins : const <CoinGroup>[];
    return BaseScaffold(
      title: l.choosePayment,
      body: LayoutBuilder(
        builder: (_, constraints) {
          final count = [
            _direct || status.cardEnabled,
            coins.isNotEmpty,
            status.skinsEnabled,
          ].where((on) => on).length;
          // В ряд — только когда есть что ставить рядом: один способ в «ряду» растягивался бы
          // под высоту, которой у прокрутки нет (поймано тестом блока подписки 06-10).
          final row = constraints.maxWidth >= _rowBreakpoint && count > 1;
          final content = (constraints.maxWidth - 40).clamp(
            0.0,
            row ? 1080.0 : 560.0,
          );
          final column = row ? (content - 14 * (count - 1)) / count : content;
          final blocks = [
            if (_direct)
              _directBlock(row)
            else if (status.cardEnabled)
              _cardBlock(row),
            if (coins.isNotEmpty) _cryptoBlock(coins, row, column - 38),
            if (status.skinsEnabled) _skinsBlock(row),
          ];
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: row ? 1080 : 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    Text(
                      status.hasCatalog
                          ? '${planTerm(l, widget.plan)} — ${widget.plan.priceText}'
                          : '${widget.plan.title} — ${widget.plan.priceText}',
                      style: context.textTheme.headlineSmall?.toBold,
                    ),
                    if (status.hasCatalog)
                      Text(
                        '${widget.plan.traffic == null ? l.planUnlimited : '${widget.plan.traffic} ${l.planGb}'} · ${l.planDevices} × ${widget.plan.devices}',
                      ),
                    if (_waiting) ...[
                      if (_hint != null) Text(_hint!),
                      TextButton.icon(
                        onPressed: _checking || _busy
                            ? null
                            : () => _check(manual: true),
                        icon: const Icon(Icons.refresh),
                        label: Text(l.payRefresh),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (row)
                      // Ряд одной высоты: кнопки по низу, как на сайте.
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < blocks.length; i++) ...[
                              if (i > 0) const SizedBox(width: 14),
                              Expanded(child: blocks[i]),
                            ],
                          ],
                        ),
                      )
                    else
                      for (var i = 0; i < blocks.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        blocks[i],
                      ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Счёт на оплату монетой: QR, точная сумма, адрес, сеть и «Я оплатил».
///
/// Сумма и адрес — с копированием, а не только текстом: ручной ввод суммы — главный источник
/// «перевёл не столько, доступ не включился». Возвращает true, когда счёт зачтён.
class CryptoPayView extends ConsumerStatefulWidget {
  final CryptoInvoice invoice;
  final String accessKey;

  const CryptoPayView({
    super.key,
    required this.invoice,
    required this.accessKey,
  });

  @override
  ConsumerState<CryptoPayView> createState() => _CryptoPayViewState();
}

class _CryptoPayViewState extends ConsumerState<CryptoPayView> {
  final _hash = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _hash.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    final invoice = widget.invoice;
    final result = invoice.byHash
        ? await request.claimCryptoHash(
            widget.accessKey,
            invoice.id,
            _hash.text.trim(),
          )
        : await request.checkCryptoPayment(widget.accessKey, invoice.id);
    if (!mounted) return;
    setState(() => _busy = false);
    final l = context.appLocalizations;
    if (result.isError) return complainPayment(context, result.message);
    if (result.data!.paid) {
      dialogs.showNotifier(l.paymentReceived, level: MessageLevel.info);
      Navigator.of(context).pop(true);
      return;
    }
    // «Не видно» — не отказ: перевод в сети идёт минутами. Для хеша — своя причина.
    dialogs.showNotifier(
      invoice.byHash ? l.errHashNotAccepted : l.paymentNotSeen,
    );
  }

  Widget _row(String label, String value, {Widget? leading}) {
    return DecorationListItem(
      leading: leading,
      title: Text(label),
      subtitle: TooltipLabel(value),
      trailing: IconButton(
        tooltip: context.appLocalizations.copy,
        icon: const Icon(Icons.copy),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) dialogs.showNotifier(context.appLocalizations.copy);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final invoice = widget.invoice;
    final muted = context.textTheme.bodySmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
    );
    return BaseScaffold(
      title: '${l.pay} ${invoice.sym}',
      body: Padding(
        padding: kMaterialListPadding.copyWith(top: 16, bottom: 16),
        child: ListView(
          children: [
            if (invoice.qrSvg.isNotEmpty) ...[
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  color: Colors.white,
                  child: SvgPicture.string(
                    invoice.qrSvg,
                    width: 200,
                    height: 200,
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(l.payExact, style: muted),
            const SizedBox(height: 8),
            generateSectionV3(
              title: '${l.pay} ${invoice.sym}',
              items: [
                _row(
                  l.usdtAmount,
                  '${invoice.amount} ${invoice.sym}',
                  leading: CoinIcon(invoice.coinIcon, size: 28),
                ),
                _row(l.usdtAddress, invoice.address),
                DecorationListItem(
                  leading: CoinIcon(invoice.netIcon, size: 22),
                  title: Text(l.usdtNetwork),
                  subtitle: TooltipLabel(invoice.network),
                ),
                DecorationListItem(
                  title: Text(l.minutesLeftLabel),
                  subtitle: TooltipLabel('${invoice.minutesLeft}'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text('• ${l.networkOnlyWarn}', style: muted),
            const SizedBox(height: 4),
            Text('• ${l.payExchangeWarn}', style: muted),
            const SizedBox(height: 16),
            if (invoice.byHash) ...[
              TextField(
                controller: _hash,
                enabled: !_busy,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: l.txHashLabel,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _check,
                icon: const Icon(Icons.done),
                label: Text(invoice.byHash ? l.checkTransfer : l.iPaid),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Значок монеты или сети из assets/coins. Имя не из набора — кружок с буквой, а не пустота:
/// сервер может прислать монету новее этого выпуска приложения.
class CoinIcon extends StatelessWidget {
  /// Картинки, которые лежат в приложении (assets/coins). Список явный: проверка
  /// «есть ли файл» во время работы стоила бы чтения ассетов на каждый кадр.
  static const known = {
    'arb', 'base', 'bnb', 'btc', 'doge', 'eth', 'ltc', 'pol', 'sol', 'ton', //
    'trx', 'usdc', 'usdt', 'xrp',
  };

  final String name;
  final double size;

  const CoinIcon(this.name, {super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    if (known.contains(name)) {
      return SvgPicture.asset(
        'assets/coins/$name.svg',
        width: size,
        height: size,
      );
    }
    return CircleAvatar(
      radius: size / 2,
      child: Text(
        name.isEmpty ? '?' : name.substring(0, 1).toUpperCase(),
        style: TextStyle(fontSize: size * 0.45),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String text;
  final Color? background;

  const _Chip(this.text, {this.background});

  @override
  Widget build(BuildContext context) {
    final filled = background != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: filled
            ? null
            : Border.all(color: context.colorScheme.outlineVariant),
      ),
      child: Text(
        text,
        style: context.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: filled ? Colors.white : context.colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// Отказ по самому коду (истёк, уже потрачен), а не сбой связи.
bool promoRefused(String code) =>
    code.startsWith('promo_') || code.startsWith('discount_');

/// Отказ сервера кодом -> текст на языке приложения (код один, языков четыре).
String serverErrorText(AppLocalizations l, String code) => switch (code) {
  'price_changed' || 'bad_plan' => l.payChanged,
  'need_tg' => l.payBindHint,
  'method_off' => l.payUnavailable,
  'unknown_key' => l.errUnknownKey,
  'usdt_off' => l.errUsdtOff,
  'card_off' => l.errCardOff,
  'coins_off' || 'coins_error' || 'bad_coin' => l.errCoinsOff,
  'skins_off' => l.errSkinsOff,
  'trial_off' => l.errTrialOff,
  'trial_used' || 'promo_trial_used' => l.errTrialUsed,
  'trial_need_tg' => l.errTrialNeedTelegram,
  'tg_off' => l.errTgOff,
  'too_many' => l.errTooMany,
  'promo_unknown' => l.promoErrUnknown,
  'promo_used' || 'promo_used_tg' || 'discount_used' => l.promoErrUsed,
  'promo_paid' => l.promoErrPaid,
  'promo_off' || 'promo_refused' || 'discount_expired' => l.promoErrOff,
  'discount_not_yet' => l.promoErrNotYet,
  'tv_unknown' => l.errTvUnknown,
  'tv_expired' => l.errTvExpired,
  'tv_busy' => l.errTvBusy,
  'bound' || 'bind_late' => l.errBindOnSite,
  _ => l.errNetwork,
};

void complainPayment(BuildContext context, String code) {
  dialogs.showNotifier(
    serverErrorText(context.appLocalizations, code),
    level: MessageLevel.error,
  );
}
