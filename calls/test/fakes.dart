// A small imitation of AmarWave, the media server and the phone.
import 'dart:convert';

import 'package:amarwave/amarwave.dart';
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:amarwave_calls/src/media.dart';
import 'package:amarwave_calls/src/phone.dart';
import 'package:amarwave_calls/src/types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

const auth = 'https://shop.test/call/auth';
const api = 'https://amarwave.com/api/v1/calls';

mixin FakeTrack {
  bool stopped = false, wasMuted = false;
  Future<bool> stop() async => stopped = true;
  Future<bool> mute({bool stopOnMute = true}) async => wasMuted = true;
}

class FakeMicrophone extends Fake with FakeTrack implements lk.LocalAudioTrack {}

class FakeCamera extends Fake with FakeTrack implements lk.LocalVideoTrack {}

class FakeRoom extends Fake implements MediaRoom {
  final MediaNews news;
  final bool broken;
  CallPass? at;
  final published = <lk.LocalTrack>[];
  final muted = <String, bool>{};
  final cameras = <bool>[], microphones = <bool>[], fronts = <bool>[];
  bool closed = false;

  FakeRoom(this.news, this.broken);

  @override
  Future<void> connect(CallPass pass) async {
    at = pass;
    if (broken) throw Exception('no way');
  }

  @override
  Future<void> publish(lk.LocalTrack track) async {
    published.add(track);
    if (track is FakeCamera) cameras.add(true);
    if (track is FakeMicrophone) muted['ali'] = track.wasMuted;
  }

  @override
  Future<void> microphone(bool on) async {
    microphones.add(on);
    muted['ali'] = !on;
  }

  @override
  Future<void> camera(bool on) async => cameras.add(on);

  @override
  Future<void> switchCamera(bool front) async => fronts.add(front);

  @override
  bool get mayUseCamera => true;

  @override
  bool isMuted(String user) => muted[user] ?? true;

  @override
  bool hasCamera(String user) => user == 'ali' && cameras.isNotEmpty;

  @override
  bool showsCamera(String user) => hasCamera(user) && cameras.last;

  @override
  lk.VideoTrack? picture(String user) =>
      showsCamera(user) ? published.whereType<lk.LocalVideoTrack>().last : null;

  @override
  Future<void> disconnect() async => closed = true;
}

class FakeMedia extends Media {
  Object? deny;
  bool denyCamera = false;
  bool broken = false;
  final rooms = <FakeRoom>[];
  final opened = <lk.LocalTrack>[];
  final speakers = <(bool, bool)>[];
  final byPhone = <bool>[];

  @override
  Future<lk.LocalTrack> open(bool? front) async {
    if (deny != null) throw deny!;
    if (denyCamera && front != null) throw 'Unable to getUserMedia: DOMException, NotAllowedError';
    final lk.LocalTrack track = front == null ? FakeMicrophone() : FakeCamera();
    opened.add(track);
    return track;
  }

  bool get allStopped => opened.every((track) => (track as FakeTrack).stopped);

  @override
  Future<void> soundBy({required bool phone}) async => byPhone.add(phone);

  @override
  Future<void> speaker(bool on, {bool force = false}) async => speakers.add((on, force));

  @override
  MediaRoom room(MediaNews news) {
    rooms.add(FakeRoom(news, broken));
    return rooms.last;
  }
}

class FakePhone extends Fake implements Phone {
  Answered? answered;
  final over = <(String, String)>[];
  final refused = <String>[], rings = <String>[], quiet = <String>[];
  final showsMuted = <bool>[];
  CallNotification? notification;
  int started = 0, stopped = 0;
  bool headset = false, earpiece = true, hidden = false;

  /// What `whenShown` waits for. Null: the app rings at once.
  List<void Function(bool)>? waiting;
  void Function(bool background) seen = (_) {};
  late void Function() answer, hangUp;
  late void Function(bool) mute;
  late void Function(String) token;
  CallRinging? texts;

