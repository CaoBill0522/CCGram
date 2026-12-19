// Paying a bot's invoice in real money (银行卡付款), as the official apps do:
// what is bought and what it costs, a tip, where it goes, how it is paid, and
// the receipt afterwards. Cards go to the bot's payment provider for a token
// (core/payments.dart); providers that take cards on a page of their own get
// that page.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';
import '../../core/payments.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../chat/media_viewer.dart' show pickPhotoSize;
import '../mini_apps/mini_app_view.dart';
import '../settings/two_step_page.dart';
import '../widgets/td_widgets.dart';
import '../widgets/glass.dart';
import '../widgets/design.dart';

/// How an invoice will be paid.
sealed class PaymentMethod {
  const PaymentMethod(this.title);
  final String title;

  Json get credentials;
}

/// A card or account saved with the provider before.
class SavedPaymentMethod extends PaymentMethod {
  const SavedPaymentMethod(this.id, super.title);
  final String id;

  @override
  Json get credentials => {'@type': 'inputCredentialsSaved', 'saved_credentials_id': id};
}

/// A card just given to the provider (or a provider's own page): its token.
class NewPaymentMethod extends PaymentMethod {
  const NewPaymentMethod(this.data, super.title, {this.save = false});
  final String data;
  final bool save;

  @override
  Json get credentials => {'@type': 'inputCredentialsNew', 'data': data, 'allow_save': save};
}

