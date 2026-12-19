import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tdlib_native/tdlib_native.dart';

import 'dart:async';

import 'ai/ai_service.dart';
import 'core/app_config.dart';
import 'addons.dart';
import 'core/app_links.dart';
import 'core/auto_download.dart';
import 'core/calls.dart';
import 'core/chat_wallpaper_image.dart';
import 'core/device_location.dart';
import 'core/extras.dart';
import 'core/group_calls.dart';
import 'core/native_call_engine.dart';
import 'core/notifications.dart';
import 'core/payments.dart';
import 'core/photo_camera.dart';
import 'core/push.dart';
import 'core/session.dart';
import 'core/settings.dart';
import 'core/system_appearance.dart';
import 'core/system_calls.dart';
import 'core/warp.dart';
import 'dev/demo.dart';
import 'l10n/l10n.dart';
import 'td/td_json.dart';
import 'ui/widgets/cutout_mark.dart';
import 'ui/auth/auth_pages.dart';
import 'ui/call/call_page.dart';
import 'ui/call/group_call_page.dart';
import 'ui/chat/forum_topics_page.dart';
import 'ui/home/home_page.dart';
import 'ui/widgets/design.dart';
import 'ui/widgets/motion.dart';
import 'ui/widgets/td_widgets.dart';

/// App-wide services. Created once in [bootstrap] before the first frame.
class App {
  static late AppConfig config;
  static late AppSettings settings;
  static late AccountManager accounts;
  static late AiService ai;

  static final navigatorKey = GlobalKey<NavigatorState>();
  static final pushes = PushObserver();

  static Future<void> bootstrap() async {
    config = AppConfig();
    await config.load();
    settings = await AppSettings.load();
    unawaited(SystemAppearance.follow(settings.themeMode));
    await ChatWallpaperImage.init();
    unawaited(AutoDownload.instance.start());
    settings.addListener(() => SystemAppearance.follow(settings.themeMode));
    L10n.current = L10n.resolve(settings.language);
    Extras.instance = Extras(settings.prefs);
    Addons.instance.start(settings.prefs);
    ai = AiService(config, settings);
    // Before the accounts: with the built-in WARP proxy on, its local port has to
    // be open by the time TDLib makes its first connection.
    if (kDemoMode) Warp.instance.engine = DemoWarpEngine();
    await Warp.instance.init(settings.prefs);
    accounts = await AccountManager.create(config, settings);
    Warp.instance.watch(accounts);
    await NotificationService.instance.init(settings);
    void openChat(String slot, int chatId) {
      final session = accounts.sessions[slot];
      if (session == null || !session.auth.isReady) return;
      popToRoot();
      accounts.switchTo(slot);
      // Wait a frame so the home page of that account is on screen first.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => chatScreen(session, chatId)));
      });
    }

    // The call screen sits above whatever page is open, for calls placed and received.
    CallService.instance.onShow = (call) {
      navigatorKey.currentState?.push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => CallPage(call: call)));
    };
    // The demo's calls for the demo, and for the App Review account while it is
    // signed in; the call library otherwise.
    Future<void> useCallEngines(bool demo) async {
      await CallService.instance.setEngine(demo ? DemoCallEngine() : NativeCallEngine());
      // Group voice chats: the same, with the call library's group side.
      GroupCallService.instance.engine = demo ? DemoGroupCallEngine() : NativeGroupCallEngine();
    }

    await useCallEngines(kDemoMode || accounts.hasReview);
    // The demo runs where there is no camera: a stand-in takes its photos.
    if (kDemoMode) PhotoCamera.create = DemoPhotoCamera.new;
    CallService.instance.tones = callTone;
    accounts.onReviewChanged = (review) {
      if (kDemoMode) return;
      unawaited(useCallEngines(review));
      if (!review) {
        // What the demo put in place of the real thing goes with it.
        DeviceLocation.override = null;
        CardTokenizer.override = null;
      }
    };
    GroupCallService.instance.onShow = (call) {
      navigatorKey.currentState?.push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => GroupCallPage(call: call)));
    };
    if ((!kDemoMode || kDemoSystemCalls) && settings.systemCallScreen && defaultTargetPlatform == TargetPlatform.iOS) {
      // From the start, not only once push is set up: a call push may be what
      // launched the app, with the call already on the system's screen.
      setSystemCallHandler(CallService.instance.onSystemEvent);
      CallService.instance.systemScreen = NativeSystemCallScreen();
    }

    NotificationService.instance.onOpenChat = openChat;
    PushService.instance.onOpenChat = openChat;
    PushService.instance.start(accounts, settings);
    unawaited(AppLinks.listen(_onLink));
  }

  /// A ccg:// link opens the page it names, if this build has one for it (see
  /// addons.dart); other links do nothing. A link that launched the app waits for
  /// the chats to be on screen; with no account signed in it is dropped.
  static void _onLink(Uri link) {
    final target = AppLinks.target(link);
    if (!Addons.instance.handlesLink(target)) return;
    var tries = 0;
    void attempt() {
      final session = accounts.active;
      final navigator = navigatorKey.currentState;
      if (session.auth.isReady && navigator?.overlay != null) {
        Addons.instance.openLink(target, navigator!, session);
        return;
      }
      // Still starting up: TDLib takes a moment to say the account is signed in.
      if (++tries < 40) Timer(const Duration(milliseconds: 250), attempt);
    }

    attempt();
  }

  /// Pops every pushed page, e.g. before switching account.
  static void popToRoot() => navigatorKey.currentState?.popUntil((r) => r.isFirst);
}

