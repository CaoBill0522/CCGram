import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../app.dart';
import '../../core/app_icons.dart';
import '../../core/chat_wallpaper_image.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../chat/bubble_parts.dart';
import '../chat/chat_page.dart';
import '../chat/message_bubble.dart';
import '../widgets/design.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';

// 个性化 in CCGram 特性: how the app looks, in three pages. Each shows what it
// changes at the top, and ends with 恢复默认 for its own settings only.

/// 主题与图标: light or dark, the theme colour, the size of text, the home screen icon.
class ThemeIconPage extends StatelessWidget {
  const ThemeIconPage({super.key});

  static const colors = [
    BubbleColors.wechatGreen,
    Color(0xFF2AABEE),
    Color(0xFF3F51B5),
    Color(0xFF7E57C2),
    Color(0xFFE91E63),
    Color(0xFFE53935),
    Color(0xFFFB8C00),
    Color(0xFF43A047),
    Color(0xFF00897B),
    Color(0xFF546E7A),
  ];

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return GroupedScaffold(
      title: Text(tr('主题与图标')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          return ListView(
            children: [
              const _BubblesPreview(),
              SettingsGroup(
                title: tr('主题'),
                dividerIndent: 16,
                children: [
                  GroupedContent(
                    child: _Choices(
                      options: [(ThemeMode.system, tr('跟随系统')), (ThemeMode.light, tr('浅色')), (ThemeMode.dark, tr('深色'))],
                      selected: s.themeMode,
                      onChanged: (v) => s.themeMode = v,
                    ),
                  ),
                  _toggle(tr('深色模式使用纯黑背景'), s.pureBlack, (v) => s.pureBlack = v),
                ],
              ),
              SettingsGroup(
                title: tr('主题色'),
                children: [
                  GroupedContent(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final c in colors)
                          GestureDetector(
                            onTap: () => s.seedColor = c,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(color: s.seedColor.toARGB32() == c.toARGB32() ? scheme.onSurface : Colors.transparent, width: 3),
                              ),
                              child: s.seedColor.toARGB32() == c.toARGB32() ? const Icon(Icons.check, color: Colors.white, size: 20) : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              SettingsGroup(
                title: tr('文字大小'),
                children: [
                  GroupedContent(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Slider(
                      value: s.fontScale,
                      min: 0.85,
                      max: 1.35,
                      divisions: 10,
                      label: '${(s.fontScale * 100).round()}%',
                      onChanged: (v) => s.fontScale = v,
                    ),
                  ),
                ],
              ),
              if (AppIcons.supported) const _AppIconPicker(),
              _ResetGroup(keys: AppSettings.themeKeys, footer: AppIcons.supported ? tr('App 图标不会改回来，在上面另选。') : null),
            ],
          );
        },
      ),
    );
  }
}

/// 头像与列表: the avatars' shape and size, how the chat list and the tab bar look.
class ListStylePage extends StatelessWidget {
  const ListStylePage({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return GroupedScaffold(
      title: Text(tr('头像与列表')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) => ListView(
          children: [
            _AvatarPreview(session: session),
            SettingsGroup(
              title: tr('头像@@avatars'),
              dividerIndent: 16,
              children: [
                _toggle(tr('圆形头像'), s.roundAvatars, (v) => s.roundAvatars = v),
                if (!s.roundAvatars)
                  _Labeled(
                    label: tr('方形头像的圆角'),
                    child: Slider(value: s.avatarCorner.clamp(0.0, 0.3), max: 0.3, divisions: 6, onChanged: (v) => s.avatarCorner = v),
                  ),
                _Labeled(
                  label: tr('对话列表头像大小'),
                  child: _Choices(options: [(0, tr('小')), (1, tr('中')), (2, tr('大'))], selected: s.listAvatarSize, onChanged: (v) => s.listAvatarSize = v),
                ),
              ],
            ),
            SettingsGroup(
              title: tr('对话列表'),
              dividerIndent: 16,
              children: [
                _toggle(tr('紧凑模式'), s.compactList, (v) => s.compactList = v),
                _toggle(tr('未读数包含已静音的对话'), s.badgeIncludesMuted, (v) => s.badgeIncludesMuted = v),
              ],
            ),
            SettingsGroup(
              title: tr('底部标签栏'),
              dividerIndent: 16,
              children: [
                _toggle(tr('显示标签文字'), s.tabLabels, (v) => s.tabLabels = v),
                _toggle(tr('显示「通讯录」'), s.contactsTab, (v) => s.contactsTab = v),
                _toggle(tr('显示「发现」'), s.discoverTab, (v) => s.discoverTab = v),
              ],
            ),
            const _ResetGroup(keys: AppSettings.listKeys),
          ],
        ),
      ),
    );
  }
}

