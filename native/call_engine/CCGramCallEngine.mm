#import "CCGramCallEngine.h"

#import <AVFoundation/AVFoundation.h>

#include <algorithm>
#include <array>
#include <map>
#include <chrono>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "Instance.h"
#include "InstanceImpl.h"
#include "StaticThreads.h"
#include "VideoCaptureInterface.h"
#include "v2/InstanceV2CompatImpl.h"
#include "v2/InstanceV2Impl.h"
#include "v2/InstanceV2ReferenceImpl.h"
#include "v2wasm/InstanceV2PumpImpl.h"
#include "group/GroupInstanceCustomImpl.h"

#include "platform/darwin/VideoMetalView.h"
#include "platform/darwin/iOS/RTCAudioSession.h"
#include "platform/darwin/iOS/RTCAudioSessionConfiguration.h"
#include "platform/darwin/iOS/tgcalls_audio_device_module_ios.h"

#include "api/make_ref_counted.h"
#include "rtc_base/logging.h"
#include "rtc_base/thread.h"

@implementation CCGramCallServer
@end

@class VideoMetalView;

@interface CCGramCallEngine ()
+ (void)configureAudioSession;
+ (VideoMetalView *)makeVideoView;
@end

static void CCGramActivateAudioSession(void);
static void CCGramDeactivateAudioSession(void);

/// Sums up the level of the other side's sound into one log line every five seconds.
/// The library reports it about ten times a second while that sound is played, and
/// not at all while nothing arrives.
struct CCGramSoundMeter {
  void add(float level) {
    std::lock_guard<std::mutex> guard(lock_);
    const auto now = std::chrono::steady_clock::now();
    if (reports_ == 0) since_ = now;
    peak_ = std::max(peak_, level);
    reports_++;
    if (now - since_ >= std::chrono::seconds(5)) {
      RTC_LOG(LS_INFO) << "CCGram: other side's sound, peak " << peak_ << " over " << reports_ << " reports";
      peak_ = 0;
      reports_ = 0;
    }
  }

 private:
  std::mutex lock_;
  std::chrono::steady_clock::time_point since_;
  float peak_ = 0;
  int reports_ = 0;
};

/// Holds one of the library's video views and keeps the picture upright.
///
/// The library's view draws each frame as the camera produced it: sideways for a
/// phone held upright, and stretched to whatever bounds it gets. It reports how the
/// frame has to be turned and its proportions, and leaves turning and sizing to the
/// app, as Telegram's own call screen does. Mirroring of the front camera it does
/// itself.
@interface CCGramVideoFitView : UIView
- (instancetype)initWithVideo:(VideoMetalView *)video;
@end

@implementation CCGramVideoFitView {
  VideoMetalView *_video;
}

- (instancetype)initWithVideo:(VideoMetalView *)video {
  self = [super initWithFrame:CGRectZero];
  if (self) {
    _video = video;
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.blackColor;
    self.userInteractionEnabled = NO;
    // Metal layers are drawn wrongly under a transform unless they are composited.
    video.alpha = 0.995;
    [self addSubview:video];
    __weak CCGramVideoFitView *weakSelf = self;
    [video internalSetOnOrientationUpdated:^(int, CGFloat) {
      [weakSelf setNeedsLayout];
    }];
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  if (size.width <= 0 || size.height <= 0) return;

  // Width over height of the frame as it arrives, before turning.
  CGFloat aspect = _video.internalAspect;
  if (aspect < 0.01) aspect = 16.0 / 9.0;
  CGFloat angle = 0;
  switch (_video.internalOrientation) {
    case 1:
      angle = M_PI_2;
      break;
    case 2:
      angle = M_PI;
      break;
    case 3:
      angle = -M_PI_2;
      break;
    default:
      break;
  }
  BOOL turned = _video.internalOrientation == 1 || _video.internalOrientation == 3;
  CGSize fitting = turned ? CGSizeMake(size.height, size.width) : size;

  // Fill, keeping the proportions; the excess is cut off by clipping.
  CGFloat width = fitting.width;
  CGFloat height = width / aspect;
  if (height < fitting.height) {
    height = fitting.height;
    width = height * aspect;
  }
  _video.transform = CGAffineTransformIdentity;
  _video.bounds = CGRectMake(0, 0, width, height);
  _video.center = CGPointMake(size.width / 2, size.height / 2);
  _video.transform = CGAffineTransformMakeRotation(angle);
}

@end

@implementation CCGramCallEngine {
  std::unique_ptr<tgcalls::Instance> _instance;
  // The audio module has to be released on the thread that created it.
  rtc::scoped_refptr<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS> _audioModule;
  rtc::Thread *_audioModuleThread;
  BOOL _audioActive;

  std::shared_ptr<tgcalls::VideoCaptureInterface> _capture;
  BOOL _frontCamera;
  VideoMetalView *_remoteView;
  VideoMetalView *_localView;
  CCGramVideoFitView *_remoteFit;
  CCGramVideoFitView *_localFit;
  // The library keeps only weak references to what it draws into.
  std::shared_ptr<rtc::VideoSinkInterface<webrtc::VideoFrame>> _remoteSink;
  std::shared_ptr<rtc::VideoSinkInterface<webrtc::VideoFrame>> _localSink;
}

+ (void)registerImplementations {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    tgcalls::Register<tgcalls::InstanceImpl>();
    tgcalls::Register<tgcalls::InstanceV2Impl>();
    tgcalls::Register<tgcalls::InstanceV2ReferenceImpl>();
    tgcalls::Register<tgcalls::InstanceV2CompatImpl>();
    tgcalls::Register<tgcalls::InstanceV2PumpImpl>();
  });
}

