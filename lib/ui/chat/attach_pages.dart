// Sending a location, a contact, a poll or a die from the input bar's "more"
// panel, and the map Telegram draws for a location.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/device_location.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// A map of the area around [location], drawn by Telegram, with a pin where it is.
class MapThumb extends StatelessWidget {
  const MapThumb({super.key, required this.session, required this.location, required this.width, required this.height, this.chatId = 0, this.zoom = 15});

  final Session session;
  final Json location;
  final double width;
  final double height;

  /// The chat it is shown in, which Telegram is told.
  final int chatId;
  final int zoom;

  static final _maps = Expando<Map<String, Future<Json?>>>();

  Future<Json?> _file(BuildContext context) {
    final scale = MediaQuery.devicePixelRatioOf(context).round().clamp(1, 3);
    final w = width.round().clamp(16, 1024), h = height.round().clamp(16, 1024);
    final lat = location.d('latitude'), lon = location.d('longitude');
    final maps = _maps[session] ??= {};
    final key = '${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)},$zoom,$w,$h,$scale';
    return maps.putIfAbsent(key, () async {
      try {
        return await session.send('getMapThumbnailFile', {
          'location': {'@type': 'location', 'latitude': lat, 'longitude': lon, 'horizontal_accuracy': 0},
          'zoom': zoom,
          'width': w,
          'height': h,
          'scale': scale,
          'chat_id': chatId,
        });
      } catch (_) {
        maps.remove(key);
        return null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: scheme.surfaceContainerHighest),
          FutureBuilder<Json?>(
            future: _file(context),
            builder: (context, snap) => snap.data?.type != 'file'
                ? const SizedBox.shrink()
                : TdFileBuilder(
                    session: session,
                    file: snap.data,
                    builder: (context, path, _, _) => path == null ? const SizedBox.shrink() : Image.file(File(path), fit: BoxFit.cover, gaplessPlayback: true),
                  ),
          ),
          // The pin's point on the spot.
          const Align(
            alignment: Alignment(0, -0.18),
            child: Icon(
              Icons.location_on,
              size: 38,
              color: Color(0xFFFF3B30),
              shadows: [Shadow(blurRadius: 4, color: Colors.black26)],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the location page chooses: where, and for how many seconds it is kept
/// up to date (0 for a plain location).
typedef LocationPick = ({Json location, int livePeriod});

/// Where the phone is, to send as it is or as a live location.
class LocationPage extends StatefulWidget {
  const LocationPage({super.key, required this.session, required this.chatId, this.allowLive = true, this.showMap = true});

  final Session session;
  final int chatId;
  final bool allowLive;

  /// Off in secret chats: the map would tell Telegram's servers where it is.
  final bool showMap;

  @override
  State<LocationPage> createState() => _LocationPageState();
}

class _LocationPageState extends State<LocationPage> {
  Json? _here;
  LocationProblem? _problem;
  bool _locating = true;

  List<(int, String)> get _periods => [(15 * 60, tr('15 分钟')), (60 * 60, tr('1 小时')), (8 * 60 * 60, tr('8 小时'))];

  @override
  void initState() {
    super.initState();
    _locate();
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _problem = null;
    });
    try {
      final here = await DeviceLocation.current();
      if (mounted) setState(() => _here = here);
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _problem = e.problem);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final here = _here;
    return GroupedScaffold(
      title: Text(tr('位置')),
      actions: [IconButton(icon: const Icon(Icons.my_location), tooltip: tr('重新定位'), onPressed: _locating ? null : _locate)],
      body: here == null
          ? _locating
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
                : CenteredMessage(
                    icon: Icons.location_off_outlined,
                    title: _problem == LocationProblem.denied ? tr('CCGram 没有定位权限') : tr('暂时无法确定你的位置'),
                    subtitle: _problem == LocationProblem.denied ? tr('可以在系统设置里允许 CCGram 使用你的位置') : tr('到开阔的地方再试一次'),
                    action: _problem == LocationProblem.denied
                        ? FilledButton.tonal(onPressed: () => launchUrl(Uri.parse('app-settings:')), child: Text(tr('打开设置')))
                        : FilledButton.tonal(onPressed: _locate, child: Text(tr('重试'))),
                  )
          : ListView(
              children: [
                if (widget.showMap)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.page, 12, Space.page, 0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.large),
                      child: LayoutBuilder(
                        builder: (context, box) =>
                            MapThumb(session: widget.session, location: here, chatId: widget.chatId, width: box.maxWidth, height: 220, zoom: 16),
                      ),
                    ),
                  ),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      icon: Icons.location_on,
                      iconColor: TileColors.red,
                      title: tr('发送我的当前位置'),
                      subtitle: Text(
                        here.d('horizontal_accuracy') > 0
                            ? tr('精确到 {n} 米', {'n': here.d('horizontal_accuracy').round()})
                            : '${here.d('latitude').toStringAsFixed(5)}, ${here.d('longitude').toStringAsFixed(5)}',
                      ),
                      chevron: false,
                      onTap: () => Navigator.pop<LocationPick>(context, (location: here, livePeriod: 0)),
                    ),
                  ],
                ),
                if (widget.allowLive)
                  SettingsGroup(
                    title: tr('共享实时位置'),
                    footer: tr('CCGram 开着的时候才会更新。'),
                    children: [
                      for (final (seconds, label) in _periods)
                        SettingsRow(
                          icon: Icons.share_location,
                          iconColor: TileColors.green,
                          title: label,
                          chevron: false,
                          onTap: () => Navigator.pop<LocationPick>(context, (location: here, livePeriod: seconds)),
                        ),
                    ],
                  ),
              ],
            ),
    );
  }
}

