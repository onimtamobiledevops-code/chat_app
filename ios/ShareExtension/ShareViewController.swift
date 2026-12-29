import ImageIO
import UIKit
import UniformTypeIdentifiers

/// "ChatWBee" in other apps' share sheets, as WhatsApp is there: photos,
/// videos, files, links and text shared from Photos, WhatsApp, Safari...
///
/// Keeps what was shared in the app group's `SharedIn` folder, with a
/// `share.json` that says what it is, then opens the app, which asks
/// which chats to send it to (Runner/SharedInbox.swift,
/// lib/features/share_in). Photos are made JPEGs at most 2560 pixels on a
/// side, as the app's own picker makes them. Files over 25 MB, which
/// can't be sent, are only counted.
@objc(ShareViewController)
class ShareViewController: UIViewController {
  static let appGroup = "group.com.ballys.chatApp"
  static let appURL = URL(string: "chatwbee-share://shared")!
  static let maxBytes = 25 * 1024 * 1024
  static let maxFiles = 30
  static let maxSide = 2560
  static let keepFor: TimeInterval = 60 * 60

  private var started = false
  private let spinner = UIActivityIndicatorView(style: .large)
  private let label = UILabel()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    spinner.translatesAutoresizingMaskIntoConstraints = false
    spinner.startAnimating()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = "Opening ChatWBee…"
    label.textColor = .secondaryLabel
    label.textAlignment = .center
    label.numberOfLines = 0
    view.addSubview(spinner)
    view.addSubview(label)
    NSLayoutConstraint.activate([
      spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -16),
      label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 16),
      label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
    ])
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    Task {
      let kept = await Self.keep(items)
      await MainActor.run { self.finish(kept) }
    }
  }

  @MainActor private func finish(_ kept: Bool) {
    guard kept else {
      return done("This can't be sent on ChatWBee.")
    }
    if openApp() {
      extensionContext?.completeRequest(returningItems: nil)
    } else {
      // The app takes it the next time it's opened.
      done("Open ChatWBee to send it.")
    }
  }

  @MainActor private func done(_ message: String) {
    spinner.stopAnimating()
    label.text = message
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      self?.extensionContext?.completeRequest(returningItems: nil)
    }
  }

  /// An extension can't open its app with UIApplication.shared, so this
  /// asks the UIApplication up the responder chain, as share extensions
  /// do (`openURL:` alone stopped working on iOS 18).
  @MainActor private func openApp() -> Bool {
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    var responder: UIResponder? = self
    while let current = responder {
      if let application = current as? UIApplication, application.responds(to: selector) {
        typealias Open = @convention(c) (
          NSObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?
        ) -> Void
        let open = unsafeBitCast(application.method(for: selector), to: Open.self)
        open(application, selector, Self.appURL as NSURL, NSDictionary(), nil)
        return true
      }
      responder = current.next
    }
    return false
  }

  // MARK: Keeping what was shared

  private struct Kept {
    var files: [[String: Any]] = []
    var texts: [String] = []
    var tooBig = 0
    var names = Set<String>()
  }

  /// Whether anything could be kept for the app.
  private static func keep(_ items: [NSExtensionItem]) async -> Bool {
    let manager = FileManager.default
    guard
      let root = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
        .appendingPathComponent("SharedIn", isDirectory: true)
    else { return false }
    forgetOld(in: root)
    let at = Int64(Date().timeIntervalSince1970 * 1000)
    let folder = root.appendingPathComponent("\(at)-\(UUID().uuidString)", isDirectory: true)
    do {
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
      return false
    }
    var kept = Kept()
    let providers = items.flatMap { $0.attachments ?? [] }
    for provider in providers {
      if kept.files.count + kept.tooBig >= maxFiles { break }
      await keep(provider, into: folder, &kept)
    }
    let text = kept.texts.joined(separator: "\n")
    if kept.files.isEmpty && text.isEmpty && kept.tooBig == 0 {
      try? manager.removeItem(at: folder)
      return false
    }
    let manifest: [String: Any] = [
      "files": kept.files, "text": text, "tooBig": kept.tooBig, "at": at,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: manifest) else { return false }
    // Last, and whole: the app reads only those with one.
    return (try? data.write(to: folder.appendingPathComponent("share.json"), options: .atomic))
      != nil
  }

  private static func keep(
    _ provider: NSItemProvider, into folder: URL, _ kept: inout Kept
  ) async {
    let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
    func has(_ type: UTType) -> UTType? { types.first { $0.conforms(to: type) } }

    if let image = has(.image), image.conforms(to: .gif) == false {
      if let file = await keepPhoto(provider, type: image, into: folder, &kept) {
        kept.files.append(file)
      }
      return
    }
    if let file = has(.movie) ?? has(.image) {
      await keepFile(provider, type: file, into: folder, &kept)
      return
    }
    // A link: Safari's page, or a file somewhere.
    if has(.fileURL) == nil, has(.url) != nil {
      if let url = await loadURL(provider), !url.isFileURL {
        kept.texts.append(url.absoluteString)
        return
      }
    }
    if has(.plainText) != nil, has(.fileURL) == nil,
      let text = await loadText(provider), !text.isEmpty
    {
      kept.texts.append(text)
      return
    }
    if let file = has(.data) ?? has(.item) {
      await keepFile(provider, type: file, into: folder, &kept)
    }
  }

  /// A photo as a JPEG: from its file, or the picture itself when that's
  /// all there is, e.g. a screenshot being marked up.
  private static func keepPhoto(
    _ provider: NSItemProvider, type: UTType, into folder: URL, _ kept: inout Kept
  ) async -> [String: Any]? {
    let base = baseName(provider.suggestedName, fallback: "Photo")
    let name = unique("\(base).jpg", &kept.names)
    let target = folder.appendingPathComponent(name)
    let wrote: Bool = await withCheckedContinuation { done in
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
          return done.resume(returning: false)
        }
        done.resume(returning: writeJPEG(source, to: target))
      }
    }
    if !wrote {
      let item: NSSecureCoding? = await withCheckedContinuation { done in
        provider.loadItem(forTypeIdentifier: type.identifier) { item, _ in
          done.resume(returning: item)
        }
      }
      let source: CGImageSource? =
        switch item {
        case let image as UIImage:
          image.jpegData(compressionQuality: 1).flatMap {
            CGImageSourceCreateWithData($0 as CFData, nil)
          }
        case let data as Data: CGImageSourceCreateWithData(data as CFData, nil)
        case let url as URL: CGImageSourceCreateWithURL(url as CFURL, nil)
        default: nil
        }
      guard let source, writeJPEG(source, to: target) else {
        kept.names.remove(name.lowercased())
        return nil
      }
    }
    let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if size > maxBytes {
      try? FileManager.default.removeItem(at: target)
      kept.tooBig += 1
      return nil
    }
    return ["file": name, "name": name, "mime": "image/jpeg", "size": size]
  }

  private static func writeJPEG(_ source: CGImageSource, to url: URL) -> Bool {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      // The way it's meant to be seen, not as the camera saw it.
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(
      destination, image,
      [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    return CGImageDestinationFinalize(destination)
  }

  /// A video or any other file, as it is.
  private static func keepFile(
    _ provider: NSItemProvider, type: UTType, into folder: URL, _ kept: inout Kept
  ) async {
    let names = kept.names
    let result: (name: String, mime: String?, size: Int)?? = await withCheckedContinuation {
      done in
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
        guard let url else { return done.resume(returning: nil) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > maxBytes { return done.resume(returning: .some(nil)) }
        let fileType = UTType(filenameExtension: url.pathExtension) ?? type
        var taken = names
        let name = unique(
          fileName(provider.suggestedName ?? url.deletingPathExtension().lastPathComponent,
            extension: url.pathExtension.isEmpty
              ? type.preferredFilenameExtension : url.pathExtension),
          &taken)
        do {
          try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
          done.resume(returning: (name, fileType.preferredMIMEType, size))
        } catch {
          done.resume(returning: nil)
        }
      }
    }
    switch result {
    case .some(.some(let file)):
      kept.names.insert(file.name.lowercased())
      var entry: [String: Any] = ["file": file.name, "name": file.name, "size": file.size]
      if let mime = file.mime { entry["mime"] = mime }
      kept.files.append(entry)
    case .some(.none):
      kept.tooBig += 1
    case .none:
      break
    }
  }

  private static func loadURL(_ provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { done in
      provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
        switch item {
        case let url as URL: done.resume(returning: url)
        case let data as Data: done.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
        case let text as String: done.resume(returning: URL(string: text))
        default: done.resume(returning: nil)
        }
      }
    }
  }

  private static func loadText(_ provider: NSItemProvider) async -> String? {
    await withCheckedContinuation { done in
      provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
        switch item {
        case let text as String: done.resume(returning: text)
        case let text as NSAttributedString: done.resume(returning: text.string)
        case let data as Data: done.resume(returning: String(data: data, encoding: .utf8))
        default: done.resume(returning: nil)
        }
      }
    }
  }

  // MARK: Names

  private static func baseName(_ suggested: String?, fallback: String) -> String {
    let plain = clean(suggested ?? "")
    guard !plain.isEmpty else { return fallback }
    return (plain as NSString).deletingPathExtension.isEmpty
      ? fallback : (plain as NSString).deletingPathExtension
  }

  private static func fileName(_ suggested: String, extension ext: String?) -> String {
    var base = clean(suggested)
    if base.isEmpty { base = "File" }
    guard let ext, !ext.isEmpty, (base as NSString).pathExtension.lowercased() != ext.lowercased()
    else { return base }
    return "\(base).\(ext)"
  }

  /// A plain file name: no folders, no characters a file system refuses.
  private static func clean(_ name: String) -> String {
    let last = (name as NSString).lastPathComponent
    let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
    let parts = last.components(separatedBy: bad).joined(separator: "_")
    var trimmed = parts.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasPrefix(".") { trimmed.removeFirst() }
    return String(trimmed.prefix(120))
  }

  private static func unique(_ name: String, _ taken: inout Set<String>) -> String {
    var candidate = name
    var n = 1
    let base = (name as NSString).deletingPathExtension
    let ext = (name as NSString).pathExtension
    while taken.contains(candidate.lowercased()) {
      candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
      n += 1
    }
    taken.insert(candidate.lowercased())
    return candidate
  }

  /// Lets go of shares the app never took, e.g. when it wasn't opened.
  private static func forgetOld(in root: URL) {
    let manager = FileManager.default
    let batches =
      (try? manager.contentsOfDirectory(
        at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
    for batch in batches {
      let made = (try? batch.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
      if Date().timeIntervalSince(made) > keepFor { try? manager.removeItem(at: batch) }
    }
  }
}
