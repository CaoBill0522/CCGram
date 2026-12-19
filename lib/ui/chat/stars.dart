// Spending Telegram Stars: a paid reaction on a channel post, and gifts. Stars
// are bought in Telegram's own app (App Store purchases are theirs alone);
// CCGram spends what the account has.
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../payments/checkout_page.dart';
import '../widgets/design.dart';
import '../widgets/td_widgets.dart';
import 'message_content.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// How many Stars the account has.
Future<int> starBalance(Session session) async {
  final r = await session.send('getStarTransactions', {
    'owner_id': {'@type': 'messageSenderUser', 'user_id': session.users.myId},
    'subscription_id': '',
    'direction': null,
    'offset': '',
    'limit': 1,
  });
  return r.o('star_amount')?.i('star_count') ?? 0;
}

/// "⭐ 50": a price or balance in Stars.
class StarPill extends StatelessWidget {
  const StarPill(this.count, {super.key, this.dim = false});

  final int count;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFFB800).withValues(alpha: dim ? 0.1 : 0.18),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '⭐ ${formatCount(count)}',
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: dim ? scheme.onSurfaceVariant : const Color(0xFFB07A00)),
      ),
    );
  }
}

/// The balance line under a Stars purchase: what there is, and where more come from.
class _Balance extends StatelessWidget {
  const _Balance(this.balance);

  final int? balance;

  @override
  Widget build(BuildContext context) => Text(
    balance == null ? tr('正在读取星星余额…') : tr('你有 {n} 颗星星。星星要在 Telegram 官方 App 里购买。', {'n': balance}),
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

/// Sends Stars to a channel post as a reaction, which they go to the channel
/// for. True once sent.
Future<bool> showPaidReactionSheet(BuildContext context, Session session, Json message) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _PaidReactionSheet(session: session, message: message),
  );
  return sent ?? false;
}

class _PaidReactionSheet extends StatefulWidget {
  const _PaidReactionSheet({required this.session, required this.message});

  final Session session;
  final Json message;

  @override
  State<_PaidReactionSheet> createState() => _PaidReactionSheetState();
}

class _PaidReactionSheetState extends State<_PaidReactionSheet> {
  static const _amounts = [1, 5, 10, 50, 100, 500];
  int _count = 1;
  bool _anonymous = false;
  int? _balance;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    starBalance(widget.session).then((n) => mounted ? setState(() => _balance = n) : null, onError: (_) => mounted ? setState(() => _balance = 0) : null);
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final m = widget.message;
    try {
      await widget.session.send('addPendingPaidMessageReaction', {
        'chat_id': m.i('chat_id'),
        'message_id': m.i('id'),
        'star_count': _count,
        'type': {'@type': _anonymous ? 'paidReactionTypeAnonymous' : 'paidReactionTypeRegular'},
      });
      // Right away, rather than after the few seconds Telegram's apps wait to gather taps.
      await widget.session.send('commitPendingPaidMessageReactions', {'chat_id': m.i('chat_id'), 'message_id': m.i('id')});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final enough = _balance != null && _balance! >= _count;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('⭐', style: TextStyle(fontSize: 44)),
            const SizedBox(height: 6),
            Text(tr('送星星'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              tr('用星星给这条内容点赞，星星会给到频道。'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [for (final n in _amounts) ChoiceChip(label: Text('⭐ $n'), selected: _count == n, onSelected: (_) => setState(() => _count = n))],
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('不在排行里显示我')),
              value: _anonymous,
              onChanged: (v) => setState(() => _anonymous = v),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: enough && !_sending ? _send : null,
                child: Text(_balance != null && !enough ? tr('星星不够') : tr('送出 {n} 颗星星', {'n': _count})),
              ),
            ),
            const SizedBox(height: 10),
            _Balance(_balance),
          ],
        ),
      ),
    );
  }
}

/// The gifts Telegram sells for Stars, to send to [userId].
class GiftPickerPage extends StatefulWidget {
  const GiftPickerPage({super.key, required this.session, required this.userId});

  final Session session;
  final int userId;

  @override
  State<GiftPickerPage> createState() => _GiftPickerPageState();
}