/// 聊天界面: bubbles, the avatars and names beside them, and what is behind them.
class ChatStylePage extends StatelessWidget {
  const ChatStylePage({super.key, required this.session});

  final Session session;

  /// What sent bubbles can be made from; the first follows the theme colour.
  static const outgoing = <Color?>[
    null,
    BubbleColors.wechatGreen,
    Color(0xFF2AABEE),
    Color(0xFF3F51B5),
    Color(0xFF7E57C2),
    Color(0xFFE91E63),
    Color(0xFFE53935),
    Color(0xFFFB8C00),
    Color(0xFFFFC107),
    Color(0xFF00897B),
    Color(0xFF546E7A),
  ];

  /// Tints for received bubbles; the first keeps them white.
  static const incoming = <Color?>[null, Color(0xFF8E8E93), Color(0xFF2AABEE), Color(0xFF07C160), Color(0xFFFFC107), Color(0xFFE91E63), Color(0xFF7E57C2)];

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return GroupedScaffold(
      title: Text(tr('聊天界面')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final picture = ChatWallpaperImage.current(s);
          final background = s.wallpaper == 3 && picture == null ? 0 : s.wallpaper;
          // The preview stays put; only the settings under it scroll.
          return Column(
            children: [
              _ChatPreview(session: session),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: 4),
                  children: [
                    SettingsGroup(
                      title: tr('气泡'),
                      dividerIndent: 16,
                      children: [
                        _Labeled(
                          label: tr('气泡圆角'),
                          child: Slider(value: s.bubbleRadius.clamp(4.0, 22.0), min: 4, max: 22, divisions: 9, onChanged: (v) => s.bubbleRadius = v),
                        ),
                        _toggle(tr('气泡带尾巴'), s.bubbleTail, (v) => s.bubbleTail = v),
                        _Labeled(
                          label: tr('发出的气泡'),
                          child: _Swatches(
                            colors: [for (final c in outgoing) BubbleColors.outgoingFill(c ?? s.seedColor, dark: dark)],
                            selected: outgoing.indexWhere((c) => c?.toARGB32() == s.outgoingBubble?.toARGB32()),
                            onTap: (i) => s.outgoingBubble = outgoing[i],
                          ),
                        ),
                        _Labeled(
                          label: tr('收到的气泡'),
                          child: _Swatches(
                            colors: [
                              for (final c in incoming)
                                c == null
                                    ? (dark ? Theme.of(context).colorScheme.surfaceContainerHigh : Colors.white)
                                    : BubbleColors.incomingFill(c, dark: dark),
                            ],
                            selected: incoming.indexWhere((c) => c?.toARGB32() == s.incomingBubble?.toARGB32()),
                            onTap: (i) => s.incomingBubble = incoming[i],
                          ),
                        ),
                      ],
                    ),
                    SettingsGroup(
                      title: tr('消息'),
                      dividerIndent: 16,
                      children: [
                        _Labeled(
                          label: tr('消息字号'),
                          child: Slider(value: s.messageTextSize.clamp(13.0, 22.0), min: 13, max: 22, divisions: 9, onChanged: (v) => s.messageTextSize = v),
                        ),
                        _Labeled(
                          label: tr('消息间距'),
                          child: _Choices(
                            options: [(0, tr('紧凑')), (1, tr('标准')), (2, tr('宽松'))],
                            selected: s.messageSpacing.clamp(0, 2),
                            onChanged: (v) => s.messageSpacing = v,
                          ),
                        ),
                        _Labeled(
                          label: tr('时间和已读状态'),
                          child: _Choices(
                            options: [(0, tr('气泡内')), (1, tr('气泡下方')), (2, tr('气泡旁边'))],
                            selected: s.metaPlace.clamp(0, 2),
                            onChanged: (v) => s.metaPlace = v,
                          ),
                        ),
                        if (s.metaPlace != 0)
                          _Labeled(
                            label: tr('时间的底色'),
                            child: _Choices(options: _backdrops(), selected: s.metaBackdrop.clamp(0, 2), onChanged: (v) => s.metaBackdrop = v),
                          ),
                        _Labeled(
                          label: tr('已读状态显示为'),
                          child: _Choices(options: [(false, tr('对勾')), (true, tr('已读 / 未读'))], selected: s.readAsText, onChanged: (v) => s.readAsText = v),
                        ),
                        _toggle(tr('群聊里区分部分已读和全部已读'), s.groupReadCount, (v) => s.groupReadCount = v),
                        _Labeled(
                          label: tr('回复时引用的消息'),
                          child: _Choices(
                            options: [(0, tr('气泡内')), (1, tr('气泡上方')), (2, tr('气泡下方'))],
                            selected: s.replyQuote.clamp(0, 2),
                            onChanged: (v) => s.replyQuote = v,
                          ),
                        ),
                      ],
                    ),
                    SettingsGroup(
                      title: tr('头像与昵称'),
                      dividerIndent: 16,
                      children: [
                        _toggle(tr('消息旁显示头像'), s.avatarsBeside, (v) => s.avatarsBeside = v),
                        _Labeled(
                          label: tr('群聊里的昵称'),
                          child: _Choices(options: [(false, tr('气泡内')), (true, tr('气泡上方'))], selected: s.nameOutside, onChanged: (v) => s.nameOutside = v),
                        ),
                        if (s.nameOutside)
                          _Labeled(
                            label: tr('昵称的底色'),
                            child: _Choices(options: _backdrops(), selected: s.nameBackdrop.clamp(0, 2), onChanged: (v) => s.nameBackdrop = v),
                          ),
                        if (s.avatarsBeside && (s.nameOutside || s.replyQuote == 1))
                          _Labeled(
                            label: tr('昵称或引用在气泡上方时，头像对齐'),
                            child: _Choices(options: [(true, tr('与气泡之间的缝隙')), (false, tr('气泡顶部'))], selected: s.avatarSeam, onChanged: (v) => s.avatarSeam = v),
                          ),
                        _toggle(tr('彩色昵称'), s.colorfulNames, (v) => s.colorfulNames = v),
                      ],
                    ),
                    SettingsGroup(
                      title: tr('聊天背景'),
                      dividerIndent: 16,
                      children: [
                        GroupedContent(
                          child: _Choices(
                            options: [(0, tr('纯色')), (1, tr('渐变')), (2, tr('圆点')), if (picture != null) (3, tr('图片'))],
                            selected: background,
                            onChanged: (v) => s.wallpaper = v,
                          ),
                        ),
                        SettingsRow(title: picture == null ? tr('从相册选择图片') : tr('换一张图片'), onTap: () => _choosePicture(context, s)),
                        if (picture != null && background == 3) ...[
                          _Labeled(
                            label: tr('模糊'),
                            child: Slider(value: s.wallpaperBlur.clamp(0.0, 20.0), max: 20, divisions: 10, onChanged: (v) => s.wallpaperBlur = v),
                          ),
                          _Labeled(
                            label: tr('变暗'),
                            child: Slider(value: s.wallpaperDim.clamp(0.0, 0.6), max: 0.6, divisions: 6, onChanged: (v) => s.wallpaperDim = v),
                          ),
                        ],
                        if (picture != null) SettingsRow(title: tr('移除背景图片'), chevron: false, onTap: () => ChatWallpaperImage.remove(s)),
                      ],
                    ),
                    const _ResetGroup(keys: AppSettings.chatKeys),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _choosePicture(BuildContext context, AppSettings s) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2400, maxHeight: 2400, imageQuality: 90);
      if (picked == null) return;
      await ChatWallpaperImage.choose(s, picked.path);
    } catch (e) {
      if (context.mounted) showSnack(context, tr('没能设置背景图片：{describeError}', {'describeError': describeError(e)}));
    }
  }
}

Widget _toggle(String title, bool value, ValueChanged<bool> set) => SettingsRow(
  title: title,
  trailing: Switch.adaptive(value: value, onChanged: set),
  onTap: () => set(!value),
);

/// 恢复默认, the last row of each page: puts that page's settings back, after asking.
class _ResetGroup extends StatelessWidget {
  const _ResetGroup({required this.keys, this.footer});

