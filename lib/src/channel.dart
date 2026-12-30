import 'dart:async';
import 'dart:convert';

import 'event_emitter.dart';

typedef _HttpPublish = Future<bool> Function(
    String channel, String event, dynamic data);

typedef _SendClientEvent = bool Function(
    String channel, String event, dynamic data);

class _QueuedPublish {
  final String event;
  final dynamic data;
  final Completer<bool> completer;
  _QueuedPublish(
      {required this.event, required this.data, required this.completer});
}

/// Represents a subscription to a named channel on the AmarWave server.
///
/// Obtained via `aw.subscribe('channel-name')` — never constructed directly.
///
/// Example:
/// ```dart
/// final ch = aw.subscribe('public-chat');
/// ch.bind('message', (data) => print(data));
/// ch.publish('message', {'user': 'Ali', 'text': 'Hello!'});
/// ```
class AmarWaveChannel extends EventEmitter {
  /// The channel name (e.g. `"public-chat"`, `"private-orders"`).
  final String name;

  /// `true` once the server has confirmed the subscription.
  bool isSubscribed = false;

  /// How many connections are on this channel now. `null` until the server
  /// tells it, which needs "Live subscriber count" in the settings of your app.
  int? subscriptionCount;

  final _HttpPublish _httpPublish;
  final _SendClientEvent _sendClientEvent;
  final List<_QueuedPublish> _queue = [];

  /// @internal
  AmarWaveChannel(this.name, this._httpPublish, this._sendClientEvent);

  /// @internal The last event received, or where the subscription started.
  String? lastEventId;

  /// Publish an event to this channel via the HTTP API.
  ///
  /// Safe to call before [isSubscribed] is true — the call is queued and
  /// flushed automatically once the subscription is confirmed.
  ///
  /// Returns `true` on success, `false` on failure.
  ///
  /// Example:
  /// ```dart
  /// await ch.publish('message', {'user': 'Ali', 'text': 'Hello!'});
  /// ```
  Future<bool> publish(String event, dynamic data) {
    if (!isSubscribed) {
      final completer = Completer<bool>();
      _queue.add(_QueuedPublish(
          event: event, data: data, completer: completer));
      return completer.future;
    }
    return _httpPublish(name, event, data);
  }

  /// Alias for [publish]. Kept for Pusher-compatible API.
  Future<bool> trigger(String event, dynamic data) => publish(event, data);

  /// Send an event straight to the others on this `private-` or `presence-`
  /// channel, for example "is typing". Needs no App Secret. You do not get your
  /// own event, and it is not sent again after a reconnect.
  ///
  /// The name gets `client-` in front if it is not there yet, so the others
  /// bind `client-typing` here. Returns `false` when not subscribed.
  ///
  /// ```dart
  /// ch.sendClientEvent('typing', {'name': 'Ali'});
  /// ```
  bool sendClientEvent(String event, [dynamic data = const {}]) {
    if (!name.startsWith('private-') && !name.startsWith('presence-')) {
      throw StateError(
          'Client events work only on private- and presence- channels');
    }
    if (!isSubscribed) return false;
    return _sendClientEvent(
        name, event.startsWith('client-') ? event : 'client-$event', data);
  }

  /// @internal Called when subscription_succeeded arrives.
  void flushQueue() {
    final items = List<_QueuedPublish>.from(_queue);
    _queue.clear();
    for (final item in items) {
      _httpPublish(name, item.event, item.data)
          .then(item.completer.complete)
          .catchError((_) => item.completer.complete(false));
    }
  }

  /// @internal Delegate to the base emitter.
  void fireEvent(String event, [dynamic data]) => emit(event, data);
}

/// A presence channel that tracks which members are currently subscribed.
///
/// Example:
/// ```dart
/// final presence = aw.subscribe('presence-lobby') as AmarWavePresenceChannel;
///
/// presence.bind('member_added', (_) {
///   print('Members now: ${presence.memberCount}');
/// });
/// ```
class AmarWavePresenceChannel extends AmarWaveChannel {
  /// All currently subscribed members, keyed by their `user_id`.
  final Map<String, dynamic> members = {};

  /// You, as your server signed it: `{'user_id': ..., 'user_info': ...}`.
  Map<String, dynamic>? me;

  /// Number of members currently subscribed to this channel.
  int get memberCount => members.length;

  /// @internal
  AmarWavePresenceChannel(super.name, super.httpPublish, super.sendClientEvent);

  /// @internal Reads who this user is from the signed channel_data.
  void setMe(dynamic channelData) {
    if (channelData is! String) return;
    try {
      final d = jsonDecode(channelData) as Map<String, dynamic>;
      me = {'user_id': d['user_id'].toString(), 'user_info': d['user_info']};
    } catch (_) {
      // The server will refuse it.
    }
  }

  @override
  void fireEvent(String event, [dynamic data]) {
    switch (event) {
      case 'amarwave_internal:subscription_succeeded':
      case 'subscribed':
        if (data is Map) {
          final presence = data['presence'];
          if (presence is Map) {
            final hash = presence['hash'];
            if (hash is Map) {
              members.clear();
              hash.forEach((k, v) => members[k.toString()] = v);
            }
          }
        }

      case 'amarwave_internal:member_added':
        if (data is Map) {
          final userId = data['user_id']?.toString();
          if (userId != null) {
            members[userId] = data['user_info'] ?? {};
          }
        }

      case 'amarwave_internal:member_removed':
        if (data is Map) {
          final userId = data['user_id']?.toString();
          if (userId != null) members.remove(userId);
        }
    }
    super.fireEvent(event, data);
    if (event == 'amarwave_internal:member_added') {
      super.fireEvent('member_added', data);
    } else if (event == 'amarwave_internal:member_removed') {
      super.fireEvent('member_removed', data);
    }
  }
}