class _GiftPickerPageState extends State<GiftPickerPage> {
  List<Json>? _gifts;
  String? _error;
  int? _balance;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.send('getAvailableGifts').then((r) {
      final premium = _s.users.myUser?.b('is_premium') ?? false;
      // Auctions and gifts only Premium can buy are left to Telegram's apps.
      final gifts = [
        for (final g in r.l('gifts'))
          if (g.o('gift') case final gift? when gift.o('auction_info') == null && (premium || !gift.b('is_premium'))) g,
      ];
      if (mounted) setState(() => _gifts = gifts);
    }, onError: (Object e) => mounted ? setState(() => _error = describeError(e)) : null);
    starBalance(_s).then((n) => mounted ? setState(() => _balance = n) : null, onError: (_) {});
  }

  /// Sold out: none left to buy new (some may be for resale on Telegram).
  static bool _soldOut(Json gift) => (gift.o('overall_limits')?.i('total_count') ?? 0) > 0 && gift.o('overall_limits')!.i('remaining_count') == 0;

  Future<void> _pick(Json gift) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _GiftSheet(session: _s, userId: widget.userId, gift: gift, balance: _balance),
    );
    if (sent == true && mounted) {
      showSnack(context, tr('礼物已送出'));
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    final scheme = Theme.of(context).colorScheme;
    final name = userDisplayName(_s.users.users[widget.userId]);
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('送礼物')),
        actions: [
          if (_balance != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(child: StarPill(_balance!)),
            ),
        ],
      ),
      body: gifts == null
          ? (_error == null ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5)) : CenteredMessage(icon: Icons.error_outline, title: _error!))
          : gifts.isEmpty
          ? CenteredMessage(icon: Icons.card_giftcard, title: tr('暂时没有可以送的礼物'))
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: Text(
                      tr('选一个礼物送给 {name}。礼物会显示在对方的资料里，对方也可以把它换成星星。', {'name': name}),
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.82,
                    ),
                    delegate: SliverChildBuilderDelegate(childCount: gifts.length, (context, i) {
                      final gift = gifts[i].o('gift')!;
                      final out = _soldOut(gift);
                      final limits = gift.o('overall_limits');
                      return Material(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(Radii.large),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey(('gift', gift.i('id'))),
                          onTap: out ? null : () => _pick(gift),
                          child: Stack(
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (gift.o('sticker') case final sticker?)
                                    Opacity(
                                      opacity: out ? 0.4 : 1,
                                      child: StickerContent(session: _s, sticker: sticker, size: 72),
                                    ),
                                  const SizedBox(height: 10),
                                  out ? Text(tr('已售罄'), style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)) : StarPill(gift.i('star_count')),
                                ],
                              ),
                              if (limits != null && limits.i('total_count') > 0)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(8)),
                                    child: Text(
                                      tr('限量'),
                                      style: TextStyle(fontSize: 10.5, color: scheme.onPrimary, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
    );
  }
}

/// One gift, about to be sent: a note to go with it, whether others may see it.
class _GiftSheet extends StatefulWidget {
  const _GiftSheet({required this.session, required this.userId, required this.gift, required this.balance});

  final Session session;
  final int userId;
  final Json gift;
  final int? balance;

