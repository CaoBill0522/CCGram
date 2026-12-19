import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/session.dart';
import '../../core/warp.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// The built-in WARP proxy, and TDLib's own proxies (SOCKS5 / HTTP / MTProto).
/// Works before login too.
class ProxyPage extends StatefulWidget {
  const ProxyPage({super.key, required this.session});

  final Session session;

  @override
  State<ProxyPage> createState() => _ProxyPageState();
}

class _ProxyPageState extends State<ProxyPage> {
  List<Json> _proxies = [];
  final Map<int, String> _ping = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    Warp.instance.addListener(_onWarp);
    _load();
  }

  @override
  void dispose() {
    Warp.instance.removeListener(_onWarp);
    super.dispose();
  }

  void _onWarp() {
    if (mounted) setState(() {});
  }

  bool _switchingWarp = false;

  Future<void> _setWarp(bool on) async {
    if (_switchingWarp) return;
    setState(() => _switchingWarp = true);
    await Warp.instance.setEnabled(on);
    if (!mounted) return;
    setState(() => _switchingWarp = false);
    final failed = Warp.instance.startError;
    if (on && failed != null) showSnack(context, tr('WARP 启动失败：{e}', {'e': failed}));
    _load();
  }

  String _warpText() {
    final warp = Warp.instance;
    if (!warp.enabled) return tr('不用自己找代理，通过 Cloudflare 连接 Telegram');
    if (warp.startError != null) return tr('WARP 启动失败：{e}', {'e': warp.startError});
    final s = warp.status;
    switch (s.state) {
      case WarpState.registering:
        return s.error.isEmpty ? tr('正在注册 WARP…') : tr('注册没有成功，正在重试…');
      case WarpState.connecting:
        return tr('正在连接 {endpoint}…', {'endpoint': s.endpoint});
      case WarpState.connected:
        if (s.exitIp.isEmpty) return tr('已连接 · 入口 {endpoint}', {'endpoint': s.endpoint});
        final place = [s.exitLocation, s.exitSite].where((e) => e.isNotEmpty).join(' ');
        return '${tr('已连接 · 入口 {endpoint}', {'endpoint': s.endpoint})}\n${tr('出口 {exit}', {'exit': place.isEmpty ? s.exitIp : paren(s.exitIp, place)})}';
      case WarpState.scanning || WarpState.off:
        return s.tried == 0 ? tr('正在找能连上的线路…') : tr('正在找能连上的线路…已试 {n} 条', {'n': s.tried});
    }
  }

  Future<void> _load() async {
    try {
      final r = await widget.session.send('getProxies');
      if (!mounted) return;
      setState(() {
        // The entry that points at the built-in WARP tunnel has its own switch above.
        _proxies = r.l('proxies').where((p) => !Warp.isWarpProxy(p)).toList();
        _loading = false;
      });
      for (final p in _proxies) {
        _pingProxy(p);
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pingProxy(Json added) async {
    final id = added.i('id');
    setState(() => _ping[id] = tr('测速中…'));
    try {
      final r = await widget.session.send('pingProxy', {'proxy': added.o('proxy')});
      if (mounted) setState(() => _ping[id] = '${(r.d('seconds') * 1000).round()} ms');
    } catch (e) {
      if (mounted) setState(() => _ping[id] = tr('不可用'));
    }
  }

  Future<void> _toggle(Json added, bool enable) async {
    try {
      if (enable) {
        // One proxy at a time: this one takes over from the built-in WARP.
        if (Warp.instance.enabled) await Warp.instance.setEnabled(false);
        await widget.session.send('enableProxy', {'proxy_id': added.i('id')});
      } else {
        await widget.session.send('disableProxy');
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    _load();
  }

  Future<void> _remove(Json added) async {
    if (!await confirm(context, tr('删除这个代理？'), destructive: true, ok: tr('删除'))) return;
    try {
      await widget.session.send('removeProxy', {'proxy_id': added.i('id')});
    } catch (_) {}
    _load();
  }

  Future<void> _add() async {
    final proxy = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _ProxyForm(),
    );
    if (proxy == null) return;
    try {
      if (Warp.instance.enabled) await Warp.instance.setEnabled(false);
      await widget.session.send('addProxy', {'proxy': proxy, 'enable': true, 'comment': ''});
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    _load();
  }

  String _typeLabel(Json? type) => switch (type?.type) {
    'proxyTypeSocks5' => 'SOCKS5',
    'proxyTypeHttp' => 'HTTP',
    'proxyTypeMtproto' => 'MTProto',
    _ => tr('代理'),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final warp = Warp.instance;
    return GroupedScaffold(
      title: Text(tr('代理')),
      actions: [IconButton(icon: const Icon(Icons.add), tooltip: tr('添加代理'), onPressed: _add)],
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              children: [
                SettingsGroup(
                  dividerIndent: 16,
                  children: [
                    ListTile(
                      title: Text(tr('内置 WARP')),
                      subtitle: Text(_warpText()),
                      isThreeLine: warp.enabled && warp.status.exitIp.isNotEmpty,
                      trailing: Switch(value: warp.enabled, onChanged: _switchingWarp ? null : _setWarp),
                    ),
                    if (warp.enabled && warp.startError == null) ...[
                      ListTile(title: Text(tr('换一条线路')), enabled: warp.status.state == WarpState.connected, onTap: Warp.instance.rotate),
                      ListTile(
                        title: Text(tr('重新注册 WARP 账号')),
                        onTap: () async {
                          if (await confirm(context, tr('重新注册 WARP 账号？'), ok: tr('重新注册'))) Warp.instance.renew();
                        },
                      ),
                    ],
                  ],
                ),
                if (_proxies.isEmpty)
                  SettingsGroup(
                    dividerIndent: 16,
                    children: [
                      ListTile(
                        title: Text(tr('添加代理'), style: TextStyle(color: scheme.primary)),
                        onTap: _add,
                      ),
                    ],
                  )
                else
                  SettingsGroup(
                    dividerIndent: 16,
                    title: tr('自己的代理'),
                    children: [
                      for (final p in _proxies)
                        ListTile(
                          leading: Switch(value: p.b('is_enabled'), onChanged: (v) => _toggle(p, v)),
                          title: Text('${p.o('proxy')?.s('server')}:${p.o('proxy')?.i('port')}'),
                          subtitle: Text('${_typeLabel(p.o('proxy')?.o('type'))} · ${_ping[p.i('id')] ?? ''}'),
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline, color: scheme.error),
                            onPressed: () => _remove(p),
                          ),
                          onTap: () => _pingProxy(p),
                        ),
                    ],
                  ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}

class _ProxyForm extends StatefulWidget {
  const _ProxyForm();

  @override
  State<_ProxyForm> createState() => _ProxyFormState();
}

class _ProxyFormState extends State<_ProxyForm> {
  String _type = 'proxyTypeSocks5';
  final _server = TextEditingController(text: '127.0.0.1');
  final _port = TextEditingController(text: '7890');
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _secret = TextEditingController();
  String? _error;

  @override
  void dispose() {
    for (final c in [_server, _port, _user, _pass, _secret]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (_server.text.trim().isEmpty || port <= 0 || port > 65535) {
      setState(() => _error = tr('请填写服务器地址和有效端口'));
      return;
    }
    final Json type = switch (_type) {
      'proxyTypeMtproto' => {'@type': _type, 'secret': _secret.text.trim()},
      'proxyTypeHttp' => {'@type': _type, 'username': _user.text.trim(), 'password': _pass.text, 'http_only': false},
      _ => {'@type': _type, 'username': _user.text.trim(), 'password': _pass.text},
    };
    Navigator.pop<Json>(context, {'@type': 'proxy', 'server': _server.text.trim(), 'port': port, 'type': type});
  }

  @override
  Widget build(BuildContext context) {
    final mtproto = _type == 'proxyTypeMtproto';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('添加代理'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'proxyTypeSocks5', label: Text('SOCKS5')),
              ButtonSegment(value: 'proxyTypeHttp', label: Text('HTTP')),
              ButtonSegment(value: 'proxyTypeMtproto', label: Text('MTProto')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _server,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(labelText: tr('服务器')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: tr('端口')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (mtproto)
            TextField(
              controller: _secret,
              autocorrect: false,
              decoration: InputDecoration(labelText: tr('密钥 (secret)')),
            )
          else ...[
            TextField(
              controller: _user,
              autocorrect: false,
              decoration: InputDecoration(labelText: tr('用户名（可选）')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: InputDecoration(labelText: tr('密码（可选）')),
            ),
          ],
          if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
          const SizedBox(height: 20),
          FilledButton(onPressed: _submit, child: Text(tr('添加并启用'))),
        ],
      ),
    );
  }
}
