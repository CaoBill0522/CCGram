import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../app.dart';
import '../../core/account_age.dart';
import '../../core/custom_emoji.dart';
import '../../core/dc.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../td/td_json.dart';
import '../chat/media_viewer.dart';
import '../chat/profile_extras.dart';
import '../auth/auth_pages.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'delete_account_page.dart';
import 'emoji_status_page.dart';
import 'devices_page.dart';
import 'two_step_page.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// The signed-in user's own profile: photo, name, bio, username, phone number.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.session});

  final Session session;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _photoBusy = false;

  Session get _s => widget.session;
  int get _myId => _s.users.myId;

  @override
  void initState() {
    super.initState();
    _s.users.loadUserFull(_myId).then((_) {
      if (mounted) setState(() {});
    });
  }

  void _push(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _reloadFull() async {
    await _s.users.loadUserFull(_myId);
    if (mounted) setState(() {});
  }

  /// The birthday, with or without the year, or none.
  Future<void> _editBirthday() async {
    final current = _s.users.userFull[_myId]?.o('birthdate');
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.cake_outlined), title: Text(tr('选择生日')), onTap: () => Navigator.pop(context, 'pick')),
            ListTile(leading: const Icon(Icons.event_outlined), title: Text(tr('选择生日（不显示年份）')), onTap: () => Navigator.pop(context, 'no_year')),
            if (current != null)
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                title: Text(tr('删除生日'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'clear'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    Json? birthdate;
    if (choice != 'clear') {
      final now = DateTime.now();
      final initial = current == null
          ? DateTime(now.year - 25, 1, 1)
          : DateTime(current.i('year') == 0 ? 2000 : current.i('year'), current.i('month'), current.i('day'));
      final picked = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(1900), lastDate: now, helpText: tr('生日'));
      if (picked == null || !mounted) return;
      birthdate = {'@type': 'birthdate', 'day': picked.day, 'month': picked.month, 'year': choice == 'no_year' ? 0 : picked.year};
    }
    try {
      await _s.send('setBirthdate', {'birthdate': birthdate});
      await _reloadFull();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  String? _personalChatTitle() {
    final id = _s.users.userFull[_myId]?.i('personal_chat_id') ?? 0;
    if (id == 0) return null;
    return _s.chats[id]?.s('title') ?? '…';
  }

  /// A public channel of one's own, shown on the profile.
  Future<void> _pickPersonalChat() async {
    final List<Json> chats;
    try {
      chats = [for (final id in (await _s.send('getSuitablePersonalChats')).li('chat_ids')) ?_s.chats[id]];
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
      return;
    }
    if (!mounted) return;
    final current = _s.users.userFull[_myId]?.i('personal_chat_id') ?? 0;
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (chats.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('你还没有可以展示的公开频道。'))),
            for (final c in chats)
              ListTile(
                leading: ChatAvatar(session: _s, chatId: c.i('id'), size: 36),
                title: Text(c.s('title')),
                trailing: c.i('id') == current ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                onTap: () => Navigator.pop(context, c.i('id')),
              ),
            if (current != 0) ListTile(leading: const Icon(Icons.close), title: Text(tr('不显示')), onTap: () => Navigator.pop(context, 0)),
          ],
        ),
      ),
    );
    if (picked == null || picked == current) return;
    try {
      await _s.send('setPersonalChat', {'chat_id': picked});
      await _reloadFull();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _photoMenu() async {
    final me = _s.users.myUser;
    final current = me?.o('profile_photo');
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('从相册选择')), onTap: () => Navigator.pop(context, 'gallery')),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('拍照')), onTap: () => Navigator.pop(context, 'camera')),
            if (current != null) ...[
              ListTile(leading: const Icon(Icons.visibility_outlined), title: Text(tr('查看当前头像')), onTap: () => Navigator.pop(context, 'view')),
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                title: Text(tr('删除当前头像'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      switch (choice) {
        case 'view':
          final big = current?.o('big');
          if (big == null) return;
          openPhoto(context, _s, {
            'sizes': [
              {'photo': big, 'width': 640, 'height': 640},
            ],
            'minithumbnail': current?.o('minithumbnail'),
          });
        case 'delete':
          if (!await confirm(context, tr('删除当前头像？'), ok: tr('删除'), destructive: true)) return;
          // The photo id is an int64, which TDLib sends and accepts as a string.
          await _s.send('deleteProfilePhoto', {'profile_photo_id': current!['id']});
          if (mounted) showSnack(context, tr('头像已删除'));
        default:
          final picked = await ImagePicker().pickImage(source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery, maxWidth: 2048, maxHeight: 2048);
          if (picked == null || !mounted) return;
          final cropped = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => AvatarCropPage(path: picked.path)));
          if (cropped == null || !mounted) return;
          setState(() => _photoBusy = true);
          await _s.send('setProfilePhoto', {
            'photo': {
              '@type': 'inputChatPhotoStatic',
              'photo': {'@type': 'inputFileLocal', 'path': cropped},
            },
            'is_public': false,
          });
          if (mounted) showSnack(context, tr('头像已更新'));
      }
    } catch (e) {
      if (mounted) showSnack(context, e is TdError ? describeError(e) : tr('操作失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _editName(Json me) async {
    final result = await _push2<List<String>>(
      _TextEditPage(
        title: tr('姓名'),
        fields: [_Field(tr('名字'), me.s('first_name'), maxLength: 64), _Field(tr('姓氏（可选）'), me.s('last_name'), maxLength: 64)],
        validate: (v) => v[0].trim().isEmpty ? tr('名字不能为空') : null,
        save: (v) => _s.send('setName', {'first_name': v[0].trim(), 'last_name': v[1].trim()}),
      ),
    );
    if (result != null && mounted) showSnack(context, tr('姓名已更新'));
  }

  Future<void> _editBio(String bio, bool premium) async {
    final result = await _push2<List<String>>(
      _TextEditPage(
        title: tr('简介'),
        fields: [_Field(tr('简介'), bio, maxLength: premium ? 140 : 70, lines: 3)],
        save: (v) async {
          await _s.send('setBio', {'bio': v[0].trim()});
          await _s.users.loadUserFull(_myId);
        },
      ),
    );
    if (result != null && mounted) setState(() {});
  }

  Future<T?> _push2<T>(Widget page) => Navigator.push<T>(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('个人资料')),
      body: ListenableBuilder(
        listenable: Listenable.merge([_s.users.me, _s.users.userListenable(_myId)]),
        builder: (context, _) {
          final me = _s.users.myUser;
          if (me == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
          final username = usernameOf(me);
          final bio = _s.users.userFull[_myId]?.o('bio')?.s('text') ?? '';
          final premium = me.b('is_premium');
          final dc = dcIdOfPhoto(me.o('profile_photo'));
          return ListView(
            children: [
              const SizedBox(height: 12),
              Center(
                child: GestureDetector(
                  onTap: _photoBusy ? null : _photoMenu,
                  child: Stack(
                    children: [
                      UserAvatar(session: _s, userId: _myId, size: 104),
                      if (_photoBusy)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: Colors.black45, borderRadius: AvatarStyle.of(context).radius(104)),
                            child: const Center(
                              child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: groupedBackground(scheme), width: 2.5),
                          ),
                          child: Icon(Icons.photo_camera, size: 17, color: scheme.onPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(tr('点击头像更换'), style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
              ),
              SettingsGroup(
                title: tr('资料'),
                dividerIndent: 16,
                children: [
                  SettingsRow(title: tr('姓名'), value: Text(userDisplayName(me)), onTap: () => _editName(me)),
                  SettingsRow(title: tr('简介'), value: Text(bio.isEmpty ? tr('未填写') : bio), onTap: () => _editBio(bio, premium)),
                  SettingsRow(
                    title: tr('用户名'),
                    value: Text(username == null ? tr('未设置') : '@$username'),
                    onTap: () => _push(UsernamePage(session: _s)),
                  ),
                  SettingsRow(title: tr('生日'), value: Text(birthdayText(_s.users.userFull[_myId]?.o('birthdate')) ?? tr('未设置')), onTap: _editBirthday),
                  SettingsRow(title: tr('个人频道'), value: Text(_personalChatTitle() ?? tr('未设置')), onTap: _pickPersonalChat),
                  // These two can be put out of sight (CCGram 净化).
                  if (App.settings.shows(Tidied.gifts))
                    SettingsRow(
                      title: tr('我收到的礼物'),
                      value: Text('${_s.users.userFull[_myId]?.i('gift_count') ?? 0}'),
                      onTap: () => _push(ReceivedGiftsPage(session: _s, owner: {'@type': 'messageSenderUser', 'user_id': _myId}, mine: true)),
                    ),
                  // The emoji next to the name (Premium).
                  if (App.settings.shows(Tidied.emojiStatus))
                    SettingsRow(
                      title: tr('表情状态'),
                      value: emojiStatusEmojiId(me.o('emoji_status')) == 0
                          ? Text(premium ? tr('未设置') : tr('需要 Premium'))
                          : EmojiStatusBadge(session: _s, status: me.o('emoji_status'), size: 20, padding: EdgeInsets.zero),
                      onTap: () => openEmojiStatusPicker(context, _s),
                    ),
                ],
              ),
              SettingsGroup(
                title: tr('账号信息'),
                dividerIndent: 16,
                footer: tr('注册时间是推算的，可能差几个月。'),
                children: [
                  SettingsRow(
                    title: tr('用户 ID'),
                    value: Text('$_myId'),
                    chevron: false,
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: '$_myId'));
                      showSnack(context, tr('用户 ID 已复制'));
                    },
                  ),
                  if (estimateRegistration(_myId) case final registration?) SettingsRow(title: tr('注册时间'), value: Text(registration.label)),
                  SettingsRow(title: tr('数据中心'), value: Text(dc == null ? tr('未知') : 'DC$dc · ${dcLocation(dc)}')),
                ],
              ),
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// 账号与安全: what signs the account in and keeps it safe, in one place.
class AccountSecurityPage extends StatelessWidget {
  const AccountSecurityPage({super.key, required this.session});

  final Session session;

  void _push(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('账号与安全')),
      body: ListenableBuilder(
        listenable: session.users.me,
        builder: (context, _) {
          final phone = session.users.myUser?.s('phone_number') ?? '';
          return ListView(
            children: [
              SettingsGroup(
                children: [
                  SettingsRow(
                    icon: Icons.phone_outlined,
                    iconColor: TileColors.green,
                    title: tr('手机号'),
                    value: Text(phone.isEmpty ? tr('未知') : '+$phone'),
                    onTap: () => _push(context, ChangePhonePage(session: session, current: phone)),
                  ),
                  SettingsRow(
                    icon: Icons.password,
                    iconColor: TileColors.indigo,
                    title: tr('两步验证'),
                    onTap: () => _push(context, TwoStepPage(session: session)),
                  ),
                  SettingsRow(
                    icon: Icons.devices_other_outlined,
                    iconColor: TileColors.blue,
                    title: tr('登录设备'),
                    onTap: () => _push(context, DevicesPage(session: session)),
                  ),
                ],
              ),
              SettingsGroup(
                children: [
                  SettingsRow(
                    title: tr('删除账号'),
                    centered: true,
                    destructive: true,
                    onTap: () => _push(context, DeleteAccountPage(session: session)),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Field {
  const _Field(this.label, this.initial, {this.maxLength, this.lines = 1});
  final String label;
  final String initial;
  final int? maxLength;
  final int lines;
}

/// A small form page: a few text fields and a save button in the app bar.
class _TextEditPage extends StatefulWidget {
  const _TextEditPage({required this.title, required this.fields, required this.save, this.validate});

  final String title;
  final List<_Field> fields;
  final Future<void> Function(List<String> values) save;
  final String? Function(List<String> values)? validate;

  @override
  State<_TextEditPage> createState() => _TextEditPageState();
}

class _TextEditPageState extends State<_TextEditPage> {
  late final _controllers = [for (final f in widget.fields) TextEditingController(text: f.initial)];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final values = [for (final c in _controllers) c.text];
    final problem = widget.validate?.call(values);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(values);
      if (mounted) Navigator.pop(context, values);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('保存')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (var i = 0; i < widget.fields.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _controllers[i],
                autofocus: i == 0,
                maxLength: widget.fields[i].maxLength,
                minLines: widget.fields[i].lines,
                maxLines: widget.fields[i].lines,
                decoration: InputDecoration(labelText: widget.fields[i].label),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Pick a username, with a live availability check.
class UsernamePage extends StatefulWidget {
  const UsernamePage({super.key, required this.session});

  final Session session;

  @override
  State<UsernamePage> createState() => _UsernamePageState();
}

class _UsernamePageState extends State<UsernamePage> {
  late final String _original = usernameOf(widget.session.users.myUser) ?? '';
  late final _controller = TextEditingController(text: _original);
  Timer? _debounce;
  int _generation = 0;
  bool _saving = false;

  /// null = nothing to show, otherwise (message, isOk).
  (String, bool)? _status;
  bool _available = false;

  Session get _s => widget.session;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String? _localProblem(String name) {
    if (name.isEmpty) return null;
    if (name.length < 5) return tr('用户名至少需要 5 个字符');
    if (name.length > 32) return tr('用户名最多 32 个字符');
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(name)) return tr('只能使用英文字母、数字和下划线');
    if (RegExp(r'^[0-9]').hasMatch(name)) return tr('不能以数字开头');
    return null;
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final name = value.trim();
    final gen = ++_generation;
    final problem = _localProblem(name);
    setState(() {
      _available = false;
      _status = problem == null ? null : (problem, false);
    });
    if (name.isEmpty || name == _original) {
      setState(() => _available = name != _original);
      return;
    }
    if (problem != null) return;
    setState(() => _status = (tr('正在检查…'), true));
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        // For the user's own username the "chat" is the private chat with oneself.
        final r = await _s.send('checkChatUsername', {'chat_id': _s.users.myId, 'username': name});
        if (gen != _generation || !mounted) return;
        final (message, ok) = switch (r.type) {
          'checkChatUsernameResultOk' => (tr('@{name} 可以使用', {'name': name}), true),
          'checkChatUsernameResultUsernameOccupied' => (tr('这个用户名已经被占用'), false),
          'checkChatUsernameResultUsernamePurchasable' => (tr('这个用户名需要在 Fragment 上购买'), false),
          'checkChatUsernameResultUsernameInvalid' => (tr('这个用户名不符合规则'), false),
          _ => (tr('暂时不能使用这个用户名'), false),
        };
        setState(() {
          _status = (message, ok);
          _available = ok;
        });
      } catch (e) {
        if (gen == _generation && mounted) setState(() => _status = (describeError(e), false));
      }
    });
  }

  Future<void> _save() async {
    final name = _controller.text.trim();
    if (name.isEmpty && _original.isNotEmpty) {
      if (!await confirm(context, tr('移除用户名？'), message: tr('别人将不能再通过 @{original} 找到你。', {'original': _original}), ok: tr('移除'), destructive: true)) return;
    }
    setState(() => _saving = true);
    try {
      await _s.send('setUsername', {'username': name});
      if (!mounted) return;
      showSnack(context, name.isEmpty ? tr('用户名已移除') : tr('用户名已更新为 @{name}', {'name': name}));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _status = (describeError(e), false));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = _controller.text.trim();
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('用户名')),
        actions: [
          TextButton(
            onPressed: _saving || !_available ? null : _save,
            child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('保存')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_]')), LengthLimitingTextInputFormatter(32)],
            decoration: InputDecoration(labelText: tr('用户名'), prefixText: '@'),
            onChanged: _onChanged,
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_status!.$1, style: TextStyle(color: _status!.$2 ? scheme.primary : scheme.error)),
            ),
          const SizedBox(height: 16),
          Text(tr('设置用户名后，别人不需要你的手机号就能通过它找到你。\n可以使用 a–z、0–9 和下划线，至少 5 个字符。清空并保存可以移除用户名。'), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          if (name.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(tr('你的链接：https://t.me/{name}', {'name': name}), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Moves the account to a new phone number: enter the number, then the code sent to it.
/// Why changing the phone number did not work.
String describeChangePhoneError(Object e) {
  if (e is TdError) {
    return switch (e.message) {
      'PHONE_NUMBER_OCCUPIED' => tr('这个手机号已经注册了另一个 Telegram 账号'),
      'PHONE_NUMBER_INVALID' => tr('手机号格式不正确'),
      'PHONE_CODE_INVALID' => tr('验证码不正确'),
      'PHONE_CODE_EXPIRED' => tr('验证码已过期，请重新获取'),
      final m when m.startsWith('FRESH_') || m.startsWith('PHONE_NUMBER_') || m.startsWith('PHONE_CODE_') => describeError(e),
      // Telegram documents changing the number as something its own apps do;
      // if it turns a third-party app away, say where it can be done.
      _ => tr('{reason}\n\n如果 Telegram 不允许在 CCGram 里更换，可以在 Telegram 官方 App 的「设置 → 我的账号 → 手机号」里更换。', {'reason': describeError(e)}),
    };
  }
  return describeError(e);
}

class ChangePhonePage extends StatefulWidget {
  const ChangePhonePage({super.key, required this.session, required this.current});

  final Session session;
  final String current;

  @override
  State<ChangePhonePage> createState() => _ChangePhonePageState();
}

class _ChangePhonePageState extends State<ChangePhonePage> {
  final _phone = TextEditingController(text: '+');
  final _code = TextEditingController();
  Json? _codeInfo;
  bool _busy = false;
  String? _error;

  Session get _s => widget.session;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = describeChangePhoneError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    final phone = _phone.text.replaceAll(RegExp(r'[^\d+]'), '');
    if (phone.length < 7) {
      setState(() => _error = tr('请输入带国际区号的新手机号，例如 +8613800000000'));
      return;
    }
    if (phone.replaceAll('+', '') == widget.current) {
      setState(() => _error = tr('这就是你现在的手机号'));
      return;
    }
    if (!await confirm(context, tr('更换为 {phone}？', {'phone': phone}), message: tr('验证通过后，这个账号将改用新手机号登录，旧手机号不再与它关联。'), ok: tr('发送验证码'))) return;
    await _run(() async {
      final info = await _s.send('sendPhoneNumberCode', {
        'phone_number': phone,
        'type': {'@type': 'phoneNumberCodeTypeChange'},
      });
      if (mounted) setState(() => _codeInfo = info);
    });
  }

  Future<void> _check() => _run(() async {
    await _s.send('checkPhoneNumberCode', {'code': _code.text.trim()});
    if (!mounted) return;
    showSnack(context, tr('手机号已更换'));
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = _codeInfo;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('更换手机号'))),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Icon(Icons.sim_card_outlined, size: 52, color: scheme.primary),
          const SizedBox(height: 16),
          if (info == null) ...[
            Text(tr('当前手机号 +{current}', {'current': widget.current}), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              tr('你的账号、联系人、聊天记录和媒体都会保留，只是换成用新手机号登录。新手机号必须能收到短信或电话，且没有注册过 Telegram。'),
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextField(
              key: const ValueKey('new-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              autofocus: true,
              style: const TextStyle(fontSize: 20, letterSpacing: 0.5),
              decoration: InputDecoration(labelText: tr('新手机号'), hintText: '+86 138 0000 0000'),
            ),
          ] else ...[
            Text(
              info.s('phone_number').isEmpty ? tr('输入验证码') : '+${info.s('phone_number').replaceFirst('+', '')}',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              codeSentText(info.o('type')),
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextField(
              key: const ValueKey('new-phone-code'),
              controller: _code,
              keyboardType: TextInputType.number,
              autofocus: true,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, letterSpacing: 8),
              decoration: InputDecoration(hintText: tr('验证码')),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: scheme.error),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : (info == null ? _sendCode : _check),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(info == null ? tr('下一步') : tr('确认更换')),
          ),
          if (info != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final r = await _s.send('resendPhoneNumberCode', {
                        'reason': {'@type': 'resendCodeReasonUserRequest'},
                      });
                      if (mounted) setState(() => _codeInfo = r);
                    }),
              child: Text(tr('重新发送验证码')),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Lets the user frame a square out of a picked photo. Pops with the path of the
/// cropped JPEG.
class AvatarCropPage extends StatefulWidget {
  const AvatarCropPage({super.key, required this.path});

  final String path;

  @override
  State<AvatarCropPage> createState() => _AvatarCropPageState();
}

class _AvatarCropPageState extends State<AvatarCropPage> {
  final _boundary = GlobalKey();
  final _transform = TransformationController();
  Size? _imageSize;
  bool _centered = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    try {
      final codec = await ui.instantiateImageCodec(await File(widget.path).readAsBytes());
      final frame = await codec.getNextFrame();
      if (mounted) setState(() => _imageSize = Size(frame.image.width.toDouble(), frame.image.height.toDouble()));
      frame.image.dispose();
    } catch (e) {
      if (mounted) {
        showSnack(context, tr('无法读取这张图片'));
        Navigator.pop(context);
      }
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    setState(() => _saving = true);
    try {
      final boundary = _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      // 1024 px output whatever the screen size.
      final image = await boundary.toImage(pixelRatio: 1024 / boundary.size.width);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width, height = image.height;
      image.dispose();
      if (data == null) throw StateError(tr('无法生成图片'));
      final jpeg = await compute(_encodeJpeg, (data.buffer.asUint8List(), width, height));
      final out = File('${Directory.systemTemp.path}/ccgram_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await out.writeAsBytes(jpeg);
      if (mounted) Navigator.pop(context, out.path);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, tr('裁剪失败：{describeError}', {'describeError': describeError(e)}));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final side = MediaQuery.sizeOf(context).width;
    final size = _imageSize;
    Widget body = const Center(child: CircularProgressIndicator(color: Colors.white));
    if (size != null) {
      // Scale the photo so its shorter side exactly fills the square.
      final scale = side / (size.width < size.height ? size.width : size.height);
      final w = size.width * scale, h = size.height * scale;
      if (!_centered) {
        _centered = true;
        _transform.value = Matrix4.translationValues(-(w - side) / 2, -(h - side) / 2, 0);
      }
      body = Center(
        child: SizedBox(
          width: side,
          height: side,
          child: Stack(
            children: [
              RepaintBoundary(
                key: _boundary,
                child: ClipRect(
                  child: InteractiveViewer(
                    transformationController: _transform,
                    constrained: false,
                    minScale: 1,
                    maxScale: 5,
                    child: Image.file(File(widget.path), width: w, height: h, fit: BoxFit.fill),
                  ),
                ),
              ),
              // Shows how the square will look once Telegram rounds it.
              const Positioned.fill(
                child: IgnorePointer(child: CustomPaint(painter: _CircleGuide())),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('移动和缩放'), style: TextStyle(color: Colors.white)),
        actions: [
          TextButton(
            onPressed: _saving || size == null ? null : _done,
            child: _saving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(tr('完成'), style: TextStyle(color: Colors.white, fontSize: 16)),
          ),
        ],
      ),
      body: body,
    );
  }
}

Uint8List _encodeJpeg((Uint8List, int, int) args) {
  final (rgba, width, height) = args;
  final image = img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4);
  return img.encodeJpg(image, quality: 90);
}

class _CircleGuide extends CustomPainter {
  const _CircleGuide();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shade = Path()
      ..addRect(rect)
      ..addOval(rect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawOval(
      rect.deflate(0.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white70,
    );
  }

  @override
  bool shouldRepaint(_CircleGuide oldDelegate) => false;
}
