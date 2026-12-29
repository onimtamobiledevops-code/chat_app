import Flutter
import Foundation

/// What other apps shared with ChatWBee, as the share extension keeps it
/// in the app group (ShareExtension/ShareViewController.swift), for Dart
/// to take (`chatwbee/shared_in`, lib/features/share_in):
/// `{files: [{path, name, mime, size}], text, tooBig, at}`.
enum SharedInbox {
  /// What the share extension opens the app with.
  static let scheme = "chatwbee-share"
  static let appGroup = "group.com.ballys.chatApp"

  static func listen(on messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: "chatwbee/shared_in", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "take": result(take())
      default: result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// The newest share, which is then no longer pending. Older ones that
  /// were never taken go.
  static func take() -> [String: Any]? {
    let manager = FileManager.default
    guard
      let root = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
        .appendingPathComponent("SharedIn", isDirectory: true),
      let batches = try? manager.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil)
    else { return nil }
    var newest: (folder: URL, manifest: [String: Any], at: Int64)?
    for batch in batches {
      let file = batch.appendingPathComponent("share.json")
      guard
        let data = try? Data(contentsOf: file),
        let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }
      // Taken: not again.
      try? manager.removeItem(at: file)
      let at = (manifest["at"] as? NSNumber)?.int64Value ?? 0
      if let current = newest, current.at >= at {
        try? manager.removeItem(at: batch)
        continue
      }
      if let current = newest { try? manager.removeItem(at: current.folder) }
      newest = (batch, manifest, at)
    }
    guard let (folder, manifest, at) = newest else { return nil }
    let files: [[String: Any]] = (manifest["files"] as? [[String: Any]] ?? []).compactMap {
      file in
      guard let name = file["file"] as? String, !name.contains("/") else { return nil }
      var entry = file
      entry.removeValue(forKey: "file")
      entry["path"] = folder.appendingPathComponent(name).path
      return entry
    }
    return [
      "files": files,
      "text": manifest["text"] as? String ?? "",
      "tooBig": manifest["tooBig"] as? Int ?? 0,
      "at": at,
    ]
  }
}
