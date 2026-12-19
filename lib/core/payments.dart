// Paying bots in real money (银行卡付款). Telegram never sees the card: the
// app hands the card to the bot's payment provider (Stripe or Smart Glocal),
// which answers with a one-time token, and only that token goes to Telegram.
// Other providers take the card on a page of their own.
//
// Nothing here keeps or logs card details; they live in the fields on screen
// and in the one request to the provider.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../td/td_json.dart';
import '../l10n/l10n.dart';

enum CardBrand {
  visa('Visa'),
  mastercard('Mastercard'),
  amex('American Express'),
  unionPay('UnionPay'),
  jcb('JCB'),
  discover('Discover'),
  diners('Diners Club'),
  mir('Mir'),
  unknown('');

  const CardBrand(this.label);
  final String label;

  /// The brand a card number starts like.
  static CardBrand of(String digits) {
    int prefix(int n) => digits.length >= n ? int.parse(digits.substring(0, n)) : -1;
    if (digits.startsWith('4')) return visa;
    if (digits.startsWith('34') || digits.startsWith('37')) return amex;
    final p2 = prefix(2), p4 = prefix(4);
    if ((p2 >= 51 && p2 <= 55) || (p4 >= 2221 && p4 <= 2720)) return mastercard;
    if (p4 >= 2200 && p4 <= 2204) return mir;
    if (digits.startsWith('62')) return unionPay;
    if (digits.startsWith('35')) return jcb;
    if (digits.startsWith('6011') || digits.startsWith('65') || (prefix(3) >= 644 && prefix(3) <= 649)) return discover;
    if (digits.startsWith('36') || digits.startsWith('38') || (prefix(3) >= 300 && prefix(3) <= 305)) return diners;
    return unknown;
  }

  int get cvcLength => this == amex ? 4 : 3;

  /// How many digits its numbers have at most.
  int get maxLength => switch (this) {
    amex => 15,
    diners => 14,
    unionPay => 19,
    _ => 16,
  };

  /// Where the number is split into groups for reading.
  List<int> get groups => switch (this) {
    amex => const [4, 6, 5],
    diners => const [4, 6, 4],
    _ => const [4, 4, 4, 4, 3],
  };
}

/// [digits] with spaces between its groups, as cards print them.
String formatCardNumber(String digits) {
  final groups = CardBrand.of(digits).groups;
  final out = StringBuffer();
  var at = 0;
  for (final g in groups) {
    if (at >= digits.length) break;
    if (at > 0) out.write(' ');
    final end = at + g > digits.length ? digits.length : at + g;
    out.write(digits.substring(at, end));
    at = end;
  }
  return out.toString();
}

/// The check digit every card number ends with (Luhn).
bool cardNumberValid(String digits) {
  if (digits.length < 12 || digits.length > 19) return false;
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    var d = digits.codeUnitAt(digits.length - 1 - i) - 48;
    if (d < 0 || d > 9) return false;
    if (i.isOdd) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
  }
  return sum % 10 == 0;
}

/// A card as typed in. Kept only as long as the page that takes it.
class CardDetails {
  const CardDetails({
    required this.number,
    required this.month,
    required this.year,
    required this.cvc,
    this.name = '',
    this.country = '',
    this.postalCode = '',
  });

  final String number;
  final int month;

  /// Four digits.
  final int year;
  final String cvc;
  final String name;

  /// Two-letter code.
  final String country;
  final String postalCode;

  String get last4 => number.length >= 4 ? number.substring(number.length - 4) : number;

  /// "Visa *4242": what the card is called once given.
  String get title {
    final brand = CardBrand.of(number).label;
    return brand.isEmpty ? '*$last4' : '$brand *$last4';
  }
}

class CardTokenException implements Exception {
  CardTokenException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// What goes to Telegram for a card: `inputCredentialsNew.data`, and its name.
typedef CardCredentials = ({String data, String title});

abstract final class CardTokenizer {
  /// Stands in for the providers in the demo and tests; null for the real ones.
  static Future<CardCredentials> Function(Json provider, CardDetails card)? override;

