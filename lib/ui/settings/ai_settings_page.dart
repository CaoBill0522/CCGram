import 'package:flutter/material.dart';

import '../../ai/ai_service.dart';
import '../../app.dart';
import '../../core/errors.dart';
import '../ai/ai_consent.dart';
import '../widgets/grouped.dart';
import '../widgets/motion.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// AI settings: one switch for all AI features, and the user's own service —
/// request format, address, key — with its models fetched to pick from.
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _search = TextEditingController();
  final _manual = TextEditingController();
  late final _lang = TextEditingController(text: App.settings.translateTo);
  bool _obscure = true;
  bool _fetching = false;
  bool _testing = false;
  String? _fetchError;
  String _filter = '';

  /// Format being edited; becomes the one in use once saved.
  late AiFormat _format = App.ai.format;

  @override
  void initState() {
    super.initState();
    _loadFields();
    _search.addListener(() {
      if (isComposing(_search.value)) return;
      final q = _search.text.trim().toLowerCase();
      if (q != _filter) setState(() => _filter = q);
    });
  }

  void _loadFields() {
    _url.text = App.ai.baseUrlFor(_format);
    _key.text = App.ai.keyFor(_format);
    _fetchError = null;
  }

  @override
  void dispose() {
    for (final c in [_url, _key, _search, _manual, _lang]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Keeps what was typed, then fetches the service's models to choose from.
  Future<void> _saveAndFetch() async {
    FocusScope.of(context).unfocus();
    final s = App.settings;
    s.aiFormat = _format.name;
    s.setAiBaseUrl(_format.name, _url.text.trim());
    await App.config.saveAiKey(_format.name, _key.text);
    if (_url.text.trim().isEmpty || _key.text.trim().isEmpty) {
      setState(() => _fetchError = _url.text.trim().isEmpty ? tr('请填写接口地址') : tr('请填写 API Key'));
      return;
    }
    setState(() {
      _fetching = true;
      _fetchError = null;
    });
    try {
      final models = await App.ai.fetchModels(_format);
      // Keep the chosen model if the service still has it; else the user picks one.
      if (!models.any((m) => m.id == App.ai.model) && models.length == 1) s.setAiModel(_format.name, models.first.id);
      if (mounted) showSnack(context, tr('已保存，获取到 {n} 个模型', {'n': models.length}));
    } catch (e) {
      if (mounted) setState(() => _fetchError = describeError(e));
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  /// Turning AI on asks first, if it was never agreed to.
  Future<void> _setEnabled(bool on) async {
    if (on && !await ensureAiConsent(context)) return;
    App.settings.aiEnabled = on;
  }

  Future<void> _test() async {
    if (!await ensureAiConsent(context) || !mounted) return;
    setState(() => _testing = true);
    try {
      final r = await App.ai.complete(system: tr('用一句话回答。'), user: tr('用中文打个招呼，并说出你是哪个模型。'), effort: 'low');
      if (mounted) showSnack(context, tr('连接成功：{r}', {'r': r}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: App.ai,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final note = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
        final on = App.ai.enabled;
        return GroupedScaffold(
          title: const Text('AI'),
          body: ListView(
            children: [
              SettingsGroup(
                children: [
                  SettingsRow(
                    title: tr('启用 AI 功能'),
                    trailing: Switch.adaptive(value: on, onChanged: _setEnabled),
                    onTap: () => _setEnabled(!on),
                  ),
                ],
              ),
              Reveal(child: on ? _serviceSettings(context, note) : null),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }

  Widget _serviceSettings(BuildContext context, TextStyle note) {
    final s = App.settings;
    final saved = s.aiFormat == _format.name && App.ai.baseUrlFor(_format).isNotEmpty && App.ai.keyFor(_format).isNotEmpty;
    final models = App.ai.modelsFor(_format);
    final chosen = s.aiModel(_format.name) ?? '';
    final url = _url.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          title: tr('接口格式'),
          children: [
            GroupedContent(
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<AiFormat>(
                  segments: [for (final f in AiFormat.values) ButtonSegment(value: f, label: Text(f.label))],
                  selected: {_format},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() {
                    _format = v.first;
                    _loadFields();
                  }),
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: tr('接口地址'),
          footer: url.isEmpty ? null : tr('请求会发到 {v}', {'v': AiService.endpoint(_format, url, _format == AiFormat.openai ? 'chat/completions' : 'messages')}),
          children: [
            GroupedContent(
              child: TextField(
                controller: _url,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(hintText: tr('例如 {exampleUrl}', {'exampleUrl': _format.exampleUrl})),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'API Key',
          footer: tr('只保存在这台手机的钥匙串里。摘要、问答、翻译和回复建议会把相关聊天内容发给这个服务；私密聊天里不提供。'),
          children: [
            GroupedContent(
              child: TextField(
                controller: _key,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: tr('填写你自己的 Key'),
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: FilledButton(
            onPressed: _fetching ? null : _saveAndFetch,
            child: _fetching
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(tr('保存并获取模型列表')),
          ),
        ),
        if (_fetchError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
            child: Text(_fetchError!, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
          ),
        if (saved)
          SettingsGroup(
            title: tr('模型'),
            children: [
              GroupedContent(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _modelPicker(context, models, chosen, note)),
              ),
            ],
          ),
        SettingsGroup(
          title: tr('翻译目标语言'),
          children: [
            GroupedContent(
              child: TextField(
                controller: _lang,
                decoration: InputDecoration(hintText: L10n.current.nativeName),
                onChanged: (v) => s.translateTo = v,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: tr('摘要和问答最多读取的消息数'),
          footer: tr('{summaryMessageLimit} 条', {'summaryMessageLimit': s.summaryMessageLimit}),
          children: [
            GroupedContent(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Slider(
                value: s.summaryMessageLimit.toDouble(),
                min: 50,
                max: 1000,
                divisions: 19,
                label: tr('{summaryMessageLimit} 条', {'summaryMessageLimit': s.summaryMessageLimit}),
                onChanged: (v) => s.summaryMessageLimit = v.round(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _modelPicker(BuildContext context, List<AiModel> models, String chosen, TextStyle note) {
    final s = App.settings;
    final shown = _filter.isEmpty ? models : models.where((m) => m.id.toLowerCase().contains(_filter) || m.name.toLowerCase().contains(_filter)).toList();
    return [
      if (models.isEmpty)
        Text(tr('还没有获取到模型列表。如果这个服务不提供列表，可以在下面直接填写模型名。'), style: note)
      else ...[
        if (models.length > 8)
          TextField(
            controller: _search,
            decoration: InputDecoration(hintText: tr('搜索模型'), prefixIcon: Icon(Icons.search), isDense: true),
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: RadioGroup<String>(
            groupValue: chosen,
            onChanged: (v) {
              if (v != null) s.setAiModel(_format.name, v);
            },
            child: ListView(
              shrinkWrap: true,
              children: [for (final m in shown) RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true, value: m.id, title: Text(m.label))],
            ),
          ),
        ),
      ],
      const SizedBox(height: 6),
      // For services whose list is missing or does not include what the user wants.
      TextField(
        controller: _manual,
        autocorrect: false,
        decoration: InputDecoration(
          hintText: chosen.isNotEmpty && !models.any((m) => m.id == chosen) ? tr('当前：{chosen}', {'chosen': chosen}) : tr('或手动填写模型名'),
          isDense: true,
          suffixIcon: IconButton(
            icon: const Icon(Icons.check),
            tooltip: tr('使用这个模型'),
            onPressed: () {
              final v = _manual.text.trim();
              if (v.isEmpty) return;
              s.setAiModel(_format.name, v);
              _manual.clear();
              FocusScope.of(context).unfocus();
            },
          ),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.tonal(
        onPressed: _testing || !App.ai.isConfigured ? null : _test,
        child: _testing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(chosen.isEmpty ? tr('先选一个模型') : tr('测试连接')),
      ),
    ];
  }
}