+ (NSArray<NSString *> *)versions {
  [self registerImplementations];
  NSMutableArray<NSString *> *list = [NSMutableArray array];
  for (const auto &version : tgcalls::Meta::Versions()) {
    [list addObject:[NSString stringWithUTF8String:version.c_str()]];
  }
  [list sortUsingSelector:@selector(compare:)];
  return list;
}

+ (int)maxLayer {
  [self registerImplementations];
  return tgcalls::Meta::MaxLayer();
}

/// The app decides when the audio session is live, as CallKit-style apps must;
/// WebRTC is only told about it.
+ (void)configureAudioSession {
  RTCAudioSessionConfiguration *configuration = [RTCAudioSessionConfiguration webRTCConfiguration];
  configuration.mode = AVAudioSessionModeVoiceChat;
  configuration.categoryOptions |= AVAudioSessionCategoryOptionAllowBluetooth;
  configuration.outputNumberOfChannels = 1;
  [RTCAudioSessionConfiguration setWebRTCConfiguration:configuration];
  [RTCAudioSession sharedInstance].useManualAudio = YES;
}

// The library's RTCAudioSession never activates the system audio session itself
// (in manual mode that is the app's job) and only counts what it is told. So the
// system session is switched on and off here, directly, and RTCAudioSession is
// told exactly once each way. Going through its setConfiguration:active: instead
// leaves its count one too high after every call, and the next call then finds a
// session it believes is active but is not, and gets no audio.
- (void)activateAudio {
  if (_audioActive) return;
  _audioActive = YES;
  CCGramActivateAudioSession();
}

- (void)deactivateAudio {
  if (!_audioActive) return;
  _audioActive = NO;
  CCGramDeactivateAudioSession();
}

static void CCGramActivateAudioSession(void) {
  AVAudioSession *system = [AVAudioSession sharedInstance];
  NSError *error = nil;
  [system setCategory:AVAudioSessionCategoryPlayAndRecord
                 mode:AVAudioSessionModeVoiceChat
              options:AVAudioSessionCategoryOptionAllowBluetooth
                error:&error];
  if (error) NSLog(@"CCGramCallEngine: audio category: %@", error);
  error = nil;
  [system setActive:YES error:&error];
  if (error) NSLog(@"CCGramCallEngine: audio activation: %@", error);
  RTCAudioSession *session = [RTCAudioSession sharedInstance];
  [session audioSessionDidActivate:system];
  session.isAudioEnabled = YES;
}

