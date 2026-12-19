import AVFoundation
import CoreHaptics
import CoreImage
import CoreLocation
import CoreMotion
import Flutter
import LocalAuthentication
import Network
import UIKit
import UserNotifications
import VisionKit
import WebKit
import tdlib_native

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets flutter_local_notifications show banners while the app is in the foreground.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    // Before anything else can run: a call push may be what launched the app.
    SystemCalls.shared.resumeIfEnabled()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppLinks") {
      AppLinks.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppAppearance") {
      AppAppearance.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppIcons") {
      AppIcons.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppLocation") {
      AppLocation.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VideoNoteRecorder") {
      VideoNoteRecorder.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "StoryVideoConverter") {
      StoryVideoConverter.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MiniAppViewFactory") {
      MiniAppViewFactory.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "QrScanner") {
      QrScanner.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MiniAppDevice") {
      MiniAppDevice.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppNetwork") {
      AppNetwork.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PullHaptics") {
      PullHaptics.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PhotoCamera") {
      PhotoCamera.register(with: registrar)
    }
  }
}

/// Makes what iOS draws for the app (file and photo pickers, the camera, the share
/// sheet, alerts) follow the appearance chosen in 外观, not the phone's, when the
/// two differ. Dart sends "set" with "light", "dark" or "system".
final class AppAppearance: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private var style = UIUserInterfaceStyle.unspecified

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/appearance", binaryMessenger: registrar.messenger())
    let instance = AppAppearance()
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addSceneDelegate(instance)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "set", let mode = call.arguments as? String else {
      result(FlutterMethodNotImplemented)
      return
    }
    style = mode == "light" ? .light : mode == "dark" ? .dark : .unspecified
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      apply(to: scene)
    }
    result(nil)
  }

  private func apply(to scene: UIWindowScene) {
    for window in scene.windows where window.overrideUserInterfaceStyle != style {
      window.overrideUserInterfaceStyle = style
    }
  }

  // A window that came after the setting was sent gets it too.
  func sceneDidBecomeActive(_ scene: UIScene) {
    if let scene = scene as? UIWindowScene { apply(to: scene) }
  }
}

/// Hands links of CCGram's own scheme (ccg://…, opened from Safari or elsewhere)
/// to Dart: "open" for one that comes while the app runs, "initial" for the one
/// that launched it, which arrives before Dart is listening.
final class AppLinks: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private let channel: FlutterMethodChannel
  private var pending: String?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/links", binaryMessenger: registrar.messenger())
    let instance = AppLinks(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addSceneDelegate(instance)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "initial" else {
      result(FlutterMethodNotImplemented)
      return
    }
    result(pending)
    pending = nil
  }

  private func open(_ contexts: Set<UIOpenURLContext>) -> Bool {
    guard let url = contexts.map(\.url).first(where: { $0.scheme?.lowercased() == "ccg" }) else { return false }
    let link = url.absoluteString
    pending = link
    channel.invokeMethod("open", arguments: link) { [weak self] reply in
      // Delivered: nothing is left for "initial" to hand over later.
      let missed = reply is FlutterError || (reply as AnyObject?) === FlutterMethodNotImplemented
      if !missed, self?.pending == link { self?.pending = nil }
    }
    return true
  }

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
    guard let contexts = connectionOptions?.urlContexts, !contexts.isEmpty else { return false }
    return open(contexts)
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    open(URLContexts)
  }
}

