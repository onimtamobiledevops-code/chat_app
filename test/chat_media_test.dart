import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/view/chat_media_screen.dart';
import 'package:flutter_test/flutter_test.dart';

MessageAttachment _file(AttachmentKind kind, {bool canOpen = true}) =>
    MessageAttachment(
      kind: kind,
      id: 'a',
      url: canOpen ? '/u/a' : null,
      key: canOpen ? 'k' : null,
      digest: canOpen ? 'd' : null,
      fileName: 'a',
    );

var _n = 0;
Message _message({
  String text = '',
  MessageAttachment? attachment,
  MessageKind kind = MessageKind.text,
  ViewOnce? viewOnce,
}) => Message(
  id: 'm${_n++}',
  text: text,
  time: DateTime(2026, 12, 1).add(Duration(minutes: _n)),
  isMe: false,
  attachment: attachment,
  kind: kind,
  viewOnce: viewOnce,
);

void main() {
  test("a chat's files and links, each kind apart, newest first", () {
    final photo = _message(attachment: _file(AttachmentKind.image));
    final video = _message(attachment: _file(AttachmentKind.video));
    final doc = _message(attachment: _file(AttachmentKind.file));
    final voice = _message(attachment: _file(AttachmentKind.voice));
    final audio = _message(attachment: _file(AttachmentKind.audio));
    final link = _message(text: 'Menu at www.example.com/menu and x.com');
    final captioned = _message(
      text: 'https://ballys.lk',
      attachment: _file(AttachmentKind.image),
    );
    final newer = _message(attachment: _file(AttachmentKind.image));
    final media = ChatMedia.of([
      photo,
      video,
      doc,
      voice,
      audio,
      link,
      _message(text: 'No link here'),
      captioned,
      newer,
    ]);
    expect(media.photos, [newer, captioned, photo]);
    expect(media.videos, [video]);
    expect(media.docs, [doc]);
    expect(media.voice, [audio, voice]);
    expect([for (final l in media.links) l.message], [captioned, link]);
    expect(media.links.last.url, Uri.parse('https://www.example.com/menu'));
    expect(media.count, 3 + 1 + 1 + 2 + 2);
  });

  test("not what can't be read or opened here", () {
    final media = ChatMedia.of([
      _message(
        attachment: _file(AttachmentKind.image),
        kind: MessageKind.deleted,
      ),
      _message(text: 'www.example.com', kind: MessageKind.locked),
      _message(
        attachment: _file(AttachmentKind.image),
        viewOnce: const ViewOnce(),
      ),
      _message(attachment: _file(AttachmentKind.file, canOpen: false)),
    ]);
    expect(media.count, 0);
  });

  test("a month's heading, as on WhatsApp", () {
    final now = DateTime(2026, 12, 18);
    expect(mediaMonth(DateTime(2026, 12, 1), now: now), 'This month');
    expect(mediaMonth(DateTime(2026, 11, 30), now: now), 'November');
    expect(mediaMonth(DateTime(2025, 12, 5), now: now), 'December 2025');
  });
}