/// Opens the checkout for [invoice] (an `InputInvoice`) whose `paymentForm` is
/// [form]. Answers 'paid', 'pending' (the bank still checks it), 'cancelled'
/// or 'failed', as Mini Apps hear it.
Future<String> showCheckout(BuildContext context, Session s, Json invoice, Json form) async {
  final result = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (_) => CheckoutPage(session: s, inputInvoice: invoice, form: form),
    ),
  );
  return result ?? 'cancelled';
}

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key, required this.session, required this.inputInvoice, required this.form});

  final Session session;
  final Json inputInvoice;
  final Json form;

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  Session get _s => widget.session;
  Json get _type => widget.form.o('type') ?? const {};
  Json get _invoice => _type.o('invoice') ?? const {};
  Json get _provider => _type.o('payment_provider') ?? const {};
  String get _currency => _invoice.s('currency');

  Json? _order;
  String _orderId = '';
  List<Json> _shippingOptions = const [];
  Json? _shipping;
  int _tip = 0;
  PaymentMethod? _method;
  bool _acceptedTerms = false;
  bool _paying = false;

  bool get _needsOrder => _invoice.b('need_name') || _invoice.b('need_phone_number') || _invoice.b('need_email_address') || _invoice.b('need_shipping_address');

  String get _terms => _invoice.s('recurring_payment_terms_of_service_url').isNotEmpty
      ? _invoice.s('recurring_payment_terms_of_service_url')
      : _invoice.s('terms_of_service_url');

  int get _total => priceTotal(_invoice.l('price_parts')) + priceTotal(_shipping?.l('price_parts') ?? const []) + _tip;

  bool get _ready =>
      _method != null &&
      (!_needsOrder || _orderId.isNotEmpty) &&
      (!_invoice.b('is_flexible') || !_invoice.b('need_shipping_address') || _shipping != null) &&
      (_terms.isEmpty || _acceptedTerms);

  @override
  void initState() {
    super.initState();
    final saved = _type.l('saved_credentials');
    if (saved.isNotEmpty) _method = SavedPaymentMethod(saved.first.s('id'), saved.first.s('title'));
    final order = _type.o('saved_order_info');
    if (_needsOrder && order != null && _orderComplete(order)) {
      _order = order;
      _validate(order, save: true, quiet: true);
    }
  }

  bool _orderComplete(Json o) {
    final address = o.o('shipping_address');
    return (!_invoice.b('need_name') || o.s('name').isNotEmpty) &&
        (!_invoice.b('need_phone_number') || o.s('phone_number').isNotEmpty) &&
        (!_invoice.b('need_email_address') || o.s('email_address').isNotEmpty) &&
        (!_invoice.b('need_shipping_address') || (address != null && address.s('country_code').isNotEmpty && address.s('street_line1').isNotEmpty));
  }

  /// Telegram checks [order] with the bot, which answers with an id for it and,
  /// for goods it ships, the ways it can. Answers why not, if it is turned down.
  Future<String?> _validate(Json order, {required bool save, bool quiet = false}) async {
    try {
      final r = await _s.send('validateOrderInfo', {'input_invoice': widget.inputInvoice, 'order_info': order, 'allow_save': save});
      if (!mounted) return null;
      setState(() {
        _order = order;
        _orderId = r.s('order_info_id');
        _shippingOptions = r.l('shipping_options');
        _shipping = _shippingOptions.length == 1 ? _shippingOptions.first : null;
      });
      return null;
    } catch (e) {
      return describeError(e);
    }
  }

  Future<void> _editOrder() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => OrderInfoPage(
          session: _s,
          invoice: _invoice,
          initial: _order,
          onSubmit: (order, save) => _validate(order, save: save),
        ),
      ),
    );
  }

  Future<void> _chooseShipping() async {
    final picked = await showModalBottomSheet<Json>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final o in _shippingOptions)
              ListTile(
                title: Text(o.s('title')),
                trailing: Text(formatPrice(_currency, priceTotal(o.l('price_parts')))),
                selected: o.s('id') == _shipping?.s('id'),
                onTap: () => Navigator.pop(context, o),
              ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _shipping = picked);
  }

  Future<void> _chooseMethod() async {
    final saved = _type.l('saved_credentials');
    final cardHere = _provider.type == 'paymentProviderStripe' || _provider.type == 'paymentProviderSmartGlocal';
    final other = _provider.type == 'paymentProviderOther' ? _provider.s('url') : '';
    final options = _type.l('additional_payment_options');
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in saved)
              ListTile(
                leading: const Icon(Icons.credit_card),
                title: Text(c.s('title')),
                subtitle: Text(tr('已保存')),
                onTap: () => Navigator.pop(context, SavedPaymentMethod(c.s('id'), c.s('title'))),
              ),
            if (cardHere) ListTile(leading: const Icon(Icons.add_card), title: Text(tr('新银行卡')), onTap: () => Navigator.pop(context, 'card')),
            if (other.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.open_in_browser),
                title: Text(tr('在付款页面填写')),
                subtitle: Text(Uri.tryParse(other)?.host ?? ''),
                onTap: () => Navigator.pop(context, other),
              ),
            for (final o in options)
              ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: Text(o.s('title')), onTap: () => Navigator.pop(context, o.s('url'))),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    PaymentMethod? method;
    if (choice is PaymentMethod) {
      method = choice;
    } else if (choice == 'card') {
      method = await Navigator.push<PaymentMethod>(
        context,
        MaterialPageRoute(
          builder: (_) => CardEntryPage(
            session: _s,
            provider: _provider,
            test: _invoice.b('is_test'),
            canSave: _type.b('can_save_credentials'),
            needPassword: _type.b('need_password'),
          ),
        ),
      );
    } else if (choice is String) {
      final r = await Navigator.push<CardCredentials>(context, MaterialPageRoute(builder: (_) => PaymentWebPage(url: choice)));
      if (r != null) method = NewPaymentMethod(r.data, r.title);
    }
    if (method != null && mounted) setState(() => _method = method);
  }

  Future<void> _customTip() async {
    final max = _invoice.i('max_tip_amount');
    final text = await askLine(
      context,
      title: tr('小费'),
      label: tr('金额（最多 {max}）', {'max': formatPrice(_currency, max)}),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
    );
    if (text == null || !mounted) return;
    final value = double.tryParse(text.replaceAll(',', '.'));
    if (value == null) return;
    final unit = _minorUnit(_currency);
    setState(() => _tip = (value * unit).round().clamp(0, max));
  }

  /// Asks Telegram for a short-lived password that lets a saved card be used:
  /// the two-step password proves it is the account's owner paying.
  Future<bool> _unlockSaved() async {
    try {
      final state = await _s.send('getTemporaryPasswordState');
      if (state.b('has_password') && state.i('valid_for') > 30) return true;
    } catch (_) {}
    if (!mounted) return false;
    final password = await askSecret(context, title: tr('输入两步验证密码'), subtitle: tr('使用保存的银行卡需要先验证两步验证密码。'), submitLabel: tr('确认'));
    if (password == null || !mounted) return false;
    try {
      await _s.send('createTemporaryPassword', {'password': password, 'valid_for': 1800});
      return true;
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
      return false;
    }
  }

  Future<void> _pay() async {
    final method = _method;
    if (method == null || _paying) return;
    final seller = userDisplayName(_s.users.users[widget.form.i('seller_bot_user_id')]);
    if (!await confirm(
      context,
      tr('支付 {amount}？', {'amount': formatPrice(_currency, _total)}),
      message: tr('将用「{method}」付给 {seller}。', {'method': method.title, 'seller': seller}),
      ok: tr('支付'),
    )) {
      return;
    }
    // Held from here: unlocking a saved card goes to the network after its dialog
    // closes, and a second tap on 支付 then would pay twice.
    if (!mounted) return;
    setState(() => _paying = true);
    if (method is SavedPaymentMethod && !await _unlockSaved()) {
      if (mounted) setState(() => _paying = false);
      return;
    }
    if (!mounted) return;
    try {
      final r = await _s.send('sendPaymentForm', {
        'input_invoice': widget.inputInvoice,
        'payment_form_id': widget.form['id'],
        'order_info_id': _orderId,
        'shipping_option_id': _shipping?.s('id') ?? '',
        'credentials': method.credentials,
        'tip_amount': _tip,
      });
      if (!mounted) return;
      if (r.b('success')) {
        showSnack(context, tr('付款成功'));
        Navigator.pop(context, 'paid');
        return;
      }
      // The bank wants to check it on a page of its own (3-D Secure).
      final url = r.s('verification_url');
      if (url.isNotEmpty) {
        await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => PaymentWebPage(url: url, verification: true)));
        if (!mounted) return;
        showSnack(context, tr('付款正在确认，完成后机器人会发来消息'));
        Navigator.pop(context, 'pending');
        return;
      }
      Navigator.pop(context, 'pending');
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final product = widget.form.o('product_info') ?? const <String, dynamic>{};
    final seller = _s.users.users[widget.form.i('seller_bot_user_id')];
    final providerUser = _s.users.users[_type.i('payment_provider_user_id')];
    final maxTip = _invoice.i('max_tip_amount');
    final period = _invoice.i('subscription_period');
    final order = _order;
    Widget price(String label, int amount, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: bold ? const TextStyle(fontWeight: FontWeight.w600) : TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
          Text(formatPrice(_currency, amount), style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null),
        ],
      ),
    );

    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('结账'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pickPhotoSize(product.o('photo'), target: 200) case final size?)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.small),
                      child: SizedBox.square(
                        dimension: 84,
                        child: TdImage(session: _s, file: size.o('photo'), minithumbnail: product.o('photo')?.o('minithumbnail')),
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(product.s('title'), style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        product.o('description')?.s('text') ?? '',
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      if (seller != null) ...[
                        const SizedBox(height: 4),
                        Text(tr('卖家：{name}', {'name': userDisplayName(seller)}), style: theme.textTheme.bodySmall),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_invoice.b('is_test'))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(tr('这是测试账单，不会真的扣款。'), style: TextStyle(color: scheme.tertiary)),
            ),
          for (final p in _invoice.l('price_parts')) price(p.s('label'), p.i('amount')),
          for (final p in _shipping?.l('price_parts') ?? const <Json>[]) price(p.s('label'), p.i('amount')),
          if (maxTip > 0) ...[
            price(tr('小费'), _tip),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final t in _invoice.li('suggested_tip_amounts'))
                    ChoiceChip(label: Text(formatPrice(_currency, t)), selected: _tip == t, onSelected: (on) => setState(() => _tip = on ? t : 0)),
                  ActionChip(label: Text(tr('自定义')), onPressed: _customTip),
                ],
              ),
            ),
          ],
          const Divider(indent: 16, endIndent: 16),
          price(tr('合计'), _total, bold: true),
          if (period > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                tr('这是订阅：每 {days} 天自动扣一次款，可以随时取消。', {'days': (period / 86400).round()}),
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.credit_card),
            title: Text(tr('付款方式')),
            subtitle: Text(_method?.title ?? tr('选择付款方式')),
            trailing: const Icon(Icons.chevron_right),
            onTap: _chooseMethod,
          ),
          if (_needsOrder)
            ListTile(
              leading: Icon(_invoice.b('need_shipping_address') ? Icons.local_shipping_outlined : Icons.badge_outlined),
              title: Text(_invoice.b('need_shipping_address') ? tr('收货信息') : tr('联系信息')),
              subtitle: Text(order == null || _orderId.isEmpty ? tr('填写') : _orderSummary(order)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _editOrder,
            ),
          if (_shippingOptions.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(tr('配送方式')),
              subtitle: Text(_shipping?.s('title') ?? tr('选择配送方式')),
              trailing: const Icon(Icons.chevron_right),
              onTap: _chooseShipping,
            ),
          if (_terms.isNotEmpty)
            CheckboxListTile(
              value: _acceptedTerms,
              onChanged: (v) => setState(() => _acceptedTerms = v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(tr('我已阅读并同意服务条款')),
              secondary: IconButton(
                icon: const Icon(Icons.open_in_new),
                tooltip: tr('服务条款'),
                onPressed: () => launchUrl(Uri.parse(_terms), mode: LaunchMode.externalApplication),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              tr('银行卡信息直接交给付款服务商{provider}处理，Telegram 和 CCGram 都不会保存卡号。', {'provider': providerUser == null ? '' : '「${userDisplayName(providerUser)}」'}),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton(
            onPressed: _ready && !_paying ? _pay : null,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _paying
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(tr('支付 {amount}', {'amount': formatPrice(_currency, _total)})),
          ),
        ),
      ),
    );
  }

  String _orderSummary(Json o) {
    final a = o.o('shipping_address');
    return [
      o.s('name'),
      o.s('phone_number'),
      o.s('email_address'),
      if (a != null) [a.s('street_line1'), a.s('city'), a.s('country_code')].where((s) => s.isNotEmpty).join(', '),
    ].where((s) => s.isNotEmpty).join(' · ');
  }
}

