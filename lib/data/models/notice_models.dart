import '../../core/utils/format.dart';

/// How a notice looks: blue, amber, red and green.
enum NoticeSeverity { info, warning, critical, success }

/// A banner an admin switched on for this app, e.g. planned maintenance or
/// an update (MOBILE_INTEGRATION, App notices).
class AppNotice {
  const AppNotice({
    required this.id,
    required this.severity,
    required this.title,
    required this.message,
    this.link,
    this.linkLabel = defaultLinkLabel,
  });

  static const defaultLinkLabel = 'Open';

  final int id;
  final NoticeSeverity severity;
  final String title;

  /// With the times filled in, in the phone's time zone.
  final String message;

  /// Only ever `http` or `https`.
  final Uri? link;
  final String linkLabel;

  /// `null` when there's nothing in it to show.
  static AppNotice? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = _text(json['title']);
    final message = _text(json['message'])
        .replaceAll('{start}', _time(json['startsAt']))
        .replaceAll('{end}', _time(json['endsAt']));
    if (id is! num || (title.isEmpty && message.isEmpty)) return null;
    final label = _text(json['linkLabel']);
    return AppNotice(
      id: id.toInt(),
      severity: NoticeSeverity.values.firstWhere(
        (severity) => severity.name == json['severity'],
        orElse: () => NoticeSeverity.info,
      ),
      title: title,
      message: message,
      link: _link(json['linkUrl']),
      linkLabel: label.isEmpty ? defaultLinkLabel : label,
    );
  }

  /// The notices in an answer from `GET /notices`, in the server's order.
  static List<AppNotice> listFrom(Map<String, dynamic> json) => [
    if (json['notices'] case final List notices)
      for (final notice in notices)
        if (notice is Map<String, dynamic>) ?fromJson(notice),
  ];

  static String _text(Object? value) => value is String ? value.trim() : '';

  /// Kept on one line. A notice whose time isn't set says so, rather than
  /// "{start}".
  static String _time(Object? value) {
    final at = value is String ? DateTime.tryParse(value) : null;
    return at == null
        ? 'a time to be announced'
        : formatDateTime(at.toLocal()).replaceAll(' ', '\u00A0');
  }

  static Uri? _link(Object? value) {
    final uri = Uri.tryParse(_text(value));
    return uri != null &&
            (uri.isScheme('http') || uri.isScheme('https')) &&
            uri.host.isNotEmpty
        ? uri
        : null;
  }

  @override
  bool operator ==(Object other) =>
      other is AppNotice &&
      other.id == id &&
      other.severity == severity &&
      other.title == title &&
      other.message == message &&
      other.link == link &&
      other.linkLabel == linkLabel;

  @override
  int get hashCode =>
      Object.hash(id, severity, title, message, link, linkLabel);
}
