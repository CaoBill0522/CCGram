import AVFoundation
import CCGramCalls
import CallKit
import Flutter
import PushKit
import Speech
import TDLibFramework
import warp_bridge
import webm_sticker
import UIKit
import UserNotifications

/// Hands the addresses of the tdjson C functions to Dart. Dart turns them into FFI
/// function pointers, so no symbol lookup (dlsym) is needed and symbol stripping in
/// release builds cannot break the binding.
public class TdlibNativePlugin: NSObject, FlutterPlugin {
  /// Client ids created by Dart. Survives a Flutter hot restart (the process stays alive),
  /// which lets the new Dart isolate close the clients of the previous run.
  private static var liveClients: [Int] = []

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "tdlib_native", binaryMessenger: registrar.messenger())
    let plugin = TdlibNativePlugin()
    plugin.channel = channel
    plugin.systemCalls.channel = channel
    registrar.addMethodCallDelegate(plugin, channel: channel)
    // For the push token callbacks and for taps on push notifications.
    registrar.addApplicationDelegate(plugin)
    registrar.register(CallVideoViewFactory(plugin: plugin), withId: "ccgram/call_video")
    registrar.register(GroupVideoViewFactory(plugin: plugin), withId: "ccgram/group_video")
  }

  // ---- group voice and video chats ----

  /// The group call this device is in, if any. TDLib does the joining in Dart.
  fileprivate var groupEngine: CCGramGroupCallEngine?

  private static var groupLogPath: String {
    let dir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
    return dir + "/group-call-engine.log"
  }

  private func startGroupCall(result: @escaping FlutterResult) {
    AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self = self else { return }
        // Without the microphone one can still listen.
        self.groupEngine?.stop(nil)
        self.tones.handOverSession()
        try? FileManager.default.removeItem(atPath: TdlibNativePlugin.groupLogPath)
        let channel = self.channel
        self.groupEngine = CCGramGroupCallEngine(
          logPath: TdlibNativePlugin.groupLogPath,
          networkState: { connected in
            channel?.invokeMethod("groupCallNetwork", arguments: connected)
          },
          audioLevels: { levels in
            var map: [String: Double] = [:]
            for (source, level) in levels { map[source.stringValue] = level.doubleValue }
            channel?.invokeMethod("groupCallLevels", arguments: map)
          })
        result(["microphone": granted])
      }
    }
  }

  private func handleGroupCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "groupCallStart":
      startGroupCall(result: result)
    case "groupCallJoinPayload":
      guard let engine = groupEngine else {
        result(FlutterError(code: "no_call", message: "没有进行中的群通话", details: nil))
        return
      }
      engine.emitJoinPayload { source, payload in
        result(["source": Int(source), "payload": payload])
      }
    case "groupCallJoinResponse":
      groupEngine?.setJoinResponse(call.arguments as? String ?? "")
      result(nil)
    case "groupCallReset":
      groupEngine?.resetConnection()
      result(nil)
    case "groupCallMute":
      groupEngine?.setMuted(call.arguments as? Bool ?? true)
      result(nil)
    case "groupCallVideo":
      let enabled = call.arguments as? Bool ?? false
      guard let engine = groupEngine else {
        result(false)
        return
      }
      guard enabled else {
        engine.setVideoEnabled(false)
        result(false)
        return
      }
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        DispatchQueue.main.async {
          guard granted else {
            result(FlutterError(code: "camera_denied", message: "没有相机权限，请到系统设置里允许 CCGram 使用相机", details: nil))
            return
          }
          guard let current = self?.groupEngine, current === engine else {
            result(false)
            return
          }
          current.setVideoEnabled(true)
          result(true)
        }
      }
    case "groupCallSwitchCamera":
      groupEngine?.switchCamera()
      result(groupEngine?.usesFrontCamera ?? true)
    case "groupCallVideoChannels":
      let list = call.arguments as? [[String: Any]] ?? []
      groupEngine?.setRequestedVideoChannels(list.map { item in
        let channel = CCGramGroupVideoChannel()
        channel.audioSsrc = UInt32(truncatingIfNeeded: item["audioSource"] as? Int ?? 0)
        channel.endpointId = item["endpointId"] as? String ?? ""
        channel.sourceGroups = item["sourceGroups"] as? [[AnyHashable: Any]] ?? []
        channel.quality = Int32(item["quality"] as? Int ?? 0)
        return channel
      })
      result(nil)
    case "groupCallVolume":
      let args = call.arguments as? [String: Any] ?? [:]
      groupEngine?.setVolume(args["volume"] as? Double ?? 1, forSource: UInt32(truncatingIfNeeded: args["source"] as? Int ?? 0))
      result(nil)
    case "groupCallSpeaker":
      groupEngine?.setSpeaker(call.arguments as? Bool ?? false)
      result(nil)
    case "groupCallStop":
      groupEngine?.stop(nil)
      groupEngine = nil
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // ---- calls ----

  /// The call in progress, if any. TDLib does the signalling in Dart; this carries
  /// the sound.
  fileprivate var callEngine: CCGramCallEngine?

  /// Turns the camera on or off for the call, asking for the permission first.
  /// Answers whether the camera is on afterwards.
  private func setCallVideo(_ enabled: Bool, result: @escaping FlutterResult) {
    guard let engine = callEngine else {
      result(false)
      return
    }
    guard enabled else {
      engine.setVideoEnabled(false)
      result(false)
      return
    }
    AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
      DispatchQueue.main.async {
        guard granted else {
          result(FlutterError(code: "camera_denied", message: "没有相机权限，请到系统设置里允许 CCGram 使用相机", details: nil))
          return
        }
        guard let current = self?.callEngine, current === engine else {
          result(false)
          return
        }
        current.setVideoEnabled(true)
        result(true)
      }
    }
  }

  /// Where the call library writes its log, newest call only. Kept so that a call
  /// that would not connect can be looked into afterwards.
  private static var callLogPath: String {
    let dir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
    return dir + "/call-engine.log"
  }

  /// The system's own incoming-call screen and the pushes that wake the app for it.
  private let systemCalls = SystemCalls.shared

  /// Ringback and ringing sounds, played before the call library takes the audio.
  private let tones = CallTones()

  /// The audio session would not switch on for a recording, which quitting the app
  /// cures. What quitting lets go of is let go of here: with no call going on in
  /// the app (`callLive` false), any call still on the system's screen, the call
  /// sounds and the call library. Then the session is switched off and on again
  /// for recording. Answers whether it now switches on, how many calls the phone
  /// has going on, and the system's error code if it still does not.
  private func recoverAudio(callLive: Bool) -> [String: Any] {
    var report: [String: Any] = [:]
    if !callLive {
      report["endedSystemCalls"] = systemCalls.endLeftovers()
      tones.stop(keepSession: false)
      if let engine = callEngine {
        engine.stop(nil)
        callEngine = nil
        report["stoppedEngine"] = true
      }
    }
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    report["ongoingCalls"] = CXCallObserver().calls.filter { !$0.hasEnded }.count
    do {
      try session.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetooth])
      try session.setActive(true)
      report["ok"] = true
    } catch {
      report["ok"] = false
      report["code"] = TdlibNativePlugin.fourCharCode((error as NSError).code)
    }
    NSLog("CCGram audio recovery: \(report)")
    return report
  }

  /// Audio errors are four letters packed in a number, like '!pri'.
  private static func fourCharCode(_ code: Int) -> String {
    let value = UInt32(truncatingIfNeeded: code)
    let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
    guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }), let text = String(bytes: bytes, encoding: .ascii) else { return "\(code)" }
    return "'\(text)' \(code)"
  }

  private func startCall(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let version = args["version"] as? String, CCGramCallEngine.versions().contains(version),
      let key = (args["key"] as? FlutterStandardTypedData)?.data
    else {
      result(FlutterError(code: "bad_args", message: "通话版本或密钥无效", details: nil))
      return
    }
    let servers = (args["servers"] as? [[String: Any]] ?? []).map { item -> CCGramCallServer in
      let server = CCGramCallServer()
      server.reflectorId = UInt8(truncatingIfNeeded: item["reflectorId"] as? Int ?? 0)
      server.host = item["host"] as? String ?? ""
      server.port = UInt16(truncatingIfNeeded: item["port"] as? Int ?? 0)
      server.username = item["username"] as? String ?? ""
      server.password = item["password"] as? String ?? ""
      server.hasStun = item["hasStun"] as? Bool ?? false
      server.hasTurn = item["hasTurn"] as? Bool ?? false
      server.hasTcp = item["hasTcp"] as? Bool ?? false
      return server
    }
    let wantsCamera = args["camera"] as? Bool ?? false
    AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self = self else { return }
        guard granted else {
          result(FlutterError(code: "microphone_denied", message: "没有麦克风权限，请到系统设置里允许 CCGram 使用麦克风", details: nil))
          return
        }
        // Without the camera permission the call goes ahead without the camera.
        TdlibNativePlugin.cameraAllowed(wantsCamera) { camera in
          self.callEngine?.stop(nil)
          // From here on the call library owns the audio session.
          self.tones.handOverSession()
          try? FileManager.default.removeItem(atPath: TdlibNativePlugin.callLogPath)
          let channel = self.channel
          // A call answered on the system's screen may only use audio once the
          // system has switched it on, which happens a moment after the answer.
          self.systemCalls.whenAudioReady {
            self.callEngine = CCGramCallEngine(
              version: version,
              key: key,
              isOutgoing: args["isOutgoing"] as? Bool ?? false,
              servers: servers,
              allowP2P: args["allowP2P"] as? Bool ?? false,
              customParameters: args["customParameters"] as? String ?? "",
              camera: camera,
              logPath: TdlibNativePlugin.callLogPath,
              sendSignaling: { data in
                channel?.invokeMethod("callSignaling", arguments: FlutterStandardTypedData(bytes: data))
              },
              stateChanged: { state in
                channel?.invokeMethod("callState", arguments: state.rawValue)
              },
              remoteVideoChanged: { active in
                channel?.invokeMethod("callRemoteVideo", arguments: active)
              })
            // Whether the camera is on.
            result(camera)
          }
        }
      }
    }
  }

  /// Asks for the camera permission when `wanted`; answers on the main queue
  /// whether the camera may be used.
  private static func cameraAllowed(_ wanted: Bool, then: @escaping (Bool) -> Void) {
    guard wanted else {
      then(false)
      return
    }
    AVCaptureDevice.requestAccess(for: .video) { granted in
      DispatchQueue.main.async { then(granted) }
    }
  }

  // ---- remote push ----

  private var channel: FlutterMethodChannel?

  /// Dart calls waiting for the device token.
  private var tokenWaiters: [FlutterResult] = []

  /// The push notification the user tapped, kept until Dart asks for it. A tap can
  /// launch the app, in which case Dart is not listening yet.
  private var openedPush: [String: String]?

  /// Whether Apple's sandbox push servers serve this build. Builds signed for
  /// development use the sandbox; TestFlight and App Store builds do not, and carry
  /// no provisioning profile to look at.
  fileprivate static let usesSandboxPush: Bool = {
    #if targetEnvironment(simulator)
      return true
    #else
      guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
        let data = try? Data(contentsOf: url),
        let text = String(data: data, encoding: .isoLatin1),
        // The profile is a signed blob with a property list inside.
        let start = text.range(of: "<plist"),
        let end = text.range(of: "</plist>"),
        let plist = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
        let profile = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
        let entitlements = profile["Entitlements"] as? [String: Any]
      else { return false }
      return entitlements["aps-environment"] as? String == "development"
    #endif
  }()

  public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    let reply: [String: Any] = [
      "token": deviceToken.map { String(format: "%02x", $0) }.joined(),
      "sandbox": TdlibNativePlugin.usesSandboxPush,
    ]
    tokenWaiters.forEach { $0(reply) }
    tokenWaiters.removeAll()
  }

  public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    tokenWaiters.forEach { $0(FlutterError(code: "push_unavailable", message: error.localizedDescription, details: nil)) }
    tokenWaiters.removeAll()
  }

  /// A push that arrives while the app is on screen is not shown: the app is
  /// connected then and raises its own notification for the same message.
  public func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // Local notifications belong to flutter_local_notifications.
    guard notification.request.trigger is UNPushNotificationTrigger else { return }
    completionHandler([])
  }

  public func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard response.notification.request.trigger is UNPushNotificationTrigger else { return }
    openedPush = TdlibNativePlugin.pushFields(response.notification.request.content.userInfo)
    channel?.invokeMethod("pushOpened", arguments: nil)
    completionHandler()
  }

  /// The fields of a Telegram push that say which account and chat it is about.
  /// They sit at the top level of the payload, or inside "custom".
  private static func pushFields(_ userInfo: [AnyHashable: Any]) -> [String: String] {
    var fields: [String: String] = [:]
    let sources: [[AnyHashable: Any]] = [userInfo, userInfo["custom"] as? [AnyHashable: Any] ?? [:]]
    for key in ["user_id", "from_id", "chat_id", "channel_id", "msg_id"] {
      for source in sources {
        if let value = source[key] as? String {
          fields[key] = value
        } else if let value = source[key] as? NSNumber {
          fields[key] = value.stringValue
        }
      }
    }
    return fields
  }

  /// Recognition tasks in flight; a task is cancelled if nothing retains it.
  private var speechTasks: [SFSpeechRecognitionTask] = []

  /// Speech-to-text for an audio file, on-device when the language supports it.
  private func transcribe(path: String, locale: String, result: @escaping FlutterResult) {
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async {
        guard status == .authorized else {
          result(FlutterError(code: "denied", message: "没有语音识别权限，请到系统设置里允许 CCGram 使用语音识别", details: nil))
          return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) else {
          result(FlutterError(code: "unsupported", message: "系统不支持识别这种语言（\(locale)）", details: nil))
          return
        }
        guard recognizer.isAvailable else {
          result(FlutterError(code: "unavailable", message: "语音识别暂时不可用，请检查网络后重试", details: nil))
          return
        }
        let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: path))
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
          request.requiresOnDeviceRecognition = true
        }
        var finished = false
        var task: SFSpeechRecognitionTask?
        task = recognizer.recognitionTask(with: request) { [weak self] response, error in
          DispatchQueue.main.async {
            if finished { return }
            if let response = response, response.isFinal {
              finished = true
              result(response.bestTranscription.formattedString)
            } else if let error = error {
              finished = true
              let ns = error as NSError
              // 1110 / 203: the recognizer heard no speech at all.
              if ns.code == 1110 || ns.code == 203 {
                result("")
              } else {
                result(FlutterError(code: "failed", message: "语音识别失败：\(error.localizedDescription)", details: nil))
              }
            }
            if finished, let task = task {
              self?.speechTasks.removeAll { $0 === task }
            }
          }
        }
        if let task = task { self.speechTasks.append(task) }
      }
    }
  }

  /// Size, duration and a small JPEG still of a local video. Telegram does not make
  /// video thumbnails on its own: the sending client has to upload one.
  private func videoInfo(path: String, result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      var info: [String: Any] = [:]
      let seconds = CMTimeGetSeconds(asset.duration)
      info["duration"] = seconds.isFinite ? Int(seconds.rounded()) : 0
      if let track = asset.tracks(withMediaType: .video).first {
        let size = track.naturalSize.applying(track.preferredTransform)
        info["width"] = Int(abs(size.width))
        info["height"] = Int(abs(size.height))
      }
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 320, height: 320)
      if let frame = try? generator.copyCGImage(at: .zero, actualTime: nil),
        let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.8)
      {
        let out = NSTemporaryDirectory() + "ccgram_thumb_" + UUID().uuidString + ".jpg"
        if (try? jpeg.write(to: URL(fileURLWithPath: out))) != nil {
          info["thumbnail"] = out
          info["thumbnailWidth"] = frame.width
          info["thumbnailHeight"] = frame.height
        }
      }
      DispatchQueue.main.async { result(info) }
    }
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "addresses":
      let create: @convention(c) () -> Int32 = td_create_client_id
      let send: @convention(c) (Int32, UnsafePointer<CChar>?) -> Void = td_send
      let receive: @convention(c) (Double) -> UnsafePointer<CChar>? = td_receive
      let execute: @convention(c) (UnsafePointer<CChar>?) -> UnsafePointer<CChar>? = td_execute
      result([
        "create": Int(bitPattern: unsafeBitCast(create, to: UnsafeRawPointer.self)),
        "send": Int(bitPattern: unsafeBitCast(send, to: UnsafeRawPointer.self)),
        "receive": Int(bitPattern: unsafeBitCast(receive, to: UnsafeRawPointer.self)),
        "execute": Int(bitPattern: unsafeBitCast(execute, to: UnsafeRawPointer.self)),
      ])
    case "stickerAddresses":
      // Same idea as "addresses", for the video sticker decoder.
      let open: @convention(c) (UnsafePointer<CChar>?, Int32) -> UnsafeMutableRawPointer? = ccws_open
      let width: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = ccws_width
      let height: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = ccws_height
      let frames: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = ccws_frame_count
      let next: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt8>?) -> Int32 = ccws_next
      let close: @convention(c) (UnsafeMutableRawPointer?) -> Void = ccws_close
      result([
        "open": Int(bitPattern: unsafeBitCast(open, to: UnsafeRawPointer.self)),
        "width": Int(bitPattern: unsafeBitCast(width, to: UnsafeRawPointer.self)),
        "height": Int(bitPattern: unsafeBitCast(height, to: UnsafeRawPointer.self)),
        "frames": Int(bitPattern: unsafeBitCast(frames, to: UnsafeRawPointer.self)),
        "next": Int(bitPattern: unsafeBitCast(next, to: UnsafeRawPointer.self)),
        "close": Int(bitPattern: unsafeBitCast(close, to: UnsafeRawPointer.self)),
      ])
    case "warpAddresses":
      // Same idea again, for the WARP tunnel library.
      let start: @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? = CCGWarpStart
      let status: @convention(c) () -> UnsafeMutablePointer<CChar>? = CCGWarpStatus
      let kick: @convention(c) (UnsafePointer<CChar>?) -> Void = CCGWarpKick
      let stop: @convention(c) () -> Void = CCGWarpStop
      let free: @convention(c) (UnsafeMutablePointer<CChar>?) -> Void = CCGWarpFree
      result([
        "start": Int(bitPattern: unsafeBitCast(start, to: UnsafeRawPointer.self)),
        "status": Int(bitPattern: unsafeBitCast(status, to: UnsafeRawPointer.self)),
        "kick": Int(bitPattern: unsafeBitCast(kick, to: UnsafeRawPointer.self)),
        "stop": Int(bitPattern: unsafeBitCast(stop, to: UnsafeRawPointer.self)),
        "free": Int(bitPattern: unsafeBitCast(free, to: UnsafeRawPointer.self)),
      ])
    case "systemCallsEnable":
      systemCalls.enable(result: result)
    case "systemCallsDisable":
      systemCalls.disable()
      result(nil)
    case "systemCallIncoming":
      let args = call.arguments as? [String: Any] ?? [:]
      systemCalls.incoming(
        callerId: (args["userId"] as? NSNumber)?.int64Value ?? 0,
        name: args["name"] as? String ?? "",
        result: result)
    case "systemCallRequestAnswer":
      systemCalls.requestAnswer()
      result(nil)
    case "systemCallRequestEnd":
      systemCalls.requestEnd()
      result(nil)
    case "systemCallEnded":
      systemCalls.ended(reason: call.arguments as? String ?? "")
      result(nil)
    case "audioRecover":
      result(recoverAudio(callLive: call.arguments as? Bool ?? false))
    case "callTone":
      let args = call.arguments as? [String: Any] ?? [:]
      if let kind = args["kind"] as? String {
        tones.start(kind: kind)
      } else {
        tones.stop(keepSession: args["keepSession"] as? Bool ?? false)
      }
      result(nil)
    case let method where method.hasPrefix("groupCall"):
      handleGroupCall(call, result: result)
    case "callVersions":
      result(["versions": CCGramCallEngine.versions(), "maxLayer": Int(CCGramCallEngine.maxLayer())])
    case "callStart":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "bad_args", message: "缺少通话参数", details: nil))
        return
      }
      startCall(args, result: result)
    case "callSignaling":
      if let data = call.arguments as? FlutterStandardTypedData { callEngine?.addSignaling(data.data) }
      result(nil)
    case "callVideo":
      setCallVideo(call.arguments as? Bool ?? false, result: result)
    case "callSwitchCamera":
      callEngine?.switchCamera()
      result(callEngine?.usesFrontCamera ?? true)
    case "callMute":
      callEngine?.setMuted(call.arguments as? Bool ?? false)
      result(nil)
    case "callSpeaker":
      callEngine?.setSpeaker(call.arguments as? Bool ?? false)
      result(nil)
    case "callStop":
      callEngine?.stop(nil)
      callEngine = nil
      result(nil)
    case "pushToken":
      tokenWaiters.append(result)
      UIApplication.shared.registerForRemoteNotifications()
    case "takeOpenedPush":
      result(openedPush)
      openedPush = nil
    case "transcribe":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(FlutterError(code: "bad_args", message: "缺少音频文件路径", details: nil))
        return
      }
      transcribe(path: path, locale: args["locale"] as? String ?? "zh-CN", result: result)
    case "videoInfo":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(FlutterError(code: "bad_args", message: "缺少视频文件路径", details: nil))
        return
      }
      videoInfo(path: path, result: result)
    case "regions":
      // The region set in iOS Settings, and the given region codes' names in Chinese and English.
      let codes = call.arguments as? [String] ?? []
      let region: String?
      if #available(iOS 16, *) {
        region = Locale.current.region?.identifier
      } else {
        region = Locale.current.regionCode
      }
      let zh = Locale(identifier: "zh-Hans")
      let en = Locale(identifier: "en")
      var names: [String: [String]] = [:]
      for code in codes {
        names[code] = [zh.localizedString(forRegionCode: code) ?? code, en.localizedString(forRegionCode: code) ?? code]
      }
      result(["region": region as Any, "names": names])
    case "rememberClient":
      if let id = call.arguments as? Int { TdlibNativePlugin.liveClients.append(id) }
      result(nil)
    case "liveClients":
      result(TdlibNativePlugin.liveClients)
    case "forgetClients":
      TdlibNativePlugin.liveClients.removeAll()
      result(nil)
    case "backupSeal", "backupOpen":
      guard let args = call.arguments as? [String: Any], let password = args["password"] as? String,
        let data = (args["data"] as? FlutterStandardTypedData)?.data
      else {
        result(FlutterError(code: "bad_args", message: "缺少备份数据或密码", details: nil))
        return
      }
      let sealing = call.method == "backupSeal"
      AccountBackupCrypto.answer(result) {
        sealing ? try AccountBackupCrypto.seal(data, password: password) : try AccountBackupCrypto.open(data, password: password)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// The sounds of a call that is not connected yet: the ringback the caller hears and
/// the ring of an incoming call. Both are synthesised, so no audio files are bundled.
final class CallTones {
  private var player: AVAudioPlayer?
  private var vibration: Timer?

  /// Whether this object switched the audio session on and still has to switch it off.
  private var holdsSession = false

  func start(kind: String) {
    player?.stop()
    vibration?.invalidate()
    vibration = nil
    let ring = kind == "ring"
    let session = AVAudioSession.sharedInstance()
    do {
      if ring {
        // Follows the silent switch, like any ringtone.
        try session.setCategory(.ambient, mode: .default)
      } else {
        // The caller hears ringback in the earpiece, where the call will be.
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
      }
      try session.setActive(true)
      holdsSession = true
    } catch {
      NSLog("CallTones: audio session: \(error)")
    }
    guard let player = try? AVAudioPlayer(data: ring ? CallTones.ringSound : CallTones.ringbackSound, fileTypeHint: AVFileType.wav.rawValue) else { return }
    player.numberOfLoops = -1
    player.play()
    self.player = player
    if ring {
      AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
      vibration = Timer.scheduledTimer(withTimeInterval: CallTones.ringLength, repeats: true) { _ in
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
      }
    }
  }

  /// Stops the sound. With `keepSession` the audio session stays on, because the
  /// call goes on and is about to use it.
  func stop(keepSession: Bool) {
    player?.stop()
    player = nil
    vibration?.invalidate()
    vibration = nil
    if holdsSession && !keepSession {
      holdsSession = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  /// The call library takes over the audio session and will switch it off itself.
  func handOverSession() {
    stop(keepSession: true)
    holdsSession = false
  }

  private static let rate = 22050.0
  private static let ringLength = 2.6

  /// One second of the usual two-tone ringback, then three of silence.
  private static let ringbackSound: Data = {
    var samples = [Float](repeating: 0, count: Int(rate * 4.0))
    let on = Int(rate * 1.0)
    for i in 0..<on {
      let t = Double(i) / rate
      let edge = min(1.0, min(Double(i), Double(on - i)) / (rate * 0.02))
      samples[i] = Float(0.11 * edge * (sin(2 * .pi * 440 * t) + sin(2 * .pi * 480 * t)))
    }
    return wav(samples)
  }()

  /// Three rising notes with a soft tail, then a pause.
  private static let ringSound: Data = {
    var samples = [Float](repeating: 0, count: Int(rate * ringLength))
    let notes: [(start: Double, length: Double, frequency: Double)] = [(0.0, 0.22, 659.25), (0.24, 0.22, 783.99), (0.48, 0.6, 987.77)]
    for note in notes {
      let first = Int(note.start * rate)
      let count = Int(note.length * rate)
      for i in 0..<count {
        let t = Double(i) / rate
        let attack = min(1.0, Double(i) / (rate * 0.01))
        let decay = exp(-3.5 * t / note.length)
        let value = 0.32 * attack * decay * (sin(2 * .pi * note.frequency * t) + 0.3 * sin(4 * .pi * note.frequency * t))
        samples[first + i] += Float(value)
      }
    }
    return wav(samples)
  }()

  /// Mono 16-bit PCM in a WAV container.
  private static func wav(_ samples: [Float]) -> Data {
    var data = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let byteCount = UInt32(samples.count * 2)
    data.append(contentsOf: Array("RIFF".utf8))
    append(36 + byteCount)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(rate))
    append(UInt32(rate) * 2)
    append(UInt16(2))
    append(UInt16(16))
    data.append(contentsOf: Array("data".utf8))
    append(byteCount)
    for sample in samples {
      append(Int16(max(-1, min(1, sample)) * 32767))
    }
    return data
  }
}

/// Incoming calls on the system's own call screen (CallKit), and the VoIP pushes
/// (PushKit) that wake the app to ring when it is suspended or closed.
///
/// iOS ends an app that receives a VoIP push and does not report a call for it, so
/// every push is reported, whatever else happens.
public final class SystemCalls: NSObject, CXProviderDelegate, PKPushRegistryDelegate {
  public static let shared = SystemCalls()

  weak var channel: FlutterMethodChannel?

  private static let enabledKey = "ccgram.systemCalls"

  /// Called as early as the app starts. A VoIP push can launch the app in the
  /// background, and it has to be received and reported even if the Flutter side
  /// is not up yet.
  public func resumeIfEnabled() {
    guard UserDefaults.standard.bool(forKey: SystemCalls.enabledKey), SystemCalls.allowed else { return }
    _ = makeProvider()
    listenForPushes()
  }

  private func listenForPushes() {
    if registry == nil {
      let created = PKPushRegistry(queue: .main)
      created.delegate = self
      registry = created
    }
    registry?.desiredPushTypes = [.voIP]
  }

  /// A call the user declined on the system's screen before the app knew of it.
  private var declined: (callerId: Int64, at: Date)?

  private var provider: CXProvider?
  private let controller = CXCallController()
  private var registry: PKPushRegistry?
  private var token: String?
  private var tokenWaiters: [FlutterResult] = []

  /// The one call the system knows about.
  private struct Entry {
    let uuid: UUID
    var callerId: Int64
    /// The app has matched it to a call Telegram told it about.
    var bound = false
    var answered = false
    var audioActive = false
  }

  private var entry: Entry?
  private var unboundTimer: Timer?

  /// Every call reported to the system and not yet reported over. A call the
  /// system still counts as going on keeps the app from switching audio on for
  /// anything else, until it is reported over or the app quits.
  private var reported: Set<UUID> = []
  private var audioWaiters: [() -> Void] = []

  /// CallKit may not be used in mainland China.
  private static var allowed: Bool {
    Locale.current.regionCode != "CN"
  }

  private func makeProvider() -> CXProvider {
    if let provider = provider { return provider }
    let configuration = CXProviderConfiguration()
    configuration.supportsVideo = false
    configuration.maximumCallGroups = 1
    configuration.maximumCallsPerCallGroup = 1
    configuration.supportedHandleTypes = [.generic]
    configuration.includesCallsInRecents = false
    let created = CXProvider(configuration: configuration)
    created.setDelegate(self, queue: .main)
    provider = created
    return created
  }

  // ---- called from Dart ----

  /// Starts listening for VoIP pushes. Answers with the VoIP token.
  func enable(result: @escaping FlutterResult) {
    guard SystemCalls.allowed else {
      result(FlutterError(code: "unsupported", message: "这个地区不能使用系统来电界面", details: nil))
      return
    }
    _ = makeProvider()
    if let token = token {
      result(["token": token, "sandbox": TdlibNativePlugin.usesSandboxPush])
      return
    }
    UserDefaults.standard.set(true, forKey: SystemCalls.enabledKey)
    if let token = registry?.pushToken(for: .voIP) {
      // Already listening since launch.
      let hex = token.map { String(format: "%02x", $0) }.joined()
      self.token = hex
      result(["token": hex, "sandbox": TdlibNativePlugin.usesSandboxPush])
      return
    }
    tokenWaiters.append(result)
    listenForPushes()
  }

  func disable() {
    UserDefaults.standard.set(false, forKey: SystemCalls.enabledKey)
    registry?.desiredPushTypes = []
    token = nil
  }

  /// Telegram told the app about an incoming call. Shows it on the system's screen,
  /// unless a push already did. Answers with what happened to it so far.
  func incoming(callerId: Int64, name: String, result: @escaping FlutterResult) {
    guard SystemCalls.allowed else {
      result(["ok": false])
      return
    }
    if var current = entry, current.callerId == callerId || current.callerId == 0 {
      current.callerId = callerId
      current.bound = true
      entry = current
      unboundTimer?.invalidate()
      // The push may not have carried the name.
      let update = CXCallUpdate()
      update.localizedCallerName = name
      provider?.reportCall(with: current.uuid, updated: update)
      result(["ok": true, "answered": current.answered])
      return
    }
    if entry != nil {
      result(["ok": false])
      return
    }
    if let last = declined, Date().timeIntervalSince(last.at) < 60, last.callerId == callerId || last.callerId == 0 {
      // Already declined on the system's screen; do not ring a second time.
      declined = nil
      result(["ok": true, "declined": true])
      return
    }
    var created = Entry(uuid: UUID(), callerId: callerId)
    created.bound = true
    entry = created
    makeProvider().reportNewIncomingCall(with: created.uuid, update: update(callerId: callerId, name: name)) { [weak self] error in
      if let error = error {
        // Do Not Disturb, for one. The app's own screen stays.
        NSLog("SystemCalls: report failed: \(error)")
        self?.entry = nil
        result(["ok": false])
      } else {
        self?.reported.insert(created.uuid)
        result(["ok": true, "answered": false])
      }
    }
  }

  /// The user pressed "answer" in the app.
  func requestAnswer() {
    guard let uuid = entry?.uuid else { return }
    controller.request(CXTransaction(action: CXAnswerCallAction(call: uuid))) { error in
      if let error = error { NSLog("SystemCalls: answer request: \(error)") }
    }
  }

  /// The user pressed "decline" or "hang up" in the app.
  func requestEnd() {
    guard let uuid = entry?.uuid else { return }
    controller.request(CXTransaction(action: CXEndCallAction(call: uuid))) { error in
      if let error = error { NSLog("SystemCalls: end request: \(error)") }
    }
  }

  /// The call ended without the system being the one to end it.
  func ended(reason: String) {
    guard let uuid = entry?.uuid else { return }
    let mapped: CXCallEndedReason
    switch reason {
    case "unanswered": mapped = .unanswered
    case "failed": mapped = .failed
    case "elsewhere": mapped = .answeredElsewhere
    default: mapped = .remoteEnded
    }
    provider?.reportCall(with: uuid, endedAt: nil, reason: mapped)
    reported.remove(uuid)
    clear()
  }

  /// Ends every call this app reported that the system may still count as going
  /// on. Only for when no call is going on in the app. Answers how many there were.
  func endLeftovers() -> Int {
    var leftovers = reported
    if let current = entry { leftovers.insert(current.uuid) }
    for uuid in leftovers {
      provider?.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
    }
    reported.removeAll()
    clear()
    return leftovers.count
  }

  /// Runs `block` once the system has switched audio on for the call it knows
  /// about; right away if there is no such call.
  func whenAudioReady(_ block: @escaping () -> Void) {
    guard let current = entry, current.answered, !current.audioActive else {
      block()
      return
    }
    audioWaiters.append(block)
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.runAudioWaiters() }
  }

  private func runAudioWaiters() {
    let waiting = audioWaiters
    audioWaiters = []
    waiting.forEach { $0() }
  }

  private func clear() {
    entry = nil
    unboundTimer?.invalidate()
    unboundTimer = nil
    runAudioWaiters()
  }

  private func update(callerId: Int64, name: String) -> CXCallUpdate {
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: callerId == 0 ? "telegram" : "\(callerId)")
    update.localizedCallerName = name.isEmpty ? "CCGram" : name
    update.hasVideo = false
    update.supportsHolding = false
    update.supportsGrouping = false
    update.supportsUngrouping = false
    update.supportsDTMF = false
    return update
  }

  // ---- PushKit ----

  public func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
    let hex = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    token = hex
    let reply: [String: Any] = ["token": hex, "sandbox": TdlibNativePlugin.usesSandboxPush]
    tokenWaiters.forEach { $0(reply) }
    tokenWaiters.removeAll()
  }

  public func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    token = nil
  }

  public func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    let info = payload.dictionaryPayload
    SystemCalls.remember(info)
    let callerId = SystemCalls.number(in: info, key: "from_id")
    let name = SystemCalls.callerName(in: info)

    if let current = entry {
      if current.callerId == callerId || callerId == 0 || current.callerId == 0 {
        // The call this push is about is already on screen.
        makeProvider().reportNewIncomingCall(with: current.uuid, update: update(callerId: current.callerId, name: name)) { _ in completion() }
      } else {
        // Another call while one is on: it has to be reported, and is ended at once.
        let other = UUID()
        let provider = makeProvider()
        provider.reportNewIncomingCall(with: other, update: update(callerId: callerId, name: name)) { _ in
          provider.reportCall(with: other, endedAt: nil, reason: .unanswered)
          completion()
        }
      }
      return
    }

    let created = Entry(uuid: UUID(), callerId: callerId)
    entry = created
    makeProvider().reportNewIncomingCall(with: created.uuid, update: update(callerId: callerId, name: name)) { [weak self] error in
      if error != nil {
        self?.entry = nil
      } else {
        self?.reported.insert(created.uuid)
      }
      completion()
    }
    // If Telegram never confirms the call (the caller gave up, or the app cannot
    // connect), stop ringing.
    unboundTimer?.invalidate()
    unboundTimer = Timer.scheduledTimer(withTimeInterval: 35, repeats: false) { [weak self] _ in
      guard let self = self, let current = self.entry, current.uuid == created.uuid, !current.bound else { return }
      self.provider?.reportCall(with: current.uuid, endedAt: nil, reason: current.answered ? .failed : .unanswered)
      self.reported.remove(current.uuid)
      self.clear()
    }
    channel?.invokeMethod("systemCallPush", arguments: nil)
  }

  /// The caller's name: the first argument of the notification text.
  private static func callerName(in info: [AnyHashable: Any]) -> String {
    let aps = info["aps"] as? [AnyHashable: Any]
    let places: [[AnyHashable: Any]?] = [aps?["alert"] as? [AnyHashable: Any], info, info["data"] as? [AnyHashable: Any]]
    for place in places {
      for key in ["loc-args", "loc_args"] {
        if let args = place?[key] as? [Any], let first = args.first as? String, !first.isEmpty { return first }
      }
    }
    return ""
  }

  private static func number(in info: [AnyHashable: Any], key: String) -> Int64 {
    let places: [[AnyHashable: Any]?] = [info, info["custom"] as? [AnyHashable: Any], info["data"] as? [AnyHashable: Any]]
    for place in places {
      if let text = place?[key] as? String, let value = Int64(text) { return value }
      if let value = place?[key] as? NSNumber { return value.int64Value }
    }
    return 0
  }

  /// Keeps the shape of the last VoIP push (its keys, not its values) on the
  /// device, to tell what Telegram sends when a call does not ring as it should.
  private static func remember(_ info: [AnyHashable: Any]) {
    func shape(_ value: Any) -> Any {
      if let dictionary = value as? [AnyHashable: Any] {
        var result: [String: Any] = [:]
        for (key, inner) in dictionary { result["\(key)"] = shape(inner) }
        return result
      }
      if let array = value as? [Any] { return "array(\(array.count))" }
      if let text = value as? String { return "string(\(text.count))" }
      return "\(type(of: value))"
    }
    guard let data = try? JSONSerialization.data(withJSONObject: shape(info), options: [.prettyPrinted, .sortedKeys]) else { return }
    let directory = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
    try? data.write(to: URL(fileURLWithPath: directory + "/voip-push-shape.json"))
  }

  // ---- CallKit ----

  public func providerDidReset(_ provider: CXProvider) {
    if entry != nil { channel?.invokeMethod("systemCallEnd", arguments: nil) }
    reported.removeAll()
    clear()
  }

  public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    entry?.answered = true
    // What the call will use; the system switches the session on by itself.
    try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
    channel?.invokeMethod("systemCallAnswer", arguments: nil)
    action.fulfill()
  }

  public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    if let current = entry, !current.bound { declined = (current.callerId, Date()) }
    channel?.invokeMethod("systemCallEnd", arguments: nil)
    action.fulfill()
    reported.remove(action.callUUID)
    clear()
  }

  public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    channel?.invokeMethod("systemCallMute", arguments: action.isMuted)
    action.fulfill()
  }

  public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    entry?.audioActive = true
    runAudioWaiters()
  }

  public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    entry?.audioActive = false
  }
}