/// Minor units in one unit of [currency] (100 cents in a dollar).
int _minorUnit(String currency) {
  // formatPrice knows how many decimals each currency has: 1.00 → 100.
  final one = formatPrice(currency, 1);
  final dot = one.indexOf('.');
  if (dot < 0) return 1;
  final decimals = one.substring(dot + 1).split(' ').first.length;
  var unit = 1;
  for (var i = 0; i < decimals; i++) {
    unit *= 10;
  }
  return unit;
}

/// Taking a card for [provider]: number, expiry, security code, and what else
/// the provider asks for. Answers the token as a [NewPaymentMethod].
class CardEntryPage extends StatefulWidget {
  const CardEntryPage({super.key, required this.session, required this.provider, required this.test, this.canSave = false, this.needPassword = false});

  final Session session;
  final Json provider;
  final bool test;
  final bool canSave;

  /// Saving needs a two-step password, which the account does not have.
  final bool needPassword;

  @override
  State<CardEntryPage> createState() => _CardEntryPageState();
}

class _CardEntryPageState extends State<CardEntryPage> {
  final _number = TextEditingController();
  final _expiry = TextEditingController();
  final _cvc = TextEditingController();
  final _name = TextEditingController();
  final _postal = TextEditingController();
  String _country = '';
  bool _save = false;
  bool _busy = false;
  String? _error;

