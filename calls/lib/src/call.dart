import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'calls.dart';
import 'media.dart';
import 'types.dart';

/// Without network for so long, the call is over.
const _giveUpAfter = Duration(seconds: 30);

/// AmarWave ends a ring after 45 seconds. This is for when that news never arrives.
const _ring = Duration(seconds: 55);

/// When the phone is locked, Android takes the camera away. It is turned off a
/// moment later, not at the same time.
const _cameraRest = Duration(seconds: 1);

/// After the media server closed the connection, so long for the news why.
const _why = Duration(seconds: 3);

/// One call. You get it from `calls.start()` or `calls.onIncoming`.
///
/// It tells its listeners about every change, so put your call screen into a
/// `ListenableBuilder`:
///
/// ```dart
/// ListenableBuilder(
///   listenable: call,
///   builder: (context, _) => Column(children: [
///     Expanded(child: CallView(call: call)),
///     TextButton(onPressed: call.hangUp, child: Text('Hang up')),
///   ]),
/// )
/// ```
class AmarWaveCall extends ChangeNotifier {
  final AmarWaveCalls _calls;
  final String id;

  /// The user who started the call.
  final String from;

  /// The own user ID.
  final String me;

  bool _video;
  CallState _state;
  Map<String, PersonState> _people;
  String? _endReason;
  final _ended = Completer<String>();
  List<String> _speaking = const [];
  bool _frontCamera = true;
  bool _background = false;

  int _version;
  String _key;
  MediaRoom? _room;
  List<lk.LocalTrack> _own = [];
  bool _speaker = false;
  bool _cameraWaits = false;
  Timer? _rest;
  void Function()? _stopPhone;
  Timer? _timer;
  bool _accepting = false;

  /// Muted on the lock screen of the iPhone, maybe before the call is connected.
  bool _phoneMuted = false;

  /// Answered on the phone's own screen for calls, not in the app.
  bool _byPhone = false;

  /// @internal
  AmarWaveCall(this._calls, CallNews news, this.me, this._state)
      : id = news.id,
        from = news.by,
        _video = news.video,
        _people = news.people,
        _version = news.version,
        _key = news.key {
    if (_state == CallState.incoming) _timer = Timer(_ring, () => end('missed'));
  }

  /// Is this a video call? A call with sound only can change to video.
  bool get video => _video;

  CallState get state => _state;

  /// Everybody who was called, with where they are.
  Map<String, PersonState> get people => _people;

  /// Why the call ended: `hung up`, `rejected`, `busy`, `no answer`, `cancelled`,
  /// `missed`, `ended`, `removed`, `connection lost`, ...
  String? get endReason => _endReason;

  /// Completes with [endReason] when the call is over.
  Future<String> get ended => _ended.future;

  /// The users who speak now.
  List<String> get speaking => _speaking;

  /// Is the own picture from the front camera? Then [CallVideo] mirrors it.
  bool get frontCamera => _frontCamera;

  // ─── Answer and leave ──────────────────────────────────────────────────────

  /// Answer. Asks for the microphone, and the camera in a video call, first.
  Future<void> accept() async {
    if (_state != CallState.incoming || _accepting) {
      throw const CallsException('This call is not ringing');
    }
    _accepting = true;
    try {
      final tracks = await _calls.media.tracks(video: _video);
      try {
        // It may have ended while the phone asked for the camera.
        _stillThere();
        final (:call, :pass) = await _do('accept');
        _set(CallState.connecting);
        apply(call);
        _stillThere();
        unawaited(join(pass!, tracks));
      } catch (_) {
        stopAll(tracks);
        rethrow;
      }
    } finally {
      _accepting = false;
    }
  }

  void _stillThere() {
    if (_state == CallState.ended) throw const CallsException('This call is over');
  }

  /// @internal The user has answered already, on the lock screen or in the notification.
  Future<void> answer() async {
    if (_accepting || (_state != CallState.incoming && _room != null)) return;
    _accepting = true;
    _byPhone = true;
    _set(CallState.connecting);
    // Behind the lock screen of an iPhone: the camera comes when the user opens the app.
    _background = _calls.phone.isHidden;
    _cameraWaits = _background && _video;
    var tracks = <lk.LocalTrack>[];
    try {
      tracks = await _calls.media.tracks(video: _video && !_background);
      _stillThere();
      final (:call, :pass) = await _do('accept');
      apply(call);
      _stillThere();
      unawaited(join(pass!, tracks));
    } catch (e) {
      stopAll(tracks);
      debugPrint('[AmarWave] call: $e');
      final status = e is CallsException ? e.status : null;
      end(switch (status) {
        409 => 'answered on another device',
        410 => 'missed',
        _ => 'could not connect',
      });
      if (status == null) _do('reject').ignore(); // it is missed when that fails
    } finally {
      _accepting = false;
    }
  }

  /// Do not answer.
  Future<void> reject() async {
    if (_state != CallState.incoming) return;
    end('rejected');
    await _leave('reject');
  }