/// Puts the call's video into Flutter's widget tree, as one native view.
///
/// One view holds both pictures — the other side's filling it and this side's in a
/// small window — because Flutter draws its own widgets over a native view reliably
/// only when there is one: with two overlapping ones, the call screen's buttons
/// ended up underneath the video and could not be reached.
///
/// Created with `remote` and `local` (which pictures to show) and the small
/// window's place: `pipTop`, `pipRight`, `pipWidth`, `pipHeight`, `pipRadius`.
/// With `demo` and no call engine, coloured stand-ins take the pictures' place.
final class CallVideoViewFactory: NSObject, FlutterPlatformViewFactory {
  private weak var plugin: TdlibNativePlugin?

  init(plugin: TdlibNativePlugin) {
    self.plugin = plugin
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let options = args as? [String: Any] ?? [:]
    let showRemote = options["remote"] as? Bool ?? false
    let showLocal = options["local"] as? Bool ?? false
    let engine = plugin?.callEngine
    var remote = showRemote ? engine?.remoteVideoView() : nil
    var local = showLocal ? engine?.localVideoView() : nil
    if engine == nil, options["demo"] as? Bool == true {
      if showRemote { remote = CallVideoStage.standIn(.systemTeal) }
      if showLocal { local = CallVideoStage.standIn(.systemPink) }
    }
    func number(_ key: String, _ fallback: CGFloat) -> CGFloat {
      (options[key] as? NSNumber).map { CGFloat($0.doubleValue) } ?? fallback
    }
    let stage = CallVideoStage(frame: frame)
    stage.pipTop = number("pipTop", 100)
    stage.pipRight = number("pipRight", 16)
    stage.pipSize = CGSize(width: number("pipWidth", 104), height: number("pipHeight", 150))
    stage.pipHolder.layer.cornerRadius = number("pipRadius", 14)
    // The other side fills the view; this side's picture does so only alone.
    if let remote = remote {
      stage.show(full: remote, pip: local)
    } else {
      stage.show(full: local, pip: nil)
    }
    return CallVideoPlatformView(stage: stage)
  }
}

