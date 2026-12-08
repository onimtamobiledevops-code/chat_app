import ReplayKit

/// What the app and this extension tell each other, as LiveKit names it
/// (livekit_client's DarwinNotificationCenter.swift).
enum DarwinNotification: String {
  case broadcastStarted = "iOS_BroadcastStarted"
  case broadcastStopped = "iOS_BroadcastStopped"
  /// The call stopped sharing (AppDelegate's "chatwbee/screen_share").
  case broadcastRequestStop = "iOS_BroadcastRequestStop"

  func post() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(rawValue as CFString), nil, nil, true)
  }
}

/// The broadcast a call's "Share" starts: iOS hands this extension the
/// whole screen, and it passes it on to the app for the call.
class SampleHandler: RPBroadcastSampleHandler {
  private var sender: FrameSender?

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    guard
      let group = Bundle.main.object(forInfoDictionaryKey: "RTCAppGroupIdentifier") as? String,
      let sender = FrameSender(appGroup: group)
    else {
      end("Screen sharing isn't available.")
      return
    }
    self.sender = sender
    sender.onClosed = { [weak self] in self?.end("Screen sharing has ended.") }
    observeStopRequests()
    // The call starts listening for the screen when it hears this.
    DarwinNotification.broadcastStarted.post()
    sender.connect { [weak self, weak sender] connected in
      guard !connected, let self, let sender, self.sender === sender else { return }
      self.end("Start sharing your screen from a ChatWBee call.")
    }
  }

  override func broadcastFinished() {
    finish()
  }

  override func processSampleBuffer(
    _ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType
  ) {
    if sampleBufferType == .video { sender?.send(sampleBuffer) }
  }

  /// Ends the broadcast; iOS shows [reason].
  private func end(_ reason: String) {
    finish()
    finishBroadcastWithError(
      NSError(domain: "ChatWBee", code: 0, userInfo: [NSLocalizedDescriptionKey: reason]))
  }

  private func finish() {
    guard let sender else { return }
    self.sender = nil
    sender.onClosed = nil
    sender.stop()
    stopObservingStopRequests()
    DarwinNotification.broadcastStopped.post()
  }

  private func observeStopRequests() {
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in
        guard let observer else { return }
        Unmanaged<SampleHandler>.fromOpaque(observer).takeUnretainedValue()
          .end("Screen sharing has ended.")
      },
      DarwinNotification.broadcastRequestStop.rawValue as CFString,
      nil,
      .deliverImmediately)
  }

  private func stopObservingStopRequests() {
    CFNotificationCenterRemoveObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      CFNotificationName(DarwinNotification.broadcastRequestStop.rawValue as CFString),
      nil)
  }
}
