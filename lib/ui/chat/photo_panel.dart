import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';

import '../../core/format.dart';
import '../widgets/motion.dart';
import 'photo_sweep.dart';
import '../../l10n/l10n.dart';

/// A photo or video picked in the panel, ready to send: a file and what it is
/// ('photo' or 'video').
typedef PickedMedia = (String path, String kind);

/// A photo or video waiting to go out with the next message: one from the
/// panel's grid, or a file from the system picker.
class DraftMedia {
  DraftMedia.asset(AssetEntity this.asset) : file = null;
  DraftMedia.file(PickedMedia this.file) : asset = null;

  final AssetEntity? asset;
  final PickedMedia? file;

  String get id => asset?.id ?? file!.$1;
  bool get isVideo => asset != null ? asset!.type == AssetType.video : file!.$2 == 'video';

  /// A small picture of it, or null for a video file (which has none at hand).
  ImageProvider? get thumbnail {
    final a = asset;
    if (a != null) return AssetEntityImageProvider(a, isOriginal: false, thumbnailSize: const ThumbnailSize.square(200));
    return isVideo ? null : ResizeImage(FileImage(File(file!.$1)), width: 200);
  }

  /// The file to send, or null when it cannot be read (say, still in iCloud).
  Future<PickedMedia?> resolve() async => file ?? await _fileFor(asset!);

  /// A photo becomes a JPEG no bigger than Telegram keeps anyway: it does not take
  /// HEIC as a photo, and a full-size original can be over its 10 MB limit. A
  /// video becomes an MP4.
  static Future<PickedMedia?> _fileFor(AssetEntity a) async {
    try {
      if (a.type == AssetType.video) {
        final f = await a.loadFile(isOrigin: false, darwinFileType: PMDarwinAVFileType.mp4);
        return f == null ? null : (f.path, 'video');
      }
      final bytes = await a.thumbnailDataWithOption(
        ThumbnailOption.ios(size: const ThumbnailSize(2560, 2560), quality: 92, deliveryMode: DeliveryMode.highQualityFormat, resizeMode: ResizeMode.exact),
      );
      if (bytes == null) return null;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/picked_${DateTime.now().microsecondsSinceEpoch}.jpg');
      await file.writeAsBytes(bytes);
      return (file.path, 'photo');
    } catch (_) {
      return null;
    }
  }
}

/// The photos and videos chosen to go with the next message. They stay chosen
/// when the panel gives way to the keyboard, so text can be written to go with
/// them; the two are sent as one message.
class MediaDraft extends ChangeNotifier {
  final List<DraftMedia> _items = [];

  List<DraftMedia> get items => List.unmodifiable(_items);
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  /// Where [id] is in the order chosen, from 1; 0 when it is not chosen.
  int orderOf(String id) => _items.indexWhere((m) => m.id == id) + 1;

  void toggle(AssetEntity a) {
    final i = _items.indexWhere((m) => m.id == a.id);
    if (i >= 0) {
      _items.removeAt(i);
    } else {
      _items.add(DraftMedia.asset(a));
    }
    notifyListeners();
  }

