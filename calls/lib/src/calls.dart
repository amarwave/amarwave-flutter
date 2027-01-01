import 'dart:async';
import 'dart:convert';

import 'package:amarwave/amarwave.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'call.dart';
import 'media.dart';
import 'phone.dart';
import 'types.dart';

/// Audio and video calls, for two people or a group.
///
/// The user must be signed in on the AmarWave connection, because the calls come
/// in on the user's own channel. Make it once, when the app starts.
///
/// ```dart
/// final aw = AmarWave(AmarWaveConfig(
///     appKey: 'YOUR_APP_KEY', userAuthEndpoint: 'https://example.com/user/auth'));
/// aw.signin();
/// final calls = AmarWaveCalls(aw, authEndpoint: 'https://example.com/call/auth');
///
/// calls.onIncoming = (call) => showCall(call);
/// final call = await calls.start(['karim'], video: true);
/// ```
class AmarWaveCalls {
  static const _timeout = Duration(seconds: 20);

  final AmarWave _aw;
  final http.Client _http;

  /// The full address on your server that allows a call, as
  /// `https://example.com/call/auth`. It gets `{to, video, call_id}` and answers
  /// with `authorizeCall()`.
  final String authEndpoint;

  /// Extra headers for [authEndpoint], as for the login of your user. You may
  /// change them.
  final Map<String, String> authHeaders;

  /// Android: the notification while there is a call. It keeps the sound on when
  /// the user opens another app. `null` turns it off: then Android may stop the
  /// call there.
  final CallNotification? notification;

  /// The words of a call that rings while the app is closed or the phone is
  /// locked. It needs Beams, see the guide. `null`: ring only while the app is
  /// open.
  final CallRinging? ringing;

  /// @internal
  final Phone phone;

  /// @internal
  final Media media;

  AmarWaveCall? _current;
  bool _starting = false;

  /// News of calls that [start] does not know yet, as an answer can be faster.
  List<CallNews> _early = [];

  /// An incoming call that the app has not heard of yet.
  AmarWaveCall? _untold;

  /// The phone rings for this call, not the app.
  bool _held = false;
  void Function(AmarWaveCall call)? _onIncoming;

  AmarWaveCalls(
    this._aw, {
    required this.authEndpoint,
    Map<String, String> authHeaders = const {},
    this.notification = const CallNotification(),
    this.ringing = const CallRinging(),
    @visibleForTesting Phone? phone,
    @visibleForTesting Media? media,
    @visibleForTesting http.Client? client,
  })  : authHeaders = {...authHeaders},
        phone = phone ?? Phone(),
        media = media ?? Media(),
        _http = client ?? http.Client() {
    if (!RegExp('^https?://').hasMatch(authEndpoint)) {
      throw const CallsException(
          'authEndpoint must be a full address, as https://example.com/call/auth');
    }
    _aw.user.bind('aw-call', (news) => _news(CallNews.of((news as Map).cast())));
    _aw.user.bind('signed_in', (_) => _current?.refresh());
    this.phone.setRinging(
          _aw.apiUrl,
          ringing,
          answered: _answered,
          // When it fails, AmarWave notices by itself that the user is gone.
          hangUp: () => _current?.hangUp().ignore(),
          mute: (muted) => _current?.muteByPhone(muted),
          token: _aw.setCallToken,
        );
    _answered(); // the answer may have started this app
  }

  /// The call that rings or runs in this app.
  AmarWaveCall? get current => _current;

  /// Somebody calls. Answer with [AmarWaveCall.accept] or [AmarWaveCall.reject].
  /// It also hears of a call that came before it was set.
  ///
  /// A call that the user answered on the lock screen has the state
  /// [CallState.connecting] already: show the call, not the question.
  set onIncoming(void Function(AmarWaveCall call)? listener) {
    _onIncoming = listener;
    scheduleMicrotask(_tell);
  }

  /// The names that a phone shows when it rings by itself, by user ID. They are
  /// kept on the phone. Call it again when they change.
  void setNames(Map<String, String> names) => phone.setNames(names);

  /// Ask for the microphone, with [video] also for the camera, and on Android for
  /// notifications and Bluetooth headsets. Do it before the first call: behind the
  /// lock screen nobody can be asked. Returns whether a call is possible.
  Future<bool> askPermissions({bool video = true}) => phone.askPermissions(video);

  /// Android 14 and newer: may a call fill the lock screen? Without it, it rings
  /// as a notification.
  Future<bool> canFillLockScreen() => phone.canFillLockScreen();

  /// Opens the page of the phone's settings where the user can allow it.
  void openLockScreenSettings() => phone.openLockScreenSettings();

