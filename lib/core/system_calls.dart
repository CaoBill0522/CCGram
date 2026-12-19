import 'package:tdlib_native/tdlib_native.dart';

import 'calls.dart';

/// The system's call screen on iOS, through the native plugin.
class NativeSystemCallScreen implements SystemCallScreen {
  @override
  Future<({bool ok, bool answered, bool declined})> incoming(int userId, String name) => systemCallIncoming(userId, name);

  @override
  void requestAnswer() => systemCallRequestAnswer();

  @override
  void requestEnd() => systemCallRequestEnd();

  @override
  void ended(String reason) => systemCallEnded(reason);
}
