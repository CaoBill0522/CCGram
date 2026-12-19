import 'dart:io';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/session.dart';
import '../../core/spam_check.dart';
import '../../td/td_json.dart';
import '../home/chat_list.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'account_backup_page.dart';
import 'account_wipe_page.dart';
import 'ai_settings_page.dart';
import 'chat_tools_pages.dart';
import 'personalize_pages.dart';
import 'privacy_page.dart';
import 'tidy_page.dart';
import '../../l10n/l10n.dart';

/// The app's own icon, light or dark with the theme, with the home screen's corners.
class CCGramLogo extends StatelessWidget {
  const CCGramLogo({super.key, this.size = 88});

  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(size * 0.225),
      child: Image.asset(
        dark ? 'assets/brand/ccgram-dark.png' : 'assets/brand/ccgram-light.png',
        width: size,
        height: size,
        // Sharp at any size it is shown at, without decoding the whole file.
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        semanticLabel: 'CCGram',
      ),
    );
  }
}

/// Features of CCGram's own, beyond what Telegram's apps do, behind a notice that
/// they are used at the user's own risk.
class CCGramFeaturesPage extends StatefulWidget {
  const CCGramFeaturesPage({super.key, required this.session});

  final Session session;

  @override
  State<CCGramFeaturesPage> createState() => _CCGramFeaturesPageState();
}

class _CCGramFeaturesPageState extends State<CCGramFeaturesPage> {
  bool _checking = false;
  bool _settingPrivacy = false;
  bool _clearingBlocks = false;

