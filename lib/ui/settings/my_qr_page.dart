import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'account_page.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

/// The account's own QR code, as WeChat shows one. It holds the t.me link to the
/// username, which Telegram's scanner (and any camera) opens as this account.
class MyQrPage extends StatefulWidget {
  const MyQrPage({super.key, required this.session});

  final Session session;

  @override
  State<MyQrPage> createState() => _MyQrPageState();
}

class _MyQrPageState extends State<MyQrPage> {
  final _card = GlobalKey();
  bool _saving = false;

  Session get _s => widget.session;

  /// The card as a picture, the way it looks on screen, on white: its rounded
  /// corners would otherwise be see-through, and show black in the Photos app.
  Future<Uint8List> _cardImage() async {
    final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final card = await boundary.toImage(pixelRatio: 3);
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawColor(Colors.white, BlendMode.src)
      ..drawImage(card, Offset.zero, Paint());
    final image = await recorder.endRecording().toImage(card.width, card.height);
    card.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final bytes = await _cardImage();
      if (!await Gal.hasPermission()) await Gal.requestPermission();
      await Gal.putImageBytes(bytes, name: 'ccgram_qr');
      if (mounted) showSnack(context, tr('二维码已保存到相册'));
    } catch (e) {
      if (mounted) showSnack(context, tr('保存失败：{describeError}', {'describeError': describeError(e)}));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _share(BuildContext button, String link) {
    final box = button.findRenderObject() as RenderBox?;
    SharePlus.instance.share(ShareParams(text: link, sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size));
  }

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('我的二维码')),
      body: ListenableBuilder(
        listenable: Listenable.merge([_s.users.me, _s.users.userListenable(_s.users.myId)]),
        builder: (context, _) {
          final me = _s.users.myUser;
          final username = usernameOf(me);
          if (username == null) {
            return CenteredMessage(
              icon: Icons.qr_code_2,
              title: tr('还没有用户名'),
              subtitle: tr('二维码里放的是你的用户名链接，别人扫码后靠它找到你。先设置一个用户名吧。'),
              action: FilledButton(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => UsernamePage(session: _s))),
                child: Text(tr('设置用户名')),
              ),
            );
          }
          final link = 'https://t.me/$username';
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.page, Space.section, Space.page, 32),
            children: [
              // White in dark mode too: a scanner reads dark on light best.
              RepaintBoundary(
                key: _card,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.large)),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          UserAvatar(session: _s, userId: _s.users.myId, size: 54),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  userDisplayName(me),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Color(0xFF111111)),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '@$username',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14, color: Color(0xFF6B6B6B)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      QrImageView(
                        data: link,
                        size: 250,
                        padding: EdgeInsets.zero,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xFF111111)),
                        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Color(0xFF111111)),
                      ),
                      const SizedBox(height: 20),
                      Text(tr('用 Telegram 或相机扫一扫，就能找到我'), style: TextStyle(fontSize: 13, color: Color(0xFF6B6B6B))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.download_outlined, size: 20),
                      label: Text(tr('保存图片')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Builder(
                      builder: (button) =>
                          FilledButton.tonalIcon(onPressed: () => _share(button, link), icon: const Icon(Icons.ios_share, size: 20), label: Text(tr('分享'))),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  showSnack(context, tr('链接已复制'));
                },
                child: Text(tr('复制链接 {link}', {'link': link})),
              ),
            ],
          );
        },
      ),
    );
  }
}