  bool get _needName => widget.provider.b('need_cardholder_name');
  bool get _needCountry => widget.provider.b('need_country');
  bool get _needPostal => widget.provider.b('need_postal_code');

  @override
  void dispose() {
    // Clear what was typed before letting the controllers go.
    for (final c in [_number, _expiry, _cvc, _name, _postal]) {
      c.clear();
      c.dispose();
    }
    super.dispose();
  }

  String get _digits => _number.text.replaceAll(RegExp(r'\D'), '');

  Future<void> _done() async {
    final digits = _digits;
    final brand = CardBrand.of(digits);
    final expiry = RegExp(r'^(\d{2})/(\d{2})$').firstMatch(_expiry.text);
    final month = int.tryParse(expiry?.group(1) ?? '') ?? 0;
    final year = 2000 + (int.tryParse(expiry?.group(2) ?? '') ?? 0);
    final now = DateTime.now();
    String? error;
    if (!cardNumberValid(digits)) {
      error = tr('卡号不正确');
    } else if (month < 1 || month > 12 || year < now.year || (year == now.year && month < now.month)) {
      error = tr('有效期不正确');
    } else if (_cvc.text.length != brand.cvcLength && !(brand == CardBrand.unknown && _cvc.text.length >= 3)) {
      error = tr('安全码不正确');
    } else if (_needName && _name.text.trim().isEmpty) {
      error = tr('请填写持卡人姓名');
    } else if (_needCountry && _country.isEmpty) {
      error = tr('请选择国家或地区');
    } else if (_needPostal && _postal.text.trim().isEmpty) {
      error = tr('请填写邮政编码');
    }
    setState(() => _error = error);
    if (error != null) return;
    setState(() => _busy = true);
    try {
      final card = CardDetails(
        number: digits,
        month: month,
        year: year,
        cvc: _cvc.text,
        name: _name.text.trim(),
        country: _country,
        postalCode: _postal.text.trim(),
      );
      final r = await CardTokenizer.tokenize(widget.provider, card, test: widget.test);
      if (!mounted) return;
      Navigator.pop(context, NewPaymentMethod(r.data, r.title, save: _save));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is CardTokenException ? e.message : describeError(e);
      });
    }
  }

  Future<void> _pickCountry() async {
    final code = await pickCountry(context, widget.session);
    if (code != null) setState(() => _country = code);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brand = CardBrand.of(_digits);
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('新银行卡'))),
      body: AutofillGroup(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              key: const ValueKey('card-number'),
              controller: _number,
              autofocus: true,
              keyboardType: TextInputType.number,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.creditCardNumber],
              inputFormatters: [_CardNumberFormatter()],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('卡号'), suffixText: brand.label.isEmpty ? null : brand.label),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('card-expiry'),
                    controller: _expiry,
                    keyboardType: TextInputType.number,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.creditCardExpirationDate],
                    inputFormatters: [_ExpiryFormatter()],
                    decoration: InputDecoration(labelText: tr('有效期'), hintText: 'MM/YY'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('card-cvc'),
                    controller: _cvc,
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.creditCardSecurityCode],
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    decoration: InputDecoration(labelText: tr('安全码'), hintText: 'CVC'),
                  ),
                ),
              ],
            ),
            if (_needName) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                autofillHints: const [AutofillHints.creditCardName],
                decoration: InputDecoration(labelText: tr('持卡人姓名')),
              ),
            ],
            if (_needCountry)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('国家或地区')),
                subtitle: Text(_country.isEmpty ? tr('选择') : _country),
                trailing: const Icon(Icons.chevron_right),
                onTap: _pickCountry,
              ),
            if (_needPostal) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _postal,
                autocorrect: false,
                autofillHints: const [AutofillHints.postalCode],
                decoration: InputDecoration(labelText: tr('邮政编码')),
              ),
            ],
            if (widget.canSave)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _save,
                onChanged: (v) => setState(() => _save = v),
                title: Text(tr('保存这张卡，下次直接用')),
                subtitle: Text(tr('由付款服务商保存，用的时候要输入两步验证密码。')),
              )
            else if (widget.needPassword)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(tr('设置两步验证密码后，才能保存银行卡下次使用。'), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _done,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(tr('完成')),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) {
    var digits = value.text.replaceAll(RegExp(r'\D'), '');
    final max = CardBrand.of(digits).maxLength;
    if (digits.length > max) digits = digits.substring(0, max);
    final text = formatCardNumber(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class _ExpiryFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) {
    var digits = value.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 4) digits = digits.substring(0, 4);
    // Deleting the slash deletes the digit before it.
    if (old.text.length == 3 && value.text.length == 2 && old.text.endsWith('/')) digits = digits.substring(0, 1);
    final text = digits.length >= 2 && !(old.text.length == 3 && value.text.length == 2) ? '${digits.substring(0, 2)}/${digits.substring(2)}' : digits;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Picks a country from Telegram's list; answers its two-letter code.
Future<String?> pickCountry(BuildContext context, Session s) async {
  final List<Json> countries;
  try {
    countries = (await s.send('getCountries')).l('countries').where((c) => !c.b('is_hidden')).toList();
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return null;
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      builder: (context, scroll) => ListView(
        controller: scroll,
        children: [
          for (final c in countries)
            ListTile(
              leading: Text(c.s('flag_emoji'), style: const TextStyle(fontSize: 22)),
              title: Text(c.s('name')),
              trailing: Text(c.s('country_code')),
              onTap: () => Navigator.pop(context, c.s('country_code')),
            ),
        ],
      ),
    ),
  );
}

