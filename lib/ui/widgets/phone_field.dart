import 'package:flutter/material.dart';

import '../../core/phone_format.dart';
import 'country_picker.dart';
import 'design.dart';
import '../../l10n/l10n.dart';

final _nonDigit = RegExp(r'\D');

/// What is typed in a [PhoneField]: the number without its calling code, laid
/// out, and the country or region it belongs to.
class PhoneController extends TextEditingController {
  PhoneController() {
    addListener(_onChanged);
  }

  String _country = guessRegion();
  bool _picked = false;

  /// The country or region of the number, as a two-letter code.
  String get country => _country;

  /// The user chose [iso]; the number is laid out again for it.
  set country(String iso) {
    _picked = true;
    _setCountry(iso);
  }

  /// The digits typed, without the calling code shown in front of them.
  String get digits => text.replaceAll(_nonDigit, '');

  /// The whole number with its calling code, such as "+8613800138000".
  String get fullNumber {
    // A "+" whose calling code was not recognised: take it as typed.
    if (text.startsWith('+')) return '+$digits';
    return '+${callingCodeOf(_country)}$digits';
  }

  /// Starts with the region set in iOS Settings, unless the user already chose one
  /// or has started typing: a number being typed is not re-read for another country.
  void useSystemRegion(Regions regions) {
    if (!_picked && digits.isEmpty && regions.system != null) _setCountry(regions.system!);
  }

  void _setCountry(String iso) {
    _country = iso;
    final formatted = formatPhone(iso, digits);
    value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    // The flag changes even when the number does not.
    notifyListeners();
  }

  /// A number typed or pasted with "+" and its calling code picks the country itself.
  void _onChanged() {
    if (!text.startsWith('+')) return;
    final split = splitCallingCode(text.substring(1));
    if (split == null) return;
    final (code, rest) = split;
    _picked = true;
    _country = regionForCallingCode(code, current: _country);
    final formatted = formatPhone(_country, rest);
    value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

/// A phone number field with the country's flag and calling code in front;
/// tapping them picks another country or region. The number is laid out the
/// local way as it is typed.
class PhoneField extends StatefulWidget {
  const PhoneField({
    super.key,
    required this.controller,
    this.labelText,
    this.readOnly = false,
    this.autofocus = false,
    this.large = false,
    this.textInputAction,
    this.onSubmitted,
  });

  final PhoneController controller;

  /// 手机号 when not given.
  final String? labelText;

  /// While a number is being sent: it and its country stay as they are.
  final bool readOnly;
  final bool autofocus;

  /// Bigger digits, for a page that is mostly about the number.
  final bool large;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PhoneField> createState() => _PhoneFieldState();
}

class _PhoneFieldState extends State<PhoneField> {
  late final _formatter = PhoneInputFormatter(() => widget.controller.country);
  Regions? _regions = Regions.loaded;

  @override
  void initState() {
    super.initState();
    Regions.load().then((r) {
      if (!mounted) return;
      setState(() => _regions = r);
      widget.controller.useSystemRegion(r);
    });
  }

  Future<void> _choose() async {
    final regions = _regions ?? await Regions.load();
    if (!mounted) return;
    final iso = await pickCountry(context, regions, current: widget.controller.country);
    if (iso != null && mounted) widget.controller.country = iso;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final country = controller.country;
        return TextField(
          controller: controller,
          readOnly: widget.readOnly,
          keyboardType: TextInputType.phone,
          autofocus: widget.autofocus,
          autocorrect: false,
          inputFormatters: [_formatter],
          textInputAction: widget.textInputAction,
          style: widget.large ? const TextStyle(fontSize: 20, letterSpacing: 0.5) : null,
          decoration: InputDecoration(
            labelText: widget.labelText ?? tr('手机号'),
            hintText: examplePhone(country),
            helperText: _regions?.name(country),
            prefixIcon: _countryButton(context, country),
          ),
          onSubmitted: widget.onSubmitted,
        );
      },
    );
  }

  Widget _countryButton(BuildContext context, String country) {
    final scheme = Theme.of(context).colorScheme;
    final size = widget.large ? 20.0 : 16.0;
    return Semantics(
      button: true,
      label: tr('国家或地区：{v}', {'v': _regions?.name(country) ?? country}),
      child: InkWell(
        onTap: widget.readOnly ? null : _choose,
        borderRadius: BorderRadius.circular(Radii.small),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(flagEmoji(country), style: TextStyle(fontSize: size + 4)),
              const SizedBox(width: 6),
              Text('+${callingCodeOf(country)}', style: TextStyle(fontSize: size, letterSpacing: 0.5)),
              Icon(Icons.arrow_drop_down, color: scheme.onSurfaceVariant),
              Container(width: 1, height: size + 4, margin: const EdgeInsets.symmetric(horizontal: 4), color: scheme.outlineVariant),
            ],
          ),
        ),
      ),
    );
  }
}
