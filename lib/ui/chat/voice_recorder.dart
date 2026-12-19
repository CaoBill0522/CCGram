import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:tdlib_native/tdlib_native.dart';

import '../../core/calls.dart';
import '../../core/format.dart';
import '../../core/opus_container.dart';
import '../widgets/motion.dart';
import '../../l10n/l10n.dart';

/// A finished recording, already converted to what Telegram expects (Opus in Ogg).
class VoiceRecording {
  VoiceRecording(this.path, this.duration, this.waveform);
  final String path;
  final int duration;
  final Uint8List waveform;
}

/// One voice message being recorded: started, then stopped (and converted) or
/// thrown away.
class _Recorder {
  final _recorder = AudioRecorder();
  final List<double> levels = [];
  StreamSubscription<Amplitude>? _amplitude;
  DateTime? startedAt;
  bool _disposed = false;

  /// Starts recording. Returns why it could not, or null; [onLevel] hears each
  /// new loudness reading.
  Future<String?> start(VoidCallback onLevel) async {
    try {
      if (!await _recorder.hasPermission()) return tr('没有麦克风权限，请到系统设置里允许 CCGram 使用麦克风');
      final call = CallService.instance.current;
      if (call != null && call.phase != CallPhase.ended) return tr('正在通话，挂断后再录语音');
      // iOS records Opus in CAF, Android in Ogg; either becomes the Ogg Telegram wants.
      final path = '${Directory.systemTemp.path}/ccgram_rec_${DateTime.now().millisecondsSinceEpoch}.${Platform.isIOS ? 'caf' : 'ogg'}';
      try {
        await _begin(path);
      } on PlatformException catch (e) {
        // The system would not switch audio on, which quitting the app cured: let go
        // of what quitting lets go of (no call is going on here), then try once more.
        final message = '${e.message}';
        if (!message.contains('setActive') && !message.contains('setCategory')) rethrow;
        final r = await audioRecover(callLive: false);
        if (!r.ok) {
          return r.ongoingCalls > 0 ? tr('手机正在通话，结束通话后再录语音') : tr('系统暂时不让 CCGram 使用麦克风（{code}），把 CCGram 彻底关掉再打开可以恢复', {'code': r.code});
        }
        await _begin(path);
      }
      if (_disposed) return null;
      startedAt = DateTime.now();
      _amplitude = _recorder.onAmplitudeChanged(const Duration(milliseconds: 80)).listen((a) {
        // dBFS (about -50 quiet .. 0 loud) -> 0..1
        levels.add(((a.current + 50) / 50).clamp(0.0, 1.0));
        onLevel();
      });
      return null;
    } catch (e) {
      return tr('无法开始录音：{e}', {'e': e});
    }
  }

  // iOS can only write Opus into a CAF file; it is repackaged as Ogg when sending.
  Future<void> _begin(String path) =>
      _recorder.start(const RecordConfig(encoder: AudioEncoder.opus, sampleRate: 48000, numChannels: 1, bitRate: 32000), path: path);

  /// Stops and converts the recording; null when it was too short to send.
  Future<VoiceRecording?> stop() async {
    await _amplitude?.cancel();
    final path = await _recorder.stop();
    if (path == null) throw StateError(tr('录音文件不存在'));
    final bytes = await File(path).readAsBytes();
    final stream = Platform.isIOS ? OpusStream.fromCaf(bytes) : OpusStream.fromOgg(bytes);
    if (stream.validFrames < 48000 ~/ 2) {
      File(path).delete().ignore();
      return null;
    }
    final ogg = File(path.replaceAll(RegExp(r'\.(caf|ogg)$'), '_voice.ogg'));
    await ogg.writeAsBytes(stream.toOgg());
    File(path).delete().ignore();
    return VoiceRecording(ogg.path, stream.durationSeconds.clamp(1, 1 << 30), packWaveform(levels));
  }

  Future<void> cancel() async {
    await _amplitude?.cancel();
    try {
      await _recorder.cancel();
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _amplitude?.cancel();
    _recorder.dispose();
  }
}

/// What the voice panel is doing.
enum _Hold { idle, starting, recording, cancelling }

/// In the keyboard's place, as in WeChat: hold the circle and speak, let go and
/// it is sent; slide up off the circle before letting go to throw it away. The
/// panel stays for the next one.
class VoicePanel extends StatefulWidget {
  const VoicePanel({super.key, required this.onSend, required this.onError});

  final void Function(VoiceRecording recording) onSend;
  final void Function(String message) onError;

  @override
  State<VoicePanel> createState() => _VoicePanelState();
}

class _VoicePanelState extends State<VoicePanel> {
  static const _size = 116.0;

  /// How far above the circle the finger goes before letting go throws it away.
  static const _cancelReach = 24.0;

  _Recorder? _recorder;
  _Hold _hold = _Hold.idle;
  int? _pointer;
  bool _released = false;
  Timer? _ticker;

  /// A word about the last try (too short), shown for a moment in the hint's place.
  String? _note;
  Timer? _noteTimer;