/// Name, phone, email and address, as much as the invoice asks for. Each try
/// goes to [onSubmit] (the `orderInfo`, and whether to keep it for next time),
/// which answers why it was turned down; the page closes once it is not.
class OrderInfoPage extends StatefulWidget {
  const OrderInfoPage({super.key, required this.session, required this.invoice, required this.onSubmit, this.initial});

  final Session session;
  final Json invoice;
  final Json? initial;
  final Future<String?> Function(Json order, bool save) onSubmit;

  @override
  State<OrderInfoPage> createState() => _OrderInfoPageState();
}

class _OrderInfoPageState extends State<OrderInfoPage> {
  late final _name = TextEditingController(text: widget.initial?.s('name'));
  late final _phone = TextEditingController(text: widget.initial?.s('phone_number'));
  late final _email = TextEditingController(text: widget.initial?.s('email_address'));
  late final Json _address = widget.initial?.o('shipping_address') ?? const {};
  late final _street1 = TextEditingController(text: _address.s('street_line1'));
  late final _street2 = TextEditingController(text: _address.s('street_line2'));
  late final _city = TextEditingController(text: _address.s('city'));
  late final _state = TextEditingController(text: _address.s('state'));
  late final _postal = TextEditingController(text: _address.s('postal_code'));
  late String _country = _address.s('country_code');
  bool _save = true;
  bool _busy = false;
  String? _error;

