import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/profiles/access_key.dart';
import 'package:fl_clash/views/subscription_pay.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Ключ нашей подписки: сначала выбранный профиль, потом любой наш.
///
/// Человек мог добавить и чужую подписку, и спрашивать наш сервер о чужом ключе незачем —
/// [accessKeyOf] такие и отсеивает. Одна функция на экран подписки и блок на главном: два
/// разных правила выбора ключа показали бы на двух экранах два разных срока.
String? ourAccessKey(ProfilesState state) {
  final ordered = [
    ...state.profiles.where((profile) => profile.id == state.currentProfileId),
    ...state.profiles,
  ];
  for (final profile in ordered) {
    final key = accessKeyOf(profile.url);
    if (key != null) return key;
  }
  return null;
}

/// Доступные способы определяет сервер.
bool hasPaymentMethodScreen(AccountStatus status) =>
    status.cardEnabled ||
    status.skinsEnabled ||
    status.plans.any(
      (p) => p.lava != null || p.stars != null || p.balancePrice != null,
    ) ||
    (status.coinsEnabled && status.coins.isNotEmpty);

/// Можно ли заплатить внутри приложения хоть чем-то; нет — остаётся сайт.
bool canPayInApp(AccountStatus status) =>
    status.usdtEnabled || hasPaymentMethodScreen(status);

/// Оплата тарифа: карта РФ / СБП и монеты — на экране выбора; старый сервер без монет и без
/// карты — прежний путь USDT; не настроено ничего — сайт.
///
/// Одна дорога для экрана подписки и блока на главном: вторая копия разошлась бы с первой
/// ровно на том способе, который добавят следующим. Возвращается после возврата человека —
/// вызывающий перечитывает статус: карта подтверждается уведомлением платёжки, а не здесь.
Future<void> openPayment(
  BuildContext context,
  AccountStatus status,
  Plan plan,
  String accessKey,
) async {
  if (hasPaymentMethodScreen(status)) {
    await BaseNavigator.push<bool>(
      context,
      PaymentMethodView(
        status: status,
        plan: plan,
        accessKey: accessKey,
        onUsdt: (ctx) => openUsdt(ctx, status, plan, accessKey),
      ),
    );
    return;
  }
  if (!status.usdtEnabled) {
    await dialogs.openUrl(accountUrl);
    return;
  }
  await openUsdt(context, status, plan, accessKey);
}

Future<bool> openUsdt(
  BuildContext context,
  AccountStatus status,
  Plan plan,
  String accessKey,
) async {
  final result = await request.createUsdtInvoice(
    accessKey,
    plan.code,
    expected: status.hasCatalog ? plan.price : null,
  );
  if (!context.mounted) return false;
  if (result.isError) {
    complainPayment(context, result.message);
    return false;
  }
  return await BaseNavigator.push<bool>(
        context,
        _UsdtPayView(
          invoice: result.data!,
          accessKey: accessKey,
          before: status,
        ),
      ) ??
      false;
}

const _pagePadding = EdgeInsets.fromLTRB(12, 8, 12, 24);

/// Уведомления, закрытые человеком в этом запуске. id меняется со сроком — следующее не спрячется.
final dismissedNotices = <String>{};

/// Уведомление, которое стоит показать: есть и не закрыто.
AccountNotice? visibleNotice(AccountStatus? status) {
  final notice = status?.notice;
  return notice == null || dismissedNotices.contains(notice.id) ? null : notice;
}

String? linkedHint(BuildContext context, AccountStatus status) {
  final l = context.appLocalizations;
  final ways = [
    if (status.emailLinked == true) l.emailShort,
    if (status.telegramLinked) 'Telegram',
  ];
  return ways.isEmpty ? null : l.recoverAccessLinked(ways.join(', '));
}

/// Кнопка тарифа из уведомления (Ф3, 07-12): промокод кнопки закрепляется ДО оплаты — тем же запросом,
/// что окно промокода; сервер отвечает свежим статусом. Отказ (скидка истекла или уже израсходована)
/// не обрывает покупку, но и не показывает цену, которой не будет: оплата идёт по полной цене того же
/// срока из общего списка, с причиной на экране; сбой связи обрывает. Одна дорога для экрана и плитки.
Future<void> openNoticePlan(
  BuildContext context,
  AccountStatus status,
  NoticeButton button,
  String accessKey, {
  Future<Result<AccountStatus>> Function(String key, String code)? redeem,
}) async {
  var plan = button.plan;
  if (plan == null) return;
  var current = status;
  final promo = button.promo;
  if (promo != null) {
    final result = await (redeem ?? request.redeemPromo)(accessKey, promo);
    if (!context.mounted) return;
    if (result.isSuccess) {
      current = result.data!;
    } else {
      complainPayment(context, result.message);
      if (!promoRefused(result.message)) return;
      final code = plan.code;
      plan = status.plans.where((p) => p.code == code).firstOrNull;
      if (plan == null) return;
    }
  }
  if (current.hasCatalog) {
    final code = plan.code;
    plan = current.plans.where((p) => p.code == code).firstOrNull;
    if (plan == null) return complainPayment(context, 'bad_plan');
  }
  if (!canPayInApp(current)) {
    await dialogs.openUrl(accountUrl);
    return;
  }
  await openPayment(context, current, plan, accessKey);
}

