import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/crypto/attachment_crypto.dart';
import '../../core/network/api_client.dart';
import '../models/models.dart';

/// Attachments (MOBILE_INTEGRATION §9): encrypted on this device before
/// upload, and checked and decrypted after download. Files are kept in
/// the app's private storage, one folder per message.
class AttachmentRepository {
  AttachmentRepository(
    this._api, {
    Future<Directory> Function()? root,
    Future<Directory> Function()? briefRoot,
  }) : _root = root ?? _defaultRoot,
       _briefRoot = briefRoot ?? _defaultBriefRoot;

  final ApiClient _api;
  final Future<Directory> Function() _root;

  /// For a view once video or voice message while it plays: the phone's
  /// temporary files, never backed up, emptied as soon as it's closed.
  final Future<Directory> Function() _briefRoot;

  /// Per file, as the server allows.
  static const maxBytes = 25 * 1024 * 1024;

  static Future<Directory> _defaultRoot() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/attachments');

  static Future<Directory> _defaultBriefRoot() async =>
      Directory('${(await getTemporaryDirectory()).path}/view-once');

  Future<Directory> _folder(String messageId) async =>
      Directory('${(await _root()).path}/${_safe(messageId)}');

  /// Keeps a picked or recorded file for the message [messageId], which
  /// is about to be sent. Returns where it was put.
  Future<String> keep(
    String messageId,
    String fileName,
    Uint8List bytes,
  ) async {
    final folder = await _folder(messageId);
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);
    final file = File('${folder.path}/${_safe(fileName)}');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Encrypts the file of [attachment] and uploads it to [chatId]. Voice
  /// notes go to `/voice` with their length. Returns it with its
  /// `attachmentId`, URL, key and digest, ready to send.
  Future<MessageAttachment> upload(
    String chatId,
    MessageAttachment attachment,
  ) async {
    final (size, encrypted) = await _encrypt(attachment);
    final isVoice = attachment.kind == AttachmentKind.voice;
    final body = await _api.postMultipart(
      '/chats/${pathSegment(chatId)}/${isVoice ? 'voice' : 'upload'}',
      files: [_blob('file', encrypted)],
      fields: isVoice
          ? {'duration': '${(attachment.durationSeconds ?? 1).clamp(1, 86400)}'}
          : {'kind': attachment.kind.name},
    );
    final uploaded = (body['attachment'] as Map?)?.cast<String, dynamic>();
    final id = (body['attachmentId'] ?? _idOf(uploaded)) as String?;
    if (id == null) throw const ApiException("The file couldn't be uploaded.");
    return _uploaded(attachment, id, uploaded, size, encrypted);
  }

  /// Most files in one `/upload/multiple`, as the server allows.
  static const maxFilesAtOnce = 5;

  /// Most bytes in one `/upload/multiple`. The server takes 100 MB, but
  /// they're all in memory at once, twice (plain and encrypted).
  static const maxBytesAtOnce = 40 * 1024 * 1024;

  /// Encrypts several files and uploads them in one request
  /// (`/upload/multiple`, MOBILE_INTEGRATION §9). Returns them in the
  /// same order, ready to send. Not for voice notes.
  Future<List<MessageAttachment>> uploadAll(
    String chatId,
    List<MessageAttachment> attachments,
  ) async {
    if (attachments.length <= 1) {
      return [
        for (final attachment in attachments) await upload(chatId, attachment),
      ];
    }
    if (attachments.length > maxFilesAtOnce) {
      throw ArgumentError.value(
        attachments.length,
        'attachments',
        'at most $maxFilesAtOnce at once',
      );
    }
    final encrypted = [
      for (final attachment in attachments) await _encrypt(attachment),
    ];
    final body = await _api.postMultipart(
      '/chats/${pathSegment(chatId)}/upload/multiple',
      files: [
        for (final (_, blob) in encrypted) _blob('files', blob),
        // Repeated, in the same order: parts without a file name are
        // fields to the server.
        for (final attachment in attachments)
          http.MultipartFile.fromString('kinds', attachment.kind.name),
      ],
    );
    final uploaded = [
      for (final entry in body['attachments'] as List? ?? const [])
        if (entry is Map) entry.cast<String, dynamic>(),
    ];
    final ids = [for (final entry in uploaded) _idOf(entry)];
    if (ids.length != attachments.length || ids.contains(null)) {
      throw const ApiException("The files couldn't be uploaded.");
    }
    return [
      for (var i = 0; i < attachments.length; i++)
        _uploaded(
          attachments[i],
          ids[i]!,
          uploaded[i],
          encrypted[i].$1,
          encrypted[i].$2,
        ),
    ];
  }

  /// The file of [attachment], read from this device and encrypted, and
  /// its plain size.
  Future<(int, EncryptedAttachment)> _encrypt(
    MessageAttachment attachment,
  ) async {
    final path = attachment.localPath;
    if (path == null) throw const ApiException('The file is missing.');
    final bytes = await File(path).readAsBytes();
    if (bytes.length > maxBytes) {
      throw const ApiException('Files can be up to 25 MB.');
    }
    return (bytes.length, await AttachmentCrypto.encrypt(bytes));
  }

  static http.MultipartFile _blob(String field, EncryptedAttachment file) =>
      http.MultipartFile.fromBytes(
        field,
        file.blob,
        filename: 'attachment.bin',
        contentType: MediaType('application', 'octet-stream'),
      );

