import 'package:flutter/foundation.dart';

/// Where a user is in a call.
enum PersonState {
  ringing,

  /// In the call.
  joined,
  rejected,
  busy,
  missed,
  left,
  removed;

  static PersonState _of(String name) => name == 'in'
      ? joined
      : values.asNameMap()[name] ?? left;
}

enum CallState {
  /// Somebody calls, and you did not answer yet.
  incoming,

  /// You called or answered, picture and sound are being connected.
  connecting,

  /// You are in the call. The others may still ring, see `people`.
  connected,

  /// The network is gone, it comes back by itself.
  reconnecting,

  /// Over, see `endReason`.
  ended,
}

/// Android: the notification while there is a call.
class CallNotification {
  final String title;
  final String text;

  /// The text of the button.
  final String hangUp;

  /// Name of an image in `res/drawable`, white on transparent. Without it, the
  /// icon of the app.
  final String? icon;

  const CallNotification({
    this.title = 'Call',
    this.text = 'Tap to go back to the call',
    this.hangUp = 'Hang up',
    this.icon,
  });

  /// @internal
  Map<String, String?> toMap() =>
      {'title': title, 'text': text, 'hangUp': hangUp, 'icon': icon};
}

/// The words of a call that rings while the app is closed or the phone is
/// locked. An iPhone has its own words and uses only [icon].
class CallRinging {
  final String audio;
  final String video;
  final String answer;
  final String decline;

  /// The name of these notifications in the settings of the phone.
  final String channel;

  /// Name of an image, white on transparent: in `res/drawable`, and for the
  /// iPhone in the asset catalog. Without it, the icon of the app.
  final String? icon;

  const CallRinging({
    this.audio = 'Audio call',
    this.video = 'Video call',
    this.answer = 'Answer',
    this.decline = 'Decline',
    this.channel = 'Incoming calls',
    this.icon,
  });

  /// @internal
  Map<String, String?> toMap() => {
        'audio': audio,
        'video': video,
        'answer': answer,
        'decline': decline,
        'channel': channel,
        'icon': icon,
      };
}

/// An error of a call, with a text for the user of the app.
class CallsException implements Exception {
  final String message;

  /// The HTTP status when a server refused.
  final int? status;

  const CallsException(this.message, [this.status]);

  @override
  String toString() => message;
}

/// @internal A call as AmarWave sends it.
@immutable
class CallNews {
  final String id;
  final bool video;
  final String by;
  final Map<String, PersonState> people;
  final int version;
  final String? ended;
  final String key;

  const CallNews(
      {required this.id,
      required this.video,
      required this.by,
      required this.people,
      this.version = 0,
      this.ended,
      this.key = ''});

  factory CallNews.of(Map<String, dynamic> o) => CallNews(
        id: '${o['id']}',
        video: o['video'] == true,
        by: '${o['by']}',
        people: {
          for (final person in (o['people'] as Map? ?? const {}).entries)
            '${person.key}': PersonState._of('${person.value}'),
        },
        version: (o['version'] as num?)?.toInt() ?? 0,
        ended: o['ended'] as String?,
        key: o['key'] as String? ?? '',
      );
}

/// @internal The way into the media server.
typedef CallPass = ({String url, String token});

/// @internal What AmarWave answers.
typedef Order = ({CallNews call, CallPass? pass});