/// Remembers the route pushed last, so a page that something opened over can
/// follow that route's transition.
class PushObserver extends NavigatorObserver {
  Route<dynamic>? last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => last = route;
}

/// WeChat's neutrals: white pages (near-black in dark mode), light grey behind
/// grouped cards and chats, and grey text. The theme colour only accents them.
ColorScheme _neutralScheme(ColorScheme scheme, Color seed, {required bool pureBlack}) {
  final dark = scheme.brightness == Brightness.dark;
  // The theme colour as it is, as WeChat uses its green, with white on it
  // unless it is too light for that.
  final onSeed = seed.computeLuminance() > 0.6 ? const Color(0xFF111111) : Colors.white;
  if (!dark) {
    return scheme.copyWith(
      primary: seed,
      onPrimary: onSeed,
      error: const Color(0xFFFA5151),
      surface: Colors.white,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF7F7F7),
      surfaceContainer: const Color(0xFFEDEDED),
      surfaceContainerHigh: const Color(0xFFE5E5E5),
      surfaceContainerHighest: const Color(0xFFDEDEDE),
      onSurface: const Color(0xFF191919),
      onSurfaceVariant: const Color(0xFF7F7F7F),
      outline: const Color(0xFFB2B2B2),
      outlineVariant: const Color(0xFFE5E5E5),
    );
  }
  return scheme.copyWith(
    primary: seed,
    onPrimary: onSeed,
    error: const Color(0xFFFA5151),
    surface: pureBlack ? Colors.black : const Color(0xFF111111),
    surfaceContainerLowest: pureBlack ? Colors.black : const Color(0xFF0B0B0B),
    surfaceContainerLow: const Color(0xFF191919),
    surfaceContainer: const Color(0xFF1F1F1F),
    surfaceContainerHigh: const Color(0xFF2C2C2C),
    surfaceContainerHighest: const Color(0xFF363636),
    onSurface: const Color(0xFFE5E5E5),
    onSurfaceVariant: const Color(0xFF8C8C8C),
    outline: const Color(0xFF5C5C5C),
    outlineVariant: const Color(0xFF2C2C2C),
  );
}

ThemeData buildTheme(AppSettings s, Brightness brightness) {
  final scheme = _neutralScheme(
    ColorScheme.fromSeed(seedColor: s.seedColor, brightness: brightness),
    s.seedColor,
    pureBlack: brightness == Brightness.dark && s.pureBlack,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
  final medium = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.medium));
  final large = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.large));
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: NoSplash.splashFactory,
    highlightColor: scheme.onSurface.withValues(alpha: 0.06),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0.5,
      shadowColor: scheme.shadow.withValues(alpha: 0.3),
      centerTitle: true,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
    ),
    // Slightly looser line height reads better for mixed Chinese / Latin text.
    textTheme: base.textTheme.apply(heightFactor: 1.08),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 0.5, space: 0.5),
    listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: Space.page)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
      // Not an outline: an outline makes room for the label on its top edge, so a
      // floating label would sit half outside the filled box. This keeps it inside.
      border: UnderlineInputBorder(borderRadius: BorderRadius.circular(Radii.medium), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: medium),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: medium),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.large))),
    ),
    dialogTheme: base.dialogTheme.copyWith(shape: large, backgroundColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerLow : scheme.surface),
    popupMenuTheme: base.popupMenuTheme.copyWith(shape: medium),
    cardTheme: base.cardTheme.copyWith(shape: large),
    chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder()),
    extensions: [
      BubbleColors.from(s.seedColor, scheme, outgoingSeed: s.outgoingBubble, incomingSeed: s.incomingBubble),
      AvatarStyle(corner: s.roundAvatars ? AvatarStyle.round : s.avatarCorner),
    ],
  );
}