static void CCGramDeactivateAudioSession(void) {
  AVAudioSession *system = [AVAudioSession sharedInstance];
  RTCAudioSession *session = [RTCAudioSession sharedInstance];
  session.isAudioEnabled = NO;
  [session audioSessionDidDeactivate:system];
  [system overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
  [system setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
}

- (instancetype)initWithVersion:(NSString *)version
                            key:(NSData *)key
                     isOutgoing:(BOOL)isOutgoing
                        servers:(NSArray<CCGramCallServer *> *)servers
                       allowP2P:(BOOL)allowP2P
               customParameters:(NSString *)customParameters
                         camera:(BOOL)camera
                        logPath:(NSString *)logPath
                  sendSignaling:(void (^)(NSData *))sendSignaling
                   stateChanged:(void (^)(CCGramCallEngineState))stateChanged
             remoteVideoChanged:(void (^)(BOOL))remoteVideoChanged {
  self = [super init];
  if (!self) return nil;
  _frontCamera = YES;
  if (camera) {
    // Handed to the library with everything else, so its first request for channels
    // already has video in it (see the header).
    _capture = std::shared_ptr<tgcalls::VideoCaptureInterface>(
        tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), ""));
    _capture->setState(tgcalls::VideoState::Active);
  }

  [CCGramCallEngine registerImplementations];
  [CCGramCallEngine configureAudioSession];

  std::vector<tgcalls::RtcServer> rtcServers;
  for (CCGramCallServer *server in servers) {
    if (server.hasStun) {
      tgcalls::RtcServer entry;
      entry.host = server.host.UTF8String ?: "";
      entry.port = server.port;
      rtcServers.push_back(entry);
    }
    if (server.hasTurn || server.hasTcp) {
      tgcalls::RtcServer entry;
      entry.id = server.reflectorId;
      entry.host = server.host.UTF8String ?: "";
      entry.port = server.port;
      entry.login = server.username.UTF8String ?: "";
      entry.password = server.password.UTF8String ?: "";
      entry.isTurn = true;
      entry.isTcp = server.hasTcp;
      rtcServers.push_back(entry);
    }
  }

  tgcalls::Config config;
  config.initializationTimeout = 30.0;
  config.receiveTimeout = 20.0;
  config.dataSaving = tgcalls::DataSaving::Never;
  config.enableP2P = allowP2P;
  config.allowTCP = false;
  config.enableStunMarking = false;
  config.enableAEC = false;
  config.enableNS = true;
  config.enableAGC = true;
  config.enableCallUpgrade = false;
  config.logPath.data = logPath.UTF8String ?: "";
  config.maxApiLayer = tgcalls::Meta::MaxLayer();
  config.enableHighBitrateVideo = true;
  config.customParameters = customParameters.length == 0 ? "{}" : std::string(customParameters.UTF8String);

  auto keyValue = std::make_shared<std::array<uint8_t, tgcalls::EncryptionKey::kSize>>();
  keyValue->fill(0);
  memcpy(keyValue->data(), key.bytes, MIN(key.length, (NSUInteger)tgcalls::EncryptionKey::kSize));

  void (^sendCopy)(NSData *) = [sendSignaling copy];
  void (^stateCopy)(CCGramCallEngineState) = [stateChanged copy];
  void (^videoCopy)(BOOL) = [remoteVideoChanged copy];
  __weak CCGramCallEngine *weakSelf = self;
  auto meter = std::make_shared<CCGramSoundMeter>();

  tgcalls::Descriptor descriptor = {
      .version = std::string(version.UTF8String),
      .config = config,
      .rtcServers = rtcServers,
      .initialNetworkType = tgcalls::NetworkType::WiFi,
      .encryptionKey = tgcalls::EncryptionKey(keyValue, isOutgoing),
      .stateUpdated =
          [stateCopy](tgcalls::State state) {
            CCGramCallEngineState mapped;
            switch (state) {
              case tgcalls::State::Established:
                mapped = CCGramCallEngineStateConnected;
                break;
              case tgcalls::State::Failed:
                mapped = CCGramCallEngineStateFailed;
                break;
              case tgcalls::State::Reconnecting:
                mapped = CCGramCallEngineStateReconnecting;
                break;
              default:
                mapped = CCGramCallEngineStateConnecting;
                break;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
              stateCopy(mapped);
            });
          },
      .signalBarsUpdated = [](int) {},
      // The level of the other side's sound as it is played here. Only written to the
      // log, so that "no sound" can be told apart from "sound that is not heard".
      .audioLevelUpdated = [meter](float level) { meter->add(level); },
      .remoteBatteryLevelIsLowUpdated = [](bool) {},
      .remoteMediaStateUpdated =
          [videoCopy](tgcalls::AudioState, tgcalls::VideoState video) {
            BOOL active = video == tgcalls::VideoState::Active;
            dispatch_async(dispatch_get_main_queue(), ^{
              videoCopy(active);
            });
          },
      .remotePrefferedAspectRatioUpdated = [](float) {},
      .signalingDataEmitted =
          [sendCopy](const std::vector<uint8_t> &data) {
            NSData *packet = [NSData dataWithBytes:data.data() length:data.size()];
            dispatch_async(dispatch_get_main_queue(), ^{
              sendCopy(packet);
            });
          },
      .createAudioDeviceModule = [weakSelf](webrtc::TaskQueueFactory *) -> rtc::scoped_refptr<webrtc::AudioDeviceModule> {
        rtc::Thread *thread = rtc::Thread::Current();
        auto module = rtc::make_ref_counted<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS>(false, false, false, 1);
        dispatch_async(dispatch_get_main_queue(), ^{
          CCGramCallEngine *strongSelf = weakSelf;
          if (strongSelf) {
            strongSelf->_audioModuleThread = thread;
            strongSelf->_audioModule = module;
          }
        });
        return module;
      },
  };
  descriptor.videoCapture = _capture;

  _instance = tgcalls::Meta::Create(std::string(version.UTF8String), std::move(descriptor));
  if (!_instance) return nil;
  [self activateAudio];
  return self;
}