  /// Call one user or a group. Asks for the microphone, and the camera in a video
  /// call, before anybody rings. When everybody is busy, the call is
  /// [CallState.ended] at once.
  Future<AmarWaveCall> start(List<String> to, {bool video = false}) async {
    final me = _aw.user.id;
    if (me == null) throw const CallsException('Sign in first: aw.signin()');
    if (_starting || _current != null) throw const CallsException('There is a call already');
    _starting = true;
    _early = [];
    try {
      final tracks = await media.tracks(video: video);
      try {
        final (call: news, :pass) = await order(to, video);
        final call = AmarWaveCall(this, news, me, CallState.connecting);
        if (news.ended != null || pass == null) {
          call.end(news.ended ?? 'ended');
        } else {
          _current = call;
          for (final early in _early) {
            if (early.id == call.id) call.apply(early);
          }
        }
        if (call.state == CallState.ended) {
          stopAll(tracks);
        } else {
          unawaited(call.join(pass!, tracks));
        }
        return call;
      } catch (_) {
        stopAll(tracks);
        rethrow;
      }
    } finally {
      _starting = false;
      _early = [];
    }
  }

  void _news(CallNews news) {
    final me = _aw.user.id;
    if (me == null) return;
    if (_current?.id == news.id) return _current!.apply(news);
    if (_starting) _early.add(news);
    // In another call AmarWave does not ring. An old call of this app may still be open here.
    if (news.ended != null || news.people[me] != PersonState.ringing || _current != null) return;
    final call = AmarWaveCall(this, news, me, CallState.incoming);
    _held = ringing != null;
    _current = _untold = call;
    if (!_held) return _tell();
    phone.whenShown(news, me, (waited) async {
      if (waited) await _answered(); // the answer may have opened the app
      if (_untold != call) return;
      phone.stopRinging(call.id); // it rings here now
      _held = false;
      _tell();
    });
  }

  void _tell() {
    final call = _untold, listener = _onIncoming;
    if (call == null || _held || listener == null) return;
    _untold = null;
    Zone.current.runUnaryGuarded(listener, call);
  }

  /// The user answered on the lock screen or in the notification.
  Future<void> _answered() async {
    final Answered? it;
    try {
      it = await phone.takeAnswered();
    } catch (e) {
      return debugPrint('[AmarWave] answer: $e');
    }
    if (it == null) return;
    final me = _aw.user.id;
    // Somebody else uses this phone now.
    if (me != null && me != it.user) return phone.callOver(it.call.id, 'ended');
    _held = false;
    if (_current == null && !_starting) {
      _current = _untold = AmarWaveCall(this, it.call, it.user, CallState.connecting);
    }
    final call = _current;
    if (call?.id != it.call.id) return phone.notAnswered(it.call.id);
    final done = call!.answer();
    _tell(); // after the state has changed: the user is not asked again
    await done;
  }

  /// @internal
  void over(AmarWaveCall call) {
    if (_current != call) return;
    _current = null;
    if (_untold == call) _untold = null;
    phone.callOver(call.id, call.endReason ?? '');
  }

  /// @internal
  String get api => _aw.apiUrl;

  /// @internal Asks the customer's server, then AmarWave rings.
  Future<Order> order(List<String> to, bool video, [String? callId]) async {
    final signed = await _send(
        authEndpoint, {'to': to, 'video': video, 'call_id': ?callId}, authHeaders);
    if (signed['auth'] == null || signed['call'] == null) {
      throw const CallsException('Your server did not answer with authorizeCall()');
    }
    return post('', {'auth': signed['auth'], 'call': signed['call']});
  }

  /// @internal
  Future<Order> post(String path, Map<String, dynamic> body) async {
    final data = (await _send('${_aw.apiUrl}/api/v1/calls$path', body))['data'] as Map;
    final pass = data['pass'] as Map?;
    return (
      call: CallNews.of((data['call'] as Map).cast()),
      pass: pass == null ? null : (url: pass['url'] as String, token: pass['token'] as String),
    );
  }

  Future<Map<String, dynamic>> _send(String url, Map<String, dynamic> body,
      [Map<String, String> headers = const {}]) async {
    final http.Response res;
    try {
      res = await _http
          .post(Uri.parse(url),
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
                ...headers,
              },
              body: jsonEncode(body))
          .timeout(_timeout);
    } on TimeoutException {
      throw const CallsException('The server does not answer');
    } catch (_) {
      throw const CallsException('The server cannot be reached');
    }
    Map<String, dynamic> answer;
    try {
      answer = (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast();
    } catch (_) {
      answer = {};
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return answer;
    throw CallsException(
        '${answer['message'] ?? answer['error'] ?? 'The server answered ${res.statusCode}'}',
        res.statusCode);
  }
}