  static const _spinner = SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2));

  Future<void> _setPrivacy() async {
    final premium = widget.session.users.myUser?.b('is_premium') ?? false;
    final scheme = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('一键设置隐私')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('隐私设置会改成：')),
            const SizedBox(height: 8),
            for (final line in privacyPresetLines(premium: premium)) Padding(padding: const EdgeInsets.only(bottom: 3), child: Text(line)),
            const SizedBox(height: 10),
            Text(tr('你原来设置的例外（总是允许、永不允许的人）会保留。'), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('设置@@apply'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _settingPrivacy = true);
    try {
      final failed = await applyPrivacyPreset(widget.session);
      if (!mounted) return;
      if (failed.isEmpty) {
        showSnack(context, tr('隐私设置已更新'));
      } else {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('有些设置没改成')),
            content: Text(failed.join('\n')),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('知道了')))],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _settingPrivacy = false);
    }
  }

  Future<void> _clearBlocks() async {
    setState(() => _clearingBlocks = true);
    try {
      final senders = await blockedSenders(widget.session);
      if (!mounted) return;
      if (senders.isEmpty) {
        showSnack(context, tr('黑名单是空的'));
        return;
      }
      final ok = await confirm(
        context,
        tr('解除全部 {n} 个拉黑？', {'n': senders.length}),
        message: tr('黑名单里的人、机器人和频道都会被解除拉黑，他们可以再给你发消息、看到你的在线状态。'),
        ok: tr('全部解除'),
        destructive: true,
      );
      if (!ok || !mounted) return;
      final result = await unblockAll(widget.session, senders);
      if (!mounted) return;
      showSnack(
        context,
        result.error == null
            ? tr('已解除 {done} 个拉黑，黑名单已清空', {'done': result.done})
            : tr('已解除 {done} 个，剩下 {v} 个没解除：{error}', {'done': result.done, 'v': senders.length - result.done, 'error': result.error}),
      );
    } catch (e) {
      if (mounted) showSnack(context, tr('没能读取黑名单：{describeError}', {'describeError': describeError(e)}));
    } finally {
      if (mounted) setState(() => _clearingBlocks = false);
    }
  }

  Future<void> _checkLimits() async {
    setState(() => _checking = true);
    try {
      final result = await checkWithSpamBot(widget.session);
      if (mounted) await _showResult(result);
    } catch (e) {
      if (mounted) showSnack(context, tr('检测失败：{describeError}', {'describeError': describeError(e)}));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _showResult(SpamCheck result) async {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, title, explanation) = switch (result.status) {
      SpamStatus.clear => (Icons.check_circle, const Color(0xFF07C160), tr('账号对话状态正常'), tr('你的账号目前没有任何限制，可以正常给任何人发消息。')),
      SpamStatus.limited => (
        Icons.block,
        scheme.error,
        tr('双向限制'),
        tr('你的账号被 Telegram 的反垃圾系统限制了：不能给没有存你手机号的人发消息，也不能把他们拉进群组和频道；别人先联系你时，你可以回复。如果认为是误判，可以在 @SpamBot 里向管理员申诉。'),
      ),
      SpamStatus.unknown => (Icons.help_outline, scheme.onSurfaceVariant, tr('无法判断'), tr('没能从 @SpamBot 的回复里认出账号的状态，下面是它的原话。')),
    };
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(icon, color: color, size: 40),
        title: Text(title),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(explanation),
            const SizedBox(height: 14),
            Text(tr('@SpamBot 的回复'), style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(result.reply, style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(result.status == SpamStatus.limited ? tr('去申诉') : tr('打开对话'))),
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('知道了'))),
        ],
      ),
    );
    if (open == true && mounted) openChat(context, widget.session, result.chatId);
  }

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('CCGram 特性')),
      body: ListView(
        children: [
          const SizedBox(height: 36),
          const Center(child: CCGramLogo()),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              tr('下列功能来自CCGram开发团队，使用可能会产生不可预料的故障或后果，因此产生的一切影响由用户本人承担。'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.5, color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 8),
          // Everything CCGram adds to Telegram is here, and only here; 设置 keeps
          // Telegram's own settings. How the app looks first, then what it adds to
          // chats, then tools for the account.
          ListenableBuilder(
            listenable: App.settings,
            builder: (context, _) {
              final s = App.settings;
              final keywords = s.highlightKeywords.length + s.blockKeywords.length;
              return Column(
                children: [
                  SettingsGroup(
                    title: tr('个性化'),
                    children: [
                      SettingsRow(
                        icon: Icons.palette_outlined,
                        iconColor: TileColors.pink,
                        title: tr('主题与图标'),
                        value: Text(switch (s.themeMode) {
                          ThemeMode.light => tr('浅色'),
                          ThemeMode.dark => tr('深色'),
                          ThemeMode.system => tr('跟随系统'),
                        }),
                        onTap: () => _open(const ThemeIconPage()),
                      ),
                      SettingsRow(
                        icon: Icons.account_box_outlined,
                        iconColor: TileColors.orange,
                        title: tr('头像与列表'),
                        value: Text(s.roundAvatars ? tr('圆形头像') : tr('方形头像')),
                        onTap: () => _open(ListStylePage(session: widget.session)),
                      ),
                      SettingsRow(
                        icon: Icons.chat_bubble_outline,
                        iconColor: TileColors.green,
                        title: tr('聊天界面'),
                        onTap: () => _open(ChatStylePage(session: widget.session)),
                      ),
                      // What of Telegram is left out, for those who never use it.
                      SettingsRow(
                        icon: Icons.cleaning_services_outlined,
                        iconColor: TileColors.teal,
                        title: tr('CCGram 净化'),
                        value: Text(tidySummary()),
                        onTap: () => _open(const TidyPage()),
                      ),
                    ],
                  ),
                  SettingsGroup(
                    title: tr('聊天增强'),
                    children: [
                      SettingsRow(
                        icon: Icons.label_outline,
                        iconColor: TileColors.indigo,
                        title: tr('关键词'),
                        value: Text(keywords == 0 ? tr('未设置') : tr('{n} 个', {'n': keywords})),
                        onTap: () => _open(const KeywordsPage()),
                      ),
                      SettingsRow(
                        icon: Icons.campaign_outlined,
                        iconColor: TileColors.orange,
                        title: tr('折叠频道推广帖'),
                        value: switchState(s.foldChannelAds),
                        onTap: () => _open(
                          SwitchPage(
                            title: tr('折叠频道推广帖'),
                            description: tr('只折叠带 #广告、#推广、【赞助】等标记的频道帖子，点一下还能看。'),
                            listenable: s,
                            value: () => s.foldChannelAds,
                            onChanged: (v) => s.foldChannelAds = v,
                          ),
                        ),
                      ),
                      SettingsRow(
                        icon: Icons.record_voice_over_outlined,
                        iconColor: TileColors.teal,
                        title: tr('语音转文字'),
                        value: Text(SpeechPage.summary()),
                        onTap: () => _open(const SpeechPage()),
                      ),
                      // Still here when AI is off: it is where it is turned back on.
                      SettingsRow(
                        icon: Icons.auto_awesome_outlined,
                        iconColor: TileColors.purple,
                        title: 'AI',
                        value: Text(
                          !App.ai.enabled
                              ? tr('已关闭')
                              : App.ai.isConfigured
                              ? App.ai.model
                              : tr('未设置'),
                        ),
                        onTap: () => _open(const AiSettingsPage()),
                      ),
                    ],
                  ),
                  SettingsGroup(
                    title: tr('账号工具'),
                    children: [
                      SettingsRow(
                        icon: Icons.verified_user_outlined,
                        iconColor: TileColors.green,
                        title: tr('检测账号对话状态'),
                        trailing: _checking ? _spinner : null,
                        onTap: _checking ? null : _checkLimits,
                      ),
                      SettingsRow(
                        icon: Icons.lock_outline,
                        iconColor: TileColors.indigo,
                        title: tr('一键设置隐私'),
                        trailing: _settingPrivacy ? _spinner : null,
                        onTap: _settingPrivacy ? null : _setPrivacy,
                      ),
                      SettingsRow(
                        icon: Icons.block,
                        iconColor: TileColors.red,
                        title: tr('一键清空黑名单'),
                        trailing: _clearingBlocks ? _spinner : null,
                        onTap: _clearingBlocks ? null : _clearBlocks,
                      ),
                      // Its encryption is in the iOS app's native code.
                      if (Platform.isIOS)
                        SettingsRow(
                          icon: Icons.backup_outlined,
                          iconColor: TileColors.teal,
                          title: tr('备份登录信息'),
                          onTap: () => _open(AccountBackupPage(session: widget.session)),
                        ),
                      // Last, and behind a page of its own: the one that can't be undone.
                      SettingsRow(
                        icon: Icons.delete_sweep_outlined,
                        iconColor: TileColors.orange,
                        title: tr('清空账号'),
                        onTap: () => _open(AccountWipeStartPage(session: widget.session)),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