  @override
  State<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends State<_GiftSheet> {
  final _note = TextEditingController();
  bool _private = false;
  bool _sending = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await widget.session.send('sendGift', {
        'gift_id': widget.gift.i('id'),
        'owner_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
        'text': {'@type': 'formattedText', 'text': _note.text.trim(), 'entities': const <dynamic>[]},
        'is_private': _private,
        'pay_for_upgrade': false,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final gift = widget.gift;
    final price = gift.i('star_count');
    final balance = widget.balance;
    final enough = balance == null || balance >= price;
    final scheme = Theme.of(context).colorScheme;
    final name = userDisplayName(widget.session.users.users[widget.userId]);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (gift.o('sticker') case final sticker?) StickerContent(session: widget.session, sticker: sticker, size: 110),
              const SizedBox(height: 8),
              Text(tr('送给 {name}', {'name': name}), style: Theme.of(context).textTheme.titleLarge),
              if (gift.i('default_sell_star_count') > 0) ...[
                const SizedBox(height: 4),
                Text(tr('对方可以把它换成 {n} 颗星星', {'n': gift.i('default_sell_star_count')}), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _note,
                maxLength: 128,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(hintText: tr('写句话（可以不写）')),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('只让对方看到我的名字和留言')),
                value: _private,
                onChanged: (v) => setState(() => _private = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: enough && !_sending ? _send : null, child: Text(enough ? tr('用 {n} 颗星星送出', {'n': price}) : tr('星星不够'))),
              ),
              const SizedBox(height: 10),
              _Balance(balance),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pays an invoice (TDLib's `InputInvoice`) once the user says so: in Stars
/// here, in real money at the checkout. Answers what came of it as Mini Apps
/// hear it: paid, pending, cancelled or failed.
Future<String> payInvoice(BuildContext context, Session session, Json invoice) async {
  final Json form;
  try {
    form = await session.send('getPaymentForm', {'input_invoice': invoice, 'theme': null});
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return 'failed';
  }
  if (!context.mounted) return 'cancelled';
  final type = form.o('type');
  if (type?.type == 'paymentFormTypeRegular') return showCheckout(context, session, invoice, form);
  if (type?.type != 'paymentFormTypeStars' && type?.type != 'paymentFormTypeStarSubscription') {
    showSnack(context, tr('这种付款方式 CCGram 还不支持，请在 Telegram 官方 App 里付款'));
    return 'failed';
  }
  final paid = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _InvoiceSheet(session: session, invoice: invoice, form: form),
  );
  if (paid == null) return 'cancelled';
  return paid ? 'paid' : 'pending';
}

class _InvoiceSheet extends StatefulWidget {
  const _InvoiceSheet({required this.session, required this.invoice, required this.form});

  final Session session;
  final Json invoice;
  final Json form;

  @override
  State<_InvoiceSheet> createState() => _InvoiceSheetState();
}

class _InvoiceSheetState extends State<_InvoiceSheet> {
  int? _balance;
  bool _paying = false;

  Json get _type => widget.form.o('type')!;
  bool get _subscription => _type.type == 'paymentFormTypeStarSubscription';
  int get _price => _subscription ? _type.o('pricing')?.i('star_count') ?? 0 : _type.i('star_count');

  @override
  void initState() {
    super.initState();
    starBalance(widget.session).then((n) => mounted ? setState(() => _balance = n) : null, onError: (_) => mounted ? setState(() => _balance = 0) : null);
  }

  Future<void> _pay() async {
    setState(() => _paying = true);
    try {
      final r = await widget.session.send('sendPaymentForm', {
        'input_invoice': widget.invoice,
        'payment_form_id': widget.form['id'],
        'order_info_id': '',
        'shipping_option_id': '',
        'credentials': null,
        'tip_amount': 0,
      });
      if (!mounted) return;
      // Rarely, the payment wants checking on a page of its own first.
      if (!r.b('success') && r.s('verification_url').isNotEmpty) {
        Navigator.pop(context, false);
        return;
      }
      showSnack(context, tr('已支付 {n} 颗星星', {'n': _price}));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.form.o('product_info');
    final seller = widget.session.users.users[widget.form.i('seller_bot_user_id')];
    final enough = _balance != null && _balance! >= _price;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('⭐', style: TextStyle(fontSize: 44)),
            const SizedBox(height: 6),
            Text(product?.s('title') ?? '', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              [
                if (seller != null) tr('卖家：{name}', {'name': userDisplayName(seller)}),
                product?.o('description')?.s('text') ?? '',
              ].where((t) => t.isNotEmpty).join('\n'),
              textAlign: TextAlign.center,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            StarPill(_price),
            if (_subscription) ...[
              const SizedBox(height: 6),
              Text(
                tr('这是订阅，到期会自动续订并扣星星，可以随时取消。'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: enough && !_paying ? _pay : null,
                child: Text(_balance != null && !enough ? tr('星星不够') : tr('支付 {n} 颗星星', {'n': _price})),
              ),
            ),
            const SizedBox(height: 10),
            _Balance(_balance),
          ],
        ),
      ),
    );
  }
}
