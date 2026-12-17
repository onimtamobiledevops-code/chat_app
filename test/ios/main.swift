import Foundation

// Runs the Notification Service Extension's code on this Mac, for
// test/ios_notification_test.dart: JSON in, JSON out.

func main() throws {
  let input =
    try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile())
    as! [String: Any]

  let read = (input["messages"] as! [[String: Any]]).map { message -> [String: Any] in
    do {
      let data = try SignalReader(keys: message["keys"] as! [String: Any]).open(
        type: message["type"] as! String,
        content: Data(base64Encoded: message["content"] as! String)!,
        sender: message["sender"] as! String, device: message["device"] as! Int)
      return ["text": String(decoding: data, as: UTF8.self)]
    } catch {
      return ["error": "\(error)"]
    }
  }

  let previews = (input["previews"] as! [[String: Any]]).map { preview -> Any in
    MessagePreview.of(
      payload: Data((preview["payload"] as! String).utf8), type: preview["type"] as? String)
      ?? NSNull()
  }

  let callKeys = (input["previews"] as! [[String: Any]]).map {
    MessagePreview.isCallKey(payload: Data(($0["payload"] as! String).utf8))
  }

  // A view once message's text, by its type.
  let viewOnce = ((input["viewOnceTypes"] as? [Any]) ?? []).map {
    MessagePreview.viewOnce($0 as? String)
  }

  let vault = input["vault"] as! [String: String]
  let keys = PushKeys.open(
    try Data(contentsOf: URL(fileURLWithPath: vault["file"]!)),
    key: Data(base64Encoded: vault["key"]!)!)

  let output: [String: Any] = [
    "messages": read,
    "texts": (input["texts"] as! [String]).map(MessagePreview.plainText),
    "previews": previews,
    "callKeys": callKeys,
    "viewOnce": viewOnce,
    "vault": keys ?? NSNull(),
  ]
  FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: output))
}

try main()
