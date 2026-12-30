import 'channel.dart';
import 'event_emitter.dart';

/// The users that the signed-in user may watch, as `aw.user.watchlist`. Your
/// server gives their IDs in `watchlist` when it confirms the user.
///
/// - `online`: these users came online. Also sent after the sign-in, for those
///   who are.
/// - `offline`: these users went offline, or were not online at the sign-in.
///
/// ```dart
/// aw.user.watchlist.bind('online', (ids) => print(ids));
/// ```
class AmarWaveWatchlist extends EventEmitter {
  /// IDs of the watched users that are online now. Empty when disconnected.
  Set<String> online = {};

  /// @internal
  void changed(List<dynamic> events) {
    for (final event in events) {
      final ids = List<String>.from(event['user_ids'] as List);
      online = event['name'] == 'online'
          ? {...online, ...ids}
          : online.difference(ids.toSet());
      emit(event['name'] as String, ids);
    }
  }
}

/// The signed-in user, as `aw.user`. Bind the events here that your server
/// sends to this user.
///
/// - `signed_in`: the server confirmed the user, events can arrive now.
/// - `error`: the sign-in failed.
///
/// ```dart
/// aw.user.bind('new-order', (order) => print(order));
/// aw.signin();
/// ```
class AmarWaveUser extends EventEmitter {
  /// Who is online of the users your server put into the `watchlist`.
  final watchlist = AmarWaveWatchlist();

  /// ID of the signed-in user. `null` before the sign-in and when disconnected.
  String? id;

  /// Everything your server signed about the user.
  Map<String, dynamic>? data;

  /// @internal Kept over a reconnect, so that missed events arrive.
  AmarWaveChannel? channel;

  /// @internal
  AmarWaveChannel signedIn(
      Map<String, dynamic> user, AmarWaveChannel Function(String name) make) {
    id = '${user['id']}';
    data = user;
    final name = '#server-to-user-$id';
    var ch = channel;
    if (ch == null || ch.name != name) {
      ch = make(name);
      ch.bindGlobal((event, d) {
        if (event == 'subscribed') {
          emit('signed_in', data);
        } else if (!event.startsWith('amarwave')) {
          emit(event, d);
        }
      });
      channel = ch;
    }
    return ch;
  }

  /// @internal
  void left() {
    id = null;
    data = null;
    watchlist.online = {};
    channel?.isSubscribed = false;
  }
}