  final List<String> keys;
  final String? footer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 32),
    child: SettingsGroup(
      footer: footer,
      children: [
        SettingsRow(
          title: tr('恢复默认'),
          centered: true,
          destructive: true,
          onTap: () async {
            if (await confirm(context, tr('把这一页恢复成默认设置？'), ok: tr('恢复默认'), destructive: true)) App.settings.reset(keys);
          },
        ),
      ],
    ),
  );
}

/// A setting's name over its control, inside a group.
class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

/// Whether text beside a bubble sits on a faint pill (see AppSettings.nameBackdrop).
List<(int, String)> _backdrops() => [(0, tr('跟随背景')), (1, tr('总是加')), (2, tr('不加'))];

class _Choices<T> extends StatelessWidget {
  const _Choices({required this.options, required this.selected, required this.onChanged});

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: SegmentedButton<T>(
      segments: [for (final (v, label) in options) ButtonSegment(value: v, label: Text(label))],
      selected: {selected},
      showSelectedIcon: false,
      onSelectionChanged: (v) => onChanged(v.first),
    ),
  );
}

/// Bubble colours to pick from, each shown as it will look; the first is the default.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.colors, required this.selected, required this.onTap});

  final List<Color> colors;

  /// -1 when none is (a colour from an older choice).
  final int selected;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final (i, c) in colors.indexed)
          GestureDetector(
            onTap: () => onTap(i),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
                border: Border.all(color: i == selected ? scheme.primary : scheme.outlineVariant, width: i == selected ? 3 : 1),
              ),
              child: i == selected
                  ? Icon(Icons.check, size: 18, color: c.computeLuminance() > 0.4 ? const Color(0xFF111111) : Colors.white)
                  : (i == 0 ? Icon(Icons.auto_awesome, size: 15, color: c.computeLuminance() > 0.4 ? const Color(0x99111111) : Colors.white70) : null),
            ),
          ),
      ],
    );
  }
}