  @override
  void dispose() {
    _ticker?.cancel();
    _noteTimer?.cancel();
    final r = _recorder;
    if (r != null) r.cancel().whenComplete(r.dispose);
    super.dispose();
  }

  Future<void> _down(PointerDownEvent e) async {
    if (_pointer != null || _recorder != null) return;
    _pointer = e.pointer;
    _released = false;
    HapticFeedback.mediumImpact();
    final r = _recorder = _Recorder();
    setState(() {
      _hold = _Hold.starting;
      _note = null;
    });
    final error = await r.start(() {
      if (mounted) setState(() {});
    });
    if (!mounted) return;
    if (error != null) {
      _finish(r);
      widget.onError(error);
      return;
    }
    if (_released) {
      // Let go before the microphone was even on.
      await r.cancel();
      _finish(r, note: _hold == _Hold.cancelling ? null : tr('录音太短了'));
      return;
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
    setState(() => _hold = _hold == _Hold.cancelling ? _Hold.cancelling : _Hold.recording);
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer || _hold == _Hold.idle) return;
    final away = e.localPosition.dy < -_cancelReach;
    final next = away ? _Hold.cancelling : (_hold == _Hold.starting ? _Hold.starting : _Hold.recording);
    if ((next == _Hold.cancelling) != (_hold == _Hold.cancelling)) {
      HapticFeedback.selectionClick();
      setState(() => _hold = next);
    }
  }

  Future<void> _up(PointerEvent e, {bool cancelled = false}) async {
    if (e.pointer != _pointer) return;
    _pointer = null;
    final r = _recorder;
    if (r == null) return;
    if (r.startedAt == null) {
      // Still starting: [_down] finishes up once it has.
      _released = true;
      return;
    }
    _ticker?.cancel();
    if (cancelled || _hold == _Hold.cancelling) {
      await r.cancel();
      _finish(r);
      return;
    }
    try {
      final recording = await r.stop();
      _finish(r, note: recording == null ? tr('录音太短了') : null);
      if (recording != null) widget.onSend(recording);
    } catch (err) {
      _finish(r);
      widget.onError(tr('录音处理失败：{e}', {'e': err}));
    }
  }

  void _finish(_Recorder r, {String? note}) {
    r.dispose();
    if (_recorder == r) _recorder = null;
    if (!mounted) return;
    _noteTimer?.cancel();
    if (note != null) _noteTimer = Timer(const Duration(milliseconds: 1500), () => mounted ? setState(() => _note = null) : null);
    setState(() {
      _hold = _Hold.idle;
      _note = note;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final r = _recorder;
    final cancelling = _hold == _Hold.cancelling;
    final held = _hold != _Hold.idle;
    final elapsed = r?.startedAt == null ? 0 : DateTime.now().difference(r!.startedAt!).inSeconds;
    final levels = r?.levels ?? const <double>[];
    final recent = levels.length > 30 ? levels.sublist(levels.length - 30) : levels;
    final hint = switch (_hold) {
      _Hold.idle => _note ?? tr('按住说话'),
      _Hold.starting || _Hold.recording => tr('松开发送，上滑取消'),
      _Hold.cancelling => tr('松开手指，取消发送'),
    };
    final circle = cancelling ? scheme.error : (held ? scheme.primary : scheme.primaryContainer);
    final onCircle = cancelling ? scheme.onError : (held ? scheme.onPrimary : scheme.onPrimaryContainer);
    return SizedBox.expand(
      child: Column(
        children: [
          const Divider(height: 1),
          const Spacer(),
          // The time and the voice's loudness while recording.
          SizedBox(
            height: 40,
            child: AnimatedOpacity(
              opacity: held ? 1 : 0,
              duration: Motion.short,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    formatDuration(elapsed),
                    style: TextStyle(fontSize: 16, color: cancelling ? scheme.error : scheme.onSurface, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 30 * 5,
                    height: 28,
                    child: Row(
                      children: [
                        for (final l in recent)
                          Container(
                            width: 3,
                            height: 4 + 22 * l,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(color: cancelling ? scheme.error : scheme.primary, borderRadius: BorderRadius.circular(2)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Listener(
            key: const ValueKey('hold-to-talk'),
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: (e) => _up(e, cancelled: true),
            child: AnimatedScale(
              scale: held ? 1.12 : 1,
              duration: Motion.short,
              curve: Motion.curve,
              child: AnimatedContainer(
                duration: Motion.short,
                width: _size,
                height: _size,
                decoration: BoxDecoration(shape: BoxShape.circle, color: circle),
                child: Icon(cancelling ? Icons.close_rounded : Icons.mic_rounded, size: 48, color: onCircle),
              ),
            ),
          ),
          const SizedBox(height: 18),
          FadeSwap(
            child: Text(
              hint,
              key: ValueKey(hint),
              style: TextStyle(fontSize: 14, color: cancelling ? scheme.error : scheme.onSurfaceVariant),
            ),
          ),
          const Spacer(flex: 2),
        ],
      ),
    );
  }
}
