
// The simulator has no CallKit. This does to our code what CallKit does when the user
// presses a button, with the sound turned on as CallKit does it.
final class Finger {
  static func start(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "finger", binaryMessenger: messenger).setMethodCallHandler { call, result in
      let kind = NSClassFromString("AmarWaveRinging") as! NSObject.Type
      let ringing = kind.value(forKey: "shared") as! NSObject
      if call.method == "answer" {
        ringing.setValue(NSUUID(), forKey: "_uuid")
        ringing.setValue(["id": "x2", "by": "sara", "user": "ali", "key": "KEY", "video": false, "version": 1, "seconds": 45] as [String: Any], forKey: "_call")
        ringing.setValue(true, forKey: "_answered")
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat)
        try? session.setActive(true)
        ringing.perform(NSSelectorFromString("provider:didActivateAudioSession:"), with: nil, with: session)
      } else {
        ringing.perform(NSSelectorFromString("providerDidReset:"), with: nil)
      }
      result(nil)
    }
  }
}