  Json get _i => widget.invoice;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _street1, _street2, _city, _state, _postal]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _done() async {
    final missing = [
      if (_i.b('need_name') && _name.text.trim().isEmpty) tr('姓名'),
      if (_i.b('need_phone_number') && _phone.text.trim().isEmpty) tr('电话'),
      if (_i.b('need_email_address') && !_email.text.contains('@')) tr('邮箱'),
      if (_i.b('need_shipping_address') && _country.isEmpty) tr('国家或地区'),
      if (_i.b('need_shipping_address') && _city.text.trim().isEmpty) tr('城市'),
      if (_i.b('need_shipping_address') && _street1.text.trim().isEmpty) tr('地址'),
      if (_i.b('need_shipping_address') && _postal.text.trim().isEmpty) tr('邮政编码'),
    ];
    if (missing.isNotEmpty) {
      setState(() => _error = tr('请填写：{fields}', {'fields': listJoin(missing)}));
      return;
    }
    final order = <String, dynamic>{
      '@type': 'orderInfo',
      'name': _name.text.trim(),
      'phone_number': _phone.text.trim(),
      'email_address': _email.text.trim(),
      if (_i.b('need_shipping_address'))
        'shipping_address': {
          '@type': 'address',
          'country_code': _country,
          'state': _state.text.trim(),
          'city': _city.text.trim(),
          'street_line1': _street1.text.trim(),
          'street_line2': _street2.text.trim(),
          'postal_code': _postal.text.trim(),
        },
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSubmit(order, _save);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label, {TextInputType? type, Iterable<String>? hints}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: type,
        autofillHints: hints,
        decoration: InputDecoration(labelText: label),
      ),
    );
    return Scaffold(
      appBar: FloatingAppBar(title: Text(_i.b('need_shipping_address') ? tr('收货信息') : tr('联系信息'))),
      body: AutofillGroup(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_i.b('need_name')) field(_name, tr('姓名'), hints: const [AutofillHints.name]),
            if (_i.b('need_phone_number')) field(_phone, tr('电话'), type: TextInputType.phone, hints: const [AutofillHints.telephoneNumber]),
            if (_i.b('need_email_address')) field(_email, tr('邮箱'), type: TextInputType.emailAddress, hints: const [AutofillHints.email]),
            if (_i.b('need_shipping_address')) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('国家或地区')),
                subtitle: Text(_country.isEmpty ? tr('选择') : _country),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final code = await pickCountry(context, widget.session);
                  if (code != null) setState(() => _country = code);
                },
              ),
              field(_state, tr('省／州'), hints: const [AutofillHints.addressState]),
              field(_city, tr('城市'), hints: const [AutofillHints.addressCity]),
              field(_street1, tr('地址'), hints: const [AutofillHints.streetAddressLine1]),
              field(_street2, tr('地址（第二行）'), hints: const [AutofillHints.streetAddressLine2]),
              field(_postal, tr('邮政编码'), hints: const [AutofillHints.postalCode]),
            ],
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _save, onChanged: (v) => setState(() => _save = v), title: Text(tr('保存，下次付款时自动填写'))),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _done,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(tr('完成')),
            ),
          ],
        ),
      ),
    );
  }
}