/// Three messages in the theme colour, at the text size chosen.
class _BubblesPreview extends StatelessWidget {
  const _BubblesPreview();

  @override
  Widget build(BuildContext context) {
    final colors = BubbleColors.of(context);
    final radius = App.settings.bubbleRadius;
    Widget bubble(String text, bool out) => Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: out ? colors.outgoing : colors.incoming, borderRadius: BorderRadius.circular(radius)),
        child: Text(text, style: TextStyle(fontSize: 16, color: out ? colors.onOutgoing : colors.onIncoming)),
      ),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.large), color: colors.background),
      child: Column(children: [bubble(tr('周末一起去爬山吗？'), false), bubble(tr('好啊，几点出发 ⛰️'), true), bubble(tr('早上 8 点，地铁站见'), false)]),
    );
  }
}

/// A few rows of a chat list, the first with the user's own avatar, to see the
/// avatars' shape and size and how dense the list is.
class _AvatarPreview extends StatelessWidget {
  const _AvatarPreview({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = App.settings;
    final size = (s.compactList ? const [36.0, 42.0, 48.0] : const [44.0, 54.0, 62.0])[s.listAvatarSize.clamp(0, 2)];
    final bar = scheme.onSurface.withValues(alpha: 0.08);
    Widget line(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(height / 2)),
    );
    Widget row(Widget avatar, double titleWidth, double previewWidth) => Padding(
      padding: EdgeInsets.symmetric(vertical: s.compactList ? 5 : 7),
      child: Row(
        children: [
          avatar,
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              line(titleWidth, 12),
              if (!s.compactList) ...[const SizedBox(height: 9), line(previewWidth, 10)],
            ],
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.large), color: groupedCard(scheme)),
      child: Column(
        children: [
          row(UserAvatar(session: session, userId: session.users.myId, size: size), 96, 168),
          row(Avatar(session: session, id: 3, title: 'A', size: size), 120, 140),
          row(Avatar(session: session, id: 5, title: 'C', size: size), 80, 190),
        ],
      ),
    );
  }
}