- (void)dealloc {
  [self stop:nil];
}

- (void)addSignalingData:(NSData *)data {
  if (!_instance) return;
  std::vector<uint8_t> bytes(data.length);
  if (data.length) memcpy(bytes.data(), data.bytes, data.length);
  _instance->receiveSignalingData(bytes);
}

- (void)setMuted:(BOOL)muted {
  if (_instance) _instance->setMuteMicrophone(muted);
}

+ (VideoMetalView *)makeVideoView {
  VideoMetalView *view = [[VideoMetalView alloc] initWithFrame:CGRectZero];
  // Its bounds are given the frame's own proportions (see CCGramVideoFitView), so
  // filling them distorts nothing. The rotation override stays at its default of
  // none: the frame is drawn as it came, and the holder turns the whole view.
  view.videoContentMode = UIViewContentModeScaleToFill;
  return view;
}

- (UIView *)remoteVideoView {
  if (!_remoteFit) {
    _remoteView = [CCGramCallEngine makeVideoView];
    _remoteSink = [_remoteView getSink];
    if (_instance) _instance->setIncomingVideoOutput(_remoteSink);
    _remoteFit = [[CCGramVideoFitView alloc] initWithVideo:_remoteView];
  }
  return _remoteFit;
}

- (UIView *)localVideoView {
  if (!_localFit) {
    _localView = [CCGramCallEngine makeVideoView];
    _localSink = [_localView getSink];
    if (_capture) _capture->setOutput(_localSink);
    _localFit = [[CCGramVideoFitView alloc] initWithVideo:_localView];
  }
  return _localFit;
}

- (BOOL)usesFrontCamera {
  return _frontCamera;
}

- (void)setVideoEnabled:(BOOL)enabled {
  if (!_instance) return;
  if (enabled) {
    if (!_capture) {
      _capture = std::shared_ptr<tgcalls::VideoCaptureInterface>(
          tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), _frontCamera ? "" : "back"));
      if (_localSink) _capture->setOutput(_localSink);
      _instance->setVideoCapture(_capture);
    }
    _capture->setState(tgcalls::VideoState::Active);
  } else if (_capture) {
    _capture->setState(tgcalls::VideoState::Inactive);
    _instance->setVideoCapture(nullptr);
    _capture = nullptr;
  }
}

- (void)switchCamera {
  _frontCamera = !_frontCamera;
  if (_capture) _capture->switchToDevice(_frontCamera ? "" : "back", false);
}

- (void)setSpeaker:(BOOL)on {
  NSError *error = nil;
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:on ? AVAudioSessionPortOverrideSpeaker : AVAudioSessionPortOverrideNone error:&error];
  if (error) NSLog(@"CCGramCallEngine: speaker: %@", error);
}