/// A payment provider's own page: where it takes the card (answering with
/// what to send Telegram), or where the bank checks a payment ([verification];
/// it ends by going back to Telegram).
class PaymentWebPage extends StatefulWidget {
  const PaymentWebPage({super.key, required this.url, this.verification = false});

  final String url;
  final bool verification;

  @override
  State<PaymentWebPage> createState() => _PaymentWebPageState();
}

class _PaymentWebPageState extends State<PaymentWebPage> {
  bool _loading = true;
  String? _failed;

  void _event(String type, Json data) {
    if (type != 'payment_form_submit' || widget.verification) return;
    final credentials = data['credentials'];
    if (credentials == null) return;
    Navigator.pop<CardCredentials>(context, (
      data: credentials is String ? credentials : jsonEncode(credentials),
      title: data.s('title').isEmpty ? tr('银行卡') : data.s('title'),
    ));
  }

  void _open(String url) {
    final uri = Uri.tryParse(url);
    // The bank is done and sends the page back to Telegram.
    if (uri != null && (uri.scheme == 'tg' || uri.host == 't.me' || uri.host == 'telegram.me')) {
      Navigator.pop(context);
      return;
    }
    if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).colorScheme.surface;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(widget.verification ? tr('验证付款') : tr('付款'))),
      body: Stack(
        children: [
          MiniAppWebView.builder(
            MiniAppViewConfig(
              url: widget.url,
              sameOrigin: false,
              background: background,
              onCreated: (_) {},
              onEvent: _event,
              onOpen: _open,
              onLoaded: () => mounted ? setState(() => _loading = false) : null,
              onFailed: (m) => mounted ? setState(() => _failed = m) : null,
            ),
          ),
          if (_failed != null)
            Positioned.fill(
              child: ColoredBox(
                color: background,
                child: CenteredMessage(icon: Icons.cloud_off_outlined, title: tr('页面打不开'), subtitle: _failed),
              ),
            )
          else if (_loading)
            const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator()),
        ],
      ),
    );
  }
}