/// Пробный: без телеграма — сперва бот привязки (сервер даёт пробный один на телеграм); платный —
/// страница платёжки в браузере; бесплатный (10-11) — дни сразу, браузер не нужен. Вызывающий
/// перечитывает статус после возврата.
Future<void> openTrial(
  BuildContext context,
  WidgetRef ref,
  TrialOffer trial,
  String accessKey,
) async {
  if (trial.needTelegram) {
    final link = await request.bindTelegram(accessKey);
    if (!context.mounted) return;
    if (link.isError) return complainPayment(context, link.message);
    await dialogs.openUrl(link.data!);
    return;
  }
  final result = await request.createTrialPayment(
    accessKey,
    email: trial.verifiedEmail,
  );
  if (!context.mounted) return;
  if (result.isError) return complainPayment(context, result.message);
  final start = result.data!;
  if (start.granted) {
    dialogs.showNotifier(
      context.appLocalizations.trialGranted,
      level: MessageLevel.success,
    );
    await refreshAccountProfile(ref, accessKey);
    return;
  }
  await dialogs.openUrl(start.url!);
}

/// Перечитать профиль аккаунта, когда доступ появился (пробный, оплата на сайте).
///
/// Неоплаченному наш сервер отдаёт профиль-заглушку с одной нерабочей точкой (10-11: иначе на 403
/// профиль не вставал и ключ терялся). Серверы приходят только со следующим чтением подписки —
/// без этого человек получил бы дни и подключался бы к заглушке до часового обновления.
Future<void> refreshAccountProfile(WidgetRef ref, String accessKey) async {
  final profile = ref
      .read(profilesStateProvider)
      .profiles
      .where((p) => accessKeyOf(p.url) == accessKey)
      .firstOrNull;
  if (profile == null) return;
  try {
    await ref.read(profilesActionProvider.notifier).updateProfile(profile);
  } catch (e) {
    commonPrint.log(
      'profile refresh after access ${compactError(e)}',
      logLevel: LogLevel.warning,
    );
  }
}

/// Доступ только что появился: был ответ «не оплачен», теперь «оплачен».
bool accessJustAppeared(AccountStatus? before, AccountStatus? now) =>
    before != null && !before.active && now != null && now.active;

String _gigabytes(double value) =>
    value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1);

String trialOfferText(BuildContext context, TrialOffer trial) {
  final l = context.appLocalizations;
  if (trial.retry) return '${l.trialAgain} · ${l.daysCount(trial.days)}';
  if (trial.free) return l.trialFreeOffer(l.daysCount(trial.days));
  return l.trialOffer(l.daysCount(trial.days), trial.price);
}