/// Switches the home screen icon to one of the alternates in the asset catalog
/// (界面美化 → App 图标). "get" answers the alternate in use, nil for the main one;
/// "set" takes an alternate's name, or nil for the main icon.
final class AppIcons: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/app_icon", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(AppIcons(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "get":
      result(UIApplication.shared.alternateIconName)
    case "set":
      guard UIApplication.shared.supportsAlternateIcons else {
        result(FlutterError(code: "unsupported", message: "Alternate icons are not supported", details: nil))
        return
      }
      UIApplication.shared.setAlternateIconName(call.arguments as? String) { error in
        DispatchQueue.main.async {
          if let error {
            result(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}


/// Where the phone is, for sending a location. "current" asks for permission
/// (while CCGram is in use) the first time, then answers latitude, longitude and
/// accuracy in metres, or fails with "denied" or "failed".
final class AppLocation: NSObject, FlutterPlugin, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var waiting: [FlutterResult] = []

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/location", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(AppLocation(), channel: channel)
  }

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "current" else {
      result(FlutterMethodNotImplemented)
      return
    }
    waiting.append(result)
    ask()
  }

  /// Carries on from where permission stands; asking for it answers in
  /// locationManagerDidChangeAuthorization.
  private func ask() {
    switch manager.authorizationStatus {
    case .notDetermined: manager.requestWhenInUseAuthorization()
    case .denied, .restricted: fail("denied")
    default: manager.requestLocation()
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if !waiting.isEmpty, manager.authorizationStatus != .notDetermined { ask() }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let l = locations.last else { return }
    let answer: [String: Double] = ["latitude": l.coordinate.latitude, "longitude": l.coordinate.longitude, "accuracy": l.horizontalAccuracy]
    let results = waiting
    waiting = []
    results.forEach { $0(answer) }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    let code = (error as? CLError)?.code
    // Not known yet: iOS keeps trying and answers later.
    if code == .locationUnknown { return }
    fail(code == .denied ? "denied" : "failed")
  }

  private func fail(_ code: String) {
    let results = waiting
    waiting = []
    results.forEach { $0(FlutterError(code: code, message: nil, details: nil)) }
  }
}

/// Round video messages. The camera's picture goes into a Flutter texture for
/// the round preview, and recording writes it straight into what Telegram takes
/// as a video note: a square H.264 MP4, cropped from the middle, with sound.
///
/// "open" (front: Bool) starts the camera and answers the texture id, the
/// frames' size (portrait) and whether there is sound; it fails with
/// "camera_denied" or "no_camera". "flip" changes camera and answers the new
/// size. "start" (path) begins writing to path; "stop" finishes and answers the
/// path, duration in seconds, side length and a thumbnail JPEG's path; "cancel"
/// drops what was recorded; "close" turns the camera off.
final class VideoNoteRecorder: NSObject, FlutterPlugin, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate,
  AVCaptureAudioDataOutputSampleBufferDelegate
{
  /// Width and height of what is recorded, in pixels.
  static let side = 384

  private let textures: FlutterTextureRegistry
  private let queue = DispatchQueue(label: "ccgram.video-note")

  // Everything below is touched on [queue] only, except where noted.
  private var session: AVCaptureSession?
  private var camera: AVCaptureDeviceInput?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var audioOutput: AVCaptureAudioDataOutput?
  private var front = true

  private var writer: AVAssetWriter?
  private var videoIn: AVAssetWriterInput?
  private var audioIn: AVAssetWriterInput?
  private var started = false
  private var firstTime = CMTime.invalid
  private var lastTime = CMTime.invalid
  private var firstFrame: CVPixelBuffer?

  /// Told the size of the next frame shown (on [queue]).
  private var onFrame: (([String: Any]) -> Void)?

  /// Frames that came sideways since the camera was put in, which are skipped
  /// while the connection is turned upright (a few, in case it never turns).
  private var sideways = 0

  /// The size of the frames shown now.
  private var frameSize = (width: 0, height: 0)

  /// The texture shown (-1 for none: the first one an engine gives out is 0),
  /// and the latest frame for it (under [lock]); set on the main thread.
  private var textureId: Int64 = -1
  private let lock = NSLock()
  private var latest: CVPixelBuffer?

  init(textures: FlutterTextureRegistry) {
    self.textures = textures
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/video_note", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(VideoNoteRecorder(textures: registrar.textures()), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "open":
      open(front: args["front"] as? Bool ?? true, result: result)
    case "flip":
      queue.async {
        self.front.toggle()
        guard self.useCamera() else { return Self.fail(result, "no_camera") }
        self.whenFrame { size in DispatchQueue.main.async { result(size) } }
      }
    case "start":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "failed", message: "no path", details: nil))
        return
      }
      queue.async { self.startWriting(path: path, result: result) }
    case "stop":
      queue.async { self.stopWriting(result: result) }
    case "cancel":
      queue.async {
        self.cancelWriting()
        DispatchQueue.main.async { result(nil) }
      }
    case "close":
      close()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func fail(_ result: @escaping FlutterResult, _ code: String, _ message: String? = nil) {
    DispatchQueue.main.async { result(FlutterError(code: code, message: message, details: nil)) }
  }

  private func open(front: Bool, result: @escaping FlutterResult) {
    AVCaptureDevice.requestAccess(for: .video) { granted in
      guard granted else { return Self.fail(result, "camera_denied") }
      // Without the microphone it records silently.
      AVCaptureDevice.requestAccess(for: .audio) { sound in
        self.queue.async { self.startCamera(front: front, sound: sound, result: result) }
      }
    }
  }

  private func startCamera(front: Bool, sound: Bool, result: @escaping FlutterResult) {
    stopCamera()
    self.front = front
    let session = AVCaptureSession()
    // Its own audio session: the app's (for playing voice messages) is left as it is.
    session.usesApplicationAudioSession = false
    session.beginConfiguration()
    session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .medium
    let video = AVCaptureVideoDataOutput()
    video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    video.alwaysDiscardsLateVideoFrames = true
    video.setSampleBufferDelegate(self, queue: queue)
    if session.canAddOutput(video) { session.addOutput(video) }
    var hasSound = false
    if sound, let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
      session.addInput(input)
      let audio = AVCaptureAudioDataOutput()
      audio.setSampleBufferDelegate(self, queue: queue)
      if session.canAddOutput(audio) {
        session.addOutput(audio)
        audioOutput = audio
        hasSound = true
      }
    }
    session.commitConfiguration()
    self.session = session
    videoOutput = video
    guard useCamera() else {
      stopCamera()
      return Self.fail(result, "no_camera")
    }
    session.startRunning()
    // Turned upright again once running, in case it did not take before.
    if let connection = video.connection(with: .video) { orient(connection) }
    // The preview takes the shape of the frames as they really come.
    whenFrame { size in
      DispatchQueue.main.async {
        self.textureId = self.textures.register(self)
        var answer = size
        answer["texture"] = Int(self.textureId)
        answer["sound"] = hasSound
        result(answer)
      }
    }
  }

  /// Calls [done] with the size of the next frame shown, or after a while
  /// without one, with the size last known.
  private func whenFrame(_ done: @escaping ([String: Any]) -> Void) {
    var called = false
    let once: ([String: Any]) -> Void = { size in
      if called { return }
      called = true
      done(size)
    }
    onFrame = once
    queue.asyncAfter(deadline: .now() + 3) {
      guard !called else { return }
      self.onFrame = nil
      once(self.sizeAnswer(self.frameSize.width > 0 ? self.frameSize : (width: 480, height: 640)))
    }
  }

  private func sizeAnswer(_ size: (width: Int, height: Int)) -> [String: Any] {
    ["width": size.width, "height": size.height]
  }

  /// Turns the camera's frames upright (portrait), and mirrors the front camera's.
  private func orient(_ connection: AVCaptureConnection) {
    if #available(iOS 17.0, *) {
      if connection.videoRotationAngle != 90, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
    } else if connection.isVideoOrientationSupported, connection.videoOrientation != .portrait {
      connection.videoOrientation = .portrait
    }
    // As in a mirror, for the front camera: in the preview and in what is sent.
    if connection.isVideoMirroringSupported {
      if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
      if connection.isVideoMirrored != front { connection.isVideoMirrored = front }
    }
  }

  /// Puts in the front or back camera. False when there is none.
  private func useCamera() -> Bool {
    guard let session else { return false }
    session.beginConfiguration()
    if let old = camera {
      session.removeInput(old)
      camera = nil
    }
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
    else {
      session.commitConfiguration()
      return false
    }
    session.addInput(input)
    camera = input
    session.commitConfiguration()
    sideways = 0
    if let connection = videoOutput?.connection(with: .video) { orient(connection) }
    return true
  }

  private func stopCamera() {
    cancelWriting()
    session?.stopRunning()
    session = nil
    camera = nil
    videoOutput = nil
    audioOutput = nil
  }

  private func close() {
    let id = textureId
    textureId = -1
    if id >= 0 { textures.unregisterTexture(id) }
    queue.async {
      self.stopCamera()
      self.lock.lock()
      self.latest = nil
      self.lock.unlock()
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let latest else { return nil }
    return Unmanaged.passRetained(latest)
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    let isVideo = output === videoOutput
    if isVideo, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
      let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
      // Still lying on its side: turned upright, and this one left out.
      if width > height, sideways < 15 {
        sideways += 1
        orient(connection)
        return
      }
      frameSize = (width, height)
      if let report = onFrame {
        onFrame = nil
        report(sizeAnswer(frameSize))
      }
      lock.lock()
      latest = pixels
      lock.unlock()
      DispatchQueue.main.async {
        if self.textureId >= 0 { self.textures.textureFrameAvailable(self.textureId) }
      }
    }
    guard let writer, writer.status == .writing else { return }
    let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    if isVideo {
      // The recording starts with a picture, not with sound before it.
      if !started {
        writer.startSession(atSourceTime: time)
        started = true
        firstTime = time
        firstFrame = CMSampleBufferGetImageBuffer(sampleBuffer)
      }
      if videoIn?.isReadyForMoreMediaData == true, videoIn?.append(sampleBuffer) == true { lastTime = time }
    } else if started, audioIn?.isReadyForMoreMediaData == true {
      audioIn?.append(sampleBuffer)
    }
  }

  private func startWriting(path: String, result: @escaping FlutterResult) {
    cancelWriting()
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.removeItem(at: url)
    guard session != nil, let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return Self.fail(result, "failed") }
    let video = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Self.side,
        AVVideoHeightKey: Self.side,
        // Cropped from the middle to a square, as the circle shows it.
        AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 1_000_000,
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
          AVVideoMaxKeyFrameIntervalKey: 30,
        ],
      ])
    video.expectsMediaDataInRealTime = true
    // Frames that never turned upright: players are told to turn them.
    if frameSize.width > frameSize.height { video.transform = CGAffineTransform(rotationAngle: .pi / 2) }
    writer.add(video)
    var audio: AVAssetWriterInput?
    if audioOutput != nil {
      let input = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVNumberOfChannelsKey: 1,
          AVSampleRateKey: 44100,
          AVEncoderBitRateKey: 64000,
        ])
      input.expectsMediaDataInRealTime = true
      if writer.canAdd(input) {
        writer.add(input)
        audio = input
      }
    }
    guard writer.startWriting() else { return Self.fail(result, "failed", writer.error?.localizedDescription) }
    self.writer = writer
    videoIn = video
    audioIn = audio
    started = false
    firstFrame = nil
    firstTime = .invalid
    lastTime = .invalid
    DispatchQueue.main.async { result(nil) }
  }

  private func stopWriting(result: @escaping FlutterResult) {
    guard let writer, started else {
      cancelWriting()
      return Self.fail(result, "empty")
    }
    self.writer = nil
    let duration = CMTimeGetSeconds(CMTimeSubtract(lastTime, firstTime))
    let thumbnail = writeThumbnail(next: writer.outputURL)
    firstFrame = nil
    videoIn?.markAsFinished()
    audioIn?.markAsFinished()
    writer.finishWriting {
      guard writer.status == .completed else { return Self.fail(result, "failed", writer.error?.localizedDescription) }
      DispatchQueue.main.async {
        result([
          "path": writer.outputURL.path, "duration": duration, "length": Self.side,
          "thumbnail": thumbnail ?? NSNull(),
        ] as [String: Any])
      }
    }
  }

  /// The first frame, cropped and made small, as a JPEG beside [next]. Its path.
  private func writeThumbnail(next url: URL) -> String? {
    guard let frame = firstFrame else { return nil }
    var image = CIImage(cvPixelBuffer: frame)
    let e = image.extent
    let s = min(e.width, e.height)
    image = image.cropped(to: CGRect(x: e.midX - s / 2, y: e.midY - s / 2, width: s, height: s))
    image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    let scale = 240 / s
    image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let out = url.deletingPathExtension().appendingPathExtension("jpg")
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let data = CIContext().jpegRepresentation(of: image, colorSpace: space, options: [:]),
      (try? data.write(to: out)) != nil
    else { return nil }
    return out.path
  }

  private func cancelWriting() {
    guard let writer else { return }
    self.writer = nil
    started = false
    firstFrame = nil
    writer.cancelWriting()
    try? FileManager.default.removeItem(at: writer.outputURL)
  }
}

