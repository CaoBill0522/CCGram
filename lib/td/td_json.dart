export '../core/errors.dart' show describeError;

/// TDLib objects are kept as decoded JSON maps. These helpers make reading them terse
/// and tolerant of the two ways TDLib encodes integers (int53 as number, int64 as string).
typedef Json = Map<String, dynamic>;

extension TdJson on Map<String, dynamic> {
  String get type => (this['@type'] as String?) ?? '';

  int i(String key) {
    final v = this[key];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  double d(String key) {
    final v = this[key];
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0;
    return 0;
  }

  String s(String key) => (this[key] as String?) ?? '';

  bool b(String key) => this[key] == true;

  Json? o(String key) {
    final v = this[key];
    return v is Map<String, dynamic> ? v : null;
  }

  List<Json> l(String key) {
    final v = this[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map<String, dynamic>) e,
    ];
  }

  List<int> li(String key) {
    final v = this[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is int) e else if (e is num) e.toInt() else if (e is String) int.tryParse(e) ?? 0,
    ];
  }

  /// Nested lookup: `m.at(['content', 'text', 'text'])`.
  dynamic at(List<String> path) {
    dynamic cur = this;
    for (final p in path) {
      if (cur is Map<String, dynamic>) {
        cur = cur[p];
      } else {
        return null;
      }
    }
    return cur;
  }
}

class TdError implements Exception {
  TdError(this.code, this.message);
  final int code;
  final String message;

  @override
  String toString() => 'TdError($code): $message';
}