  static String? _idOf(Map<String, dynamic>? uploaded) =>
      (uploaded?['attachmentId'] ?? uploaded?['id']) as String?;

  static MessageAttachment _uploaded(
    MessageAttachment attachment,
    String id,
    Map<String, dynamic>? uploaded,
    int size,
    EncryptedAttachment encrypted,
  ) => attachment.copyWith(
    id: id,
    url: uploaded?['url'] as String?,
    size: size,
    key: base64Encode(encrypted.key),
    digest: base64Encode(encrypted.digest),
  );

  /// The file of [attachment] in the message [messageId]: already on this
  /// device, or downloaded, checked against its digest and decrypted.
  Future<File> open(String messageId, MessageAttachment attachment) async {
    final local = attachment.localPath;
    if (local != null && await File(local).exists()) return File(local);
    final kept = await existing(messageId);
    if (kept != null) return kept;

    return File(
      await keep(
        messageId,
        attachment.fileName ?? _defaultName(attachment),
        await download(attachment),
      ),
    );
  }

  /// What [open] gets, read whole, e.g. to post a chat's photo as a status.
  Future<Uint8List> read(String messageId, MessageAttachment attachment) async =>
      (await open(messageId, attachment)).readAsBytes();

  /// The file of [attachment], downloaded, checked against its digest and
  /// decrypted, in memory only: for a view once message.
  Future<Uint8List> download(MessageAttachment attachment) async {
    final url = attachment.url;
    final key = attachment.key;
    final digest = attachment.digest;
    if (url == null || key == null || digest == null) {
      throw const AttachmentCryptoException(
        "This file can't be opened on this device.",
      );
    }
    final blob = await _api.download(url);
    return AttachmentCrypto.decrypt(
      blob,
      key: base64Decode(key),
      digest: base64Decode(digest),
    );
  }

  /// [bytes] of a view once video or voice message as a file, for the
  /// player, until [dropBrief].
  Future<File> holdBriefly(
    String messageId,
    MessageAttachment attachment,
    Uint8List bytes,
  ) async {
    final folder = Directory(
      '${(await _briefRoot()).path}/${_safe(messageId)}',
    );
    await folder.create(recursive: true);
    final file = File(
      '${folder.path}/${_safe(attachment.fileName ?? _defaultName(attachment))}',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// At start: a view once video or voice message left behind when the
  /// app was closed while it played.
  static Future<void> dropBriefLeftovers() async {
    try {
      final root = await _defaultBriefRoot();
      if (await root.exists()) await root.delete(recursive: true);
    } on Object catch (e) {
      debugPrint('View once files stayed: $e');
    }
  }

  /// Deletes what [holdBriefly] wrote: [messageId]'s, or all of it.
  Future<void> dropBrief([String? messageId]) async {
    final root = await _briefRoot();
    final folder = messageId == null
        ? root
        : Directory('${root.path}/${_safe(messageId)}');
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  /// The file kept for [messageId], if any.
  Future<File?> existing(String messageId) async {
    final folder = await _folder(messageId);
    if (!await folder.exists()) return null;
    await for (final entry in folder.list()) {
      if (entry is File) return entry;
    }
    return null;
  }

  /// Deletes the file of a message deleted for good, or hidden.
  Future<void> forget(String messageId) async {
    final folder = await _folder(messageId);
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  /// On logout: every attachment on this device.
  Future<void> wipe() async {
    final root = await _root();
    if (await root.exists()) await root.delete(recursive: true);
    await dropBrief();
  }

  static String _defaultName(MessageAttachment attachment) =>
      switch (attachment.kind) {
        AttachmentKind.image => 'photo.jpg',
        AttachmentKind.video => 'video.mp4',
        AttachmentKind.voice => 'voice.m4a',
        AttachmentKind.audio => 'audio.m4a',
        AttachmentKind.file => 'file',
      };

  /// A name that stays inside its folder.
  static String _safe(String name) {
    final cleaned = name.replaceAll(RegExp(r'[/\\:\x00]'), '_').trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return 'file';
    return cleaned.length > 120
        ? cleaned.substring(cleaned.length - 120)
        : cleaned;
  }
}

final attachmentRepositoryProvider = Provider<AttachmentRepository>(
  (ref) => AttachmentRepository(ref.watch(apiClientProvider)),
);

/// The MIME type of a file, from its name.
String mimeTypeOf(String fileName) {
  final extension = fileName.contains('.')
      ? fileName.split('.').last.toLowerCase()
      : '';
  return switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    '3gp' => 'video/3gpp',
    'm4a' => 'audio/mp4',
    'aac' => 'audio/aac',
    'mp3' => 'audio/mpeg',
    'ogg' => 'audio/ogg',
    'wav' => 'audio/wav',
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' =>
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'txt' => 'text/plain',
    'csv' => 'text/csv',
    'zip' => 'application/zip',
    _ => 'application/octet-stream',
  };
}

/// What kind of attachment a file of [mime] type is sent as.
AttachmentKind attachmentKindOf(String mime) {
  if (mime.startsWith('image/')) return AttachmentKind.image;
  if (mime.startsWith('video/')) return AttachmentKind.video;
  if (mime.startsWith('audio/')) return AttachmentKind.audio;
  return AttachmentKind.file;
}
