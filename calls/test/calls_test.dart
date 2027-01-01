// The rules of a call, with a small imitation of AmarWave, the media server and the
// phone. Picture and sound are tested in the emulator and on a real phone.
import 'package:amarwave/amarwave.dart';
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Future<void> settle() => pumpEventQueue();

Matcher problem(String text, [int? status]) => throwsA(isA<CallsException>()
    .having((e) => e.message, 'message', contains(text))
    .having((e) => e.status, 'status', status));

Future<Reply?> Function(String) accepted({bool video = false}) =>
    (url) async => url.endsWith('/accept') ? pass(people: both, video: video, version: 2) : null;

void main() {
  test('a call: asks the own server, rings, connects, hears the answer, hangs up', () async {
    final x = World();
    final call = await x.calls.start(['sara'], video: true);
    expect([for (final (url, body, _) in x.posts) (url, '$body')], [
      (auth, '{to: [sara], video: true}'),
      (api, '{auth: k:sig, call: ORDER}'),
    ]);
    expect(x.posts[0].$3['X-Token'], 'T');
    expect(x.posts[1].$3['X-Token'], isNull, reason: 'headers of the app do not go to AmarWave');
    expect(x.calls.current, call);
    await settle();
    expect(call.state, CallState.connected);
    final room = x.media.rooms.single;
    expect(room.at, (url: 'wss://media', token: 'PASS'));
    expect(room.published, [isA<FakeMicrophone>(), isA<FakeCamera>()]);

    var told = 0;
    call.addListener(() => told++);
    x.news(version: 3, people: both);
    x.news(version: 2); // came too late
    expect((call.people['sara'], told), (PersonState.joined, 1));
    await expectLater(x.calls.start(['nila']), problem('call already'));

    await call.hangUp();
    expect(await call.ended, 'hung up');
    expect((x.posts.last.$1, '${x.posts.last.$2}'), ('$api/c1/leave', '{user_id: ali, key: KEY}'));
    expect(room.closed && x.media.allStopped, isTrue);
    expect(x.calls.current, isNull);
    x.news(version: 4, ended: 'hung up');
    expect(x.calls.current, isNull);
    expect((x.phone.started, x.phone.stopped), (1, 1));
    expect(x.phone.over, [('c1', 'hung up')]);
  });

  test('nobody rings when the microphone or camera does not work', () async {
    for (final (deny, text) in [
      ('Unable to getUserMedia: DOMException, NotAllowedError', 'microphone is not allowed'),
      ('Microphone permission is not granted', 'microphone is not allowed'),
      ('in use', 'microphone does not work: in use'),
    ]) {
      final x = World()..media.deny = deny;
      await expectLater(x.calls.start(['sara']), problem(text));
      expect((x.posts, x.calls.current), (isEmpty, null));
    }
    final x = World()..media.denyCamera = true;
    await expectLater(x.calls.start(['sara'], video: true), problem('camera is not allowed'));
    expect(x.media.allStopped && x.posts.isEmpty, isTrue);
  });

  test('refused by the own server or by AmarWave: the microphone is off again', () async {
    final own = World(reply: (url) async => url == auth ? (403, {'message': 'sara blocked you'}) : null);
    await expectLater(own.calls.start(['sara']), problem('sara blocked you', 403));
    expect(own.media.allStopped, isTrue);
    final strange = World(reply: (_) async => (200, null));
    await expectLater(strange.calls.start(['sara']), problem('authorizeCall'));
    final aw = World(reply: (url) async => url == auth ? null : (409, {'message': 'you are in another call'}));
    await expectLater(aw.calls.start(['sara']), problem('another call', 409));
    expect((aw.media.allStopped, aw.calls.current), (true, null));
    final gone = World(reply: (_) => throw Exception('no network'));
    await expectLater(gone.calls.start(['sara']), problem('cannot be reached'));
  });

  test('everybody busy: ended at once', () async {
    final x = World(
        reply: (url) async => url == auth ? null : (200, {'data': {'call': view(ended: 'busy'), 'pass': null}}));
    final call = await x.calls.start(['sara']);
    expect((call.state, call.endReason, await call.ended), (CallState.ended, 'busy', 'busy'));
    expect(x.media.allStopped, isTrue);
  });

  test('an answer that is faster than the start is not lost', () async {
    for (final ended in [null, 'rejected']) {
      final x = World();
      x.reply = (url) async {
        if (url != auth) x.news(version: 2, people: both, ended: ended);
        return null;
      };
      final call = await x.calls.start(['sara']);
      expect((call.people['sara'], call.endReason), (PersonState.joined, ended));
      expect(x.media.rooms.length, ended == null ? 1 : 0);
      expect(x.media.allStopped, ended != null);
    }
  });

  test('an incoming call: accept, and removed by the caller', () async {
    final x = World(reply: accepted());
    late AmarWaveCall call;
    x.calls.onIncoming = (c) => call = c;
    x.ring();
    expect((call.from, call.state, call.video), ('sara', CallState.incoming, false));
    expect(x.phone.quiet, ['c1']);
    final accepting = call.accept();
    await expectLater(call.accept(), problem('not ringing')); // a second press
    await accepting;
    await settle();
    expect(call.state, CallState.connected);
    x.news(version: 3, people: {'ali': 'removed', 'sara': 'in'});
    expect(call.endReason, 'removed');
    expect(x.media.rooms.single.closed, isTrue);
  });

  test('a listener that comes later hears of the call', () async {
    final x = World()..ring();
    AmarWaveCall? call;
    x.calls.onIncoming = (c) => call = c;
    await settle();
    expect(call?.state, CallState.incoming);
    call!.end('missed');
  });

  test('an incoming call that nobody answers here', () async {
    for (final (people, ended, reason) in [
      ({'ali': 'missed', 'sara': 'left'}, 'cancelled', 'missed'),
      ({'ali': 'missed', 'sara': 'in', 'nila': 'in'}, null, 'missed'),
      (both, null, 'answered on another device'),
    ]) {
      final x = World()..ring();
      final call = x.calls.current!;
      x.news(by: 'sara', version: 2, people: people, ended: ended);
      expect((call.endReason, x.calls.current), (reason, null));
    }
    final x = World()..ring();
    await x.calls.current!.reject();
    expect(x.paths, ['$api/c1/reject']);
    x.news(by: 'sara', people: ringing, ended: 'ended'); // old news rings nobody
    expect(x.calls.current, isNull);
  });

  test('the microphone is refused on accept: it still rings', () async {
    final x = World()
      ..media.deny = 'NotAllowedError'
      ..ring();
    final call = x.calls.current!;
    await expectLater(call.accept(), problem('not allowed'));
    expect(call.state, CallState.incoming);
    await call.reject();
  });

  testWidgets('nobody answers and no news comes: missed after 55 seconds', (t) async {
    final x = World()..ring();
    final call = x.calls.current!;
    await t.pump(const Duration(seconds: 54));
    expect(call.state, CallState.incoming);
    await t.pump(const Duration(seconds: 2));
    expect(call.endReason, 'missed');
  });

  testWidgets('bad network: comes back, or gives up after 30 seconds', (t) async {
    final x = World();
    final call = await x.calls.start(['sara']);
    await t.pump();
    final news = x.media.rooms.single.news..lost();
    expect(call.state, CallState.reconnecting);
    await t.pump(const Duration(seconds: 29));
    news.back();
    await t.pump(const Duration(seconds: 60));
    expect(call.state, CallState.connected);
    news.lost();
    await t.pump(const Duration(seconds: 31));
    expect(call.endReason, 'connection lost');
    expect(x.paths.last, endsWith('/leave'));
  });

  testWidgets('the media server closes: waits a moment for the real reason', (t) async {
    for (final told in [true, false]) {
      final x = World();
      final call = await x.calls.start(['sara']);
      await t.pump();
      x.media.rooms.single.news.closed();
      if (told) x.news(version: 2, ended: 'ended');
      await t.pump(const Duration(seconds: 4));
      expect(call.endReason, told ? 'ended' : 'connection lost');
    }
    final x = World()..media.broken = true;
    final call = await x.calls.start(['sara']);
    await t.pump();
    expect(call.endReason, 'could not connect');
  });

  test('after a reconnect to AmarWave it asks what happened', () async {
    var over = false;
    final x = World(
        reply: (url) async => !url.endsWith('/state')
            ? null
            : over
                ? (410, {'message': 'this call is over'})
                : pass(version: 5, people: both));
    final call = await x.calls.start(['sara']);
    x.aw.user.emit('signed_in');
    await settle();
    expect(call.people['sara'], PersonState.joined);
    over = true;
    x.aw.user.emit('signed_in');
    await settle();
    expect(call.endReason, 'ended');
  });

  test('says what is missing', () async {
    final aw = AmarWave(const AmarWaveConfig(appKey: 'YOUR_APP_KEY'));
    expect(() => AmarWaveCalls(aw, authEndpoint: '/call/auth'), problem('full address'));
    final x = World()..aw.user.id = null;
    await expectLater(x.calls.start(['sara']), problem('signin'));
  });

  test('mute, others, add and end for all', () async {
    final x = World(
        reply: (url) async => url.endsWith('/end')
            ? (200, {'data': {'call': view(version: 9, ended: 'ended')}})
            : url.endsWith('/remove')
                ? pass(version: 8, people: {'ali': 'in', 'sara': 'removed', 'nila': 'in'})
                : null);
    final call = await x.calls.start(['sara']);
    await settle();
    final room = x.media.rooms.single..muted['sara'] = false;
    await call.mute();
    expect((call.muted, call.isMuted('sara')), (true, false));
    await call.unmute();
    expect((room.microphones, x.phone.showsMuted), ([false, true], [true, false]));
    await call.add(['nila']);
    expect('${x.posts[x.posts.length - 2].$2}', '{to: [nila], video: false, call_id: c1}');
    await call.muteUser('sara');
    expect('${x.posts.last.$2}', '{who: sara, user_id: ali, key: KEY}');
    await call.removeUser('sara');
    expect(call.people['sara'], PersonState.removed);
    await call.endForAll();
    expect(call.endReason, 'ended');
    await expectLater(call.mute(), problem('not in this call'));
  });

  // ─── The phone ─────────────────────────────────────────────────────────────

  test('no notification when it is turned off', () async {
    final x = World(notification: null, ringing: null);
    await x.calls.start(['sara']);
    await settle();
    expect((x.phone.notification, x.phone.texts), (null, null));
    x.calls.current!.end('ended');
    x.ring();
    expect(x.phone.rings, isEmpty, reason: 'the app rings by itself');
  });

  test('the button of the notification hangs up', () async {
    final x = World();
    final call = await x.calls.start(['sara']);
    await settle();
    x.phone.hangUp();
    await settle();
    expect(call.endReason, 'hung up');
    expect(x.paths.last, endsWith('/leave'));
  });

  testWidgets('in the background the camera waits, and only if it was on', (t) async {
    final x = World();
    final call = await x.calls.start(['sara'], video: true);
    await t.pump();
    final room = x.media.rooms.single;
    final cameras = room.cameras; // on since the start
    expect(call.picture('ali'), isNotNull);
    x.phone.seen(true);
    expect((cameras, call.picture('ali')), ([true], null)); // not at once
    await t.pump(const Duration(seconds: 2));
    expect(cameras, [true, false]);
    x.phone.seen(false);
    await t.pump();
    expect((cameras, call.cameraIsOn), ([true, false, true], true));
    // Back before it was off: start it again, as the phone has taken it.
    x.phone.seen(true);
    x.phone.seen(false);
    await t.pump(const Duration(seconds: 5));
    expect(cameras, [true, false, true, false, true]);
    await call.cameraOff();
    x.phone.seen(true);
    await t.pump(const Duration(seconds: 5));
    x.phone.seen(false);
    await t.pump();
    expect(cameras.length, 6);
    await call.cameraOn();
    x.phone.seen(true);
    await call.hangUp();
    await t.pump(const Duration(seconds: 5));
    expect(cameras.length, 7, reason: 'the call is over: nothing more to turn off');
  });

  testWidgets('the user leaves the app while a video call connects', (t) async {
    final x = World();
    final call = await x.calls.start(['sara'], video: true);
    x.phone.seen(true);
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    expect((call.state, x.media.rooms.single.cameras), (CallState.connected, [true, false]));
    x.phone.seen(false);
    await t.pump();
    expect(x.media.rooms.single.cameras, [true, false, true]);
    await call.hangUp();
  });

  test('front and back camera, and the loudspeaker', () async {
    final x = World();
    final call = await x.calls.start(['sara'], video: true);
    await settle();
    expect((call.speaker, call.frontCamera, x.media.speakers), (true, true, [(true, false)]));
    await call.switchCamera();
    expect((call.frontCamera, x.media.rooms.single.fronts), (false, [false]));
    await call.setSpeaker(false);
    expect((call.speaker, x.media.speakers.last), (false, (false, false)));
    await call.setSpeaker(true);
    expect((call.speaker, x.media.speakers.last), (true, (true, true)));
    x.phone.earpiece = false; // a tablet
    await call.setSpeaker(false);
    expect(call.speaker, isTrue);
    await call.cameraOff();
    await expectLater(call.switchCamera(), problem('camera is off'));
  });

  test('an audio call that becomes a video call changes to the loudspeaker', () async {
    for (final headset in [false, true]) {
      final x = World()..phone.headset = headset;
      final call = await x.calls.start(['sara']);
      await settle();
      expect(call.speaker, isFalse);
      await expectLater(call.cameraOn(), problem('changeToVideo'));
      x.news(version: 2, video: true);
      await settle();
      expect((call.video, call.speaker), (true, !headset));
      expect(x.media.speakers.last, (true, false), reason: 'a headset goes before it');
      await call.cameraOn();
      expect(x.media.rooms.single.published.last, isA<FakeCamera>());
    }
  });

  // ─── Ringing by the phone ──────────────────────────────────────────────────

  test('the phone rings, and the app gets the answered call', () async {
    final x = World(reply: accepted())..phone.waiting = [];
    final seen = <CallState>[];
    x.calls.onIncoming = (c) => seen.add(c.state);
    x.ring();
    await settle();
    expect((x.phone.rings, seen), (['c1'], []), reason: 'no second ringing in the app');
    x.phone
      ..answered = answeredCall()
      ..answer();
    await settle();
    final call = x.calls.current!;
    expect((seen, call.state, x.media.byPhone), ([CallState.connecting], CallState.connected, [true]));
    final room = x.media.rooms.single;
    x.phone.mute(true);
    await settle();
    expect((room.microphones, x.phone.showsMuted), ([false], []), reason: 'muted on the lock screen');
    await call.unmute();
    expect((room.microphones, x.phone.showsMuted), ([false, true], [false]));
    x.phone.hangUp();
    await settle();
    expect(x.phone.over, [('c1', 'hung up')]);
  });

  test('the app rings when the user opens it', () async {
    final x = World()..phone.waiting = [];
    final seen = <CallState>[];
    x.calls.onIncoming = (c) => seen.add(c.state);
    x.ring();
    expect(seen, isEmpty);
    x.phone.waiting!.single(true);
    await settle();
    expect((seen, x.phone.quiet), ([CallState.incoming], ['c1']));
    x.calls.current!.end('missed');
  });

  test('the phone stops ringing when the app hears that it is over', () async {
    final x = World()..phone.waiting = [];
    final seen = <AmarWaveCall>[];
    x.calls.onIncoming = seen.add;
    x.ring();
    x.news(by: 'sara', version: 2, people: both);
    x.phone.waiting!.single(true);
    await settle();
    expect((x.phone.over, seen, x.calls.current), ([('c1', 'answered on another device')], [], null));
  });

  test('the answer started the app: also before the user is signed in', () async {
    final x = World(answered: answeredCall(), reply: accepted())..aw.user.id = null;
    await settle();
    final call = x.calls.current!;
    expect((call.state, call.from, call.me), (CallState.connected, 'sara', 'ali'));
    expect('${x.posts.single.$2}', '{user_id: ali, key: PUSHKEY}');
    AmarWaveCall? told;
    x.calls.onIncoming = (c) => told = c;
    await settle();
    expect(told, call);
    await call.hangUp();
  });

  test('answered behind the lock screen: sound at once, the camera when the user opens the app', () async {
    final x = World(answered: answeredCall(video: true), reply: accepted(video: true))..phone.hidden = true;
    await settle();
    final call = x.calls.current!, room = x.media.rooms.single;
    expect((call.state, call.video, room.published), (CallState.connected, true, [isA<FakeMicrophone>()]));
    x.phone.hidden = false;
    x.phone.seen(false);
    await settle();
    expect((room.published.length, call.cameraIsOn), (2, true));
    await call.hangUp();
  });

  test('muted on the lock screen before it is connected: nobody hears anything', () async {
    final x = World(answered: answeredCall());
    x.reply = (url) async {
      x.phone.mute(true);
      return accepted()(url);
    };
    await settle();
    final room = x.media.rooms.single;
    expect((room.published.single as FakeMicrophone).wasMuted, isTrue);
    expect((x.calls.current!.muted, room.microphones), (true, []));
    await x.calls.current!.hangUp();
  });

  test('the answer comes too late, or another device was faster', () async {
    for (final (status, reason) in [(410, 'missed'), (409, 'answered on another device'), (500, 'could not connect')]) {
      final x = World(answered: answeredCall(), reply: (_) async => (status, {}));
      await settle();
      expect((x.phone.over, x.calls.current, x.media.allStopped), ([('c1', reason)], null, true));
    }
  });

  test('another user signed in, or another call runs: the phone does not go on showing the call', () async {
    final x = World(answered: answeredCall())..aw.user.id = 'nila';
    await settle();
    expect((x.phone.over, x.posts), ([('c1', 'ended')], isEmpty));
    final y = World(reply: (url) async => url == api ? pass(id: 'c9') : null);
    final call = await y.calls.start(['sara']);
    await settle();
    y.phone
      ..answered = answeredCall()
      ..answer();
    await settle();
    expect((y.phone.refused, call.state), (['c1'], CallState.connected));
  });
}
