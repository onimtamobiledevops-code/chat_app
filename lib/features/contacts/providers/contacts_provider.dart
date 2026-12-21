import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../auth/providers/auth_provider.dart';

/// One address book entry: a name and its phone numbers as stored.
typedef LocalContact = ({String name, List<String> numbers});

/// The phone's address book.
abstract class AddressBook {
  /// Asks for permission to read contacts if needed.
  Future<bool> requestAccess();

  /// Whether contacts may be read, without asking.
  Future<bool> hasAccess();

  Future<List<LocalContact>> read();

  /// Something in the address book changed. Only listened to once
  /// [hasAccess].
  Stream<void> get changes;
}

class DeviceAddressBook implements AddressBook {
  @override
  Future<bool> requestAccess() async =>
      _allows(await FlutterContacts.permissions.request(PermissionType.read));

  @override
  Future<bool> hasAccess() async =>
      _allows(await FlutterContacts.permissions.check(PermissionType.read));

  static bool _allows(PermissionStatus status) =>
      status == PermissionStatus.granted || status == PermissionStatus.limited;

  @override
  Stream<void> get changes => FlutterContacts.onDatabaseChange;

  @override
  Future<List<LocalContact>> read() async {
    final contacts = await FlutterContacts.getAll(
      properties: {ContactProperty.phone},
    );
    return [
      for (final contact in contacts)
        if (contact.phones.isNotEmpty)
          (
            name: contact.displayName ?? '',
            numbers: [for (final phone in contact.phones) phone.number],
          ),
    ];
  }
}

final addressBookProvider = Provider<AddressBook>((_) => DeviceAddressBook());

/// Every number in [contacts], once each, as stored.
List<String> addressBookNumbers(List<LocalContact> contacts) =>
    {for (final contact in contacts) ...contact.numbers}.toList();

/// Keeps the user's contacts on the server up to date (MOBILE_INTEGRATION
/// §6 "Contact discovery"). The address book's people on ChatWBee are
/// saved as the user's contacts, and only they see the user's statuses,
/// so it goes after each sign-in and again whenever it changes.
class ContactsSync {
  ContactsSync({
    required AddressBook addressBook,
    required Future<void> Function(List<String> numbers) send,
    required Future<bool> Function(Future<bool> Function() ask) whileAsking,
    this.settle = const Duration(seconds: 3),
  }) : _addressBook = addressBook,
       _send = send,
       _whileAsking = whileAsking;

  final AddressBook _addressBook;
  final Future<void> Function(List<String> numbers) _send;

  /// Runs the permission prompt without locking the app behind it.
  final Future<bool> Function(Future<bool> Function() ask) _whileAsking;

  /// A burst of address book changes is sent once, this long after the
  /// last.
  final Duration settle;

  /// What the server has: none yet after signing in.
  String? _sent;
  var _open = false;
  StreamSubscription<void>? _changes;
  Timer? _settling;

  /// One at a time, so a change during a send is sent after it.
  Future<void> _queue = Future.value();

  /// The app is open and ready: sends the address book unless the server
  /// already has it, then again whenever it changes, until [stop]. Only
  /// if contacts may already be read: it doesn't ask, see [allow].
  Future<void> start() {
    _open = true;
    return sync();
  }

  /// Asks for access if needed, e.g. before posting a status, which only
  /// the user's contacts see. Once allowed, the address book goes to the
  /// server in the background. Whether it was allowed.
  Future<bool> allow() async {
    final bool allowed;
    try {
      allowed = await _whileAsking(_addressBook.requestAccess);
    } on Object catch (e) {
      debugPrint('Asking for contacts failed: $e');
      return false;
    }
    if (allowed) unawaited(sync());
    return allowed;
  }

  /// Locked or signed out: no more sending till [start].
  void stop() {
    _open = false;
    _settling?.cancel();
    unawaited(_changes?.cancel());
    _changes = null;
  }

  /// Sends the address book unless the server already has it.
  Future<void> sync() => _queue = _queue.then((_) => _sync());

  /// [numbers] reached the server another way, e.g. from the contacts
  /// screen.
  void sent(List<String> numbers) => _sent = _key(numbers);

