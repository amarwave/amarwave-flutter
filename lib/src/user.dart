import 'channel.dart';
import 'event_emitter.dart';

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
    channel?.isSubscribed = false;
  }
}