/// Завести аккаунт: профиль ставится сразу, ссылка входа показывается сразу.
///
/// Показать её обязательно и именно здесь: аккаунт из приложения ни к чему не привязан, и
/// человек, потерявший ссылку, теряет вход на сайт навсегда. Приложение её не хранит —
/// хранить ссылку входа значит хранить пароль.
///
/// Карточка с кнопкой исчезает, как только встаёт профиль, поэтому навигатор и действия берутся до
/// первого ожидания: по её context экран со ссылкой уже не открылся бы.
Future<void> createAccountFlow(
  BuildContext context,
  WidgetRef ref, {
  Future<Result<NewAccount>> Function()? create,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final profiles = ref.read(profilesActionProvider.notifier);
  final page = ref.read(currentPageLabelProvider.notifier);
  final result = await (create ?? request.createAccount)();
  if (!navigator.mounted) return;
  if (result.isError) {
    return complainPayment(navigator.context, result.message);
  }
  final account = result.data!;
  await profiles.addAccountProfile(account.subUrl);
  if (!navigator.mounted) return;
  navigator.popUntil((route) => route.isFirst);
  page.toPage(PageLabel.dashboard);
  // Не окно со ссылкой, а экран возврата доступа: почта и телеграм вперёд, ссылка последней.
  // Показать ссылку первой значит предложить как основной способ то, что равно паролю.
  await BaseNavigator.push(
    navigator.context,
    RecoveryView(
      accessKey: account.key,
      loginUrl: account.loginUrl,
      subUrl: account.subUrl,
      trial: account.trial,
    ),
  );
}

class PlanSelector extends StatefulWidget {
  final AccountStatus status;
  final ValueChanged<Plan>? onSelect;
  final VoidCallback? onPromo;

  const PlanSelector({
    super.key,
    required this.status,
    this.onSelect,
    this.onPromo,
  });

  @override
  State<PlanSelector> createState() => _PlanSelectorState();
}

class _PlanSelectorState extends State<PlanSelector> {
  String? _choice;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final plans = widget.status.plans;
    if (plans.isEmpty) return const SizedBox.shrink();
    final chosen =
        plans
            .where((p) => p.code == (_choice ?? widget.status.currentPlan))
            .firstOrNull ??
        plans.first;
    final variants = plans.where((p) => p.traffic == chosen.traffic);
    final devices = variants.map((p) => p.devices).toSet().toList();
    final traffic = plans.map((p) => p.traffic).toSet().toList();
    final enabled = widget.onSelect != null;
    final terms = variants.where((p) => p.devices == chosen.devices).toList();
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide = box.maxWidth >= 600 * scale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _options(
              wide: wide,
              icon: Icons.data_usage_outlined,
              title: l.planTraffic,
              labels: [
                for (final gb in traffic)
                  gb == null ? l.planUnlimited : '$gb ${l.planGb}',
              ],
              selected: traffic.indexOf(chosen.traffic),
              onChanged: (index) {
                final gb = traffic[index];
                final group = plans.where((p) => p.traffic == gb);
                final next =
                    group
                        .where((p) => p.devices == chosen.devices)
                        .firstOrNull ??
                    group.first;
                setState(() => _choice = next.code);
              },
            ),
            const SizedBox(height: 12),
            _options(
              wide: wide,
              icon: Icons.devices_outlined,
              title: l.planDevices,
              labels: [for (final count in devices) '$count'],
              selected: devices.indexOf(chosen.devices),
              onChanged: (index) {
                final count = devices[index];
                setState(
                  () => _choice = variants
                      .firstWhere((p) => p.devices == count)
                      .code,
                );
              },
            ),
            const SizedBox(height: 20),
            if (wide && terms.length <= 3)
              Row(
                spacing: 12,
                children: [
                  for (final plan in terms)
                    Expanded(child: _term(plan, wide: true)),
                ],
              )
            else
              Column(
                spacing: 8,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final plan in terms) _term(plan, wide: false)],
              ),
            if (widget.onPromo != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _PromoButton(onPressed: enabled ? widget.onPromo : null),
              ),
          ],
        );
      },
    );
  }

  Widget _options({
    required bool wide,
    required IconData icon,
    required String title,
    required List<String> labels,
    required int selected,
    required ValueChanged<int> onChanged,
  }) {
    final colors = context.colorScheme;
    final heading = Row(
      children: [
        Icon(icon, size: 18, color: colors.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: context.textTheme.labelLarge)),
      ],
    );
    final controls = Row(
      spacing: 6,
      children: [
        for (final (index, label) in labels.indexed)
          Expanded(
            child: Semantics(
              selected: index == selected,
              child: TextButton(
                style: TextButton.styleFrom(
                  shape: AppShape.md,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 10,
                  ),
                  backgroundColor: index == selected
                      ? colors.primary
                      : colors.surfaceContainerHigh,
                  foregroundColor: index == selected
                      ? colors.onPrimary
                      : colors.onSurface,
                ),
                onPressed: widget.onSelect == null
                    ? null
                    : () => onChanged(index),
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
          ),
      ],
    );
    return wide
        ? Row(
            children: [
              SizedBox(width: 156, child: heading),
              Expanded(child: controls),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [heading, controls],
          );
  }

  Widget _term(Plan plan, {required bool wide}) {
    final colors = context.colorScheme;
    final label = Text(planTerm(context.appLocalizations, plan));
    final price = Text(
      plan.priceText,
      style:
          (wide
                  ? context.textTheme.headlineSmall
                  : context.textTheme.titleMedium)
              ?.copyWith(
                fontWeight: FontWeight.w700,
                color: widget.onSelect == null ? null : colors.onSurface,
              ),
    );
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        shape: wide ? AppShape.lg : AppShape.md,
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.onSurfaceVariant,
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: wide ? 18 : 14),
        minimumSize: const Size(0, 56),
      ),
      onPressed: widget.onSelect == null ? null : () => widget.onSelect!(plan),
      child: Row(
        children: [
          if (wide)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [label, price],
              ),
            )
          else ...[
            Expanded(child: label),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: price,
              ),
            ),
          ],
          const SizedBox(width: 10),
          CircleAvatar(
            radius: 16,
            backgroundColor: colors.primaryContainer,
            foregroundColor: colors.onPrimaryContainer,
            child: const Icon(Icons.arrow_forward_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _PromoButton extends StatelessWidget {
  final VoidCallback? onPressed;
  const _PromoButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      icon: const Icon(Icons.confirmation_number_outlined, size: 18),
      label: Text(context.appLocalizations.havePromoCode),
      onPressed: onPressed,
    );
  }
}

/// Подписка целиком в приложении: срок, трафик, покупка и продление.
///
/// ЗАЧЕМ ЭКРАН СУЩЕСТВУЕТ. Приложение выложено публично, и его ставят, ещё не купив доступ.
/// До 16-09 такой человек упирался в поле «ключ доступа», а заплативший не имел в приложении
/// ни одного пути к продлению — обе дороги вели в браузер. Решение владельца: аккаунт, статус
/// и оплата должны быть здесь.
///
/// ГДЕ ЛЕЖИТ КЛЮЧ. Нигде отдельно: он вынимается из адреса профиля ([accessKeyOf]). Вторая
/// копия секрета разошлась бы с первой молча, и разошлась бы она ровно в тот момент, когда
/// человек платит.
///
/// ОПЛАТА (05-10): экран выбора способа [PaymentMethodView] — карта РФ / СБП первой (её страница
/// принадлежит платёжной системе и открывается у неё), ниже монеты напрямую со счётом внутри
/// приложения. Старый сервер без монет — прежний путь USDT.
class SubscriptionView extends ConsumerStatefulWidget {
  final Future<Result<AccountStatus>> Function(String key)? fetchStatus;
  final Future<Result<AccountStatus>> Function(String key, String code)?
  redeemPromo;