/// The colours of chats, after WeChat's: sent bubbles a light, fresh green with
/// dark text (a light tint of any other theme colour), received ones white,
/// on light grey; links in a muted blue that reads on both bubbles.
class BubbleColors extends ThemeExtension<BubbleColors> {
  const BubbleColors({
    required this.outgoing,
    required this.onOutgoing,
    required this.incoming,
    required this.onIncoming,
    required this.link,
    required this.background,
  });

  static const wechatGreen = Color(0xFF07C160);

  /// [outgoingSeed] and [incomingSeed] are the bubble colours chosen in 个性化 (CCGram 特性);
  /// without them sent bubbles follow the theme colour and received ones are white.
  factory BubbleColors.from(Color seed, ColorScheme scheme, {Color? outgoingSeed, Color? incomingSeed}) {
    final dark = scheme.brightness == Brightness.dark;
    final fill = outgoingFill(outgoingSeed ?? seed, dark: dark);
    return BubbleColors(
      outgoing: fill,
      onOutgoing: fill.computeLuminance() > 0.3 ? const Color(0xFF111111) : Colors.white,
      incoming: incomingSeed != null ? incomingFill(incomingSeed, dark: dark) : (dark ? scheme.surfaceContainerHigh : Colors.white),
      onIncoming: dark ? const Color(0xFFD9D9D9) : const Color(0xFF111111),
      link: dark ? const Color(0xFF7D90A9) : const Color(0xFF576B95),
      background: dark ? scheme.surface : scheme.surfaceContainer,
    );
  }

  /// A sent bubble made from [seed]: WeChat's own green as WeChat draws it, any
  /// other colour as a light tint (a deeper one at night) dark text reads on.
  static Color outgoingFill(Color seed, {required bool dark}) {
    if (seed.toARGB32() == wechatGreen.toARGB32()) return dark ? const Color(0xFF3EB575) : const Color(0xFF95EC69);
    final hsl = HSLColor.fromColor(seed);
    return hsl.withSaturation(math.min(hsl.saturation, 0.75)).withLightness(dark ? 0.5 : 0.8).toColor();
  }

  /// A received bubble tinted with [seed]: barely, so the text keeps its colour.
  static Color incomingFill(Color seed, {required bool dark}) {
    final hsl = HSLColor.fromColor(seed);
    return hsl.withSaturation(math.min(hsl.saturation, 0.55)).withLightness(dark ? 0.22 : 0.93).toColor();
  }

  final Color outgoing;
  final Color onOutgoing;
  final Color incoming;
  final Color onIncoming;

  /// Links and names inside bubbles.
  final Color link;

  /// [link] inside a sent bubble: kept where it reads (WeChat's light green), else a
  /// dark or light blue that does, such as on the deeper green at night.
  Color get outgoingLink {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    if (contrast(link, outgoing) >= 3) return link;
    final blue = onOutgoing.computeLuminance() < 0.5 ? const Color(0xFF173F73) : const Color(0xFFD6E6FF);
    // A mid-tone bubble may leave even that too close: then the text's own colour.
    return contrast(blue, outgoing) >= 3 ? blue : onOutgoing;
  }

  /// Behind the messages, with the plain wallpaper.
  final Color background;

  static BubbleColors of(BuildContext context) => Theme.of(context).extension<BubbleColors>()!;

  /// The theme inside a sent bubble: what is drawn in the accent colour (links,
  /// buttons, bars) is drawn in the bubble's text colour instead.
  ThemeData outgoingTheme(ThemeData theme) => theme.copyWith(
    colorScheme: theme.colorScheme.copyWith(
      primary: onOutgoing,
      onPrimary: outgoing,
      onSurface: onOutgoing,
      onSurfaceVariant: onOutgoing.withValues(alpha: 0.75),
      outline: onOutgoing.withValues(alpha: 0.5),
    ),
  );