/// Makes a video what Telegram takes as a story: 720×1280 H.265 MP4 with a key
/// frame every second, ready to stream, at most a minute long. The picture is
/// turned upright and fills the frame when it is upright itself, else fits in
/// it on black. "convert" (input, output) answers the output's path, its
/// duration in seconds and whether it has sound.
final class StoryVideoConverter: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/story_video", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(StoryVideoConverter(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard call.method == "convert", let input = args["input"] as? String, let output = args["output"] as? String else {
      result(FlutterMethodNotImplemented)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let answer = try Self.convert(input: URL(fileURLWithPath: input), output: URL(fileURLWithPath: output))
        DispatchQueue.main.async { result(answer) }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "failed", message: error.localizedDescription, details: nil)) }
      }
    }
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
  }

  private static func convert(input: URL, output: URL) throws -> [String: Any] {
    let asset = AVURLAsset(url: input)
    guard let track = asset.tracks(withMediaType: .video).first else { throw Failure(errorDescription: "No video track") }
    let seconds = min(CMTimeGetSeconds(asset.duration), 60)
    let range = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
    let size = CGSize(width: 720, height: 1280)

    // The picture upright, from its origin; then scaled and put in the middle.
    let t = track.preferredTransform
    let upright = CGRect(origin: .zero, size: track.naturalSize).applying(t)
    let w = abs(upright.width), h = abs(upright.height)
    let portrait = w / h <= 0.8
    let scale = portrait ? max(size.width / w, size.height / h) : min(size.width / w, size.height / h)
    let transform = t
      .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: (size.width - w * scale) / 2, y: (size.height - h * scale) / 2))
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(transform, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = range
    instruction.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    instruction.layerInstructions = [layer]
    let composition = AVMutableVideoComposition()
    composition.renderSize = size
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    composition.instructions = [instruction]

    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = range
    let videoOut = AVAssetReaderVideoCompositionOutput(
      videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    videoOut.videoComposition = composition
    reader.add(videoOut)
    var audioOut: AVAssetReaderTrackOutput?
    if let sound = asset.tracks(withMediaType: .audio).first {
      let out = AVAssetReaderTrackOutput(
        track: sound,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
          AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
      if reader.canAdd(out) {
        reader.add(out)
        audioOut = out
      }
    }

    try? FileManager.default.removeItem(at: output)
    let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
    // Its index first, so it can play while it downloads.
    writer.shouldOptimizeForNetworkUse = true
    let videoIn = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc,
        AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height),
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 2_500_000,
          AVVideoExpectedSourceFrameRateKey: 30,
          AVVideoMaxKeyFrameIntervalKey: 30,
          AVVideoMaxKeyFrameIntervalDurationKey: 1,
        ],
      ])
    writer.add(videoIn)
    var audioIn: AVAssetWriterInput?
    if audioOut != nil {
      let input = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000])
      if writer.canAdd(input) {
        writer.add(input)
        audioIn = input
      }
    }
    guard reader.startReading() else { throw reader.error ?? Failure(errorDescription: "Can't read the video") }
    guard writer.startWriting() else { throw writer.error ?? Failure(errorDescription: "Can't write the video") }
    writer.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    func pump(_ input: AVAssetWriterInput, _ output: AVAssetReaderOutput, _ label: String) {
      group.enter()
      var finished = false
      input.requestMediaDataWhenReady(on: DispatchQueue(label: label)) {
        while input.isReadyForMoreMediaData, !finished {
          if let buffer = output.copyNextSampleBuffer(), reader.status == .reading {
            input.append(buffer)
          } else {
            finished = true
            input.markAsFinished()
            group.leave()
          }
        }
      }
    }
    pump(videoIn, videoOut, "ccgram.story.video")
    if let audioIn, let audioOut { pump(audioIn, audioOut, "ccgram.story.audio") }
    group.wait()
    if reader.status == .failed {
      writer.cancelWriting()
      throw reader.error ?? Failure(errorDescription: "Can't read the video")
    }
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { throw writer.error ?? Failure(errorDescription: "Can't write the video") }
    return ["path": output.path, "duration": seconds, "sound": audioIn != nil]
  }
}

