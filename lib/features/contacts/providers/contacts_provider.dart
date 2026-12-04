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

  Future<List<LocalContact>> read();
}

class DeviceAddressBook implements AddressBook {
  @override
  Future<bool> requestAccess() async {
    final status = await FlutterContacts.permissions.request(
      PermissionType.read,
    );
    return status == PermissionStatus.granted ||
        status == PermissionStatus.limited;
  }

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

  final matches = await ref
      .read(profileRepositoryProvider)
      .matchContacts(numbers.toSet().toList());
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