- (void)stop:(void (^)(void))completion {
  if (_audioModuleThread) {
    auto module = _audioModule;
    _audioModule = nullptr;
    _audioModuleThread->PostTask([module]() {});
    _audioModuleThread = nullptr;
  }
  if (_capture) {
    _capture->setState(tgcalls::VideoState::Inactive);
    _capture = nullptr;
  }
  void (^done)(void) = [completion copy];
  if (_instance) {
    _instance->stop([done](tgcalls::FinalState) {
      if (done) dispatch_async(dispatch_get_main_queue(), done);
    });
    _instance.reset();
  } else if (done) {
    dispatch_async(dispatch_get_main_queue(), done);
  }
  [self deactivateAudio];
}

@end

// ---- Group voice and video chats ----

@implementation CCGramGroupVideoChannel
@end

@implementation CCGramGroupCallEngine {
  std::unique_ptr<tgcalls::GroupInstanceCustomImpl> _instance;
  BOOL _audioActive;
  std::shared_ptr<tgcalls::VideoCaptureInterface> _capture;
  BOOL _frontCamera;
  // Views by endpoint; @"" is this side's camera. The library keeps only weak
  // references to what it draws into, so the sinks are held here.
  NSMutableDictionary<NSString *, CCGramVideoFitView *> *_views;
  std::map<std::string, std::shared_ptr<rtc::VideoSinkInterface<webrtc::VideoFrame>>> _sinks;
}

- (instancetype)initWithLogPath:(NSString *)logPath
                   networkState:(void (^)(BOOL))networkState
                    audioLevels:(void (^)(NSDictionary<NSNumber *, NSNumber *> *))audioLevels {
  self = [super init];
  if (!self) return nil;
  _frontCamera = YES;
  _views = [NSMutableDictionary dictionary];
  [CCGramCallEngine configureAudioSession];

  void (^stateCopy)(BOOL) = [networkState copy];
  void (^levelsCopy)(NSDictionary<NSNumber *, NSNumber *> *) = [audioLevels copy];

  tgcalls::GroupInstanceDescriptor descriptor;
  descriptor.threads = tgcalls::StaticThreads::getThreads();
  descriptor.config.need_log = true;
  descriptor.config.logPath.data = logPath.UTF8String ?: "";
  descriptor.networkStateUpdated = [stateCopy](tgcalls::GroupNetworkState state) {
    BOOL connected = state.isConnected;
    dispatch_async(dispatch_get_main_queue(), ^{
      stateCopy(connected);
    });
  };
  // How loud each source is, about ten times a second; 0 is this side. Only
  // speech counts: a level without voice in it is reported as silence.
  descriptor.audioLevelsUpdated = [levelsCopy](tgcalls::GroupLevelsUpdate const &update) {
    NSMutableDictionary<NSNumber *, NSNumber *> *levels = [NSMutableDictionary dictionaryWithCapacity:update.updates.size()];
    for (const auto &item : update.updates) {
      float level = item.value.voice && !item.value.isMuted ? item.value.level : 0;
      levels[@(item.ssrc)] = @(level);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      levelsCopy(levels);
    });
  };
  // Sends video when the camera is on; without this the join payload has no
  // video sources and the camera cannot be turned on later.
  descriptor.videoContentType = tgcalls::VideoContentType::Generic;
  descriptor.initialEnableNoiseSuppression = true;

  _instance = std::make_unique<tgcalls::GroupInstanceCustomImpl>(std::move(descriptor));
  if (!_instance) return nil;
  [self activateAudio];
  return self;
}

- (void)dealloc {
  [self stop:nil];
}

- (void)activateAudio {
  if (_audioActive) return;
  _audioActive = YES;
  CCGramActivateAudioSession();
}

- (void)deactivateAudio {
  if (!_audioActive) return;
  _audioActive = NO;
  CCGramDeactivateAudioSession();
}

- (void)emitJoinPayload:(void (^)(uint32_t, NSString *))completion {
  if (!_instance) return;
  void (^done)(uint32_t, NSString *) = [completion copy];
  _instance->emitJoinPayload([done](tgcalls::GroupJoinPayload const &payload) {
    uint32_t ssrc = payload.audioSsrc;
    NSString *json = [NSString stringWithUTF8String:payload.json.c_str()] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{
      done(ssrc, json);
    });
  });
}

