package io.amarwave.calls;

import android.content.Context;

import androidx.annotation.NonNull;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/** What Dart uses of Phone. */
public class AmarWaveCallsPlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener, Phone.Listener {
  private static final int ASK = 0x4157;

  private Context context;
  private MethodChannel channel;
  private ActivityPluginBinding activity;
  /** This one runs the call. Firebase starts a second Flutter for its messages, with a second plugin. */
  private boolean calling;
  private MethodChannel.Result asked;
  private boolean askedForVideo;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "amarwave_calls");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
    Phone.unlisten(this);
    if (calling) Phone.leave(context); // Dart is gone, and with it the call
    calling = false;
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    Object answer = null;
    switch (call.method) {
      case "listen":
        Phone.listen(this);
        break;
      case "start":
        try {
          Phone.start(context, call.argument("call"), texts(call.argument("texts")));
          calling = true;
        } catch (RuntimeException e) { // the app is in the background already
          result.error("not_started", e.getMessage(), null);
          return;
        }
        break;
      case "stop":
        calling = false;
        Phone.stop(context);
        break;
      case "setRinging":
        Phone.setRinging(context, call.argument("api"), texts(call.argument("texts")));
        break;
      case "setNames":
        Phone.setNames(context, texts(call.arguments()));
        break;
      case "takeAnswered":
        answer = Phone.takeAnswered(context);
        break;
      case "stopRinging":
        Phone.stopRinging(context, call.arguments());
        break;
      case "over":
        Phone.over();
        break;
      case "canFillLockScreen":
        answer = Phone.canFillLockScreen(context);
        break;
      case "openLockScreenSettings":
        Phone.openLockScreenSettings(context);
        break;
      case "hasHeadset":
        answer = Phone.hasHeadset(context);
        break;
      case "hasEarpiece":
        answer = Phone.hasEarpiece(context);
        break;
      case "askPermissions":
        ask(Boolean.TRUE.equals(call.arguments()), result);
        return;
      default:
        result.notImplemented();
        return;
    }
    result.success(answer);
  }

  /** Without null, which Java cannot keep as a text. */
  private static Map<String, String> texts(Map<String, Object> from) {
    Map<String, String> texts = new HashMap<>();
    if (from != null) {
      for (Map.Entry<String, Object> text : from.entrySet()) {
        if (text.getValue() != null) texts.put(text.getKey(), text.getValue().toString());
      }
    }
    return texts;
  }

  @Override
  public void tell(String event) {
    channel.invokeMethod(event, null);
  }

  // ─── Permissions ───────────────────────────────────────────────────────────

  private void ask(boolean video, MethodChannel.Result result) {
    String[] missing = Phone.missing(context, video);
    if (missing.length == 0 || activity == null || asked != null) {
      result.success(Phone.allowed(context, video));
      return;
    }
    asked = result;
    askedForVideo = video;
    activity.getActivity().requestPermissions(missing, ASK);
  }

  @Override
  public boolean onRequestPermissionsResult(int code, @NonNull String[] permissions, @NonNull int[] results) {
    if (code != ASK || asked == null) return false;
    answer();
    return true;
  }

  private void answer() {
    MethodChannel.Result result = asked;
    asked = null;
    if (result != null) result.success(Phone.allowed(context, askedForVideo));
  }

  @Override
  public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
    activity = binding;
    binding.addRequestPermissionsResultListener(this);
  }

  @Override
  public void onDetachedFromActivity() {
    if (activity != null) activity.removeRequestPermissionsResultListener(this);
    activity = null;
    answer(); // the user closed the app instead
  }

  @Override
  public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
    onAttachedToActivity(binding);
  }

  @Override
  public void onDetachedFromActivityForConfigChanges() {
    if (activity != null) activity.removeRequestPermissionsResultListener(this);
    activity = null;
  }
}