final class CallVideoPlatformView: NSObject, FlutterPlatformView {
  private let stage: CallVideoStage

  init(stage: CallVideoStage) {
    self.stage = stage
  }

  func view() -> UIView {
    stage
  }
}

/// The engine keeps one view per picture, so showing it here takes it from
/// wherever it was before.
final class CallVideoStage: UIView {
  var pipTop: CGFloat = 100
  var pipRight: CGFloat = 16
  var pipSize = CGSize(width: 104, height: 150)
  let pipHolder = UIView()
  private weak var full: UIView?
  private weak var pip: UIView?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .black
    clipsToBounds = true
    // Touches belong to the Flutter widgets drawn on top.
    isUserInteractionEnabled = false
    pipHolder.clipsToBounds = true
    pipHolder.backgroundColor = .black
  }

  required init?(coder: NSCoder) {
    fatalError("not used")
  }

  func show(full: UIView?, pip: UIView?) {
    if let full = full {
      full.removeFromSuperview()
      full.transform = .identity
      insertSubview(full, at: 0)
    }
    if let pip = pip {
      pip.removeFromSuperview()
      pip.transform = .identity
      pipHolder.addSubview(pip)
      addSubview(pipHolder)
    }
    self.full = full
    self.pip = pip
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    full?.frame = bounds
    pipHolder.frame = CGRect(
      x: bounds.width - pipRight - pipSize.width, y: pipTop, width: pipSize.width, height: pipSize.height)
    pip?.frame = pipHolder.bounds
  }

  static func standIn(_ color: UIColor) -> UIView {
    let view = UIView()
    view.backgroundColor = color
    return view
  }
}

/// One participant's video in a group call (`endpoint`), or this side's camera
/// (no `endpoint`). With `demo` and no engine, a coloured stand-in.
final class GroupVideoViewFactory: NSObject, FlutterPlatformViewFactory {
  private weak var plugin: TdlibNativePlugin?

  init(plugin: TdlibNativePlugin) {
    self.plugin = plugin
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let options = args as? [String: Any] ?? [:]
    let endpoint = options["endpoint"] as? String
    let stage = CallVideoStage(frame: frame)
    if let engine = plugin?.groupEngine {
      stage.show(full: engine.videoView(forEndpoint: endpoint), pip: nil)
    } else if options["demo"] as? Bool == true {
      stage.show(full: CallVideoStage.standIn(endpoint == nil ? .systemPink : .systemTeal), pip: nil)
    }
    return CallVideoPlatformView(stage: stage)
  }
}