  @override
  BubbleColors copyWith({Color? outgoing, Color? onOutgoing, Color? incoming, Color? onIncoming, Color? link, Color? background}) => BubbleColors(
    outgoing: outgoing ?? this.outgoing,
    onOutgoing: onOutgoing ?? this.onOutgoing,
    incoming: incoming ?? this.incoming,
    onIncoming: onIncoming ?? this.onIncoming,
    link: link ?? this.link,
    background: background ?? this.background,
  );

  @override
  BubbleColors lerp(BubbleColors? other, double t) => other == null
      ? this
      : BubbleColors(
          outgoing: Color.lerp(outgoing, other.outgoing, t)!,
          onOutgoing: Color.lerp(onOutgoing, other.onOutgoing, t)!,
          incoming: Color.lerp(incoming, other.incoming, t)!,
          onIncoming: Color.lerp(onIncoming, other.onIncoming, t)!,
          link: Color.lerp(link, other.link, t)!,
          background: Color.lerp(background, other.background, t)!,
        );
}

class CCGramApp extends StatelessWidget {
  const CCGramApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final s = App.settings;
        return MaterialApp(
          title: 'CCGram',
          navigatorKey: App.navigatorKey,
          navigatorObservers: [App.pushes],
          debugShowCheckedModeBanner: false,
          locale: L10n.current.locale,
          supportedLocales: [for (final l in AppLanguage.values) l.locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          themeMode: s.themeMode,
          theme: buildTheme(s, Brightness.light),
          darkTheme: buildTheme(s, Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(s.fontScale)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ListenableBuilder(
                  listenable: Listenable.merge([CallService.instance, GroupCallService.instance]),
                  builder: (context, _) {
                    final call = CallService.instance.current;
                    final group = GroupCallService.instance.current;
                    if (call == null && group != null && !GroupCallService.instance.screenOpen) {
                      // A voice chat goes on behind whatever page is open.
                      return Column(
                        children: [
                          GroupCallBar(call: group),
                          Expanded(
                            child: MediaQuery.removePadding(context: context, removeTop: true, child: child!),
                          ),
                        ],
                      );
                    }
                    if (call == null || CallService.instance.screenOpen) return child!;
                    // A call is running behind whatever page is open.
                    return Column(
                      children: [
                        CallBar(call: call),
                        Expanded(
                          child: MediaQuery.removePadding(context: context, removeTop: true, child: child!),
                        ),
                      ],
                    );
                  },
                ),
                // Hidden by the camera cutout; seen in screenshots.
                const CutoutMark(),
              ],
            ),
          ),
          home: const RootGate(),
        );
      },
    );
  }
}

/// Shows setup, login or the main UI depending on the active account's state.
class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.accounts, App.config]),
      builder: (context, _) {
        final session = App.accounts.active;
        // Switching account, or going from the splash to login to the chats, cross-fades.
        return _crossFade(
          ListenableBuilder(
            key: ValueKey(session),
            listenable: session.auth,
            builder: (context, _) {
              final page = _forState(session);
              return _crossFade(KeyedSubtree(key: ValueKey(page.runtimeType), child: page));
            },
          ),
        );
      },
    );
  }

  Widget _crossFade(Widget child) => Builder(
    builder: (context) => AnimatedSwitcher(duration: reduceMotion(context) ? Duration.zero : Motion.long, switchInCurve: Curves.easeOut, child: child),
  );

  Widget _forState(Session session) {
    if (!App.config.hasTelegramApi && !kDemoMode) return const ApiSetupPage();
    final state = session.auth.state;
    switch (state.type) {
      case 'authorizationStateReady':
        return HomePage(key: ValueKey(session), session: session);
      case 'ccgramParametersError':
        return ApiSetupPage(error: state['message'] as String?);
      case 'authorizationStateWaitPhoneNumber':
      case 'authorizationStateWaitOtherDeviceConfirmation':
      case 'authorizationStateWaitCode':
      case 'authorizationStateWaitPassword':
      case 'authorizationStateWaitRegistration':
      case 'authorizationStateWaitEmailAddress':
      case 'authorizationStateWaitEmailCode':
      case 'authorizationStateWaitPremiumPurchase':
        return AuthFlowPage(session: session);
      default:
        return const SplashPage();
    }
  }
}

class SplashPage extends StatelessWidget {
  const SplashPage({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
            if (message != null) ...[const SizedBox(height: 16), Text(message!)],
          ],
        ),
      ),
    );
  }
}