/// The receipt of a payment: what was bought, from whom, for how much, and how
/// it was paid. [messageId] is the `messagePaymentSuccessful`.
Future<void> showPaymentReceipt(BuildContext context, Session s, int chatId, int messageId) async {
  final Json receipt;
  try {
    receipt = await s.send('getPaymentReceipt', {'chat_id': chatId, 'message_id': messageId});
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _Receipt(session: s, receipt: receipt),
  );
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.session, required this.receipt});

  final Session session;
  final Json receipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final product = receipt.o('product_info') ?? const <String, dynamic>{};
    final type = receipt.o('type') ?? const <String, dynamic>{};
    final seller = session.users.users[receipt.i('seller_bot_user_id')];
    final stars = type.type == 'paymentReceiptTypeStars';
    final invoice = type.o('invoice') ?? const <String, dynamic>{};
    final currency = invoice.s('currency');
    final shipping = type.o('shipping_option');
    final order = type.o('order_info');
    final total = stars
        ? type.i('star_count')
        : priceTotal(invoice.l('price_parts')) + priceTotal(shipping?.l('price_parts') ?? const []) + type.i('tip_amount');
    Widget row(String label, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null,
            ),
          ),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('收据'), style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(product.s('title'), style: theme.textTheme.titleMedium),
            if ((product.o('description')?.s('text') ?? '').isNotEmpty)
              Text(product.o('description')!.s('text'), style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            row(tr('时间'), formatFullDate(receipt.i('date'))),
            if (seller != null) row(tr('卖家'), userDisplayName(seller)),
            if (stars) ...[
              row(tr('合计'), formatPrice('XTR', total), bold: true),
              if (type.s('transaction_id').isNotEmpty) row(tr('交易编号'), type.s('transaction_id')),
            ] else ...[
              for (final p in invoice.l('price_parts')) row(p.s('label'), formatPrice(currency, p.i('amount'))),
              if (shipping != null) ...[for (final p in shipping.l('price_parts')) row(p.s('label'), formatPrice(currency, p.i('amount')))],
              if (type.i('tip_amount') > 0) row(tr('小费'), formatPrice(currency, type.i('tip_amount'))),
              const Divider(),
              row(tr('合计'), formatPrice(currency, total), bold: true),
              if (type.s('credentials_title').isNotEmpty) row(tr('付款方式'), type.s('credentials_title')),
              if (shipping != null) row(tr('配送方式'), shipping.s('title')),
              if (order != null) ...[
                if (order.s('name').isNotEmpty) row(tr('姓名'), order.s('name')),
                if (order.s('phone_number').isNotEmpty) row(tr('电话'), order.s('phone_number')),
                if (order.s('email_address').isNotEmpty) row(tr('邮箱'), order.s('email_address')),
                if (order.o('shipping_address') case final a?)
                  row(
                    tr('地址'),
                    [
                      a.s('street_line1'),
                      a.s('street_line2'),
                      a.s('city'),
                      a.s('state'),
                      a.s('postal_code'),
                      a.s('country_code'),
                    ].where((s) => s.isNotEmpty).join(', '),
                  ),
              ],
              if (invoice.b('is_test')) Text(tr('测试账单'), style: TextStyle(color: scheme.tertiary)),
            ],
          ],
        ),
      ),
    );
  }
}