  Future<void> _sync() async {
    try {
      if (!_open || !await _addressBook.hasAccess()) return;
      _changes ??= _addressBook.changes.listen((_) {
        _settling?.cancel();
        _settling = Timer(settle, () {
          if (_open) unawaited(sync());
        });
      }, onError: (Object e) => debugPrint('Address book changes: $e'));
      final numbers = addressBookNumbers(await _addressBook.read());
      final key = _key(numbers);
      if (numbers.isEmpty || key == _sent) return;
      await _send(numbers);
      _sent = key;
    } on Object catch (e) {
      debugPrint('Sending the address book failed: $e');
    }
  }

  static String _key(List<String> numbers) =>
      (numbers.toSet().toList()..sort()).join('\n');
}

/// One for each user: a new sign-in sends the address book again.
final contactsSyncProvider = Provider<ContactsSync>((ref) {
  ref.watch(authProvider.select((auth) => auth.value?.user.id));
  final profiles = ref.watch(profileRepositoryProvider);
  final auth = ref.read(authProvider.notifier);
  final sync = ContactsSync(
    addressBook: ref.watch(addressBookProvider),
    send: profiles.matchContacts,
    whileAsking: auth.keepUnlockedWhile,
  );
  ref.onDispose(sync.stop);
  return sync;
});

sealed class ContactsResult {
  const ContactsResult();
}

/// The user didn't allow reading contacts.
class ContactsDenied extends ContactsResult {
  const ContactsDenied();
}

class ContactsFound extends ContactsResult {
  /// Sorted by name.
  final List<ContactMatch> contacts;

  const ContactsFound(this.contacts);
}

/// The address book's people who are on ChatWBee (MOBILE_INTEGRATION §6
/// "Contact discovery"), shown with their names from the address book.
final contactsProvider = FutureProvider.autoDispose<ContactsResult>((
  ref,
) async {
  final addressBook = ref.watch(addressBookProvider);
  final sync = ref.read(contactsSyncProvider);
  // The permission prompt can take the app to the background on Android.
  final allowed = await ref
      .read(authProvider.notifier)
      .keepUnlockedWhile(addressBook.requestAccess);
  if (!allowed) return const ContactsDenied();

  final local = await addressBook.read();
  final nameOf = <String, String>{
    for (final contact in local)
      for (final number in contact.numbers)
        if (contact.name.trim().isNotEmpty) number: contact.name.trim(),
  };
  final numbers = nameOf.keys.toList()
    ..addAll([
      for (final contact in local)
        for (final number in contact.numbers)
          if (!nameOf.containsKey(number)) number,
    ]);
  if (numbers.isEmpty) return const ContactsFound([]);

  final unique = numbers.toSet().toList();
  final matches = await ref
      .read(profileRepositoryProvider)
      .matchContacts(unique);
  sync.sent(unique);
  final contacts =
      [
        for (final (user, matched) in matches)
          ContactMatch(
            user,
            localName: matched
                .map((n) => nameOf[n])
                .whereType<String>()
                .firstOrNull,
          ),
      ]..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
  return ContactsFound(contacts);
});

/// The phone number typed or pasted as [text], without the spaces, brackets
/// and dashes in it, nor the invisible marks a copied one can carry. Null
/// if it's something else, e.g. a name.
String? numberIn(String text) {
  final number = text.replaceAll(
    RegExp(r'[\s().\-\u2010-\u2015\u200e\u200f\u202a-\u202e\u2066-\u2069]'),
    '',
  );
  return RegExp(r'^\+?\d+$').hasMatch(number) ? number : null;
}

/// Whether [number], as [numberIn] gives it, is long enough to be somebody's.
bool isWholeNumber(String number) => number.replaceFirst('+', '').length >= 9;

/// The digits of [number] as they are in a user id, e.g. "+94771234567":
/// "0771234567", "0094771234567" and "+94771234567" are all in it.
String numberDigits(String number) =>
    number.replaceFirst(RegExp(r'^\+?0*'), '');

/// Who on ChatWBee has a number that isn't in the address book; null if
/// nobody. Asked once the user has stopped typing.
final numberLookupProvider = FutureProvider.autoDispose.family<User?, String>((
  ref,
  number,
) async {
  final typed = Completer<void>();
  final timer = Timer(const Duration(milliseconds: 500), typed.complete);
  ref.onDispose(timer.cancel);
  await typed.future;
  return ref.read(profileRepositoryProvider).findByNumber(number);
}, retry: (_, _) => null);