/// Two messages on the chat background, drawn with the bubbles, avatars, names and
/// background chosen on the page.
class _ChatPreview extends StatelessWidget {
  const _ChatPreview({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    final scheme = Theme.of(context).colorScheme;
    final colors = BubbleColors.of(context);
    final radius = s.bubbleRadius;
    final beside = s.avatarsBeside;
    final metaPlace = s.metaPlace.clamp(0, 2);
    final nameColor = s.colorfulNames ? avatarColor(3) : colors.link;
    final question = tr('周末一起去爬山吗？');

    Widget meta(bool out, {required bool inside}) {
      final color = inside ? (out ? colors.onOutgoing.withValues(alpha: 0.72) : colors.onIncoming.withValues(alpha: 0.55)) : scheme.onSurfaceVariant;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(out ? '09:42' : '09:41', style: TextStyle(fontSize: 11, height: 1.2, color: color)),
          if (out) ...[
            const SizedBox(width: 3),
            // A group of five: three of the other four have read it.
            ReadMark(
              read: true,
              color: color,
              unreadColor: inside ? null : scheme.primary,
              readers: s.groupReadCount ? 3 : null,
              others: 4,
              allColor: inside ? colors.link : scheme.primary,
            ),
          ],
        ],
      );
    }

    Widget message({required bool out, required Widget avatar, required String text, String? name, bool quoting = false}) {
      final fill = out ? colors.outgoing : colors.incoming;
      final fg = out ? colors.onOutgoing : colors.onIncoming;
      final words = Text(
        text,
        style: TextStyle(fontSize: s.messageTextSize, height: 1.32, color: fg),
      );
      // As in the chat: the avatar centred on the gap under a name or quote over the bubble (头像对齐).
      final seamed = beside && s.avatarSeam && ((name != null && s.nameOutside) || (quoting && s.replyQuote == 1));
      final tailOffset = seamed ? seamTailOffset : BubbleTail.topOffset;
      Widget bubble = Container(
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
        decoration: ShapeDecoration(
          color: fill,
          shape: BubbleShape(
            radius: radius,
            outgoing: out,
            tail: !s.bubbleTail ? TailAt.none : (beside ? TailAt.top : TailAt.bottom),
            foot: beside ? radius : math.min(radius, 5.0),
            tailOffset: tailOffset,
          ),
        ),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (name != null && !s.nameOutside)
                Text(
                  name,
                  style: TextStyle(color: nameColor, fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
              if (quoting && s.replyQuote == 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 5),
                  child: InsideQuote(name: 'Alex', text: question, accent: out ? quoteAccentOn(fill, fg) : scheme.primary, fg: fg),
                ),
              if (metaPlace == 0) TextWithMeta(text: words, meta: meta(out, inside: true)) else words,
            ],
          ),
        ),
      );
      if (s.bubbleTail) {
        final tail = BubbleTail(color: fill, outgoing: out, top: beside, offset: tailOffset);
        bubble = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: beside ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            if (!out) tail,
            Flexible(child: bubble),
            if (out) tail,
          ],
        );
      }
      final nameLabel = name != null && s.nameOutside
          ? OutsideLabel(
              backdrop: s.nameBackdrop,
              child: Text(name, style: TextStyle(color: s.colorfulNames ? nameColor : scheme.onSurfaceVariant, fontSize: 12.5)),
            )
          : null;
      final quote = quoting && s.replyQuote != 0 ? OutsideQuote(name: 'Alex', text: question) : null;
      final quoteAt = quoting ? s.replyQuote : 0;
      // As in the chat: with the avatar beside, what goes over the bubble goes over the row.
      final over = beside && (nameLabel != null || (quote != null && quoteAt == 1))
          ? overBubble(outgoing: out, name: nameLabel, quote: quoteAt == 1 ? quote : null)
          : null;
      bubble = arrangeBubble(
        bubble: bubble,
        outgoing: out,
        name: over == null ? nameLabel : null,
        quote: over != null && quoteAt == 1 ? null : quote,
        quoteAt: quoteAt,
        meta: metaPlace == 0 ? null : OutsideLabel(backdrop: s.metaBackdrop, child: meta(out, inside: false)),
        metaPlace: metaPlace,
      );
      if (seamed) {
        final tailRoom = s.bubbleTail ? BubbleTail.width : 0.0;
        return Padding(
          padding: EdgeInsets.symmetric(vertical: messageGap(4)),
          child: seamRow(
            outgoing: out,
            avatar: avatar,
            over: nameLabel ?? quote!,
            gap: nameLabel != null ? 3 : 4,
            body: Column(
              crossAxisAlignment: out ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (nameLabel != null && quote != null && quoteAt == 1)
                  Padding(
                    padding: EdgeInsets.only(left: out ? 0 : tailRoom, right: out ? tailRoom : 0, bottom: 4),
                    child: quote,
                  ),
                bubble,
              ],
            ),
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.symmetric(vertical: messageGap(4)),
        child: withOver(
          outgoing: out,
          over: over,
          indent: 36 + 6,
          row: Row(
            mainAxisAlignment: out ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (beside && !out) Padding(padding: const EdgeInsets.only(right: 6), child: avatar),
              Flexible(child: bubble),
              if (beside && out) Padding(padding: const EdgeInsets.only(left: 6), child: avatar),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      height: 250,
      clipBehavior: Clip.antiAlias,
      // Framed: the plain chat background can be the page's own colour.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.large),
        border: Border.all(color: scheme.outlineVariant),
      ),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.large)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ChatWallpaper(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                message(
                  out: false,
                  avatar: Avatar(session: session, id: 3, title: 'A', size: 36),
                  text: question,
                  name: 'Alex',
                ),
                message(
                  out: true,
                  avatar: UserAvatar(session: session, userId: session.users.myId, size: 36),
                  text: tr('好啊，几点出发 ⛰️'),
                  quoting: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The home screen icons to choose from, as on the home screen.
class _AppIconPicker extends StatefulWidget {
  const _AppIconPicker();

  @override
  State<_AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends State<_AppIconPicker> {
  String? _current;
  bool _known = false;

  @override
  void initState() {
    super.initState();
    AppIcons.current().then((name) {
      if (mounted) {
        setState(() {
          _current = name;
          _known = true;
        });
      }
    });
  }

  Future<void> _use(String? name) async {
    if (name == _current) return;
    try {
      await AppIcons.use(name);
      if (mounted) setState(() => _current = name);
    } catch (e) {
      if (mounted) showSnack(context, tr('没能更换图标：{describeError}', {'describeError': describeError(e)}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labels = [tr('默认'), tr('深色'), tr('黑白'), tr('绿色'), tr('蓝色')];
    return SettingsGroup(
      title: tr('App 图标'),
      children: [
        GroupedContent(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          // All five in a row, as on the home screen.
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final (i, name) in AppIcons.all.indexed)
                GestureDetector(
                  onTap: () => _use(name),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: _known && name == _current ? scheme.primary : Colors.transparent, width: 2.5),
                        ),
                        child: ClipRSuperellipse(borderRadius: BorderRadius.circular(11), child: Image.asset(AppIcons.preview(name), width: 48, height: 48)),
                      ),
                      const SizedBox(height: 4),
                      Text(labels[i], style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