- (void)setJoinResponse:(NSString *)payload {
  if (!_instance) return;
  _instance->setConnectionMode(tgcalls::GroupConnectionMode::GroupConnectionModeRtc, true, false);
  _instance->setJoinResponsePayload(std::string(payload.UTF8String ?: ""));
}

- (void)resetConnection {
  if (_instance) _instance->setConnectionMode(tgcalls::GroupConnectionMode::GroupConnectionModeNone, false, false);
}

- (void)setMuted:(BOOL)muted {
  if (_instance) _instance->setIsMuted(muted);
}

- (BOOL)usesFrontCamera {
  return _frontCamera;
}

- (void)setVideoEnabled:(BOOL)enabled {
  if (!_instance) return;
  if (enabled) {
    if (!_capture) {
      _capture = std::shared_ptr<tgcalls::VideoCaptureInterface>(
          tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), _frontCamera ? "" : "back"));
      auto local = _sinks.find("");
      if (local != _sinks.end()) _capture->setOutput(local->second);
      _instance->setVideoCapture(_capture);
    }
    _capture->setState(tgcalls::VideoState::Active);
  } else if (_capture) {
    _capture->setState(tgcalls::VideoState::Inactive);
    _instance->setVideoCapture(nullptr);
    _capture = nullptr;
  }
}

- (void)switchCamera {
  _frontCamera = !_frontCamera;
  if (_capture) _capture->switchToDevice(_frontCamera ? "" : "back", false);
}

- (void)setRequestedVideoChannels:(NSArray<CCGramGroupVideoChannel *> *)channels {
  if (!_instance) return;
  std::vector<tgcalls::VideoChannelDescription> list;
  for (CCGramGroupVideoChannel *channel in channels) {
    tgcalls::VideoChannelDescription description;
    description.audioSsrc = channel.audioSsrc;
    description.endpointId = channel.endpointId.UTF8String ?: "";
    for (NSDictionary *group in channel.sourceGroups) {
      tgcalls::MediaSsrcGroup ssrcGroup;
      ssrcGroup.semantics = [group[@"semantics"] UTF8String] ?: "";
      for (NSNumber *ssrc in group[@"ssrcs"]) ssrcGroup.ssrcs.push_back(ssrc.unsignedIntValue);
      description.ssrcGroups.push_back(ssrcGroup);
    }
    auto quality = channel.quality >= 2 ? tgcalls::VideoChannelDescription::Quality::Full
                   : channel.quality == 1 ? tgcalls::VideoChannelDescription::Quality::Medium
                                          : tgcalls::VideoChannelDescription::Quality::Thumbnail;
    description.minQuality = tgcalls::VideoChannelDescription::Quality::Thumbnail;
    description.maxQuality = quality;
    list.push_back(description);
  }
  _instance->setRequestedVideoChannels(std::move(list));
}

- (UIView *)videoViewForEndpoint:(NSString *)endpointId {
  NSString *key = endpointId ?: @"";
  CCGramVideoFitView *fit = _views[key];
  if (fit) return fit;
  VideoMetalView *video = [CCGramCallEngine makeVideoView];
  auto sink = [video getSink];
  std::string id(key.UTF8String ?: "");
  _sinks[id] = sink;
  if (key.length == 0) {
    if (_capture) _capture->setOutput(sink);
  } else if (_instance) {
    _instance->addIncomingVideoOutput(id, sink);
  }
  fit = [[CCGramVideoFitView alloc] initWithVideo:video];
  _views[key] = fit;
  return fit;
}

- (void)setVolume:(double)volume forSource:(uint32_t)audioSource {
  if (_instance) _instance->setVolume(audioSource, volume);
}

- (void)setSpeaker:(BOOL)on {
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:on ? AVAudioSessionPortOverrideSpeaker : AVAudioSessionPortOverrideNone error:nil];
}

- (void)stop:(void (^)(void))completion {
  if (_capture) {
    _capture->setState(tgcalls::VideoState::Inactive);
    _capture = nullptr;
  }
  void (^done)(void) = [completion copy];
  if (_instance) {
    _instance->stop([done]() {
      if (done) dispatch_async(dispatch_get_main_queue(), done);
    });
    _instance.reset();
  } else if (done) {
    dispatch_async(dispatch_get_main_queue(), done);
  }
  [_views removeAllObjects];
  _sinks.clear();
  [self deactivateAudio];
}

@end
