import CoreImage
import CoreMedia
import Foundation
import ImageIO
import ReplayKit

/// Hands the screen to the app, which sends it to the call. flutter_webrtc
/// listens on a Unix socket in the app group's shared folder
/// (FlutterSocketConnection) and reads one HTTP-style message per frame:
/// its size and orientation in headers, a JPEG as the body
/// (FlutterSocketConnectionFrameReader).
final class FrameSender {
  /// The socket's name in the shared folder, as flutter_webrtc names it.
  private static let socketName = "rtc_SSFD"

  /// Half size: keeps the extension well under the 50 MB iOS gives it, and
  /// the frames quick to pass on.
  private static let scale: CGFloat = 0.5

  private let path: String
  private let queue = DispatchQueue(label: "com.ballys.chatApp.ScreenShare.frames")
  private let context = CIContext(options: [.cacheIntermediates: false])

  /// Only used on [queue].
  private var socket: Int32 = -1
  private var watch: DispatchSourceRead?

  /// A frame is on its way: new ones are skipped until it's sent.
  private let lock = NSLock()
  private var sending = false

  /// The app stopped reading: the call stopped sharing, or ended. Called on
  /// the sender's own queue.
  var onClosed: (() -> Void)?

  init?(appGroup: String) {
    guard
      let folder = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    path = folder.appendingPathComponent(Self.socketName).path
  }

  /// Connects to the app. It starts listening once the call has heard the
  /// broadcast started, so this keeps trying for a while.
  func connect(tries: Int = 20, done: @escaping (Bool) -> Void) {
    queue.async { [weak self] in
      guard let self else { return }
      if self.open() {
        done(true)
      } else if tries <= 1 {
        done(false)
      } else {
        self.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
          self?.connect(tries: tries - 1, done: done)
        }
      }
    }
  }

  /// Sends [sample], unless the last frame is still on its way.
  func send(_ sample: CMSampleBuffer) {
    lock.lock()
    if sending {
      lock.unlock()
      return
    }
    sending = true
    lock.unlock()
    queue.async { [weak self] in
      guard let self else { return }
      defer {
        self.lock.lock()
        self.sending = false
        self.lock.unlock()
      }
      guard self.socket >= 0, let message = self.message(for: sample) else { return }
      if !self.write(message) { self.closed() }
    }
  }

  /// Stops sending. Safe to call more than once.
  func stop() {
    queue.async { [weak self] in self?.close() }
  }

  // MARK: The socket

  private func open() -> Bool {
    guard socket < 0 else { return true }
    let handle = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard handle >= 0 else { return false }
    // A write after the app closed the socket fails instead of ending
    // the extension.
    var on: Int32 = 1
    setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    // Zeroed, so the path that's copied in ends with a 0.
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
      Darwin.close(handle)
      return false
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let status = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard status == 0 else {
      Darwin.close(handle)
      return false
    }
    socket = handle

    // The app never writes back: anything to read means it closed.
    let watch = DispatchSource.makeReadSource(fileDescriptor: handle, queue: queue)
    watch.setEventHandler { [weak self] in
      var byte: UInt8 = 0
      if Darwin.read(handle, &byte, 1) <= 0 { self?.closed() }
    }
    watch.setCancelHandler { Darwin.close(handle) }
    watch.resume()
    self.watch = watch
    return true
  }

  private func write(_ data: Data) -> Bool {
    data.withUnsafeBytes { bytes in
      guard var at = bytes.baseAddress else { return false }
      var left = bytes.count
      while left > 0 {
        let written = Darwin.write(socket, at, left)
        if written < 0 {
          if errno == EINTR { continue }
          return false
        }
        at = at.advanced(by: written)
        left -= written
      }
      return true
    }
  }

  private func closed() {
    guard socket >= 0 else { return }
    close()
    onClosed?()
  }

  private func close() {
    guard socket >= 0 else { return }
    socket = -1
    // Its cancel handler closes the socket.
    watch?.cancel()
    watch = nil
  }

  // MARK: Frames

  private func message(for sample: CMSampleBuffer) -> Data? {
    guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return nil }
    let width = Int(CGFloat(CVPixelBufferGetWidth(pixels)) * Self.scale)
    let height = Int(CGFloat(CVPixelBufferGetHeight(pixels)) * Self.scale)
    let orientation =
      (CMGetAttachment(
        sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil)
        as? NSNumber)?.uint32Value ?? CGImagePropertyOrientation.up.rawValue

    let image = CIImage(cvPixelBuffer: pixels)
      .transformed(by: CGAffineTransform(scaleX: Self.scale, y: Self.scale))
    guard
      let jpeg = context.jpegRepresentation(
        of: image,
        colorSpace: CGColorSpaceCreateDeviceRGB(),
        options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
    else { return nil }

    let message = CFHTTPMessageCreateResponse(nil, 200, nil, kCFHTTPVersion1_1)
      .takeRetainedValue()
    func header(_ name: String, _ value: Int) {
      CFHTTPMessageSetHeaderFieldValue(message, name as CFString, String(value) as CFString)
    }
    header("Content-Length", jpeg.count)
    header("Buffer-Width", width)
    header("Buffer-Height", height)
    header("Buffer-Orientation", Int(orientation))
    CFHTTPMessageSetBody(message, jpeg as CFData)
    return CFHTTPMessageCopySerializedMessage(message)?.takeRetainedValue() as Data?
  }
}