  const SubscriptionView({super.key, this.fetchStatus, this.redeemPromo});

  @override
  ConsumerState<SubscriptionView> createState() => _SubscriptionViewState();
}

class _SubscriptionViewState extends ConsumerState<SubscriptionView> {
  AccountStatus? _status;
  String? _errorCode;
  bool _busy = false;
  int _asked = 0;
  final _plansKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  String? get _key => ourAccessKey(ref.read(profilesStateProvider));

  Future<void> _load() async {
    if (!mounted) return;
    final key = _key;
    final asked = ++_asked;
    setState(() {
      _busy = key != null;
      if (_status?.key != key) _status = null;
      if (key == null) _errorCode = null;
    });
    if (key == null) return;
    final result = await (widget.fetchStatus ?? request.accountStatus)(key);
    // Ответ на прежний вопрос: ключ сменился или статус уже перечитывают заново.
    if (!mounted || asked != _asked) return;
    final before = _status;
    setState(() {
      _busy = false;
      if (result.isSuccess) _status = result.data;
      _errorCode = result.isError ? result.message : null;
    });
    if (accessJustAppeared(before, _status) ||
        (before != null && _status?.extendedSince(before) == true)) {
      unawaited(refreshAccountProfile(ref, key));
    }
  }

  Future<void> _createAccount() async {
    setState(() => _busy = true);
    await createAccountFlow(context, ref);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  /// Статус перечитывается при любом возврате, а не только после зачтённой монеты: карта
  /// уходит в браузер, и её подтверждение приходит уведомлением платёжки.
  Future<void> _choosePayment(AccountStatus status, Plan plan) async {
    final key = _key;
    if (key == null || status.key != key) return;
    setState(() => _busy = true);
    await openPayment(context, status, plan, key);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Future<void> _openNotice(AccountStatus status, NoticeButton button) async {
    if (button.showsPlans) {
      final target = _plansKey.currentContext;
      if (target != null) {
        await Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 300),
        );
      }
      return;
    }
    final key = _key;
    if (key == null) return;
    setState(() => _busy = true);
    await openNoticePlan(
      context,
      status,
      button,
      key,
      redeem: widget.redeemPromo,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  /// Баннер над сроком: заголовок, пояснение и тарифы кнопками «название — цена» во всю ширину.
  Widget _buildNotice(AccountStatus status, AccountNotice notice) {
    final scheme = context.colorScheme;
    final off = notice.kind == 'off';
    final body = notice.body;
    return CommonCard(
      key: const ValueKey('account-notice'),
      type: CommonCardType.filled,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 10, right: 12),
                  child: Icon(
                    off ? Icons.power_off_outlined : Icons.timer_outlined,
                    color: off ? scheme.error : MglaPalette.warn,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      notice.title,
                      style: context.textTheme.titleMedium?.toBold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.appLocalizations.close,
                  onPressed: () {
                    dismissedNotices.add(notice.id);
                    setState(() {});
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  body,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            for (final (i, button) in notice.buttons.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: button.showsPlans
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _openNotice(status, button),
                        child: Text(button.text),
                      )
                    : i == 0
                    ? FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _openNotice(status, button),
                        child: Text(button.text, textAlign: TextAlign.center),
                      )
                    : FilledButton.tonal(
                        onPressed: _busy
                            ? null
                            : () => _openNotice(status, button),
                        child: Text(button.text, textAlign: TextAlign.center),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _startTrial(TrialOffer trial) async {
    final key = _key;
    if (key == null) return;
    setState(() => _busy = true);
    await openTrial(context, ref, trial, key);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Future<void> _enterPromo() async {
    final key = _key;
    if (key == null) return;
    final status = await showDialog<AccountStatus>(
      context: context,
      builder: (_) => PromoDialog(
        accessKey: key,
        redeem: widget.redeemPromo ?? request.redeemPromo,
      ),
    );
    if (status == null || !mounted || _key != key) return;
    setState(() => _status = status);
    final promo = status.trial?.promo;
    if (promo != null) {
      dialogs.showNotifier(
        context.appLocalizations.promoApplied(promo),
        level: MessageLevel.success,
      );
    }
  }

  Future<void> _emailTrial() async {
    final key = _key;
    if (key == null || _busy) return;
    await BaseNavigator.push(
      context,
      RecoveryView(
        accessKey: key,
        forTrial: true,
        fetchStatus: widget.fetchStatus,
      ),
    );
    if (mounted) await _load();
  }

  Widget _trialActions(TrialOffer trial) {
    final l = context.appLocalizations;
    final showEmail = trial.needTelegram && trial.emailTrial;
    final start = _busy ? null : () => _startTrial(trial);
    final style = FilledButton.styleFrom(
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      shape: AppShape.md,
    );
    final actions = [
      if (showEmail)
        FilledButton.icon(
          style: style,
          onPressed: _busy ? null : _emailTrial,
          icon: const Icon(Icons.mail_outline_rounded, size: 20),
          label: Text(l.trialViaEmail),
        )
      else
        FilledButton(
          style: style,
          onPressed: start,
          child: Text(
            trial.needTelegram
                ? l.bindTelegram
                : trial.retry
                ? l.trialAgain
                : l.trialButton,
          ),
        ),
      if (showEmail)
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: AppShape.md,
          ),
          onPressed: start,
          icon: const Icon(Icons.telegram, size: 20),
          label: Text(l.bindTelegram),
        ),
      if (trial.promo == null)
        _PromoButton(onPressed: _busy ? null : _enterPromo),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth <
            460 * MediaQuery.textScalerOf(context).scale(14) / 14) {
          return Column(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: actions,
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        );
      },
    );
  }

  Widget _buildTrial(TrialOffer trial) {
    final l = context.appLocalizations;
    final promo = trial.promo;
    final offer = trialOfferText(context, trial);
    return generateSectionV3(
      title: l.trialPeriod,
      items: [
        DecorationListItem(
          minVerticalPadding: 16,
          title: Text(
            promo == null ? offer : '$offer · ${l.trialPromo(promo)}',
            style: context.textTheme.titleMedium?.toBold,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                trial.retry
                    ? l.trialAgainHint
                    : trial.verifiedEmail
                    ? l.trialEmailOk
                    : trial.needTelegram && trial.emailTrial
                    ? l.trialContact
                    : trial.needTelegram
                    ? l.trialNeedTelegram
                    : trial.free
                    ? l.trialFreeDesc
                    : l.trialDesc,
              ),
              const SizedBox(height: 12),
              _trialActions(trial),
            ],
          ),
        ),
      ],
    );
  }

  /// Ключ есть, а статуса ещё нет. Предложить здесь «Создать аккаунт» значит увести человека,
  /// который уже платил, на второй аккаунт из-за плохой связи.
  Widget _buildPending() {
    final l = context.appLocalizations;
    final code = _errorCode;
    return CommonCard(
      key: const ValueKey('account-pending'),
      type: CommonCardType.filled,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.subscription, style: context.textTheme.titleMedium?.toBold),
            const SizedBox(height: 8),
            Text(
              code == null ? l.loading : serverErrorText(l, code),
              style: context.textTheme.bodyMedium?.copyWith(
                color: code == null
                    ? context.colorScheme.onSurfaceVariant
                    : context.colorScheme.error,
              ),
            ),
            if (code != null) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _load,
                    icon: const Icon(Icons.refresh),
                    label: Text(l.trialAgain),
                  ),
                  if (code == 'unknown_key') const AccessKeyButton(),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNoAccount() {
    final l = context.appLocalizations;
    return CommonCard(
      type: CommonCardType.filled,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.subscription, style: context.textTheme.titleMedium?.toBold),
            const SizedBox(height: 8),
            Text(
              l.accessKeyDesc,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _createAccount,
                  icon: const Icon(Icons.person_add_alt),
                  label: Text(l.createAccount),
                ),
                const AccessKeyButton(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatus(AccountStatus status) {
    final l = context.appLocalizations;
    final expire = status.expiresAt;
    final quota = status.quotaGb;
    final used = status.usedGb;
    final trial = status.trial;
    final notice = visibleNotice(status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (notice != null) ...[
          _buildNotice(status, notice),
          const SizedBox(height: 12),
        ],
        generateSectionV3(
          title: status.trialWaiting
              ? l.trialPeriod
              : status.active
              ? l.accessPaidUntil
              : expire != null
              ? l.accessNotPaid
              : null,
          items: [
            DecorationListItem(
              title: Text(
                status.trialWaiting
                    ? l.trialWaiting
                    : expire != null
                    ? MaterialLocalizations.of(context).formatShortDate(expire)
                    : l.accessNotPaid,
                style: context.textTheme.titleMedium?.toBold,
              ),
              subtitle: quota != null && status.active
                  ? TooltipLabel(
                      '${_gigabytes(used ?? 0)} / ${_gigabytes(quota)} ${l.planGb}',
                    )
                  : null,
            ),
          ],
        ),
        if (trial != null) ...[const SizedBox(height: 12), _buildTrial(trial)],
        const SizedBox(height: 12),
        generateSectionV3(
          items: [
            DecorationListItem(
              minVerticalPadding: 12,
              title: Text(l.recoverAccess),
              subtitle: Text(linkedHint(context, status) ?? l.recoverAccessTip),
              // Ссылки входа тут нет и быть не может: сервер отдаёт её только при создании.
              // Позже остаются почта и телеграм — и это честнее, чем показать пустое место.
              onPressed: () => BaseNavigator.push(
                context,
                RecoveryView(
                  accessKey: status.key,
                  linkedHint: linkedHint(context, status),
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // «Другие тарифы» уведомления прокручивает сюда.
        KeyedSubtree(
          key: _plansKey,
          child: generateSectionV3(
            title: status.active ? l.renewSubscription : l.getSubscription,
            items: [
              if (status.hasCatalog)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: PlanSelector(
                    status: status,
                    onPromo: trial == null ? _enterPromo : null,
                    onSelect: _busy
                        ? null
                        : (plan) => _choosePayment(status, plan),
                  ),
                )
              else
                for (final plan in status.plans)
                  DecorationListItem(
                    title: Text(plan.title),
                    subtitle: TooltipLabel(plan.priceText),
                    trailing: canPayInApp(status)
                        ? FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _choosePayment(status, plan),
                            child: Text(
                              hasPaymentMethodScreen(status)
                                  ? l.pay
                                  : l.payUsdt,
                            ),
                          )
                        : TextButton(
                            onPressed: () => dialogs.openUrl(accountUrl),
                            child: Text(l.payOnSite),
                          ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Профили меняются снаружи (человек добавил ключ на другом экране) — перечитываем статус,
    // иначе экран остаётся с ответом «ключа нет» при уже добавленном ключе.
    ref.listen(profilesStateProvider, (_, _) => unawaited(_load()));
    final status = _status;
    return BaseScaffold(
      title: context.appLocalizations.subscription,
      actions: [
        IconButton(
          tooltip: context.appLocalizations.sync,
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 912),
          child: ListView(
            padding: _pagePadding,
            children: [
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (status != null)
                _buildStatus(status)
              else if (_key == null)
                _buildNoAccount()
              else
                _buildPending(),
              if (status != null && _errorCode != null) ...[
                const SizedBox(height: 12),
                Text(
                  serverErrorText(context.appLocalizations, _errorCode!),
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Счёт на USDT: адрес, точная сумма и кнопка «я оплатил».
///
/// Сумма и адрес даются с копированием, а не только текстом: ручной ввод суммы — главный
/// источник «перевёл не столько, доступ не включился», и на сайте ровно для этого стоит QR.
class _UsdtPayView extends ConsumerStatefulWidget {
  final UsdtInvoice invoice;
  final String accessKey;

  final AccountStatus before;
  const _UsdtPayView({
    required this.invoice,
    required this.accessKey,
    required this.before,
  });

  @override
  ConsumerState<_UsdtPayView> createState() => _UsdtPayViewState();
}

class _UsdtPayViewState extends ConsumerState<_UsdtPayView> {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    final result = await request.checkUsdtPayment(widget.accessKey);
    if (!mounted) return;
    setState(() => _busy = false);
    final l = context.appLocalizations;
    if (result.isSuccess && result.data!.extendedSince(widget.before)) {
      dialogs.showNotifier(l.paymentReceived, level: MessageLevel.info);
      Navigator.of(context).pop(true);
      return;
    }
    // «Не видно» — это не отказ: перевод в сети идёт минутами, и пугать человека словом
    // «ошибка» здесь значит гнать его в поддержку за тем, что решится само.
    dialogs.showNotifier(l.paymentNotSeen);
  }

  Widget _row(String label, String value) {
    return DecorationListItem(
      title: Text(label),
      subtitle: TooltipLabel(value),
      trailing: IconButton(
        tooltip: context.appLocalizations.copy,
        icon: const Icon(Icons.copy),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) {
            dialogs.showNotifier(context.appLocalizations.copy);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final invoice = widget.invoice;
    return BaseScaffold(
      title: l.payUsdt,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 912),
          child: ListView(
            padding: _pagePadding,
            children: [
              if (invoice.qrSvg.isNotEmpty) ...[
                // Картинка собрана сервером. Кошелёк подставит адрес и сумму сам — ручной ввод
                // суммы это главный источник «перевёл не столько, доступ не включился».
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
              generateSectionV3(
                title: l.payUsdt,
                items: [
                  _row(l.usdtAmount, invoice.amount),
                  _row(l.usdtAddress, invoice.address),
                  DecorationListItem(
                    title: Text(l.usdtNetwork),
                    subtitle: TooltipLabel(invoice.network),
                  ),
                  DecorationListItem(
                    title: Text(l.minutesLeftLabel),
                    subtitle: TooltipLabel('${invoice.minutesLeft}'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _check,
                  icon: const Icon(Icons.done),
                  label: Text(l.iPaid),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Как вернуть доступ: почта, телеграм и — последней — ссылка входа.
///
/// ПОРЯДОК ЗДЕСЬ НЕ ОФОРМЛЕНИЕ, А РЕШЕНИЕ ВЛАДЕЛЬЦА (16-09, то же, что на сайте 13-09):
/// почта и телеграм вперёд, ссылка последней и свёрнутой. Пока ссылка стояла первой, она
/// читалась как основной способ — а она равна паролю и теряется вместе с устройством.
///
/// ТАЙМЕР НА КНОПКЕ ПОДТВЕРЖДЕНИЯ — тоже решение владельца, и он не про «подождать». Кнопка,
/// доступная сразу, нажимается до чтения: человек подтверждает, что понял про пароль, не
/// прочитав про пароль. Четыре секунды — цена одного прочтения предупреждения.
///
/// ССЫЛКА ПОКАЗЫВАЕТСЯ ТОЛЬКО ПРИ СОЗДАНИИ. Сервер отдаёт её один раз, по ключу подписки не
/// отдаёт никогда, и приложение её не хранит: хранить ссылку входа значит хранить пароль.
/// Поэтому на этот экран, открытый позже, её попросту нет — и раздела тоже нет.
class RecoveryView extends ConsumerStatefulWidget {
  final String accessKey;
  final String? loginUrl;

  /// Только при создании: адрес, по которому профиль ещё можно догрузить, и обещанный пробный.
  final String? subUrl;
  final TrialOffer? trial;

  final bool forTrial;
  final String? linkedHint;
  final Future<Result<AccountStatus>> Function(String)? fetchStatus;
  final Future<Result<int>> Function(String, String)? sendEmail;
  final Future<Result<String>> Function(String)? bindTelegram;

  const RecoveryView({
    super.key,
    required this.accessKey,
    this.loginUrl,
    this.subUrl,
    this.trial,
    this.forTrial = false,
    this.linkedHint,
    this.fetchStatus,
    this.sendEmail,
    this.bindTelegram,
  });

  @override
  ConsumerState<RecoveryView> createState() => _RecoveryViewState();
}

class _RecoveryViewState extends ConsumerState<RecoveryView> {
  /// Сколько секунд кнопка подтверждения остаётся недоступной после раскрытия ссылки.
  static const _readSeconds = 4;

  final _email = TextEditingController();
  bool _busy = false;
  bool _mailSent = false;
  bool _botOpened = false;
  late final AppLifecycleListener _listener;
  AccountStatus? _verified;
  String? _mailHint;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onResume: () {
        if ((_mailSent || _botOpened) && !_busy) unawaited(_checkMail());
      },
    );
  }

  Future<void> _checkMail() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await (widget.fetchStatus ?? request.accountStatus)(
        widget.accessKey,
      );
      if (!mounted) return;
      final status = result.data;
      final l = context.appLocalizations;
      if (result.isError || status == null || status.key != widget.accessKey) {
        setState(() => _mailHint = l.errNetwork);
      } else if (status.active) {
        await refreshAccountProfile(ref, widget.accessKey);
        if (mounted) Navigator.of(context).pop();
      } else if (_botOpened && status.trial?.needTelegram == false) {
        setState(() {
          _verified = status;
          _mailHint = l.homeLinked;
        });
      } else if (status.trial?.verifiedEmail == true) {
        setState(() {
          _verified = status;
          _mailHint = l.trialEmailOk;
        });
      } else {
        setState(
          () => _mailHint = status.trial == null
              ? l.errTrialUsed
              : l.trialNotVerified,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _claimVerified() async {
    final trial = _verified?.trial;
    if (_busy || trial == null) return;
    setState(() => _busy = true);
    try {
      await openTrial(context, ref, trial, widget.accessKey);
      if (!mounted) return;
      final result = await (widget.fetchStatus ?? request.accountStatus)(
        widget.accessKey,
      );
      if (mounted && result.data?.active == true) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _linkShown = false;
  int _countdown = _readSeconds;
  Timer? _timer;

  @override
  void dispose() {
    _listener.dispose();
    _timer?.cancel();
    _email.dispose();
    super.dispose();
  }

  void _showLink() {
    setState(() {
      _linkShown = true;
      _countdown = _readSeconds;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _countdown -= 1);
      if (_countdown <= 0) timer.cancel();
    });
  }

  Future<void> _sendMail() async {
    final address = _email.text.trim();
    if (address.isEmpty || _busy) return;
    setState(() => _busy = true);
    final result = await (widget.sendEmail ?? request.bindEmail)(
      widget.accessKey,
      address,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _mailSent = result.isSuccess;
      _mailHint = null;
    });
    if (result.isError) {
      _complain(result.message);
      return;
    }
    dialogs.showNotifier(context.appLocalizations.letterSent);
  }

  Future<void> _bindTelegram() async {
    setState(() => _busy = true);
    final result = await (widget.bindTelegram ?? request.bindTelegram)(
      widget.accessKey,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.isError) {
      _complain(result.message);
      return;
    }
    await dialogs.openUrl(result.data!);
    if (mounted) setState(() => _botOpened = true);
  }

  Future<void> _retryProfile() async {
    final url = widget.subUrl;
    if (_busy || url == null) return;
    setState(() => _busy = true);
    await ref.read(profilesActionProvider.notifier).addAccountProfile(url);
    if (mounted) setState(() => _busy = false);
  }

  Widget _buildSendMail() {
    final onPressed = _busy || _verified != null ? null : _sendMail;
    const icon = Icon(Icons.send, size: 18);
    final label = Text(context.appLocalizations.sendLetter);
    return _mailSent
        ? OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label)
        : FilledButton.icon(onPressed: onPressed, icon: icon, label: label);
  }

  Widget _buildLostProfile() {
    final l = context.appLocalizations;
    return CommonCard(
      key: const ValueKey('profile-lost'),
      type: CommonCardType.filled,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(l.homeRetryProfile),
            FilledButton.icon(
              onPressed: _busy ? null : _retryProfile,
              icon: const Icon(Icons.refresh),
              label: Text(l.trialAgain),
            ),
          ],
        ),
      ),
    );
  }

  void _complain(String code) {
    final l = context.appLocalizations;
    dialogs.showNotifier(switch (code) {
      'bad_email' => l.errBadEmail,
      'mail_off' => l.errMailOff,
      'mail_err' => l.errMailOff,
      'tg_off' => l.errTgOff,
      'too_soon' => l.errTooSoon,
      'too_many' => l.errTooMany,
      'bound' || 'bind_late' => l.errBindOnSite,
      'unknown_key' => l.errUnknownKey,
      _ => l.errNetwork,
    }, level: MessageLevel.error);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final loginUrl = widget.loginUrl;
    final trial = widget.trial;
    final offersTrial = trial != null && trial.needTelegram && trial.emailTrial;
    final lost =
        widget.subUrl != null &&
        !ref.watch(profilesProvider).any((p) => p.url == widget.subUrl);
    return BaseScaffold(
      title: widget.forTrial
          ? l.trialViaEmail
          : offersTrial
          ? l.trialPeriod
          : l.recoverAccess,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 912),
          child: ListView(
            padding: _pagePadding,
            children: [
              if (lost) ...[_buildLostProfile(), const SizedBox(height: 16)],
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    if (offersTrial)
                      Text(
                        trialOfferText(context, trial),
                        style: context.textTheme.titleMedium?.toBold,
                      ),
                    Text(
                      widget.forTrial || offersTrial
                          ? l.trialContact
                          : widget.linkedHint ?? l.recoverAccessTip,
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              generateSectionV3(
                title: l.bindEmail,
                items: [
                  DecorationListItem(
                    minVerticalPadding: 16,
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        TextField(
                          controller: _email,
                          enabled: !_busy && _verified == null,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          onSubmitted: (_) => _sendMail(),
                          decoration: InputDecoration(
                            labelText: l.emailAddress,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        _buildSendMail(),
                      ],
                    ),
                    subtitle: _mailSent ? TooltipLabel(l.letterSent) : null,
                  ),
                ],
              ),
              if (_mailSent || _verified != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Text(_mailHint ?? l.trialMailNext),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : _verified != null
                      ? _claimVerified
                      : _checkMail,
                  child: Text(
                    _verified != null
                        ? trialOfferText(context, _verified!.trial!)
                        : l.trialCheckMail,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (!widget.forTrial && _verified == null)
                generateSectionV3(
                  title: l.bindTelegram,
                  items: [
                    DecorationListItem(
                      title: Text(l.bindTelegram),
                      trailing: FilledButton(
                        onPressed: _busy ? null : _bindTelegram,
                        child: Text(l.confirm),
                      ),
                    ),
                  ],
                ),
              if (loginUrl != null && loginUrl.isNotEmpty) ...[
                const SizedBox(height: 12),
                generateSectionV3(
                  title: l.loginLinkTitle,
                  items: [
                    DecorationListItem(
                      title: Text(
                        l.loginLinkWarning,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colorScheme.error,
                        ),
                      ),
                    ),
                    if (!_linkShown)
                      DecorationListItem(
                        title: Text(l.showLink),
                        trailing: TextButton(
                          onPressed: _showLink,
                          child: Text(l.showLink),
                        ),
                      )
                    else ...[
                      DecorationListItem(
                        title: SelectableText(
                          loginUrl,
                          style: context.textTheme.bodySmall,
                        ),
                        trailing: IconButton(
                          tooltip: l.copy,
                          icon: const Icon(Icons.copy),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: loginUrl),
                            );
                            if (mounted) dialogs.showNotifier(l.copy);
                          },
                        ),
                      ),
                      DecorationListItem(
                        title: FilledButton(
                          // Недоступна, пока идёт отсчёт: подтверждение «я понял» до чтения
                          // предупреждения ничего не подтверждает.
                          onPressed: _countdown > 0
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: Text(
                            _countdown > 0
                                ? '${l.savedIt} ($_countdown)'
                                : l.savedIt,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Promo code entry (08-10): same rules as the site form; the answer is a fresh status with the
/// week-long trial. Refusals stay inside the dialog, in the app's language.
class PromoDialog extends StatefulWidget {
  final String accessKey;
  final Future<Result<AccountStatus>> Function(String key, String code) redeem;

  const PromoDialog({super.key, required this.accessKey, required this.redeem});

  @override
  State<PromoDialog> createState() => _PromoDialogState();
}

class _PromoDialogState extends State<PromoDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final code = _controller.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.redeem(widget.accessKey, code);
    if (!mounted) return;
    if (result.isSuccess) {
      Navigator.of(context).pop(result.data);
      return;
    }
    setState(() {
      _busy = false;
      _error = serverErrorText(context.appLocalizations, result.message);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return AlertDialog(
      title: Text(l.promoCode),
      content: TextField(
        key: const ValueKey('promo-field'),
        controller: _controller,
        autofocus: true,
        enabled: !_busy,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9_-]')),
          LengthLimitingTextInputFormatter(20),
        ],
        decoration: InputDecoration(hintText: 'MGLA2026', errorText: _error),
        onSubmitted: (_) => _apply(),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _apply,
          child: Text(l.promoApply),
        ),
      ],
    );
  }
}
