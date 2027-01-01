#import "./include/amarwave_calls/AmarWaveCallsPlugin.h"

#import <AVFoundation/AVFoundation.h>

#import "AmarWaveRinging.h"

@implementation AmarWaveCallsPlugin {
  FlutterMethodChannel *_channel;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"amarwave_calls" binaryMessenger:registrar.messenger];
  AmarWaveCallsPlugin *plugin = [self new];
  plugin->_channel = channel;
  [registrar addMethodCallDelegate:plugin channel:channel];
}

/** Dart gives null for what the app did not set, and that cannot be stored. */
static NSDictionary *texts(id from) {
  NSMutableDictionary *known = [NSMutableDictionary dictionary];
  if (![from isKindOfClass:NSDictionary.class]) return known;
  for (NSString *name in from) {
    if ([from[name] isKindOfClass:NSString.class]) known[name] = from[name];
  }
  return known;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  AmarWaveRinging *ringing = AmarWaveRinging.shared;
  id with = call.arguments;
  NSString *what = call.method;
  if ([what isEqual:@"listen"]) {
    // Not before: Firebase may start a second Flutter for its messages, with a second plugin.
    __weak FlutterMethodChannel *weak = _channel;
    NSDictionary *names = @{
      @"AmarWaveCallToken": @"token", @"AmarWaveCallAnswer": @"answered",
      @"AmarWaveCallMute": @"mute", @"AmarWaveCallHangUp": @"hangUp",
    };
    ringing.tell = ^(NSString *event, id body) { [weak invokeMethod:names[event] arguments:body]; };
  } else if ([what isEqual:@"setRinging"]) {
    id api = with[@"api"];
    [ringing setApi:[api isKindOfClass:NSString.class] ? api : nil texts:texts(with[@"texts"])];
  } else if ([what isEqual:@"setNames"]) {
    [ringing setNames:texts(with)];
  } else if ([what isEqual:@"token"]) {
    return result(ringing.token);
  } else if ([what isEqual:@"ring"]) {
    return [ringing ring:with done:^(BOOL rings) { result(@(rings)); }];
  } else if ([what isEqual:@"takeAnswered"]) {
    NSDictionary *answered = ringing.takeAnswered;
    NSData *text = answered ? [NSJSONSerialization dataWithJSONObject:answered options:0 error:nil] : nil;
    return result(text ? [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding] : nil);
  } else if ([what isEqual:@"over"]) {
    [ringing over:with[@"id"] reason:with[@"reason"]];
  } else if ([what isEqual:@"setMuted"]) {
    [ringing setMuted:[with boolValue]];
  } else if ([what isEqual:@"hasHeadset"]) {
    return result(@(hasHeadset()));
  } else if ([what isEqual:@"askPermissions"]) {
    return ask([with boolValue], result);
  } else {
    return result(FlutterMethodNotImplemented);
  }
  result(nil);
}

/** Does the sound go to something other than the iPhone itself? */
static BOOL hasHeadset(void) {
  NSSet *own = [NSSet setWithObjects:AVAudioSessionPortBuiltInReceiver, AVAudioSessionPortBuiltInSpeaker, nil];
  for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs) {
    if (![own containsObject:port.portType]) return YES;
  }
  return NO;
}

static void ask(BOOL video, FlutterResult result) {
  [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL sound) {
    void (^done)(BOOL) = ^(BOOL all) { dispatch_async(dispatch_get_main_queue(), ^{ result(@(all)); }); };
    if (!video) return done(sound);
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL picture) { done(sound && picture); }];
  }];
}

@end