/// The web view a Telegram Mini App runs in, shown by Flutter as the platform
/// view "ccgram/mini_app_view". Each view talks over a channel of its own,
/// "ccgram/mini_app/<view id>": what the app posts (TelegramWebviewProxy.postEvent)
/// goes to Dart as "event"; Dart answers with "post", which calls the app's
/// Telegram.WebView.receiveEvent. Links leaving the app go to Dart as "open".
final class MiniAppViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(MiniAppViewFactory(messenger: registrar.messenger()), withId: "ccgram/mini_app_view")
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    MiniAppWebView(frame: frame, viewId: viewId, args: args as? [String: Any] ?? [:], messenger: messenger)
  }
}

/// Hands the page's messages on without the content controller keeping the
/// view alive.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?

  init(_ target: WKScriptMessageHandler) {
    self.target = target
  }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    target?.userContentController(controller, didReceive: message)
  }
}

final class MiniAppWebView: NSObject, FlutterPlatformView, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  private static let handlerName = "ccgramMiniApp"

  /// What telegram-web-app.js looks for to reach the app it runs in.
  private static let bridge = """
    (function () {
      window.TelegramWebviewProxy = {
        postEvent: function (eventType, eventData) {
          window.webkit.messageHandlers.\(handlerName).postMessage({
            eventType: String(eventType),
            eventData: eventData === undefined || eventData === null ? '' : String(eventData)
          });
        }
      };
    })();
    """

  private static let telegramHosts: Set<String> = ["t.me", "telegram.me", "telegram.dog"]

  private let webView: WKWebView
  private let channel: FlutterMethodChannel
  private let start: URL?
  /// Events are taken only from the page's own origin (TDLib's require_same_origin).
  private let sameOrigin: Bool
  private let labels: [String: String]

  init(frame: CGRect, viewId: Int64, args: [String: Any], messenger: FlutterBinaryMessenger) {
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.mediaTypesRequiringUserActionForPlayback = []
    config.userContentController.addUserScript(
      WKUserScript(source: Self.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    webView = WKWebView(frame: frame, configuration: config)
    channel = FlutterMethodChannel(name: "ccgram/mini_app/\(viewId)", binaryMessenger: messenger)
    start = URL(string: args["url"] as? String ?? "")
    sameOrigin = args["sameOrigin"] as? Bool ?? false
    labels = args["labels"] as? [String: String] ?? [:]
    super.init()
    webView.configuration.userContentController.add(WeakScriptHandler(self), name: Self.handlerName)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsLinkPreview = false
    webView.isOpaque = false
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    setBackground(args["background"] as? Int)
    #if DEBUG
      if #available(iOS 16.4, *) { webView.isInspectable = true }
    #endif
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      self.handle(call, result)
    }
    if let start {
      if start.isFileURL {
        // The demo's own page.
        webView.loadFileURL(start, allowingReadAccessTo: start.deletingLastPathComponent())
      } else {
        webView.load(URLRequest(url: start))
      }
    }
  }

  deinit {
    webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { webView }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "post":
      // Both come JSON-encoded, so they go into the script as they are.
      let type = args["type"] as? String ?? "\"\""
      let data = args["data"] as? String ?? "null"
      let script = """
        (function () {
          var t = \(type), d = \(data);
          var w = window.Telegram && window.Telegram.WebView;
          if (w && w.receiveEvent) { w.receiveEvent(t, d); }
          else if (window.TelegramGameProxy && window.TelegramGameProxy.receiveEvent) { window.TelegramGameProxy.receiveEvent(t, d); }
        })();
        """
      webView.evaluateJavaScript(script, completionHandler: nil)
      result(nil)
    case "reload":
      webView.reload()
      result(nil)
    case "background":
      setBackground(args["color"] as? Int)
      result(nil)
    case "hideKeyboard":
      webView.endEditing(true)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func setBackground(_ argb: Int?) {
    guard let argb else { return }
    let color = UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    webView.backgroundColor = color
    webView.scrollView.backgroundColor = color
  }

  private static func port(_ scheme: String?, _ port: Int?) -> Int {
    switch (scheme?.lowercased(), port) {
    case ("https", 443?), ("http", 80?), (_, nil): return 0
    case (_, let p?): return p
    }
  }

  // MARK: The app's events

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
      let type = body["eventType"] as? String
    else { return }
    if sameOrigin, let start {
      let o = message.frameInfo.securityOrigin
      let same =
        o.protocol.lowercased() == start.scheme?.lowercased() && o.host.lowercased() == start.host?.lowercased()
        && Self.port(o.protocol, o.port == 0 ? nil : o.port) == Self.port(start.scheme, start.port)
      if !same { return }
    }
    channel.invokeMethod("event", arguments: ["type": type, "data": body["eventData"] as? String ?? ""])
  }

  // MARK: Navigation

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = action.request.url else { return decisionHandler(.cancel) }
    let scheme = url.scheme?.lowercased() ?? ""
    if ["http", "https", "about", "blob", "data", "file"].contains(scheme) {
      // Telegram's own links are opened by the app, not in here.
      if action.targetFrame?.isMainFrame ?? true, Self.telegramHosts.contains(url.host?.lowercased() ?? "") {
        channel.invokeMethod("open", arguments: url.absoluteString)
        return decisionHandler(.cancel)
      }
      return decisionHandler(.allow)
    }
    // tg:, mailto:, tel:, other apps.
    channel.invokeMethod("open", arguments: url.absoluteString)
    decisionHandler(.cancel)
  }

  /// window.open and target="_blank": opened outside.
  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let url = action.request.url { channel.invokeMethod("open", arguments: url.absoluteString) }
    return nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    channel.invokeMethod("loaded", arguments: nil)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    failed(error)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    failed(error)
  }

  private func failed(_ error: Error) {
    let e = error as NSError
    // Cancelled loads, and those stopped here to be opened outside.
    if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
    if e.domain == "WebKitErrorDomain" && e.code == 102 { return }
    channel.invokeMethod("failed", arguments: e.localizedDescription)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    webView.reload()
  }

  // MARK: alert(), confirm(), prompt()

  private func present(_ alert: UIAlertController) -> Bool {
    var top = webView.window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    guard let top else { return false }
    top.present(alert, animated: true)
    return true
  }

  private var ok: String { labels["ok"] ?? "OK" }
  private var cancel: String { labels["cancel"] ?? "Cancel" }

  func webView(
    _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping () -> Void
  ) {
    let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: ok, style: .default) { _ in completionHandler() })
    if !present(alert) { completionHandler() }
  }

  func webView(
    _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping (Bool) -> Void
  ) {
    let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: cancel, style: .cancel) { _ in completionHandler(false) })
    alert.addAction(UIAlertAction(title: ok, style: .default) { _ in completionHandler(true) })
    if !present(alert) { completionHandler(false) }
  }

  func webView(
    _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void
  ) {
    let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
    alert.addTextField { $0.text = defaultText }
    alert.addAction(UIAlertAction(title: cancel, style: .cancel) { _ in completionHandler(nil) })
    alert.addAction(UIAlertAction(title: ok, style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text) })
    if !present(alert) { completionHandler(nil) }
  }
}