/// One of the Telegram contacts, or the user, to send as a contact card.
class ContactPickerPage extends StatefulWidget {
  const ContactPickerPage({super.key, required this.session});

  final Session session;

  @override
  State<ContactPickerPage> createState() => _ContactPickerPageState();
}

class _ContactPickerPageState extends State<ContactPickerPage> {
  List<int>? _ids;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.session
        .send('getContacts')
        .then(
          (r) => mounted ? setState(() => _ids = r.li('user_ids')) : null,
          onError: (Object e) => mounted ? setState(() => _error = describeError(e)) : null,
        );
  }

  bool _matches(Json user) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return userDisplayName(user).toLowerCase().contains(q) || (usernameOf(user) ?? '').toLowerCase().contains(q) || user.s('phone_number').contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final scheme = Theme.of(context).colorScheme;
    final ids = _ids;
    final me = s.users.myUser;
    // A card needs a number: contacts who hide theirs can't be sent.
    final people = [
      for (final id in ids ?? const <int>[])
        if (s.users.users[id] case final u? when u.s('phone_number').isNotEmpty && _matches(u)) u,
    ]..sort((a, b) => userDisplayName(a).toLowerCase().compareTo(userDisplayName(b).toLowerCase()));
    Widget tile(Json user, {String? label}) => ListTile(
      leading: UserAvatar(session: s, userId: user.i('id'), size: 40),
      title: Text(label ?? userDisplayName(user), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('+${user.s('phone_number')}', style: TextStyle(color: scheme.onSurfaceVariant)),
      onTap: () => Navigator.pop(context, user),
    );
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('选择联系人')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, 8),
            child: TextField(
              decoration: InputDecoration(hintText: tr('搜索联系人'), prefixIcon: const Icon(Icons.search), isDense: true),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
        ),
      ),
      body: ids == null
          ? (_error == null ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5)) : CenteredMessage(icon: Icons.error_outline, title: _error!))
          : ListView(
              children: [
                if (me != null && me.s('phone_number').isNotEmpty && _query.isEmpty) tile(me, label: tr('我的联系方式')),
                for (final u in people) tile(u),
                if (people.isEmpty && _query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      tr('没有找到联系人'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Writing a poll (or a quiz). Returns TDLib's `inputMessagePoll`.
class PollComposerPage extends StatefulWidget {
  const PollComposerPage({super.key, this.channel = false});

  /// Polls in channels can only be anonymous.
  final bool channel;

  static const maxOptions = 10;

  @override
  State<PollComposerPage> createState() => _PollComposerPageState();
}

class _PollComposerPageState extends State<PollComposerPage> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  final _explanation = TextEditingController();
  bool _anonymous = true;
  bool _multiple = false;
  bool _quiz = false;

  /// The right answers of a quiz, by place in [_options].
  final _correct = <int>{};

  @override
  void initState() {
    super.initState();
    _question.addListener(_changed);
    for (final o in _options) {
      o.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _question.dispose();
    _explanation.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  void _changed() => setState(() {});

  List<int> get _filled => [
    for (var i = 0; i < _options.length; i++)
      if (_options[i].text.trim().isNotEmpty) i,
  ];

  bool get _ready => _question.text.trim().isNotEmpty && _filled.length >= 2 && (!_quiz || _correct.any(_filled.contains));

  void _add() {
    final c = TextEditingController()..addListener(_changed);
    setState(() => _options.add(c));
  }

  void _remove(int i) {
    _options.removeAt(i).dispose();
    setState(() {
      final kept = {
        for (final k in _correct)
          if (k != i) k > i ? k - 1 : k,
      };
      _correct
        ..clear()
        ..addAll(kept);
    });
  }

  void _toggleCorrect(int i) => setState(() {
    if (_correct.contains(i)) {
      _correct.remove(i);
    } else {
      if (!_multiple) _correct.clear();
      _correct.add(i);
    }
  });

  Json _text(String s) => {'@type': 'formattedText', 'text': s.trim(), 'entities': const <dynamic>[]};

  void _done() {
    final filled = _filled;
    final input = {
      '@type': 'inputMessagePoll',
      'question': _text(_question.text),
      'options': [
        for (final i in filled) {'@type': 'inputPollOption', 'text': _text(_options[i].text), 'media': null},
      ],
      'description': _text(''),
      'media': null,
      'is_anonymous': widget.channel || _anonymous,
      'allows_multiple_answers': _multiple,
      'allows_revoting': false,
      'members_only': false,
      'country_codes': const <String>[],
      'shuffle_options': false,
      'hide_results_until_closes': false,
      'type': _quiz
          ? {
              '@type': 'inputPollTypeQuiz',
              'correct_option_ids': [
                for (var k = 0; k < filled.length; k++)
                  if (_correct.contains(filled[k])) k,
              ],
              'explanation': _text(_explanation.text),
              'explanation_media': null,
            }
          : {'@type': 'inputPollTypeRegular', 'allow_adding_options': false},
      'open_period': 0,
      'close_date': 0,
      'is_closed': false,
    };
    Navigator.pop<Json>(context, input);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    InputDecoration field(String hint) => InputDecoration(hintText: hint, border: InputBorder.none, filled: false, isDense: true, counterText: '');
    Widget toggle(String title, bool value, ValueChanged<bool>? onChanged) => SettingsRow(
      title: title,
      trailing: Switch.adaptive(value: value, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
    return GroupedScaffold(
      title: Text(_quiz ? tr('新建测验') : tr('新建投票')),
      actions: [TextButton(onPressed: _ready ? _done : null, child: Text(tr('发送')))],
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SettingsGroup(
            title: tr('问题'),
            children: [
              GroupedContent(
                child: TextField(controller: _question, autofocus: true, maxLength: 255, maxLines: null, decoration: field(tr('问点什么'))),
              ),
            ],
          ),
          SettingsGroup(
            title: tr('选项'),
            footer: _quiz ? (_multiple ? tr('点选项前的圆圈，选出所有正确答案') : tr('点选项前的圆圈，选出正确答案')) : null,
            children: [
              for (var i = 0; i < _options.length; i++)
                Padding(
                  key: ObjectKey(_options[i]),
                  padding: EdgeInsets.fromLTRB(_quiz ? 2 : 14, 2, 2, 2),
                  child: Row(
                    children: [
                      if (_quiz)
                        IconButton(
                          tooltip: tr('正确答案'),
                          icon: Icon(
                            _correct.contains(i) ? Icons.check_circle : Icons.radio_button_unchecked,
                            color: _correct.contains(i) ? const Color(0xFF34C759) : scheme.outline,
                          ),
                          onPressed: () => _toggleCorrect(i),
                        ),
                      Expanded(
                        child: TextField(controller: _options[i], maxLength: 100, decoration: field(tr('选项 {n}', {'n': i + 1}))),
                      ),
                      if (_options.length > 2)
                        IconButton(
                          tooltip: tr('删除'),
                          icon: Icon(Icons.remove_circle_outline, color: scheme.error),
                          onPressed: () => _remove(i),
                        ),
                    ],
                  ),
                ),
              if (_options.length < PollComposerPage.maxOptions)
                SettingsRow(icon: Icons.add, iconColor: TileColors.blue, title: tr('添加选项'), chevron: false, onTap: _add),
            ],
          ),
          SettingsGroup(
            footer: widget.channel ? tr('频道里的投票都是匿名的。') : null,
            children: [
              toggle(tr('匿名投票'), widget.channel || _anonymous, widget.channel ? null : (v) => setState(() => _anonymous = v)),
              toggle(tr('允许多选'), _multiple, (v) {
                setState(() {
                  _multiple = v;
                  if (!v && _correct.length > 1) {
                    final first = _correct.reduce((a, b) => a < b ? a : b);
                    _correct
                      ..clear()
                      ..add(first);
                  }
                });
              }),
              toggle(tr('测验模式'), _quiz, (v) => setState(() => _quiz = v)),
            ],
          ),
          if (_quiz)
            SettingsGroup(
              title: tr('解释'),
              children: [
                GroupedContent(
                  child: TextField(controller: _explanation, maxLength: 200, maxLines: null, decoration: field(tr('为什么是这个答案'))),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// What Telegram rolls for: a die, darts, a ball, a slot machine…
const kDiceEmojis = ['🎲', '🎯', '🏀', '⚽', '🎳', '🎰'];

/// Picks what to roll. Null when dismissed.
Future<String?> showDicePicker(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tr('掷一下'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              for (final e in kDiceEmojis)
                InkWell(
                  borderRadius: BorderRadius.circular(Radii.large),
                  onTap: () => Navigator.pop(context, e),
                  child: Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.large)),
                    child: Text(e, style: const TextStyle(fontSize: 34)),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  ),
);