  /// Leave the call. It goes on when two others are still in it.
  Future<void> hangUp() async {
    if (_state == CallState.incoming) return reject();
    if (_state == CallState.ended) return;
    end('hung up');
    await _leave('leave');
  }

  Future<void> _leave(String how) async {
    try {
      await _do(how);
    } on CallsException catch (e) {
      if (e.status != 410) rethrow; // it is over already
    }
  }

  // ─── Microphone and camera ─────────────────────────────────────────────────

  Future<void> mute() => _setMicrophone(false);
  Future<void> unmute() => _setMicrophone(true);
  bool get muted => isMuted(me);

  Future<void> cameraOff() => _setCamera(false);

  /// Only in a video call. See [changeToVideo].
  Future<void> cameraOn() async {
    if (!_video) throw const CallsException('This is an audio call. Use changeToVideo().');
    await _setCamera(true);
  }

  bool get cameraIsOn => _room?.showsCamera(me) ?? false;

  /// Make this a video call for everybody and turn on the own camera. The others
  /// turn on theirs with [cameraOn].
  Future<void> changeToVideo() async {
    _need();
    if (!_video) apply((await _do('video')).call);
    await cameraOn();
  }

  Future<void> _setMicrophone(bool on) async {
    await _need().microphone(on);
    _phoneMuted = !on;
    _calls.phone.showMuted(!on);
    notifyListeners();
  }

  /// @internal
  void muteByPhone(bool muted) {
    _phoneMuted = muted;
    if (_state != CallState.connected && _state != CallState.reconnecting) return;
    _room?.microphone(!muted).then((_) => notifyListeners(), onError: (Object e) {
      debugPrint('[AmarWave] microphone: $e');
    });
  }