/// Scans a QR code with the camera for a Mini App ("ccgram/qr_scan"). "scan"
/// (hint, cancel) answers what the code says, or nil when closed; errors are
/// "unsupported" (no scanner on this device) and "denied" (no camera access).
/// "close" takes the scanner away.
final class QrScanner: NSObject, FlutterPlugin {
  private var pending: FlutterResult?
  private weak var shown: UIViewController?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/qr_scan", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(QrScanner(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "scan":
      guard #available(iOS 16.0, *) else {
        return result(FlutterError(code: "unsupported", message: nil, details: nil))
      }
      let args = call.arguments as? [String: Any] ?? [:]
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async {
          guard granted else { return result(FlutterError(code: "denied", message: nil, details: nil)) }
          self.scan(hint: args["hint"] as? String ?? "", cancel: args["cancel"] as? String ?? "Cancel", result: result)
        }
      }
    case "close":
      finish(nil)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @available(iOS 16.0, *)
  @MainActor
  private func scan(hint: String, cancel: String, result: @escaping FlutterResult) {
    guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
      return result(FlutterError(code: "unsupported", message: nil, details: nil))
    }
    finish(nil)
    var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    guard let top else { return result(nil) }
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, recognizesMultipleItems: false,
      isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
    scanner.delegate = self
    scanner.title = hint
    scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(
      primaryAction: UIAction(title: cancel) { [weak self] _ in self?.finish(nil) })
    let nav = UINavigationController(rootViewController: scanner)
    nav.modalPresentationStyle = .fullScreen
    pending = result
    shown = nav
    top.present(nav, animated: true) { try? scanner.startScanning() }
  }

  fileprivate func finish(_ text: String?) {
    let result = pending
    pending = nil
    shown?.dismiss(animated: true)
    shown = nil
    result?(text)
  }
}