  /// Several photos of the library at once: [add] chosen in that order, [drop]
  /// (their ids) let go of.
  void change({Iterable<AssetEntity> add = const [], Iterable<String> drop = const []}) {
    final gone = drop.toSet();
    final before = _items.length;
    _items.removeWhere((m) => gone.contains(m.id));
    var changed = _items.length != before;
    for (final a in add) {
      if (_items.any((m) => m.id == a.id)) continue;
      _items.add(DraftMedia.asset(a));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void addFiles(Iterable<PickedMedia> files) {
    if (files.isEmpty) return;
    _items.addAll(files.map(DraftMedia.file));
    notifyListeners();
  }

  void remove(DraftMedia m) {
    if (_items.remove(m)) notifyListeners();
  }

  /// Drops photos from the library that are no longer in it.
  void keepAssets(Set<String> ids) {
    final before = _items.length;
    _items.removeWhere((m) => m.asset != null && !ids.contains(m.id));
    if (_items.length != before) notifyListeners();
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }

  /// The files to send, in the order chosen, and how many could not be read.
  Future<(List<PickedMedia>, int)> resolve() async {
    final files = <PickedMedia>[];
    var missing = 0;
    for (final m in [..._items]) {
      final f = await m.resolve();
      if (f == null) {
        missing++;
      } else {
        files.add(f);
      }
    }
    return (files, missing);
  }
}

/// The phone's photos and videos, newest first, in the keyboard's place. Tapping
/// one adds it to the [draft], numbered in the order chosen; "发送" sends them
/// together, with whatever text is in the input. "全部相册" hands over to the
/// system picker for anything further back.
class PhotoPanel extends StatefulWidget {
  const PhotoPanel({super.key, required this.draft, required this.onSend, required this.onBrowse});

  final MediaDraft draft;

  /// Sends the draft.
  final Future<void> Function() onSend;

  /// Opens the system picker instead.
  final VoidCallback onBrowse;

  @override
  State<PhotoPanel> createState() => _PhotoPanelState();
}

class _PhotoPanelState extends State<PhotoPanel> {
  static const _page = 80;

  PermissionState? _access;
  AssetPathEntity? _all;
  final List<AssetEntity> _assets = [];
  bool _loadingMore = false;
  bool _reachedEnd = false;
  bool _sending = false;
  bool _watching = false;
  Timer? _reload;

  // A finger swept across the photos chooses them (photo_sweep.dart).
  final _grid = GlobalKey();
  final _gridScroll = ScrollController();
  PhotoSweep? _sweep;
  Offset? _sweepDown, _sweepAt;
  Timer? _sweepScroll;

  /// The tile first in the grid with limited access: not a photo.
  int get _lead => _access == PermissionState.limited ? 1 : 0;

  @override
  void initState() {
    super.initState();
    widget.draft.addListener(_onDraft);
    _load();
  }

  void _onDraft() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.draft.removeListener(_onDraft);
    _reload?.cancel();
    _sweepScroll?.cancel();
    _gridScroll.dispose();
    if (_watching) {
      PhotoManager.removeChangeCallback(_onLibraryChanged);
      PhotoManager.stopChangeNotify();
    }
    super.dispose();
  }

  /// New screenshots, photos from the camera, a change to which photos the app
  /// may see: the grid follows. Only once there is access, or nothing is told.
  void _watch() {
    if (_watching) return;
    _watching = true;
    PhotoManager.addChangeCallback(_onLibraryChanged);
    PhotoManager.startChangeNotify();
  }

  void _onLibraryChanged(MethodCall _) {
    // Changes come in bursts; one reload after they settle.
    _reload?.cancel();
    _reload = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final access = await PhotoManager.requestPermissionExtend();
    if (!mounted) return;
    if (!access.hasAccess) {
      setState(() => _access = access);
      return;
    }
    _watch();
    final paths = await PhotoManager.getAssetPathList(
      onlyAll: true,
      filterOption: FilterOptionGroup(orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)]),
    );
    final all = paths.isEmpty ? null : paths.first;
    final first = all == null ? <AssetEntity>[] : await all.getAssetListPaged(page: 0, size: _page);
    if (!mounted) return;
    setState(() {
      _access = access;
      _all = all;
      _assets
        ..clear()
        ..addAll(first);
      _reachedEnd = first.length < _page;
    });
    // What was chosen stays chosen, unless it is gone from the library.
    if (first.length < _page) widget.draft.keepAssets({for (final a in first) a.id});
  }

  Future<void> _loadMore() async {
    final all = _all;
    if (all == null || _loadingMore || _reachedEnd) return;
    _loadingMore = true;
    try {
      final next = await all.getAssetListPaged(page: _assets.length ~/ _page, size: _page);
      if (!mounted) return;
      setState(() {
        _assets.addAll(next);
        _reachedEnd = next.length < _page;
      });
    } finally {
      _loadingMore = false;
    }
  }

  void _toggle(AssetEntity a) {
    HapticFeedback.selectionClick();
    widget.draft.toggle(a);
  }

  /// The photo [at] (a place on the screen) is over; null over none.
  int? _photoAt(Offset at) {
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_gridScroll.hasClients || _assets.isEmpty) return null;
    final local = box.globalToLocal(at);
    final tile = gridIndexAt(Offset(local.dx, local.dy.clamp(0.0, box.size.height)), width: box.size.width, scrolled: _gridScroll.offset) - _lead;
    return tile < 0 ? null : (tile >= _assets.length ? _assets.length - 1 : tile);
  }

  void _sweepStart(Offset at) {
    final from = _photoAt(_sweepDown ?? at);
    if (from == null) return;
    final chosen = <int>{
      for (var i = 0; i < _assets.length; i++)
        if (widget.draft.orderOf(_assets[i].id) != 0) i,
    };
    _sweep = PhotoSweep(from: from, before: chosen);
    _sweepMove(at);
  }

  void _sweepMove(Offset at) {
    final sweep = _sweep;
    if (sweep == null) return;
    _sweepAt = at;
    final to = _photoAt(at);
    if (to != null && to != sweep.to) {
      final change = sweep.moveTo(to);
      if (change.choose.isNotEmpty || change.drop.isNotEmpty) {
        HapticFeedback.selectionClick();
        widget.draft.change(add: [for (final i in change.choose) _assets[i]], drop: [for (final i in change.drop) _assets[i].id]);
      }
    }
    // Held near the top or bottom, the grid moves on under the finger.
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    final speed = box == null ? 0.0 : sweepScrollSpeed(box.globalToLocal(at).dy, box.size.height);
    if (speed == 0) {
      _sweepScroll?.cancel();
      _sweepScroll = null;
    } else {
      _sweepScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _sweepScrollOn());
    }
  }

  void _sweepScrollOn() {
    final at = _sweepAt;
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (at == null || box == null || !_gridScroll.hasClients || _sweep == null) return;
    final position = _gridScroll.position;
    final next = (position.pixels + sweepScrollSpeed(box.globalToLocal(at).dy, box.size.height)).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (next == position.pixels) return;
    position.jumpTo(next);
    _sweepMove(at);
  }

  void _sweepEnd() {
    _sweepScroll?.cancel();
    _sweepScroll = null;
    _sweep = null;
    _sweepDown = _sweepAt = null;
  }

  Future<void> _send() async {
    if (widget.draft.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.onSend();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.expand(
      child: Column(
        children: [
          const Divider(height: 1),
          Expanded(
            child: FadeSwap(
              child: KeyedSubtree(key: ValueKey(_access), child: _body(context)),
            ),
          ),
          const Divider(height: 1),
          SizedBox(
            height: 50,
            child: Row(
              children: [
                const SizedBox(width: 4),
                TextButton.icon(onPressed: widget.onBrowse, icon: const Icon(Icons.photo_library_outlined, size: 20), label: Text(tr('全部相册'))),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: FilledButton(
                    onPressed: widget.draft.isEmpty || _sending ? null : _send,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(76, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: _sending
                        ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary))
                        : Text(widget.draft.isEmpty ? tr('发送') : tr('发送 ({n})', {'n': widget.draft.length})),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final access = _access;
    if (access == null) return const Center(child: CircularProgressIndicator());
    if (!access.hasAccess) return _noAccess(context);
    final limited = access == PermissionState.limited;
    if (_assets.isEmpty && !limited) {
      return Center(
        child: Text(tr('相册里还没有照片'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
    }
    // With limited access, the first tile lets the user choose which photos the app sees.
    final lead = limited ? 1 : 0;
    // A finger swept sideways across the photos chooses them all; up and down
    // still scrolls.
    return RawGestureDetector(
      key: _grid,
      gestures: {
        SweepRecognizer: GestureRecognizerFactoryWithHandlers<SweepRecognizer>(
          () => SweepRecognizer(debugOwner: this),
          (r) => r
            ..onDown = ((d) => _sweepDown = d.globalPosition)
            ..onStart = ((d) => _sweepStart(d.globalPosition))
            ..onUpdate = ((d) => _sweepMove(d.globalPosition))
            ..onEnd = ((_) => _sweepEnd())
            ..onCancel = _sweepEnd,
        ),
      },
      child: GridView.builder(
        controller: _gridScroll,
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: _assets.length + lead,
        itemBuilder: (context, i) {
          if (i < lead) return _chooseMoreTile(context);
          final index = i - lead;
          if (index >= _assets.length - 20) _loadMore();
          final a = _assets[index];
          final order = widget.draft.orderOf(a.id);
          return _Tile(key: ValueKey(a.id), asset: a, order: order == 0 ? null : order, onTap: () => _toggle(a));
        },
      ),
    );
  }

  Widget _chooseMoreTile(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: InkWell(
        onTap: () async {
          await PhotoManager.presentLimited();
          if (mounted) _load();
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined, color: scheme.primary),
            const SizedBox(height: 4),
            Text(tr('选择更多'), style: TextStyle(fontSize: 12, color: scheme.primary)),
          ],
        ),
      ),
    );
  }

  Widget _noAccess(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_outlined, size: 44, color: scheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(tr('没有访问照片的权限'), style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              tr('在系统设置里允许 CCGram 访问照片，就能在这里直接挑选；也可以点下面的“全部相册”用系统相册选择。'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: PhotoManager.openSetting, child: Text(tr('去设置'))),
          ],
        ),
      ),
    );
  }
}

/// One photo or video in the grid: its thumbnail (as many pixels as a tile has on
/// a 3x screen, four to a row), a video's length, and the
/// circle that shows whether, and in what order, it was chosen.
class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.asset, required this.order, required this.onTap});

  final AssetEntity asset;
  final int? order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chosen = order != null;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image(
            image: AssetEntityImageProvider(asset, isOriginal: false, thumbnailSize: const ThumbnailSize.square(300)),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, _, _) => ColoredBox(
              color: scheme.surfaceContainerHighest,
              child: Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
            ),
            frameBuilder: (context, child, frame, sync) => sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: Motion.short, child: child),
          ),
          AnimatedOpacity(
            opacity: chosen ? 1 : 0,
            duration: Motion.short,
            child: const ColoredBox(color: Color(0x40000000)),
          ),
          if (asset.type == AssetType.video)
            Positioned(
              left: 5,
              bottom: 4,
              child: Text(
                formatDuration(asset.duration),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 3, color: Colors.black54)],
                ),
              ),
            ),
          Positioned(
            top: 5,
            right: 5,
            child: AnimatedContainer(
              duration: Motion.short,
              curve: Motion.curve,
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: chosen ? scheme.primary : Colors.black26,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: chosen
                  ? Text(
                      '$order',
                      style: TextStyle(color: scheme.onPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
