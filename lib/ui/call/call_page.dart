import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/calls.dart';
import '../../core/format.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// The full-screen view of a call: who, what is happening, and the controls.
/// It closes itself shortly after the call ends.
class CallPage extends StatefulWidget {
  const CallPage({super.key, required this.call});

  final Call call;

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  Timer? _tick;
  bool _closed = false;

  Call get _call => widget.call;

  @override
  void initState() {
    super.initState();
    // The duration on screen advances once a second.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _call.phase == CallPhase.active) setState(() {});
    });
    CallService.instance.addListener(_closeWhenGone);
    // Not during build: the app shell listens and rebuilds.
    scheduleMicrotask(() => CallService.instance.screenOpen = true);
  }

  @override
  void dispose() {
    _tick?.cancel();
    CallService.instance.removeListener(_closeWhenGone);
    scheduleMicrotask(() => CallService.instance.screenOpen = false);
    super.dispose();
  }

  void _closeWhenGone() {
    if (_closed || !mounted || CallService.instance.current == _call) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  String get _status => switch (_call.phase) {
    CallPhase.requesting => tr('正在呼叫…'),
    CallPhase.ringing => tr('对方已响铃…'),
    CallPhase.incoming => _call.isVideo ? tr('视频来电（接听后摄像头默认关闭）') : tr('语音来电'),
    CallPhase.exchangingKeys => tr('正在交换密钥…'),
    CallPhase.connecting => tr('正在连接…'),
    CallPhase.active => formatDuration(_call.duration.inSeconds),
    CallPhase.reconnecting => tr('正在重新连接…'),
    CallPhase.ended => _call.endReason.isEmpty ? tr('通话结束') : _call.endReason,
  };

  @override
  Widget build(BuildContext context) {
    const fg = Colors.white;
    // Leaving the screen does not end the call: a bar at the top of the app leads back.
    return PopScope(
      child: ListenableBuilder(
        listenable: _call,
        builder: (context, _) {
          final user = _call.session.users.users[_call.userId];
          final incoming = _call.phase == CallPhase.incoming;
          final ended = _call.phase == CallPhase.ended;
          final service = CallService.instance;
          final live = _call.phase == CallPhase.active || _call.phase == CallPhase.reconnecting;
          // The other side's picture fills the screen; without it, this side's does.
          final showRemote = live && _call.remoteVideo;
          final showLocalFull = live && _call.videoOn && !showRemote;
          final picture = showRemote || showLocalFull;
          return Scaffold(
            backgroundColor: const Color(0xFF16202B),
            body: Stack(
              fit: StackFit.expand,
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF24507A), Color(0xFF16202B)]),
                  ),
                ),
                if (picture) service.videoView(remote: showRemote, local: _call.videoOn, pipTop: MediaQuery.paddingOf(context).top + 104),
                if (picture)
                  // Keeps the white text and buttons readable over any picture.
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xB3000000)],
                          stops: [0, 0.25, 0.6, 1],
                        ),
                      ),
                    ),
                  ),
                SafeArea(
                  child: Column(
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          tooltip: tr('收起'),
                          icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white, size: 32),
                          onPressed: () {
                            _closed = true;
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: _call.emojis.isEmpty
                            ? null
                            : Tooltip(
                                triggerMode: TooltipTriggerMode.tap,
                                showDuration: const Duration(seconds: 6),
                                message: tr('如果对方屏幕上也是这四个表情，这次通话就是端到端加密的。'),
                                child: Text(_call.emojis.join('  '), style: const TextStyle(fontSize: 28)),
                              ),
                      ),
                      const Spacer(),
                      if (!picture) UserAvatar(session: _call.session, userId: _call.userId, size: 132),
                      if (!picture) const SizedBox(height: 22),
                      if (picture) const Spacer(flex: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          userDisplayName(user),
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, fontSize: picture ? 20 : 28, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _status,
                        style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 17, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                      Spacer(flex: picture ? 1 : 2),
                      if (!ended && !incoming && live && service.videoAvailable)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _RoundButton(
                                icon: _call.videoOn ? Icons.videocam : Icons.videocam_off,
                                label: _call.videoOn ? tr('关闭摄像头') : tr('打开摄像头'),
                                active: _call.videoOn,
                                small: true,
                                onTap: () async {
                                  final error = await service.toggleVideo();
                                  if (error != null && context.mounted) showSnack(context, error);
                                },
                              ),
                              if (_call.videoOn) ...[
                                const SizedBox(width: 36),
                                _RoundButton(icon: Icons.cameraswitch_outlined, label: tr('翻转'), small: true, onTap: service.switchCamera),
                              ],
                            ],
                          ),
                        ),
                      if (!ended)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: incoming
                                ? [
                                    _RoundButton(icon: Icons.call_end, label: tr('拒绝'), color: const Color(0xFFE5484D), onTap: CallService.instance.hangUp),
                                    _RoundButton(icon: Icons.call, label: tr('接听'), color: const Color(0xFF30A46C), onTap: CallService.instance.accept),
                                  ]
                                : [
                                    _RoundButton(
                                      icon: _call.muted ? Icons.mic_off : Icons.mic,
                                      label: _call.muted ? tr('已静音') : tr('静音'),
                                      active: _call.muted,
                                      onTap: CallService.instance.toggleMute,
                                    ),
                                    _RoundButton(icon: Icons.call_end, label: tr('挂断'), color: const Color(0xFFE5484D), onTap: CallService.instance.hangUp),
                                    _RoundButton(icon: Icons.volume_up, label: tr('扬声器'), active: _call.speaker, onTap: CallService.instance.toggleSpeaker),
                                  ],
                          ),
                        )
                      else
                        const SizedBox(height: 120),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.color, this.active = false, this.small = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Fill colour; without one the button is translucent, or white when [active].
  final Color? color;
  final bool active;

  /// For the secondary row of controls.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final fill = color ?? (active ? Colors.white : Colors.white.withValues(alpha: 0.16));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: fill,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: small ? 52 : 68,
              height: small ? 52 : 68,
              child: Icon(icon, size: small ? 24 : 30, color: color == null && active ? const Color(0xFF16202B) : Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 13)),
      ],
    );
  }
}

/// A strip across the top of the app while a call goes on behind another page.
/// Tapping it brings the call screen back.
class CallBar extends StatelessWidget {
  const CallBar({super.key, required this.call});

  final Call call;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: call,
      builder: (context, _) {
        final name = userDisplayName(call.session.users.users[call.userId]);
        final status = switch (call.phase) {
          CallPhase.incoming => tr('来电'),
          CallPhase.active => tr('通话中'),
          CallPhase.reconnecting => tr('正在重新连接'),
          CallPhase.ended => call.endReason.isEmpty ? tr('通话结束') : call.endReason,
          _ => tr('正在连接'),
        };
        return Material(
          color: call.phase == CallPhase.ended ? const Color(0xFF5B6B7A) : const Color(0xFF30A46C),
          child: InkWell(
            onTap: CallService.instance.showScreen,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 34,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.call, size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        tr('{name} · {status} · 点击返回', {'name': name, 'status': status}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
