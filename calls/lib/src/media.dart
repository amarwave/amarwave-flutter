// LiveKit calls its function for CallKit experimental. There is no other one.
// ignore_for_file: experimental_member_use

import 'package:livekit_client/livekit_client.dart' as lk;

import 'types.dart';

/// What a call hears of the media server.
class MediaNews {
  /// The picture or microphone of somebody changed.
  final void Function() media;
  final void Function(List<String> users) speaking;
  final void Function() lost;
  final void Function() back;
  final void Function() closed;

  const MediaNews(
      {required this.media,
      required this.speaking,
      required this.lost,
      required this.back,
      required this.closed});
}

/// What calls use of LiveKit. The tests use another one.
class Media {
  static const _microphone = lk.AudioCaptureOptions(stopAudioCaptureOnMute: false);

  static lk.CameraCaptureOptions _camera(bool front) => lk.CameraCaptureOptions(
      cameraPosition: front ? lk.CameraPosition.front : lk.CameraPosition.back,
      params: lk.VideoParametersPresets.h540_169);

  /// The microphone, and with [video] the camera. The phone asks the user.
  Future<List<lk.LocalTrack>> tracks(
      {bool audio = true, required bool video, bool front = true}) async {
    final tracks = <lk.LocalTrack>[];
    var what = 'microphone';
    try {
      if (audio) tracks.add(await open(null));
      what = 'camera';
      if (video) tracks.add(await open(front));
      return tracks;
    } catch (e) {
      for (final track in tracks) {
        await track.stop();
      }
      final text = '$e';
      if (RegExp('NotAllowed|ermission').hasMatch(text)) {
        throw CallsException('The $what is not allowed for this app.');
      }
      throw CallsException('The $what does not work: $text');
    }
  }

  /// The microphone, or with [front] a camera.
  Future<lk.LocalTrack> open(bool? front) => front == null
      ? lk.LocalAudioTrack.create(_microphone)
      : lk.LocalVideoTrack.createCameraTrack(_camera(front));

  /// On an iPhone that showed the call itself, the iPhone turns the sound on and
  /// off. Otherwise LiveKit does.
  Future<void> soundBy({required bool phone}) =>
      lk.AudioManager.instance.setAudioSessionManagementMode(phone
          ? lk.AudioSessionManagementMode.externalCallSystem
          : lk.AudioSessionManagementMode.automatic);

  /// With [force] also when a headset is there.
  Future<void> speaker(bool on, {bool force = false}) =>
      lk.AudioManager.instance.setSpeakerOutputPreferred(on, force: force);

  MediaRoom room(MediaNews news) => MediaRoom(news);
}

/// The connection of one call to the media server.
class MediaRoom {
  final _room = lk.Room(
    roomOptions: const lk.RoomOptions(
        adaptiveStream: true, dynacast: true, defaultAudioCaptureOptions: Media._microphone),
  );
  late final lk.EventsListener<lk.RoomEvent> _listener;

  MediaRoom(MediaNews news) {
    _listener = _room.createListener()
      ..on<lk.TrackSubscribedEvent>((_) => news.media())
      ..on<lk.TrackUnsubscribedEvent>((_) => news.media())
      ..on<lk.LocalTrackPublishedEvent>((_) => news.media())
      ..on<lk.TrackMutedEvent>((_) => news.media())
      ..on<lk.TrackUnmutedEvent>((_) => news.media())
      ..on<lk.ParticipantConnectedEvent>((_) => news.media())
      ..on<lk.ParticipantDisconnectedEvent>((_) => news.media())
      ..on<lk.ActiveSpeakersChangedEvent>(
          (e) => news.speaking([for (final p in e.speakers) p.identity]))
      ..on<lk.RoomResumingEvent>((_) => news.lost())
      ..on<lk.RoomReconnectingEvent>((_) => news.lost())
      ..on<lk.RoomReconnectedEvent>((_) => news.back())
      ..on<lk.RoomDisconnectedEvent>((_) => news.closed());
  }

  Future<void> connect(CallPass pass) => _room.connect(pass.url, pass.token,
      connectOptions: const lk.ConnectOptions(singlePeerConnection: false));

  lk.LocalParticipant get _me => _room.localParticipant!;

  Future<void> publish(lk.LocalTrack track) async => track is lk.LocalVideoTrack
      ? await _me.publishVideoTrack(track)
      : await _me.publishAudioTrack(track as lk.LocalAudioTrack);

  Future<void> microphone(bool on) => _me.setMicrophoneEnabled(on);

  /// Turns the camera off, or on again after [publish].
  Future<void> camera(bool on) => _me.setCameraEnabled(on);

  Future<void> switchCamera(bool front) async {
    final track = _find(_me.identity, lk.TrackSource.camera)?.track as lk.LocalVideoTrack?;
    await track?.setCameraPosition(front ? lk.CameraPosition.front : lk.CameraPosition.back);
  }

  /// The permission comes from the media server, a moment after the change to video.
  bool get mayUseCamera {
    final sources = _me.permissions.canPublishSources;
    return sources.isEmpty || sources.any((source) => source.value == 1);
  }

  lk.TrackPublication? _find(String user, lk.TrackSource source) =>
      _room.getParticipantByIdentity(user)?.getTrackPublicationBySource(source);

  bool isMuted(String user) => _isOff(_find(user, lk.TrackSource.microphone));

  /// The own track knows it at once, its publication a moment later.
  bool _isOff(lk.TrackPublication? it) =>
      (it is lk.LocalTrackPublication ? it.track?.muted : null) ?? it?.muted ?? true;

  /// Was the camera of this user ever on?
  bool hasCamera(String user) => _find(user, lk.TrackSource.camera) != null;

  /// Is it on now?
  bool showsCamera(String user) => !_isOff(_find(user, lk.TrackSource.camera));

  lk.VideoTrack? picture(String user) => showsCamera(user)
      ? _find(user, lk.TrackSource.camera)?.track as lk.VideoTrack?
      : null;

  Future<void> disconnect() async {
    await _listener.dispose();
    await _room.disconnect();
    await _room.dispose();
  }
}
