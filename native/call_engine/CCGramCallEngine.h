// Objective-C face of Telegram's call library (tgcalls), for one-to-one calls
// and for group voice and video chats.
//
// This file and CCGramCallEngine.mm are CCGram's own code. They talk to tgcalls,
// which is licensed under the LGPL v3, through its public C++ interface
// (tgcalls/Instance.h). Nothing here comes from Telegram-iOS, whose own wrapper
// around tgcalls is under the GPL.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CCGramCallEngineState) {
  CCGramCallEngineStateConnecting = 0,
  CCGramCallEngineStateConnected = 1,
  CCGramCallEngineStateReconnecting = 2,
  CCGramCallEngineStateFailed = 3,
};

/// One server Telegram offers for a call, as TDLib's `callServer` describes it.
@interface CCGramCallServer : NSObject

/// Identifies a Telegram reflector; 0 for ordinary STUN/TURN servers.
@property(nonatomic) uint8_t reflectorId;
@property(nonatomic, copy) NSString *host;
@property(nonatomic) uint16_t port;
@property(nonatomic, copy) NSString *username;
@property(nonatomic, copy) NSString *password;
@property(nonatomic) BOOL hasStun;
@property(nonatomic) BOOL hasTurn;
@property(nonatomic) BOOL hasTcp;

@end

@interface CCGramCallEngine : NSObject

/// Versions of the call protocol this build speaks.
+ (NSArray<NSString *> *)versions;

/// The newest protocol layer this build understands.
+ (int)maxLayer;

/// Starts a call. `key` is the 256-byte key both sides derived. Blocks are called on
/// the main queue.
///
/// With `camera`, the front camera is on from the very start (the app must hold the
/// camera permission). Turning it on a moment later instead can make this side's
/// request for a video channel cross the other side's first request for its own
/// channels; the library then drops the other side's request, and with it the
/// other side's sound, until that side changes its channels again.
- (instancetype)initWithVersion:(NSString *)version
                            key:(NSData *)key
                     isOutgoing:(BOOL)isOutgoing
                        servers:(NSArray<CCGramCallServer *> *)servers
                       allowP2P:(BOOL)allowP2P
               customParameters:(NSString *)customParameters
                         camera:(BOOL)camera
                        logPath:(NSString *)logPath
                  sendSignaling:(void (^)(NSData *data))sendSignaling
                   stateChanged:(void (^)(CCGramCallEngineState state))stateChanged
             remoteVideoChanged:(void (^)(BOOL active))remoteVideoChanged;

/// Turns this side's camera on or off. The app must hold the camera permission.
- (void)setVideoEnabled:(BOOL)enabled;

/// Switches between the front and the back camera.
- (void)switchCamera;

/// Whether the camera in use is the front one.
@property(nonatomic, readonly) BOOL usesFrontCamera;

/// Shows what the other side sends, upright and filling its bounds without
/// distortion (cropping what does not fit). Created on first use; main thread only.
- (UIView *)remoteVideoView;

/// The same for this side's camera. The front camera is shown mirrored, as people
/// expect to see themselves. Created on first use; main thread only.
- (UIView *)localVideoView;

/// A signalling packet from the other side.
- (void)addSignalingData:(NSData *)data;

- (void)setMuted:(BOOL)muted;

/// Loudspeaker instead of the earpiece.
- (void)setSpeaker:(BOOL)on;

/// Ends the call and releases the microphone. `completion` runs on the main queue.
- (void)stop:(void (^_Nullable)(void))completion;

@end

/// A participant's video to receive in a group call, from TDLib's
/// `groupCallParticipantVideoInfo`.
@interface CCGramGroupVideoChannel : NSObject

@property(nonatomic) uint32_t audioSsrc;
@property(nonatomic, copy) NSString *endpointId;

/// Each `{ "semantics": String, "ssrcs": [Number] }`.
@property(nonatomic, copy) NSArray<NSDictionary *> *sourceGroups;

/// 0 thumbnail, 1 medium, 2 full.
@property(nonatomic) int quality;

@end

/// A group voice or video chat (群语音 / 视频聊天). TDLib does the joining: this
/// side makes the payload to join with (`emitJoinPayload:`), TDLib's
/// `joinVideoChat` answers with Telegram's, which goes to `setJoinResponse:`.
/// Blocks are called on the main queue.
@interface CCGramGroupCallEngine : NSObject

- (instancetype)initWithLogPath:(NSString *)logPath
                   networkState:(void (^)(BOOL connected))networkState
                    audioLevels:(void (^)(NSDictionary<NSNumber *, NSNumber *> *levels))audioLevels;

/// What to join with: this side's audio source and the payload, as TDLib's
/// `groupCallJoinParameters` takes them.
- (void)emitJoinPayload:(void (^)(uint32_t audioSource, NSString *payload))completion;

/// Telegram's answer to joining; the call connects from here.
- (void)setJoinResponse:(NSString *)payload;

/// Leaves the connection, to join again (TDLib's `need_rejoin`): call
/// `emitJoinPayload:` afterwards.
- (void)resetConnection;

- (void)setMuted:(BOOL)muted;

/// The camera, for sending video. The app must hold the camera permission.
- (void)setVideoEnabled:(BOOL)enabled;
- (void)switchCamera;
@property(nonatomic, readonly) BOOL usesFrontCamera;

/// The videos to receive; those left out stop.
- (void)setRequestedVideoChannels:(NSArray<CCGramGroupVideoChannel *> *)channels;

/// Shows a participant's video (by its endpoint), or this side's camera when
/// `endpointId` is nil. Created on first use; main thread only.
- (UIView *)videoViewForEndpoint:(nullable NSString *)endpointId;

/// From 0 (silent) to 2 (twice as loud), for one participant's audio source.
- (void)setVolume:(double)volume forSource:(uint32_t)audioSource;

/// Loudspeaker instead of the earpiece.
- (void)setSpeaker:(BOOL)on;

/// Leaves and releases the microphone. `completion` runs on the main queue.
- (void)stop:(void (^_Nullable)(void))completion;

@end

NS_ASSUME_NONNULL_END
