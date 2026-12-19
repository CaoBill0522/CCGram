// Telegram Business (Premium): where and when the business is open, the
// greeting new customers get, the message sent while away, quick replies, the
// intro shown in an empty chat, and links that open a chat with set text.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'two_step_page.dart' show askLine;
import '../widgets/glass.dart';

const _greeting = 'hello', _away = 'away';

class BusinessPage extends StatefulWidget {
  const BusinessPage({super.key, required this.session});

  final Session session;

  @override
  State<BusinessPage> createState() => _BusinessPageState();
}

class _BusinessPageState extends State<BusinessPage> {
  Session get _s => widget.session;
  Json _info = const {};
  bool _loaded = false;

  bool get _premium => _s.users.myUser?.b('is_premium') ?? false;

  @override
  void initState() {
    super.initState();
    _s.quickReplies.load();
    _load();
  }

  Future<void> _load() async {
    try {
      final full = await _s.send('getUserFullInfo', {'user_id': _s.users.myId});
      if (mounted) {
        setState(() {
          _info = full.o('business_info') ?? const {};
          _loaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_premium) {
      showSnack(context, tr('Telegram Business 需要 Telegram Premium'));
      return;
    }
    try {
      await action();
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _push(Widget page) async {
    if (!_premium) {
      showSnack(context, tr('Telegram Business 需要 Telegram Premium'));
      return;
    }
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    await _load();
  }

  Future<void> _editLocation() => _run(() async {
    final address = await askLine(context, title: tr('营业地点'), label: tr('地址（留空则不显示）'), maxLength: 96);
    if (address == null) return;
    await _s.send('setBusinessLocation', {
      'location': address.trim().isEmpty ? null : {'@type': 'businessLocation', 'address': address.trim()},
    });
  });

  Future<void> _editIntro() => _run(() async {
    final title = await askLine(context, title: tr('开场介绍'), label: tr('标题'), maxLength: 32);
    if (title == null || !mounted) return;
    final message = await askLine(context, title: tr('开场介绍'), label: tr('内容'), maxLength: 70);
    if (message == null) return;
    await _s.send('setBusinessStartPage', {
      'start_page': title.trim().isEmpty && message.trim().isEmpty
          ? null
          : {'@type': 'inputBusinessStartPage', 'title': title.trim(), 'message': message.trim()},
    });
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final location = _info.o('location')?.s('address') ?? '';
    final hours = _info.o('opening_hours');
    final start = _info.o('start_page');
    return GroupedScaffold(
      title: Text(tr('Telegram Business')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListenableBuilder(
              listenable: _s.quickReplies,
              builder: (context, _) => ListView(
                children: [
                  if (!_premium)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(tr('这些功能需要 Telegram Premium。可以先看看，开通后就能设置。'), style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                  SettingsGroup(
                    title: tr('资料'),
                    children: [
                      SettingsRow(
                        icon: Icons.place_outlined,
                        iconColor: TileColors.red,
                        title: tr('营业地点'),
                        value: Text(location.isEmpty ? tr('未设置') : location),
                        onTap: _editLocation,
                      ),
                      SettingsRow(
                        icon: Icons.schedule,
                        iconColor: TileColors.green,
                        title: tr('营业时间'),
                        value: Text(hours == null ? tr('未设置') : tr('已设置')),
                        onTap: () => _push(OpeningHoursPage(session: _s, initial: hours)),
                      ),
                      SettingsRow(
                        icon: Icons.waving_hand_outlined,
                        iconColor: TileColors.orange,
                        title: tr('开场介绍'),
                        value: Text(start == null ? tr('未设置') : start.s('title')),
                        onTap: _editIntro,
                      ),
                    ],
                  ),
                  SettingsGroup(
                    title: tr('消息'),
                    children: [
                      SettingsRow(
                        icon: Icons.chat_bubble_outline,
                        iconColor: TileColors.blue,
                        title: tr('问候消息'),
                        value: Text(_info.o('greeting_message_settings') == null ? tr('关闭') : tr('开启')),
                        onTap: () => _push(AutoMessagePage(session: _s, away: false, initial: _info.o('greeting_message_settings'))),
                      ),
                      SettingsRow(
                        icon: Icons.nightlight_outlined,
                        iconColor: TileColors.indigo,
                        title: tr('离开消息'),
                        value: Text(_info.o('away_message_settings') == null ? tr('关闭') : tr('开启')),
                        onTap: () => _push(AutoMessagePage(session: _s, away: true, initial: _info.o('away_message_settings'))),
                      ),
                      SettingsRow(
                        icon: Icons.bolt_outlined,
                        iconColor: TileColors.orange,
                        title: tr('快捷回复'),
                        value: Text('${_s.quickReplies.shortcuts.where((q) => q.s('name') != _greeting && q.s('name') != _away).length}'),
                        onTap: () => _push(QuickRepliesPage(session: _s)),
                      ),
                      SettingsRow(
                        icon: Icons.link,
                        iconColor: TileColors.green,
                        title: tr('聊天链接'),
                        onTap: () => _push(ChatLinksPage(session: _s)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// Opening hours: each day open all day, closed, or from one time to another.
class OpeningHoursPage extends StatefulWidget {
  const OpeningHoursPage({super.key, required this.session, this.initial});

  final Session session;
  final Json? initial;

  @override
  State<OpeningHoursPage> createState() => _OpeningHoursPageState();
}

class _OpeningHoursPageState extends State<OpeningHoursPage> {
  static const _day = 24 * 60;

  /// For each day from Monday, its open time and close time in minutes; null: closed.
  late final List<(int, int)?> _days = List.generate(7, (d) {
    for (final h in widget.initial?.l('opening_hours') ?? const <Json>[]) {
      final start = h.i('start_minute'), end = h.i('end_minute');
      if (start ~/ _day == d) return (start % _day, end - d * _day);
    }
    return null;
  });
  bool _saving = false;

  List<String> get _names => [tr('星期一'), tr('星期二'), tr('星期三'), tr('星期四'), tr('星期五'), tr('星期六'), tr('星期日')];

  String _time(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  Future<void> _edit(int d) async {
    final current = _days[d] ?? (9 * 60, 18 * 60);
    final from = await showTimePicker(
      context: context,
      helpText: tr('开门时间'),
      initialTime: TimeOfDay(hour: current.$1 ~/ 60, minute: current.$1 % 60),
    );
    if (from == null || !mounted) return;
    final to = await showTimePicker(
      context: context,
      helpText: tr('关门时间'),
      initialTime: TimeOfDay(hour: (current.$2 ~/ 60) % 24, minute: current.$2 % 60),
    );
    if (to == null) return;
    final start = from.hour * 60 + from.minute;
    var end = to.hour * 60 + to.minute;
    // Closing after midnight.
    if (end <= start) end += _day;
    setState(() => _days[d] = (start, end));
  }

  /// The time zone with the phone's current offset, from Telegram's list.
  Future<String> _timeZone() async {
    final offset = DateTime.now().timeZoneOffset.inSeconds;
    final zones = (await widget.session.send('getTimeZones')).l('time_zones');
    return (zones.where((z) => z.i('utc_time_offset') == offset).firstOrNull ?? zones.firstOrNull)?.s('id') ?? 'UTC';
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final open = [
        for (var d = 0; d < 7; d++)
          if (_days[d] case final h?) {'@type': 'businessOpeningHoursInterval', 'start_minute': d * _day + h.$1, 'end_minute': d * _day + h.$2},
      ];
      await widget.session.send('setBusinessOpeningHours', {
        'opening_hours': open.isEmpty ? null : {'@type': 'businessOpeningHours', 'time_zone_id': await _timeZone(), 'opening_hours': open},
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, describeError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('营业时间')),
        actions: [TextButton(onPressed: _saving ? null : _save, child: Text(tr('保存')))],
      ),
      body: ListView(
        children: [
          for (var d = 0; d < 7; d++)
            SwitchListTile(
              title: Text(_names[d]),
              subtitle: Text(_days[d] == null ? tr('休息') : '${_time(_days[d]!.$1)} – ${_time(_days[d]!.$2 % _day)}'),
              value: _days[d] != null,
              onChanged: (on) => on ? _edit(d) : setState(() => _days[d] = null),
            ),
        ],
      ),
    );
  }
}

/// The greeting new customers get, or the message sent while away: a quick
/// reply ("hello" / "away") sent by itself, and to whom.
class AutoMessagePage extends StatefulWidget {
  const AutoMessagePage({super.key, required this.session, required this.away, this.initial});

  final Session session;
  final bool away;
  final Json? initial;

  @override
  State<AutoMessagePage> createState() => _AutoMessagePageState();
}

class _AutoMessagePageState extends State<AutoMessagePage> {
  Session get _s => widget.session;
  String get _name => widget.away ? _away : _greeting;
  late bool _on = widget.initial != null;
  late final _text = TextEditingController();
  late int _inactivity = widget.initial?.i('inactivity_days') ?? 7;
  late String _schedule = widget.initial?.o('schedule')?.type ?? 'businessAwayMessageScheduleOutsideOfOpeningHours';
  late bool _offlineOnly = widget.initial?.b('offline_only') ?? false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final shortcut = _s.quickReplies.byName(_name);
    final first = shortcut?.o('first_message')?.o('content');
    if (first?.type == 'messageText') _text.text = first!.o('text')?.s('text') ?? '';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      if (!_on) {
        await _s.send(widget.away ? 'setBusinessAwayMessageSettings' : 'setBusinessGreetingMessageSettings', {
          widget.away ? 'away_message_settings' : 'greeting_message_settings': null,
        });
        if (mounted) Navigator.pop(context);
        return;
      }
      final text = _text.text.trim();
      if (text.isEmpty) {
        setState(() => _saving = false);
        showSnack(context, tr('先写好要发的消息'));
        return;
      }
      final id = await saveQuickReplyText(_s, _name, text);
      final recipients = {
        '@type': 'businessRecipients',
        'chat_ids': const <int>[],
        'excluded_chat_ids': const <int>[],
        'select_existing_chats': widget.away,
        'select_new_chats': true,
        'select_contacts': widget.away,
        'select_non_contacts': true,
        'exclude_selected': false,
      };
      if (widget.away) {
        await _s.send('setBusinessAwayMessageSettings', {
          'away_message_settings': {
            '@type': 'businessAwayMessageSettings',
            'shortcut_id': id,
            'recipients': recipients,
            'schedule': {'@type': _schedule},
            'offline_only': _offlineOnly,
          },
        });
      } else {
        await _s.send('setBusinessGreetingMessageSettings', {
          'greeting_message_settings': {
            '@type': 'businessGreetingMessageSettings',
            'shortcut_id': id,
            'recipients': recipients,
            'inactivity_days': _inactivity,
          },
        });
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, describeError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(widget.away ? tr('离开消息') : tr('问候消息')),
        actions: [TextButton(onPressed: _saving ? null : _save, child: Text(tr('保存')))],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          SwitchListTile(title: Text(widget.away ? tr('发送离开消息') : tr('发送问候消息')), value: _on, onChanged: (v) => setState(() => _on = v)),
          if (_on) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _text,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(labelText: tr('消息内容')),
              ),
            ),
            if (widget.away) ...[
              RadioGroup<String>(
                groupValue: _schedule,
                onChanged: (v) => setState(() => _schedule = v ?? _schedule),
                child: Column(
                  children: [
                    for (final (type, label) in [
                      ('businessAwayMessageScheduleAlways', tr('一直发送')),
                      ('businessAwayMessageScheduleOutsideOfOpeningHours', tr('营业时间以外')),
                    ])
                      RadioListTile<String>(value: type, title: Text(label)),
                  ],
                ),
              ),
              SwitchListTile(title: Text(tr('只在我离线时发送')), value: _offlineOnly, onChanged: (v) => setState(() => _offlineOnly = v)),
            ] else
              ListTile(title: Text(tr('多久没聊算新对话'))),
            if (!widget.away)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    segments: [
                      for (final d in [7, 14, 21, 28]) ButtonSegment(value: d, label: Text(tr('{n} 天', {'n': d}))),
                    ],
                    selected: {_inactivity},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => setState(() => _inactivity = v.first),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Makes quick reply [name] be just [text] (made if it is not there yet);
/// answers its id.
Future<int> saveQuickReplyText(Session s, String name, String text) async {
  final existing = s.quickReplies.byName(name);
  if (existing != null) {
    final id = existing.i('id');
    final old = s.quickReplies.messages[id];
    final ids = old == null ? [if (existing.o('first_message') case final m?) m.i('id')] : [for (final m in old) m.i('id')];
    if (ids.isNotEmpty) await s.send('deleteQuickReplyShortcutMessages', {'shortcut_id': id, 'message_ids': ids});
  }
  final added = await s.send('addQuickReplyShortcutMessage', {
    'shortcut_name': name,
    'reply_to_message_id': 0,
    'input_message_content': {
      '@type': 'inputMessageText',
      'text': {'@type': 'formattedText', 'text': text, 'entities': const <Json>[]},
    },
  });
  // The shortcut's id arrives as an update; it may take a moment.
  for (var i = 0; i < 40; i++) {
    final shortcut = s.quickReplies.byName(name);
    if (shortcut != null) return shortcut.i('id');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw StateError('quick reply $name not found after adding ${added.i('id')}');
}

/// The quick replies, to add, change and delete.
class QuickRepliesPage extends StatelessWidget {
  const QuickRepliesPage({super.key, required this.session});

  final Session session;

  Future<void> _add(BuildContext context) async {
    final name = await askLine(context, title: tr('新快捷回复'), label: tr('名称（在聊天里输入 /名称 发送）'), maxLength: 32);
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final text = await askLine(context, title: '/${name.trim()}', label: tr('消息内容'));
    if (text == null || text.trim().isEmpty) return;
    try {
      await session.send('checkQuickReplyShortcutName', {'name': name.trim()});
      await saveQuickReplyText(session, name.trim(), text.trim());
    } catch (e) {
      if (context.mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('快捷回复'))),
      floatingActionButton: FloatingActionButton(tooltip: tr('新快捷回复'), onPressed: () => _add(context), child: const Icon(Icons.add)),
      body: ListenableBuilder(
        listenable: session.quickReplies,
        builder: (context, _) {
          final list = [
            for (final q in session.quickReplies.shortcuts)
              if (q.s('name') != _greeting && q.s('name') != _away) q,
          ];
          if (list.isEmpty) {
            return CenteredMessage(icon: Icons.bolt_outlined, title: tr('还没有快捷回复'));
          }
          return ListView(
            children: [
              for (final q in list)
                ListTile(
                  title: Text('/${q.s('name')}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [
                      contentText(q.o('first_message')?.o('content')),
                      if (q.i('message_count') > 1) tr('共 {n} 条', {'n': q.i('message_count')}),
                    ].where((t) => t.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) async {
                      try {
                        switch (action) {
                          case 'rename':
                            final name = await askLine(context, title: tr('改名'), label: tr('名称'), maxLength: 32);
                            if (name == null || name.trim().isEmpty) return;
                            await session.send('setQuickReplyShortcutName', {'shortcut_id': q.i('id'), 'name': name.trim()});
                          case 'delete':
                            if (!await confirm(context, tr('删除 /{name}？', {'name': q.s('name')}), ok: tr('删除'), destructive: true)) return;
                            await session.send('deleteQuickReplyShortcut', {'shortcut_id': q.i('id')});
                        }
                      } catch (e) {
                        if (context.mounted) showSnack(context, describeError(e));
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(value: 'rename', child: Text(tr('改名'))),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(tr('删除'), style: TextStyle(color: scheme.error)),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Links that open a chat with this account, with text already typed in.
class ChatLinksPage extends StatefulWidget {
  const ChatLinksPage({super.key, required this.session});

  final Session session;

  @override
  State<ChatLinksPage> createState() => _ChatLinksPageState();
}

class _ChatLinksPageState extends State<ChatLinksPage> {
  List<Json>? _links;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.session.send('getBusinessChatLinks');
      if (mounted) setState(() => _links = r.l('links'));
    } catch (e) {
      if (mounted) {
        setState(() => _links = const []);
        showSnack(context, describeError(e));
      }
    }
  }

  Future<void> _add() async {
    final text = await askLine(context, title: tr('新聊天链接'), label: tr('对方打开链接后输入框里的文字'));
    if (text == null || !mounted) return;
    final title = await askLine(context, title: tr('新聊天链接'), label: tr('链接名称（只有你看得到，可以不填）'), maxLength: 32);
    if (title == null) return;
    try {
      final link = await widget.session.send('createBusinessChatLink', {
        'link_info': {
          '@type': 'inputBusinessChatLink',
          'text': {'@type': 'formattedText', 'text': text, 'entities': const <Json>[]},
          'title': title,
        },
      });
      await Clipboard.setData(ClipboardData(text: link.s('link')));
      if (mounted) showSnack(context, tr('链接已创建并复制'));
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = _links;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('聊天链接'))),
      floatingActionButton: FloatingActionButton(tooltip: tr('新聊天链接'), onPressed: _add, child: const Icon(Icons.add_link)),
      body: links == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : links.isEmpty
          ? CenteredMessage(icon: Icons.link, title: tr('还没有聊天链接'))
          : ListView(
              children: [
                for (final l in links)
                  ListTile(
                    title: Text(l.s('title').isEmpty ? l.s('link') : l.s('title')),
                    subtitle: Text(
                      [
                        l.o('text')?.s('text') ?? '',
                        tr('{n} 次打开', {'n': l.i('view_count')}),
                      ].where((t) => t.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: l.s('link')));
                      if (context.mounted) showSnack(context, tr('已复制'));
                    },
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: tr('删除'),
                      onPressed: () async {
                        try {
                          await widget.session.send('deleteBusinessChatLink', {'link': l.s('link')});
                          await _load();
                        } catch (e) {
                          if (context.mounted) showSnack(context, describeError(e));
                        }
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