  static http.Client Function() client = http.Client.new;

  /// Hands [card] to [provider] (TDLib's `PaymentProvider`) for a token.
  static Future<CardCredentials> tokenize(Json provider, CardDetails card, {required bool test}) {
    final o = override;
    if (o != null) return o(provider, card);
    return switch (provider.type) {
      'paymentProviderStripe' => _stripe(provider, card),
      'paymentProviderSmartGlocal' => _smartGlocal(provider, card, test: test),
      _ => throw CardTokenException(tr('这个付款服务商不支持在 CCGram 里填卡')),
    };
  }

  static Future<CardCredentials> _stripe(Json provider, CardDetails card) async {
    final c = client();
    try {
      final r = await c.post(
        Uri.parse('https://api.stripe.com/v1/tokens'),
        headers: {'Authorization': 'Bearer ${provider.s('publishable_key')}', 'Content-Type': 'application/x-www-form-urlencoded'},
        body: {
          'card[number]': card.number,
          'card[exp_month]': '${card.month}',
          'card[exp_year]': '${card.year}',
          'card[cvc]': card.cvc,
          if (card.name.isNotEmpty) 'card[name]': card.name,
          if (card.country.isNotEmpty) 'card[address_country]': card.country,
          if (card.postalCode.isNotEmpty) 'card[address_zip]': card.postalCode,
        },
      );
      final body = jsonDecode(r.body);
      if (body is! Map) throw CardTokenException(tr('付款服务商没有回应，请稍后再试'));
      final id = body['id'];
      if (r.statusCode != 200 || id is! String) {
        final message = (body['error'] as Map?)?['message'];
        throw CardTokenException(message is String && message.isNotEmpty ? message : tr('银行卡没有通过验证'));
      }
      final last4 = (body['card'] as Map?)?['last4'] as String? ?? card.last4;
      final brand = (body['card'] as Map?)?['brand'] as String? ?? CardBrand.of(card.number).label;
      return (data: jsonEncode({'type': 'card', 'id': id}), title: brand.isEmpty ? '*$last4' : '$brand *$last4');
    } on FormatException {
      throw CardTokenException(tr('付款服务商没有回应，请稍后再试'));
    } finally {
      c.close();
    }
  }

  static Future<CardCredentials> _smartGlocal(Json provider, CardDetails card, {required bool test}) async {
    final given = provider.s('tokenize_url');
    final url = given.isNotEmpty
        ? given
        : (test ? 'https://tgb-test.smart-glocal.com/cds/v1/tokenize/card' : 'https://tgb.smart-glocal.com/cds/v1/tokenize/card');
    String two(int n) => (n % 100).toString().padLeft(2, '0');
    final c = client();
    try {
      final r = await c.post(
        Uri.parse(url),
        headers: {'X-PUBLIC-TOKEN': provider.s('public_token'), 'Content-Type': 'application/json'},
        body: jsonEncode({
          'card': {'number': card.number, 'expiration_month': two(card.month), 'expiration_year': two(card.year), 'security_code': card.cvc},
        }),
      );
      final body = jsonDecode(r.body);
      final data = body is Map ? body['data'] : null;
      final token = data is Map ? data['token'] : null;
      if (r.statusCode != 200 || token is! String) throw CardTokenException(tr('银行卡没有通过验证'));
      return (data: jsonEncode({'type': 'card', 'token': token}), title: card.title);
    } on FormatException {
      throw CardTokenException(tr('付款服务商没有回应，请稍后再试'));
    } finally {
      c.close();
    }
  }
}

/// The total of an invoice's [parts] (`labeledPricePart`s).
int priceTotal(Iterable<Json> parts) => parts.fold(0, (sum, p) => sum + p.i('amount'));
