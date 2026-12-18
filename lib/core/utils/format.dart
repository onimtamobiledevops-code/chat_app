import 'package:flutter/material.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatClock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

String formatChatTime(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;

  if (diff == 0) return formatClock(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return _weekdays[t.weekday - 1];
  return '${t.day}/${t.month}/${t.year % 100}';
}

/// A day and time that may be ahead, e.g. "Sat 19 Dec, 10:00 PM".
String formatDateTime(DateTime t) =>
    '${_weekdays[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}, '
    '${formatClock(t)}';

String formatDayHeader(DateTime t) {
  final label = formatChatTime(t);
  return label.contains(':') ? 'Today' : label;
}

/// E.g. "820 KB" or "3.4 MB".
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// A document's details as WhatsApp writes them under its name, e.g.
/// "3 pages • 556 KB • PDF".
String documentDetails({String? fileName, int? size, int? pages}) {
  final name = fileName ?? '';
  final dot = name.lastIndexOf('.');
  final type = dot > 0 && name.length - dot <= 6
      ? name.substring(dot + 1).toUpperCase()
      : '';
  return [
    if (pages != null && pages > 0) '$pages ${pages == 1 ? 'page' : 'pages'}',
    if (size != null) formatBytes(size),
    if (type.isNotEmpty) type,
  ].join(' • ');
}

/// E.g. "0:07" or "12:30".
String formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// A time limit in words, in the largest unit that fits it exactly: "1
/// hour", "90 minutes" or "2 days".
String formatMinutes(int minutes) {
  final (count, unit) = switch (minutes) {
    _ when minutes > 0 && minutes % (24 * 60) == 0 => (
      minutes ~/ (24 * 60),
      'day',
    ),
    _ when minutes > 0 && minutes % 60 == 0 => (minutes ~/ 60, 'hour'),
    _ => (minutes, 'minute'),
  };
  return '$count $unit${count == 1 ? '' : 's'}';
}

/// WhatsApp's "last seen": "last seen today at 9:41 AM", "… yesterday at
/// …", or "… on 3/12/26". [now] is for tests.
String formatLastSeen(DateTime t, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final days = today.difference(DateUtils.dateOnly(t)).inDays;
  if (days <= 0) return 'last seen today at ${formatClock(t)}';
  if (days == 1) return 'last seen yesterday at ${formatClock(t)}';
  return 'last seen on ${t.day}/${t.month}/${t.year % 100}';
}

/// When a status was posted, as WhatsApp writes it: "Just now",
/// "12 minutes ago", "Today, 9:41 AM" or "Yesterday, 9:41 AM".
String formatStatusTime(DateTime t, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final minutes = at.difference(t).inMinutes;
  if (minutes < 1) return 'Just now';
  if (minutes < 60) {
    return '$minutes ${minutes == 1 ? 'minute' : 'minutes'} ago';
  }
  final days = DateUtils.dateOnly(at).difference(DateUtils.dateOnly(t)).inDays;
  return '${days <= 0 ? 'Today' : 'Yesterday'}, ${formatClock(t)}';
}

/// A phone number as people write it: "+94 77 123 4567" for a Sri Lankan
/// mobile, otherwise as it is.
String formatPhone(String number) {
  final parts = RegExp(r'^\+94(\d{2})(\d{3})(\d{4})$').firstMatch(number);
  if (parts == null) return number;
  return '+94 ${parts[1]} ${parts[2]} ${parts[3]}';
}