@available(iOS 16.0, *)
extension QrScanner: DataScannerViewControllerDelegate {
  @MainActor
  func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
    for item in added {
      if case .barcode(let code) = item, let text = code.payloadStringValue {
        return finish(text)
      }
    }
  }
}

/// What Mini Apps may ask of the phone: Face ID or Touch ID, and its motion
/// (accelerometer, gyroscope, how it is turned). "motion" goes back to Dart
/// with each reading.
final class MiniAppDevice: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let motion = CMMotionManager()

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/mini_app_device", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MiniAppDevice(channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "biometryInfo":
      let context = LAContext()
      var error: NSError?
      let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
      let type: String
      switch context.biometryType {
      case .faceID: type = "face"
      case .touchID: type = "finger"
      default: type = "unknown"
      }
      result(["available": available, "type": type])
    case "biometryAuth":
      let context = LAContext()
      context.localizedFallbackTitle = ""
      context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: args["reason"] as? String ?? "CCGram") { ok, _ in
        DispatchQueue.main.async { result(ok) }
      }
    case "motionStart":
      result(start(kind: args["kind"] as? String ?? "", interval: (args["interval"] as? Double ?? 100) / 1000, absolute: args["absolute"] as? Bool ?? false))
    case "motionStop":
      stop(kind: args["kind"] as? String ?? "")
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(kind: String, interval: TimeInterval, absolute: Bool) -> Bool {
    let queue = OperationQueue.main
    switch kind {
    case "accelerometer":
      guard motion.isAccelerometerAvailable else { return false }
      motion.accelerometerUpdateInterval = interval
      motion.startAccelerometerUpdates(to: queue) { [weak self] data, _ in
        guard let a = data?.acceleration else { return }
        // In g; Mini Apps take metres per second squared.
        let g = 9.80665
        self?.channel.invokeMethod("motion", arguments: ["kind": kind, "x": a.x * g, "y": a.y * g, "z": a.z * g])
      }
    case "gyroscope":
      guard motion.isGyroAvailable else { return false }
      motion.gyroUpdateInterval = interval
      motion.startGyroUpdates(to: queue) { [weak self] data, _ in
        guard let r = data?.rotationRate else { return }
        self?.channel.invokeMethod("motion", arguments: ["kind": kind, "x": r.x, "y": r.y, "z": r.z])
      }
    case "orientation":
      guard motion.isDeviceMotionAvailable else { return false }
      motion.deviceMotionUpdateInterval = interval
      let frame: CMAttitudeReferenceFrame = absolute && CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
        ? .xMagneticNorthZVertical : .xArbitraryZVertical
      motion.startDeviceMotionUpdates(using: frame, to: queue) { [weak self] data, _ in
        guard let attitude = data?.attitude else { return }
        self?.channel.invokeMethod("motion", arguments: [
          "kind": kind, "alpha": attitude.yaw, "beta": attitude.pitch, "gamma": attitude.roll,
          "absolute": frame == .xMagneticNorthZVertical,
        ])
      }
    default:
      return false
    }
    return true
  }

  private func stop(kind: String) {
    switch kind {
    case "accelerometer": motion.stopAccelerometerUpdates()
    case "gyroscope": motion.stopGyroUpdates()
    case "orientation": motion.stopDeviceMotionUpdates()
    default: break
    }
  }
}

/// Which network the phone is on: "wifi", "cellular", "other" or "none".
/// "current" answers it; "changed" goes to Dart whenever it changes.
final class AppNetwork: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let monitor = NWPathMonitor()
  private var kind = "wifi"

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    monitor.pathUpdateHandler = { [weak self] path in
      let kind: String
      if path.status != .satisfied {
        kind = "none"
      } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
        kind = "wifi"
      } else if path.usesInterfaceType(.cellular) {
        kind = "cellular"
      } else {
        kind = "other"
      }
      DispatchQueue.main.async {
        guard let self = self, kind != self.kind else { return }
        self.kind = kind
        self.channel.invokeMethod("changed", arguments: kind)
      }
    }
    monitor.start(queue: DispatchQueue(label: "ccgram.network"))
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/network", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(AppNetwork(channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "current" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let path = monitor.currentPath
    if path.status != .satisfied {
      result("none")
    } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
      result("wifi")
    } else if path.usesInterfaceType(.cellular) {
      result("cellular")
    } else {
      result("other")
    }
  }
}

