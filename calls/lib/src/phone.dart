import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'types.dart';

/// A call that the phone rings for, or that the user answered there.
typedef Answered = ({String user, CallNews call});

/// What calls use of the phone: our Java and iPhone code, and whether the user
/// sees the app. The tests use another one.
class Phone {
  static const _channel = MethodChannel('amarwave_calls');

  bool get android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get iphone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<T?> _ask<T>(String what, [Object? arguments]) async {
    if (!android && !iphone) return null;
    try {
      return await _channel.invokeMethod<T>(what, arguments);
    } on MissingPluginException {
      debugPrint('[AmarWave] $what: build the app again');
      return null;
    }
  }

  /// For what nobody waits for.
  void _tell(String what, [Object? arguments]) =>
      _ask<void>(what, arguments).catchError((Object e) => debugPrint('[AmarWave] $what: $e'));

  // ─── Ringing ───────────────────────────────────────────────────────────────

  /// Ring while the app is closed, or not when [texts] is null.
  void setRinging(
    String api,
    CallRinging? texts, {
    required void Function() answered,
    required void Function() hangUp,
    required void Function(bool muted) mute,
    required void Function(String token) token,
  }) {
    if (!android && !iphone) return;
    WidgetsFlutterBinding.ensureInitialized();
    _channel.setMethodCallHandler((event) async {
      switch (event.method) {
        case 'answered':
          answered();
        case 'hangUp':
          hangUp();
        case 'mute':
          mute(event.arguments == true);
        case 'token':
          if (texts != null) token(event.arguments as String);
      }
    });
    _tell('listen');
    _tell('setRinging', {'api': texts == null ? null : api, 'texts': texts?.toMap()});
    if (!iphone || texts == null) return;
    _ask<String>('token').then((saved) {
      if (saved != null) token(saved);
    }).ignore();
  }

  void setNames(Map<String, String> names) => _tell('setNames', names);

  Future<Answered?> takeAnswered() async {
    final text = await _ask<String>('takeAnswered');
    if (text == null) return null;
    final o = jsonDecode(text) as Map<String, dynamic>;
    final user = o['user'] as String;
    return (user: user, call: CallNews.of({...o, 'people': {'${o['by']}': 'in', user: 'ringing'}}));
  }

  void stopRinging(String id) {
    if (android) _tell('stopRinging', id);
  }

  /// Runs [ring] when the app itself must ring. On Android that is when the user
  /// sees the app: the push message rings before that, also when the app is still
  /// connected in the background. An iPhone rings for the app at any time; only
  /// when it cannot, the app does. [ring] hears whether it took some time.
  void whenShown(CallNews call, String user, void Function(bool waited) ring) {
    if (iphone) {
      _ask<bool>('ring', {
        'id': call.id, 'video': call.video, 'by': call.by, 'user': user, 'key': call.key, 'version': call.version,
      }).catchError((Object _) => false).then((rings) {
        if (rings != true) ring(false);
      });
      return;
    }
    if (!android || _state == AppLifecycleState.resumed) return ring(false);
    late final AppLifecycleListener listener;
    listener = AppLifecycleListener(onResume: () {
      listener.dispose();
      ring(true);
    });
  }

  void callOver(String id, String reason) => _tell('over', {'id': id, 'reason': reason});

  /// The app is in another call. The iPhone must not go on showing this one.
  void notAnswered(String id) {
    if (iphone) callOver(id, 'could not connect');
  }

  /// The iPhone shows that the microphone is off, also on the lock screen.
  void showMuted(bool muted) {
    if (iphone) _tell('setMuted', muted);
  }

  AppLifecycleState? get _state => WidgetsBinding.instance.lifecycleState;

  /// iOS gives no camera to an app that the user does not see. Android shows the
  /// app over the lock screen.
  bool get isHidden =>
      iphone && _state != AppLifecycleState.resumed && _state != AppLifecycleState.inactive;

  Future<bool> canFillLockScreen() async =>
      !android || (await _ask<bool>('canFillLockScreen') ?? true);

  void openLockScreenSettings() {
    if (android) _tell('openLockScreenSettings');
  }

  Future<bool> askPermissions(bool video) async =>
      await _ask<bool>('askPermissions', video) ?? true;

  // ─── While there is a call ─────────────────────────────────────────────────

  /// Keeps the app running in the background. Returns what stops that.
  void Function() start(String api, CallNews call, String user, CallNotification? notification,
      void Function(bool background) seen) {
    final listener = AppLifecycleListener(onStateChange: (state) {
      if (state == AppLifecycleState.resumed) seen(false);
      if (state == AppLifecycleState.paused) seen(true);
    });
    final service = android && notification != null;
    if (service) {
      _ask<void>('start', {
        'call': jsonEncode({'api': api, 'id': call.id, 'user': user, 'key': call.key}),
        'texts': notification.toMap(),
      }).catchError((Object e) {
        debugPrint('[AmarWave] The call will be silent in the background: $e');
      });
    }
    return () {
      listener.dispose();
      if (service) _tell('stop');
    };
  }

  /// Is a headset there? Its user does not want the loudspeaker without asking.
  Future<bool> hasHeadset() async => await _ask<bool>('hasHeadset') ?? false;

  /// A tablet has no small speaker at the ear.
  Future<bool> hasEarpiece() async => !android || (await _ask<bool>('hasEarpiece') ?? true);
}