  @override
  void setRinging(String api, CallRinging? texts,
      {required answered, required hangUp, required mute, required token}) {
    this.texts = texts;
    answer = answered;
    this.hangUp = hangUp;
    this.mute = mute;
    this.token = token;
  }

  @override
  Future<Answered?> takeAnswered() async {
    final it = answered;
    answered = null;
    return it;
  }

  @override
  void whenShown(CallNews call, String user, void Function(bool waited) ring) {
    rings.add(call.id);
    waiting == null ? ring(false) : waiting!.add(ring);
  }

  @override
  void stopRinging(String id) => quiet.add(id);
  @override
  void callOver(String id, String reason) => over.add((id, reason));
  @override
  void notAnswered(String id) => refused.add(id);
  @override
  void showMuted(bool muted) => showsMuted.add(muted);
  @override
  bool get isHidden => hidden;
  @override
  Future<bool> hasHeadset() async => headset;
  @override
  Future<bool> hasEarpiece() async => earpiece;

  @override
  void Function() start(String api, CallNews call, String user, CallNotification? notification,
      void Function(bool background) seen) {
    this.notification = notification;
    this.seen = seen;
    started++;
    return () => stopped++;
  }
}

typedef Reply = (int, Object?);

class World {
  final media = FakeMedia();
  final phone = FakePhone();
  final aw = AmarWave(const AmarWaveConfig(appKey: 'YOUR_APP_KEY'));
  final posts = <(String, Map<String, dynamic>, Map<String, String>)>[];

  /// An answer in place of the usual one, or null.
  Future<Reply?> Function(String url)? reply;
  late final AmarWaveCalls calls;

  World({
    this.reply,
    Answered? answered,
    CallNotification? notification = const CallNotification(),
    CallRinging? ringing = const CallRinging(),
  }) {
    aw.user.id = 'ali';
    phone.answered = answered;
    calls = AmarWaveCalls(aw,
        authEndpoint: auth,
        authHeaders: {'X-Token': 'T'},
        notification: notification,
        ringing: ringing,
        phone: phone,
        media: media,
        client: MockClient((request) async {
      final url = '${request.url}';
      posts.add((url, (jsonDecode(request.body) as Map).cast(), request.headers));
      final (status, body) = await reply?.call(url) ??
          (url == auth
              ? (200, {'auth': 'k:sig', 'call': 'ORDER'})
              : pass(video: media.opened.length > 1));
      return http.Response(jsonEncode(body), status);
    }));
  }

  void news({
    Map<String, String> people = const {'ali': 'in', 'sara': 'ringing'},
    String by = 'ali', bool video = false, int version = 1, String? ended, String id = 'c1',
  }) =>
      aw.user.emit('aw-call', view(people: people, by: by, video: video, version: version, ended: ended, id: id));

  void ring({bool video = false}) => news(by: 'sara', people: ringing, video: video);

  List<String> get paths => [for (final (url, _, _) in posts) url];
}

const ringing = {'ali': 'ringing', 'sara': 'in'};
const both = {'ali': 'in', 'sara': 'in'};

Map<String, dynamic> view({
  Map<String, String> people = const {'ali': 'in', 'sara': 'ringing'},
  String by = 'ali', bool video = false, int version = 1, String? ended, String id = 'c1',
}) => {
  'id': id, 'video': video, 'by': by, 'people': people, 'version': version, 'key': 'KEY', 'ended': ?ended,
};

Reply pass({Map<String, String> people = const {'ali': 'in', 'sara': 'ringing'}, bool video = false,
    int version = 1, String id = 'c1'}) =>
    (200, {'data': {
      'call': view(people: people, video: video, version: version, id: id),
      'pass': {'url': 'wss://media', 'token': 'PASS'},
    }});

Answered answeredCall({bool video = false}) => (
  user: 'ali',
  call: CallNews(id: 'c1', video: video, by: 'sara', key: 'PUSHKEY', version: 1,
      people: const {'sara': PersonState.joined, 'ali': PersonState.ringing}),
);
