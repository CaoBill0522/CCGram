import 'package:flutter/material.dart';
import 'package:tdlib_native/tdlib_native.dart';

import '../../core/phone_format.dart';
import 'td_widgets.dart';
import '../../l10n/l10n.dart';

/// Names of the regions in Chinese and English, from iOS; and the region set in
/// iOS Settings. Fetched once.
class Regions {
  Regions._(this.system, this._names);

  /// The region set in iOS Settings, if phone numbers are known for it.
  final String? system;
  final Map<String, (String, String)> _names;

  static Future<Regions>? _loading;
  static Regions? _loaded;

  /// The regions, if they were already fetched.
  static Regions? get loaded => _loaded;

  // Once fetched, each caller gets a future of its own rather than the shared one.
  static Future<Regions> load() async => _loaded ?? await (_loading ??= _fetch().then((r) => _loaded = r));

  static Future<Regions> _fetch() async {
    final codes = phoneRegions();
    try {
      final r = await systemRegions(codes);
      return Regions._(isPhoneRegion(r.region) ? r.region!.toUpperCase() : null, r.names);
    } catch (_) {
      return Regions._(null, const {});
    }
  }

  /// In Chinese when the app speaks it, otherwise in English (the system gives these two).
  String name(String iso) => (L10n.current.isChinese ? _names[iso]?.$1 : _names[iso]?.$2) ?? iso;
  String englishName(String iso) => _names[iso]?.$2 ?? iso;
}

/// The region to start with before iOS has answered: the one in the language setting.
String guessRegion() {
  final code = WidgetsBinding.instance.platformDispatcher.locale.countryCode;
  return isPhoneRegion(code) ? code!.toUpperCase() : 'CN';
}

/// Lets the user pick a country or region; returns its two-letter code.
Future<String?> pickCountry(BuildContext context, Regions regions, {required String current}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: _CountryList(regions: regions, current: current),
    ),
  );
}

class _CountryList extends StatefulWidget {
  const _CountryList({required this.regions, required this.current});

  final Regions regions;
  final String current;

  @override
  State<_CountryList> createState() => _CountryListState();
}

class _CountryListState extends State<_CountryList> {
  final _search = TextEditingController();
  String _query = '';
  late final List<String> _all;

  @override
  void initState() {
    super.initState();
    final r = widget.regions;
    _all = phoneRegions()..sort((a, b) => r.englishName(a).compareTo(r.englishName(b)));
    // The chosen one and the one set on the phone come first.
    for (final iso in {r.system, widget.current}.whereType<String>()) {
      _all
        ..remove(iso)
        ..insert(0, iso);
    }
    _search.addListener(() {
      // Pinyin is still being spelled; wait for the word.
      if (isComposing(_search.value)) return;
      final q = _search.text.trim().toLowerCase();
      if (q != _query) setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(String iso) {
    if (_query.isEmpty) return true;
    final r = widget.regions;
    final code = '${callingCodeOf(iso)}';
    final q = _query.startsWith('+') ? _query.substring(1) : _query;
    return r.name(iso).contains(q) || r.englishName(iso).toLowerCase().contains(q) || iso.toLowerCase() == q || (q.isNotEmpty && code.startsWith(q));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.regions;
    final shown = _all.where(_matches).toList();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _search,
            autofocus: false,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(hintText: tr('搜索国家或地区、区号'), prefixIcon: Icon(Icons.search), isDense: true),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? CenteredMessage(icon: Icons.public_off, title: tr('没有找到'))
              : ListView.builder(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final iso = shown[i];
                    final selected = iso == widget.current;
                    return ListTile(
                      leading: Text(flagEmoji(iso), style: const TextStyle(fontSize: 28)),
                      title: Text(r.name(iso)),
                      subtitle: r.englishName(iso) == r.name(iso) ? null : Text(r.englishName(iso), maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Text(
                        '+${callingCodeOf(iso)}',
                        style: TextStyle(
                          fontSize: 15,
                          color: selected ? scheme.primary : scheme.onSurfaceVariant,
                          fontWeight: selected ? FontWeight.w600 : null,
                        ),
                      ),
                      selected: selected,
                      onTap: () => Navigator.pop(context, iso),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