  Future<void> _setCamera(bool on) async {
    final room = _need();
    if (!on || room.hasCamera(me)) {
      await room.camera(on);
      return notifyListeners();
    }
    for (var i = 0; !room.mayUseCamera && i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final [track] = await _calls.media.tracks(audio: false, video: true, front: _frontCamera);
    if (_room != room) return stopAll([track]);
    _own.add(track);
    await room.publish(track);
    notifyListeners();
  }

  // ─── Others ────────────────────────────────────────────────────────────────

  /// Ring more users. Your server is asked first, as for a new call.
  Future<void> add(List<String> to) async {
    _need();
    apply((await _calls.order(to, _video, id)).call);
  }

  /// Mute somebody, who can unmute again. Only for the user who started the call.
  Future<void> muteUser(String userId) => _do('mute', {'who': userId});

  /// Take somebody out of the call, or stop ringing. Only for the user who started
  /// the call.
  Future<void> removeUser(String userId) async => apply((await _do('remove', {'who': userId})).call);

  /// End the call for everybody. Only for the user who started it.
  Future<void> endForAll() async => apply((await _do('end')).call);

  // ─── Picture and sound ─────────────────────────────────────────────────────

  /// Is this user connected without sound?
  bool isMuted(String userId) => _room?.isMuted(userId) ?? true;

  /// Does the sound come from the loudspeaker? Without it, from the small speaker
  /// at the ear or a headset.
  bool get speaker => _speaker;

  Future<void> setSpeaker(bool on) async {
    _need();
    await _calls.media.speaker(on, force: on);
    _speaker = on || !await _calls.phone.hasEarpiece();
    notifyListeners();
  }

  /// Change between the front and the back camera.
  Future<void> switchCamera() async {
    if (!cameraIsOn) throw const CallsException('The camera is off');
    await _room!.switchCamera(!_frontCamera);
    _frontCamera = !_frontCamera;
    notifyListeners();
  }

  // ─── Inside ────────────────────────────────────────────────────────────────

  MediaRoom _need() => _room ?? (throw const CallsException('You are not in this call'));

  Future<Order> _do(String action, [Map<String, dynamic> more = const {}]) =>
      _calls.post('/$id/$action', {...more, 'user_id': me, 'key': _key});

  /// @internal Takes over news of AmarWave. Older news than known is ignored.
  void apply(CallNews news) {
    if (_state == CallState.ended || (news.version <= _version && news.ended == null)) return;
    _version = news.version;
    if (news.key.isNotEmpty) _key = news.key;
    _people = news.people;
    final wasVideo = _video;
    _video = news.video;
    final mine = _people[me];
    final ended = news.ended;
    if (ended != null) {
      return end(_state == CallState.incoming && mine == PersonState.missed ? 'missed' : ended);
    }
    if (_state == CallState.incoming) {
      if (mine == PersonState.missed) return end('missed');
      if (mine != PersonState.ringing && !_accepting) return end('answered on another device');
    } else if (mine != PersonState.joined && !_accepting) {
      return end(mine == PersonState.removed ? 'removed' : 'connection lost');
    }
    // Who looks at the phone does not hold it to the ear.
    if (_video && !wasVideo && _room != null) unawaited(_sound(true));
    notifyListeners();
  }

  /// The loudspeaker for a video call, the small speaker for an audio call. A
  /// headset goes before both.
  Future<void> _sound(bool loud) async {
    try {
      await _calls.media.speaker(loud);
      _speaker = loud && !await _calls.phone.hasHeadset();
      notifyListeners();
    } catch (e) {
      debugPrint('[AmarWave] sound: $e');
    }
  }

  /// @internal The connection to AmarWave is back: ask what happened in between.
  Future<void> refresh() async {
    if (_state == CallState.ended || _accepting) return;
    try {
      apply((await _do('state')).call);
    } on CallsException catch (e) {
      if (e.status == 410) end(_state == CallState.incoming ? 'missed' : 'ended');
    }
  }

  void _set(CallState state) {
    if (_state == state || _state == CallState.ended) return;
    _state = state;
    notifyListeners();
  }

  void _again(Duration after, void Function() what) {
    _timer?.cancel();
    _timer = Timer(after, what);
  }

  /// @internal
  Future<void> join(CallPass pass, List<lk.LocalTrack> tracks) async {
    _timer?.cancel();
    _own = tracks;
    late final MediaRoom room;
    room = _room = _calls.media.room(MediaNews(
      media: notifyListeners,
      speaking: (users) {
        _speaking = users;
        notifyListeners();
      },
      lost: () {
        if (_state != CallState.connected) return;
        _set(CallState.reconnecting);
        _again(_giveUpAfter, () => _giveUp('connection lost'));
      },
      back: () {
        _timer?.cancel();
        _set(CallState.connected);
      },
      closed: () {
        if (_room != room || _state == CallState.ended) return;
        // Mostly the call ended or this user was removed, and AmarWave says so in a moment.
        _again(_state == CallState.connecting ? Duration.zero : _why,
            () => _giveUp('connection lost'));
      },
    ));
    final phone = _calls.phone;
    _stopPhone = phone.start(
        _calls.api,
        CallNews(id: id, video: _video, by: from, people: _people, key: _key),
        me,
        _calls.notification,
        _seen);
    if (_background && !phone.isHidden) _background = false; // opened before somebody listened
    try {
      await _calls.media.soundBy(phone: _byPhone);
      await _sound(_video);
      if (_room != room) return;
      await room.connect(pass);
      for (final track in tracks) {
        if (_room != room) return;
        // Nobody hears the first moment.
        if (_phoneMuted && track is lk.LocalAudioTrack) await track.mute(stopOnMute: false);
        await room.publish(track);
      }
      if (_room != room) return;
      _timer?.cancel();
      _set(CallState.connected);
      if (_phoneMuted != muted) muteByPhone(_phoneMuted); // pressed in the last moment
      _restCamera(); // the user left the app while it connected, or opened it
    } catch (e) {
      if (_room != room) return;
      debugPrint('[AmarWave] call: $e');
      _giveUp('could not connect');
    }
  }

  void _giveUp(String reason) {
    if (_state == CallState.ended) return;
    end(reason);
    _do('leave').ignore(); // when it fails, AmarWave notices it by itself
  }

  /// @internal The picture of a user for [CallVideo], or null. Nobody sees it in
  /// the background.
  lk.VideoTrack? picture(String userId) => _background ? null : _room?.picture(userId);

  /// The phone allows no camera in the background, and others should not see a
  /// frozen picture.
  void _seen(bool background) {
    if (background == _background) return;
    _background = background;
    notifyListeners();
    _restCamera();
  }

  void _restCamera() {
    if (_state == CallState.connecting) return; // it comes again when connected
    if (_background ? !cameraIsOn : !_cameraWaits) return;
    final early = _rest != null; // the phone has taken the camera, but it was not turned off here
    _rest?.cancel();
    _rest = null;
    _cameraWaits = _background;
    if (_background) {
      _rest = Timer(_cameraRest, () {
        _rest = null;
        _cameraTo(false);
      });
    } else {
      (early ? _cameraTo(false) : Future<void>.value()).then((_) => _cameraTo(true));
    }
  }

  Future<void> _cameraTo(bool on) async {
    final room = _room;
    if (room == null) return;
    try {
      if (on && !room.hasCamera(me)) {
        await _setCamera(true);
      } else {
        await room.camera(on);
      }
    } catch (e) {
      debugPrint('[AmarWave] camera: $e');
    }
    notifyListeners();
  }

  /// @internal
  void end(String reason) {
    if (_state == CallState.ended) return;
    _timer?.cancel();
    _rest?.cancel();
    final room = _room;
    _room = null;
    stopAll(_own);
    _own = [];
    room?.disconnect().catchError((Object _) {}); // gone anyway
    _stopPhone?.call();
    _stopPhone = null;
    _speaking = const [];
    _endReason = reason;
    _calls.over(this);
    _set(CallState.ended);
    _ended.complete(reason);
  }
}

/// @internal
void stopAll(List<lk.LocalTrack> tracks) {
  for (final track in tracks) {
    track.stop().ignore();
  }
}
