/// Audio and video calls with AmarWave, for two people or a group.
///
/// ```dart
/// final calls = AmarWaveCalls(aw, authEndpoint: 'https://example.com/call/auth');
/// calls.onIncoming = (call) => showCall(call);
/// final call = await calls.start(['karim'], video: true);
/// ```
library;

export 'src/call.dart' show AmarWaveCall;
export 'src/calls.dart' show AmarWaveCalls;
export 'src/types.dart' hide CallNews, CallPass, Order;
export 'src/widgets.dart' show CallVideo, CallView;
