import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Keeps a small text on the device, for example with `shared_preferences`.
abstract class BeamsStorage {
  Future<String?> read(String key);

  /// Saves [value], or removes it when it is null.
  Future<void> write(String key, String? value);
}

/// What is saved about this device.
class BeamsState {
  final String deviceId;
  final String? userId;
  final List<String> interests;

  const BeamsState(this.deviceId, this.userId, this.interests);
}

/// An error from Beams. [status] is the HTTP status, or 0 when there was no
/// answer.
class BeamsException implements Exception {
  final String message;
  final int status;

  const BeamsException(this.message, [this.status = 0]);

  @override
  String toString() => 'BeamsException: $message';
}

class _Saved extends BeamsState {
  final String token;
  final String fcmToken;

  /// The address of an iPhone for calls.
  final String? voipToken;
  final String platform;
  final int savedAt;

  const _Saved(super.deviceId, super.userId, super.interests, this.token,
      this.fcmToken, this.voipToken, this.platform, this.savedAt);
}

/// Push notifications for this app. They arrive also when the app is closed.
/// Firebase gives the token and shows the notification; AmarWave knows who
/// gets it.
///
/// ```dart
/// final beams = aw.beams(storage: MyStorage());
/// await beams.start(token, 'android');
/// await beams.addInterest('news');
/// ```
class Beams {
  /// Known devices tell the server once a day that they still exist.
  static const _refresh = Duration(days: 1);

  /// So long Apple may take to give the address for calls.
  static const _callTokenWait = Duration(seconds: 20);

  final String _apiOrigin;
  final String _appKey;
  final BeamsStorage _storage;
  final String? _authEndpoint;
  final Map<String, String> _authHeaders;
  Future<void> _queue = Future.value();
  String? _voip;
  final _voipCame = Completer<void>();

  /// Use `aw.beams()`.
  Beams(this._apiOrigin, this._appKey, this._storage, this._authEndpoint,
      this._authHeaders);

  String get _storageKey => 'amarwave-beams:$_appKey';

  /// The saved state of this device, or null before [start].
  Future<BeamsState?> get state => _load();

  /// Save this device. Call it each time the app starts, and when Firebase
  /// gives a new token. [platform] is `'android'` or `'ios'`.
  ///
  /// An iPhone that only rings for calls needs no Firebase: pass `null`, after
  /// `AmarWaveCalls()` of the package `amarwave_calls`. With both, this device
  /// gets notifications and calls.
  Future<BeamsState> start(String? fcmToken, String platform) => _run(() async {
        if (fcmToken == null || fcmToken.isEmpty) {
          if (platform != 'ios') {
            throw const BeamsException('Pass the token of Firebase.');
          }
          await _voipCame.future.timeout(_callTokenWait,
              onTimeout: () => throw const BeamsException(
                  'This iPhone got no address for calls. Create AmarWaveCalls first, and see the guide.'));
        }
        final saved = await _load();
        final now = DateTime.now().millisecondsSinceEpoch;
        if (saved != null &&
            saved.fcmToken == (fcmToken ?? '') &&
            !_newVoip(saved) &&
            now - saved.savedAt < _refresh.inMilliseconds) {
          return saved;
        }
        return _save(saved, fcmToken ?? '', platform);
      });

  /// Follow an interest (a topic such as "news").
  Future<void> addInterest(String name) => _run(() async {
        if (!(await _need()).interests.contains(name)) {
          await _change('interests', (_) async => {
                'add': [name]
              });
        }
      });

  /// Stop following an interest.
  Future<void> removeInterest(String name) => _run(() async {
        if ((await _need()).interests.contains(name)) {
          await _change('interests', (_) async => {
                'remove': [name]
              });
        }
      });

  /// Link this device to a user. Your server confirms it: `authEndpoint` gets
  /// `{user_id, device_id}` and returns `{auth}`.
  Future<void> setUser(String userId) => _run(() async {
        if ((await _need()).userId != userId) {
          await _change('user', (deviceId) async =>
              {'user_id': userId, 'auth': await _sign(userId, deviceId)});
        }
      });

  /// Unlink the user, for example when they log out.
  Future<void> clearUser() => _run(() async {
        if ((await _need()).userId != null) {
          await _change('user', (_) async => {'user_id': ''});
        }
      });

  /// Tell AmarWave that somebody opened a notification, for the report in the
  /// dashboard. Pass the `data` of the Firebase message. It never fails, and
  /// does nothing with a message that is not from AmarWave.
  Future<void> opened(Map<String, dynamic> data) => _report(data, 'opened');

  /// Tell AmarWave that a notification arrived. Only for Android, where the app
  /// can see this; AmarWave does not count it for iPhones.
  Future<void> delivered(Map<String, dynamic> data) => _report(data, 'delivered');

  /// Stop notifications and forget this device.
  Future<void> stop() => _run(() async {
        final saved = await _load();
        if (saved == null) return;
        try {
          await _post('/devices/${saved.deviceId}/delete', {'token': saved.token});
        } on BeamsException catch (e) {
          if (e.status != 404) rethrow;
        }
        await _storage.write(_storageKey, null);
      });

