package dev.ccgram.tdlib_native;

import androidx.annotation.NonNull;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The Android side of the tdlib_native channel. TDLib's functions are looked up
 * from Dart (libtdjson.so); what only iOS has here (calls, push, backup crypto,
 * speech, the video sticker decoder) answers "not implemented", which the app
 * takes as the feature being unavailable.
 */
public class TdlibNativePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  /** TDLib clients created in this process, so a Flutter hot restart can close them. */
  private static final List<Integer> liveClients = new ArrayList<>();

  private MethodChannel channel;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    channel = new MethodChannel(binding.getBinaryMessenger(), "tdlib_native");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    switch (call.method) {
      case "regions": {
        // The device's region, and the given region codes' names in Chinese and English.
        List<String> codes = call.arguments();
        Map<String, List<String>> names = new HashMap<>();
        if (codes != null) {
          for (String code : codes) {
            Locale region = new Locale("", code);
            List<String> pair = new ArrayList<>();
            pair.add(region.getDisplayCountry(Locale.SIMPLIFIED_CHINESE));
            pair.add(region.getDisplayCountry(Locale.ENGLISH));
            names.put(code, pair);
          }
        }
        Map<String, Object> answer = new HashMap<>();
        String country = Locale.getDefault().getCountry();
        answer.put("region", country.isEmpty() ? null : country);
        answer.put("names", names);
        result.success(answer);
        break;
      }
      case "rememberClient": {
        Integer id = call.arguments();
        synchronized (liveClients) {
          if (id != null) liveClients.add(id);
        }
        result.success(null);
        break;
      }
      case "liveClients": {
        synchronized (liveClients) {
          result.success(new ArrayList<>(liveClients));
        }
        break;
      }
      case "forgetClients": {
        synchronized (liveClients) {
          liveClients.clear();
        }
        result.success(null);
        break;
      }
      default:
        result.notImplemented();
    }
  }
}