/// The feel of pulling the stories out, like drawing a slingshot: a fine,
/// light buzz that tightens as the list is pulled ("start" and "tension", each
/// with how taut it is from 0 to 1; "stop"), and one knock when it is drawn
/// far enough ("knock").
final class PullHaptics: NSObject, FlutterPlugin {
  private var engine: CHHapticEngine?
  private var buzz: CHHapticAdvancedPatternPlayer?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/pull_haptics", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(PullHaptics(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let tension = (call.arguments as? NSNumber)?.floatValue ?? 0
    switch call.method {
    case "start": start(tension)
    case "tension": tighten(tension)
    case "stop": stop()
    case "knock": knock()
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  /// The engine, running; nil on hardware without it or when iOS will not let
  /// it run now (a call going on).
  private func running() -> CHHapticEngine? {
    guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
    if engine == nil {
      guard let made = try? CHHapticEngine() else { return nil }
      made.playsHapticsOnly = true
      made.isAutoShutdownEnabled = true
      // Stopped by iOS (the app left the screen, an interruption): whatever
      // was playing is gone.
      made.stoppedHandler = { [weak self] _ in
        DispatchQueue.main.async { self?.buzz = nil }
      }
      made.resetHandler = { [weak self] in
        DispatchQueue.main.async { self?.buzz = nil }
      }
      engine = made
    }
    guard (try? engine?.start()) != nil else { return nil }
    return engine
  }

  /// How strong and how sharp the buzz is at `tension`: faint and fine, a
  /// little stronger and higher the tauter it is. Kept well under half
  /// strength: at more, it shook the hand rather than hinting at the pull.
  private static func controls(_ tension: Float, at time: TimeInterval) -> [CHHapticDynamicParameter] {
    let t = max(0, min(1, tension))
    return [
      CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: 0.08 + 0.16 * t, relativeTime: time),
      CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: 0.15 * t, relativeTime: time),
    ]
  }

  private func start(_ tension: Float) {
    if buzz != nil {
      tighten(tension)
      return
    }
    guard let engine = running() else { return }
    let hum = CHHapticEvent(
      eventType: .hapticContinuous,
      parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75),
      ],
      relativeTime: 0, duration: 20)
    do {
      let pattern = try CHHapticPattern(events: [hum], parameters: PullHaptics.controls(tension, at: 0))
      let player = try engine.makeAdvancedPlayer(with: pattern)
      player.loopEnabled = true
      try player.start(atTime: CHHapticTimeImmediate)
      buzz = player
    } catch {
      buzz = nil
    }
  }

  private func tighten(_ tension: Float) {
    try? buzz?.sendParameters(PullHaptics.controls(tension, at: 0), atTime: CHHapticTimeImmediate)
  }

  private func stop() {
    try? buzz?.stop(atTime: CHHapticTimeImmediate)
    buzz = nil
  }

  private func knock() {
    stop()
    guard let engine = running(),
      let pattern = try? CHHapticPattern(
        events: [
          CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
              // A tap, not a thump.
              CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
              CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ],
            relativeTime: 0)
        ], parameters: []),
      let player = try? engine.makePlayer(with: pattern),
      (try? player.start(atTime: CHHapticTimeImmediate)) != nil
    else {
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      return
    }
  }
}

