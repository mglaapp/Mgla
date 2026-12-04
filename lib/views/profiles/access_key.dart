import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/views/profiles/tv_login.dart';
import 'package:fl_clash/views/subscription.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Asks for the key a person copied from their account and turns it into a profile.
///
/// Nothing here asks for a URL: the address belongs to the app, the key belongs to the person.
Future<void> showAccessKeyDialog(BuildContext context, WidgetRef ref) async {
  final appLocalizations = context.appLocalizations;
  // Taken before the dialog: while it is open the card with the button can be rebuilt away (the
  // key arrived some other way, the page changed), and ref of an unmounted widget throws — crash
  // group 10, 0.9.20 on Android and Windows. The provider is keepAlive, so the notifier outlives it.
  final profilesAction = ref.read(profilesActionProvider.notifier);
  final value = await dialogs.showCommonDialog<String>(
    child: InputDialog(
      autovalidateMode: AutovalidateMode.onUnfocus,
      title: appLocalizations.accessKey,
      labelText: appLocalizations.accessKey,
      hintText: appLocalizations.accessKeyDesc,
      value: '',
      inputFormatters: TextInputLimits.limit(TextInputLimits.url),
      validator: (input) => subscriptionUrlOf(input) == null
          ? appLocalizations.accessKeyTip
          : null,
    ),
  );
  final url = subscriptionUrlOf(value);
  if (url == null) {
    return;
  }
  unawaited(profilesAction.addProfileFormURL(url));
}

class AccessKeyButton extends ConsumerWidget {
  const AccessKeyButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FilledButton.icon(
      onPressed: () => showAccessKeyDialog(context, ref),
      icon: const Icon(Icons.vpn_key_sharp),
      label: Text(context.appLocalizations.accessKey),
    );
  }
}

/// The whole first screen when there is no profile yet: one field, one action.
class AccessKeyCard extends ConsumerStatefulWidget {
  final bool? isTV;

  const AccessKeyCard({super.key, this.isTV});

  @override
  ConsumerState<AccessKeyCard> createState() => _AccessKeyCardState();
}

class _AccessKeyCardState extends ConsumerState<AccessKeyCard> {
  /// Второе нажатие во время запроса завело бы второй аккаунт.
  bool _busy = false;

  Future<void> _createAccount() async {
    setState(() => _busy = true);
    await createAccountFlow(context, ref);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return CommonCard(
      type: CommonCardType.filled,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              appLocalizations.accessKey,
              style: context.textTheme.titleMedium?.toBold,
            ),
            const SizedBox(height: 8),
            Text(
              appLocalizations.accessKeyDesc,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (widget.isTV ?? system.isTV) ...[
              FilledButton.icon(
                // Only while this page is on top: a dialog opened over the home (the first-run
                // disclaimer) lost the remote to this button when the home finished building
                // under it. When the dialog closes the route is current again and it autofocuses.
                autofocus: ModalRoute.isCurrentOf(context) ?? true,
                onPressed: () => signInWithPhone(context, ref),
                icon: const Icon(Icons.smartphone_sharp),
                label: Text(appLocalizations.signInWithPhone),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => showAccessKeyDialog(context, ref),
                icon: const Icon(Icons.vpn_key_sharp),
                label: Text(appLocalizations.accessKey),
              ),
            ] else
              const AccessKeyButton(),
            const SizedBox(height: 4),
            // Приложение выложено публично, и его ставят, ещё не купив доступ. Пока отсюда
            // некуда было пойти, установка кончалась экраном, который просит то, чего у
            // человека нет. Wrap, а не Row: на узком экране строка переносится, а не режется.
            // С 05-10 аккаунт заводится здесь же, а не на сайте: оплата картой и монетами уже
            // в приложении, и уход в браузер за ключом был единственным шагом наружу.
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  appLocalizations.noAccessKeyYet,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _createAccount,
                  child: Text(appLocalizations.createAccount),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