  /// @internal The address of this iPhone for calls came, or is a new one.
  void setCallToken(String token) {
    _voip = token;
    if (!_voipCame.isCompleted) _voipCame.complete();
    _run(() async {
      final saved = await _load(); // start() may have been before
      if (saved != null && saved.platform == 'ios' && _newVoip(saved)) {
        await _save(saved, saved.fcmToken, 'ios');
      }
    }).catchError((Object e) {
      // ignore: avoid_print
      print('[AmarWave] This iPhone does not ring while the app is closed: $e');
    });
  }

  // ── Internal ───────────────────────────────────────────────────────────────

  bool _newVoip(_Saved saved) => _voip != null && _voip != saved.voipToken;

  Future<void> _report(Map<String, dynamic> data, String event) async {
    final report = data['amarwave_report'];
    if (report is! String || report.isEmpty) return;
    try {
      await _post('/reports', {'report': report, 'event': event});
    } on BeamsException {
      // Offline: a report is not worth an error.
    }
  }

  Future<_Saved> _save(_Saved? saved, String fcmToken, String platform) async {
    final voipToken = platform == 'ios' ? _voip ?? saved?.voipToken : null;
    final device = await _post('/devices', {
      if (fcmToken.isNotEmpty) 'fcm_token': fcmToken,
      if (voipToken != null) 'voip_token': voipToken,
      'platform': platform,
      if (saved != null) ...{'device_id': saved.deviceId, 'token': saved.token},
    });
    return _store(device, saved?.token ?? '', fcmToken, voipToken, platform);
  }

  /// Change the device. A device that the server deleted is saved again first.
  Future<void> _change(String what,
      Future<Map<String, dynamic>> Function(String deviceId) body) async {
    Future<_Saved> post(_Saved s, String path, Map<String, dynamic> change) async =>
        _store(await _post('/devices/${s.deviceId}/$path', {'token': s.token, ...change}),
            s.token, s.fcmToken, s.voipToken, s.platform);

    final saved = await _need();
    try {
      await post(saved, what, await body(saved.deviceId));
    } on BeamsException catch (e) {
      if (e.status != 404) rethrow;
      var again = await _save(saved, saved.fcmToken, saved.platform);
      if (saved.interests.isNotEmpty) {
        again = await post(again, 'interests', {'add': saved.interests});
      }
      await post(again, what, await body(again.deviceId));
    }
  }

  Future<String> _sign(String userId, String deviceId) async {
    final url = _authEndpoint;
    if (url == null) {
      throw const BeamsException('Set authEndpoint in aw.beams() to link a user.');
    }
    final (status, json) = await _request(
        url, {'user_id': userId, 'device_id': deviceId}, _authHeaders);
    final auth = json['auth'];
    // Without the status: 404 means that AmarWave does not know the device.
    if (status < 200 || status >= 300 || auth is! String || auth.isEmpty) {
      throw BeamsException('Your server did not confirm the user at $url (status $status).');
    }
    return auth;
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final (status, json) = await _request(
        '$_apiOrigin/api/v1/beams/browser$path', {'app_key': _appKey, ...body}, const {});
    if (status < 200 || status >= 300) {
      throw BeamsException(json['message']?.toString() ?? 'Request failed ($status)', status);
    }
    final data = json['data'];
    return data is Map<String, dynamic> ? data : {};
  }

  Future<(int, Map<String, dynamic>)> _request(
      String url, Map<String, dynamic> body, Map<String, String> headers) async {
    final http.Response res;
    try {
      res = await http
          .post(Uri.parse(url),
              headers: {'Content-Type': 'application/json', ...headers},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw BeamsException('Could not reach $url: $e');
    }
    try {
      final json = jsonDecode(utf8.decode(res.bodyBytes));
      return (res.statusCode, json is Map<String, dynamic> ? json : <String, dynamic>{});
    } on FormatException {
      return (res.statusCode, <String, dynamic>{});
    }
  }

  /// One change at a time.
  Future<T> _run<T>(Future<T> Function() task) {
    final result = _queue.then((_) => task());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<_Saved> _need() async =>
      await _load() ?? (throw const BeamsException('Call start() first.'));

  Future<_Saved?> _load() async {
    final text = await _storage.read(_storageKey);
    if (text == null) return null;
    try {
      final o = jsonDecode(text) as Map<String, dynamic>;
      return _Saved(
          o['deviceId'] as String,
          o['userId'] as String?,
          (o['interests'] as List).cast<String>(),
          o['token'] as String,
          o['fcmToken'] as String,
          o['voipToken'] as String?,
          o['platform'] as String,
          o['savedAt'] as int);
    } catch (_) {
      return null; // damaged: start() saves the device again
    }
  }

  Future<_Saved> _store(Map<String, dynamic> device, String token,
      String fcmToken, String? voipToken, String platform) async {
    final user = device['user_id'] as String?;
    final saved = _Saved(
        device['device_id'] as String,
        user == null || user.isEmpty ? null : user,
        (device['interests'] as List? ?? const []).cast<String>(),
        device['token'] as String? ?? token,
        fcmToken,
        voipToken,
        platform,
        DateTime.now().millisecondsSinceEpoch);
    await _storage.write(
        _storageKey,
        jsonEncode({
          'deviceId': saved.deviceId,
          'userId': saved.userId,
          'interests': saved.interests,
          'token': saved.token,
          'fcmToken': saved.fcmToken,
          'voipToken': saved.voipToken,
          'platform': saved.platform,
          'savedAt': saved.savedAt,
        }));
    return saved;
  }
}