/// The camera for taking a photo inside the app, in a sheet of its own rather
/// than the system's full-screen camera. "open" (with "front") turns it on and
/// answers with the texture its picture is drawn in, the size of its frames
/// upright, and whether it has a flash; "flip" changes camera; "capture" (with
/// "path", the "aspect" of the viewfinder as width over height, and "flash")
/// writes a JPEG of what the viewfinder shows; "close" turns it off.
final class PhotoCamera: NSObject, FlutterPlugin, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
  /// The longest side of a photo written, in pixels: what Telegram keeps of one.
  static let longest: CGFloat = 2560

  private let textures: FlutterTextureRegistry
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "ccgram.photo-camera")

  // Everything below is touched on [queue] only, except where noted.
  private var session: AVCaptureSession?
  private var camera: AVCaptureDeviceInput?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var photoOutput: AVCapturePhotoOutput?
  private var front = false
  private var frameSize = (width: 0, height: 0)
  private var sideways = 0
  private var onFrame: (([String: Any]) -> Void)?

  /// The photo being taken: where it goes, the shape to cut it to, and who waits for it.
  private var taking: (path: String, aspect: CGFloat, front: Bool, result: FlutterResult)?

  /// Whether the page has been told the size of the frames it shows; from then
  /// on it is told ("size") whenever they change shape.
  private var sizeTold = false

  /// The texture shown (-1 for none: the first one an engine gives out is 0),
  /// and the latest frame for it (under [lock]); set on the main thread.
  private var textureId: Int64 = -1
  private let lock = NSLock()
  private var latest: CVPixelBuffer?

  init(textures: FlutterTextureRegistry, channel: FlutterMethodChannel) {
    self.textures = textures
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "ccgram/photo_camera", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(PhotoCamera(textures: registrar.textures(), channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "open":
      let front = args["front"] as? Bool ?? false
      AVCaptureDevice.requestAccess(for: .video) { granted in
        guard granted else { return Self.fail(result, "camera_denied") }
        self.queue.async { self.start(front: front, result: result) }
      }
    case "flip":
      queue.async {
        self.front.toggle()
        guard self.useCamera() else {
          // The other camera is not there: back to the one that is.
          self.front.toggle()
          _ = self.useCamera()
          return Self.fail(result, "no_camera")
        }
        self.whenFrame { size in DispatchQueue.main.async { result(size) } }
      }
    case "capture":
      guard let path = args["path"] as? String else { return Self.fail(result, "failed", "no path") }
      let aspect = CGFloat((args["aspect"] as? NSNumber)?.doubleValue ?? 4.0 / 3.0)
      let flash = args["flash"] as? String ?? "off"
      queue.async { self.capture(path: path, aspect: aspect, flash: flash, result: result) }
    case "close":
      close()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func fail(_ result: @escaping FlutterResult, _ code: String, _ message: String? = nil) {
    DispatchQueue.main.async { result(FlutterError(code: code, message: message, details: nil)) }
  }

  private func start(front: Bool, result: @escaping FlutterResult) {
    stop()
    self.front = front
    let session = AVCaptureSession()
    session.beginConfiguration()
    // The whole sensor, 4:3, at the size photos are taken.
    if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
    let video = AVCaptureVideoDataOutput()
    video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    video.alwaysDiscardsLateVideoFrames = true
    video.setSampleBufferDelegate(self, queue: queue)
    if session.canAddOutput(video) { session.addOutput(video) }
    let photo = AVCapturePhotoOutput()
    if session.canAddOutput(photo) { session.addOutput(photo) }
    session.commitConfiguration()
    self.session = session
    videoOutput = video
    photoOutput = photo
    guard useCamera() else {
      stop()
      return Self.fail(result, "no_camera")
    }
    session.startRunning()
    if let connection = video.connection(with: .video) { orient(connection) }
    whenFrame { size in
      DispatchQueue.main.async {
        self.textureId = self.textures.register(self)
        var answer = size
        answer["texture"] = Int(self.textureId)
        result(answer)
      }
    }
  }

  /// Calls [done] with the size of the next frame shown and whether the camera
  /// in use has a flash, or after a while without a frame, with the size last known.
  private func whenFrame(_ done: @escaping ([String: Any]) -> Void) {
    var called = false
    let once: ([String: Any]) -> Void = { size in
      if called { return }
      called = true
      done(size)
    }
    sizeTold = false
    onFrame = once
    queue.asyncAfter(deadline: .now() + 3) {
      guard !called else { return }
      self.onFrame = nil
      self.sizeTold = true
      once(self.answer(self.frameSize.width > 0 ? self.frameSize : (width: 1080, height: 1440)))
    }
  }

  private func answer(_ size: (width: Int, height: Int)) -> [String: Any] {
    ["width": size.width, "height": size.height, "front": front, "flash": camera?.device.hasFlash ?? false]
  }

  /// Asks for frames upright (portrait), and never mirrored: the page mirrors
  /// the front camera's picture itself, and a photo is not mirrored.
  ///
  /// A connection asked for 90 gives upright frames from either camera, when
  /// it turns them at all. It does not always: what still comes on its side
  /// lies as the camera has it, the back camera's a quarter turn clockwise
  /// short of upright and the front camera's a quarter turn past it, and is
  /// turned by whoever uses it (the page its picture, [photoOutput] the photo).
  private func orient(_ connection: AVCaptureConnection) {
    if connection.isVideoMirroringSupported {
      if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
      if connection.isVideoMirrored { connection.isVideoMirrored = false }
    }
    if #available(iOS 17.0, *) {
      if connection.videoRotationAngle != 90, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
    } else if connection.isVideoOrientationSupported, connection.videoOrientation != .portrait {
      connection.videoOrientation = .portrait
    }
  }

  /// Puts in the front or back camera. False when there is none.
  private func useCamera() -> Bool {
    guard let session else { return false }
    session.beginConfiguration()
    if let old = camera {
      session.removeInput(old)
      camera = nil
    }
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
    else {
      session.commitConfiguration()
      return false
    }
    session.addInput(input)
    camera = input
    session.commitConfiguration()
    sideways = 0
    frameSize = (0, 0)
    if let connection = videoOutput?.connection(with: .video) { orient(connection) }
    if let connection = photoOutput?.connection(with: .video) { orient(connection) }
    return true
  }

  private func capture(path: String, aspect: CGFloat, flash: String, result: @escaping FlutterResult) {
    guard let photoOutput, session?.isRunning == true, taking == nil, let connection = photoOutput.connection(with: .video) else {
      return Self.fail(result, "failed", "camera not ready")
    }
    // Upright; a photo from the front camera is not mirrored, as the Camera app has it.
    orient(connection)
    let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
    let wanted: AVCaptureDevice.FlashMode = flash == "on" ? .on : (flash == "auto" ? .auto : .off)
    if photoOutput.supportedFlashModes.contains(wanted) { settings.flashMode = wanted }
    taking = (path, aspect, front, result)
    photoOutput.capturePhoto(with: settings, delegate: self)
  }

  func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
    queue.async {
      guard let taking = self.taking else { return }
      self.taking = nil
      guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
        return Self.fail(taking.result, "failed", error?.localizedDescription)
      }
      // The phone is held upright, so the whole frame is taller than wide. One
      // that comes wider than tall was not turned by the camera: turned here.
      let size = image.size
      let sideways = size.width > size.height
      let full = sideways ? CGSize(width: size.height, height: size.width) : size
      // What the viewfinder showed: the middle of the frame, as wide as it is.
      var crop = CGSize(width: full.width, height: full.width / taking.aspect)
      if crop.height > full.height { crop = CGSize(width: full.height * taking.aspect, height: full.height) }
      let scale = min(1, Self.longest / max(crop.width, crop.height))
      let out = CGSize(width: (crop.width * scale).rounded(), height: (crop.height * scale).rounded())
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let cut = UIGraphicsImageRenderer(size: out, format: format).image { context in
        // Drawn about the middle, so the turn and the cut share a centre.
        context.cgContext.translateBy(x: out.width / 2, y: out.height / 2)
        // Clockwise for the back camera, the other way for the front (see [orient]).
        if sideways { context.cgContext.rotate(by: taking.front ? -.pi / 2 : .pi / 2) }
        image.draw(in: CGRect(x: -size.width * scale / 2, y: -size.height * scale / 2, width: size.width * scale, height: size.height * scale))
      }
      guard let jpeg = cut.jpegData(compressionQuality: 0.9), (try? jpeg.write(to: URL(fileURLWithPath: taking.path), options: .atomic)) != nil else {
        return Self.fail(taking.result, "failed", "could not write the photo")
      }
      let answer: [String: Any] = ["path": taking.path, "width": Int(out.width), "height": Int(out.height)]
      DispatchQueue.main.async { taking.result(answer) }
    }
  }

  private func stop() {
    if let taking {
      self.taking = nil
      Self.fail(taking.result, "failed", "camera closed")
    }
    session?.stopRunning()
    session = nil
    camera = nil
    videoOutput = nil
    photoOutput = nil
  }

  private func close() {
    let id = textureId
    textureId = -1
    if id >= 0 { textures.unregisterTexture(id) }
    queue.async {
      self.stop()
      self.lock.lock()
      self.latest = nil
      self.lock.unlock()
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let latest else { return nil }
    return Unmanaged.passRetained(latest)
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
    // Still lying on its side: asked again to turn, and this one left out. After
    // a few it is shown as it is, and the page turns it.
    if width > height, sideways < 15 {
      sideways += 1
      orient(connection)
      return
    }
    let changed = frameSize.width != width || frameSize.height != height
    frameSize = (width, height)
    if let report = onFrame {
      onFrame = nil
      sizeTold = true
      report(answer(frameSize))
    } else if changed, sizeTold {
      // The camera turned its frames after all, or stopped: the page follows.
      let now = answer(frameSize)
      DispatchQueue.main.async { self.channel.invokeMethod("size", arguments: now) }
    }
    lock.lock()
    latest = pixels
    lock.unlock()
    DispatchQueue.main.async {
      if self.textureId >= 0 { self.textures.textureFrameAvailable(self.textureId) }
    }
  }
}
