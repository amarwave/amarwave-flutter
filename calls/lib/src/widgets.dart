import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCVideoRenderer;
import 'package:livekit_client/livekit_client.dart' as lk;

import 'call.dart';
import 'types.dart';

/// The picture of one user in a call, for a design of your own.
class CallVideo extends StatefulWidget {
  final AmarWaveCall call;
  final String userId;

  /// [BoxFit.cover] fills the box and cuts the rest off, [BoxFit.contain] shows
  /// the whole picture. Without it, the picture fills the box unless more than 30%
  /// would be cut off.
  final BoxFit? fit;

  /// Shown while there is no picture, as an avatar.
  final Widget? child;

  const CallVideo({super.key, required this.call, required this.userId, this.fit, this.child});

  @override
  State<CallVideo> createState() => _CallVideoState();
}

class _CallVideoState extends State<CallVideo> {
  // Our own one, as it knows the size of the picture.
  final _renderer = RTCVideoRenderer();
  bool _ready = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    await _renderer.initialize();
    if (_gone) return _renderer.dispose();
    setState(() => _ready = true);
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
    if (_ready) _renderer.dispose();
  }

  bool _cover(BoxConstraints box, double picture) {
    if (widget.fit != null) return widget.fit != BoxFit.contain;
    final place = box.maxWidth / box.maxHeight;
    if (!place.isFinite || place == 0 || picture == 0) return true;
    return place / picture >= 0.7 && picture / place >= 0.7;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.call,
        builder: (context, _) {
          final call = widget.call, track = call.picture(widget.userId);
          if (track == null || !_ready) return widget.child ?? const SizedBox.expand();
          return LayoutBuilder(
            builder: (context, box) => ValueListenableBuilder(
              valueListenable: _renderer,
              builder: (context, picture, _) => lk.VideoTrackRenderer(
                track,
                cachedRenderer: _renderer,
                autoDisposeRenderer: false,
                fit: _cover(box, picture.width == 0 ? 0 : picture.aspectRatio)
                    ? lk.VideoViewFit.cover
                    : lk.VideoViewFit.contain,
                mirrorMode: widget.userId == call.me && call.frontCamera
                    ? lk.VideoViewMirrorMode.mirror
                    : lk.VideoViewMirrorMode.off,
              ),
            ),
          );
        },
      );
}

/// Shows everybody in a call: one other person big with your own picture in the
/// corner, or a grid. For a design of your own use [CallVideo].
class CallView extends StatelessWidget {
  final AmarWaveCall call;

  /// The name to show for a user ID.
  final String Function(String userId)? name;

  const CallView({super.key, required this.call, this.name});

  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: call, builder: (context, _) => _draw());

  Widget _draw() {
    bool here(String id) =>
        call.people[id] == PersonState.joined || call.people[id] == PersonState.ringing;
    final others = [for (final id in call.people.keys) if (id != call.me && here(id)) id];
    if (others case [final other]) {
      return Stack(fit: StackFit.expand, children: [
        _tile(other),
        Positioned(right: 12, top: 12, width: 96, height: 136, child: _tile(call.me, small: true)),
      ]);
    }
    final all = [...others, call.me];
    // Two in a row from four people on, so that it stays readable on a phone.
    final columns = all.length > 3 ? 2 : 1;
    return Column(spacing: _gap, children: [
      for (var i = 0; i < all.length; i += columns)
        Expanded(
          key: ValueKey(all[i]),
          child: Row(spacing: _gap, children: [
            for (final id in all.skip(i).take(columns)) Expanded(key: ValueKey(id), child: _tile(id)),
          ]),
        ),
    ]);
  }

  Widget _tile(String id, {bool small = false}) {
    final label = name?.call(id) ?? id;
    final note = call.people[id] == PersonState.ringing ? ' …' : call.isMuted(id) ? ' 🔇' : '';
    const white = Color(0xFFFFFFFF);
    return Container(
      key: ValueKey('tile $id'),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(color: small ? const Color(0xFF374151) : const Color(0xFF1F2937)),
      foregroundDecoration: BoxDecoration(
        border: Border.all(
            width: 2,
            color: call.speaking.contains(id) ? const Color(0xFF10B981) : const Color(0x00000000)),
      ),
      child: Stack(fit: StackFit.expand, children: [
        CallVideo(
          call: call,
          userId: id,
          child: Center(
            child: Text(label.isEmpty ? '' : label.characters.first.toUpperCase(),
                style: TextStyle(color: white, fontSize: small ? 24 : 44, decoration: TextDecoration.none)),
          ),
        ),
        Positioned(
          left: 6,
          right: 6,
          bottom: 6,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Container(
              color: const Color(0xA6000000),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text('$label$note',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: white,
                      fontSize: small ? 11 : 13,
                      fontWeight: FontWeight.normal,
                      decoration: TextDecoration.none)),
            ),
          ),
        ),
      ]),
    );
  }
}
