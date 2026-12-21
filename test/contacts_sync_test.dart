import 'dart:async';

import 'package:chat_app/features/contacts/providers/contacts_provider.dart';
import 'package:flutter_test/flutter_test.dart';

class _AddressBook implements AddressBook {
  _AddressBook(this.contacts);

  List<LocalContact> contacts;
  var allowed = true;
  var asked = 0;
  final changed = StreamController<void>.broadcast();

  @override
  Future<bool> requestAccess() async {
    asked++;
    return allowed;
  }

  @override
  Future<bool> hasAccess() async => allowed;

  @override
  Future<List<LocalContact>> read() async => contacts;

  @override
  Stream<void> get changes => changed.stream;
}

void main() {
  test('reads a phone number however it is typed or copied', () {
    for (final (text, number) in [
      ('077 123 4568', '0771234568'),
      (' +94 (77) 123-4568 ', '+94771234568'),
      ('077\u2011123.4568', '0771234568'),
      ('\u202a+94\u00a077 123 4568\u202c', '+94771234568'), // copied
      ('', null),
      ('+', null),
      ('Nimal', null),
      ('Nimal 2', null),
      ('77+1234567', null),
    ]) {
      expect(numberIn(text), number, reason: text);
    }
    expect(isWholeNumber('07712345'), isFalse);
    expect(isWholeNumber('+94771234'), isFalse);
    expect(isWholeNumber('0771234568'), isTrue);
    for (final written in ['0771234568', '0094771234568', '+94771234568']) {
      expect('+94771234568', contains(numberDigits(written)));
    }
  });

  late _AddressBook book;
  late List<List<String>> sent;
  late ContactsSync sync;
  var failing = false;

  setUp(() {
    book = _AddressBook([
      (name: 'Nimal', numbers: ['077 123 4568', '+94 77 123 4568']),
      (name: 'Ann', numbers: ['077 123 4568']), // shared: sent once
    ]);
    sent = [];
    failing = false;
    sync = ContactsSync(
      addressBook: book,
      send: (numbers) async {
        if (failing) throw Exception('offline');
        sent.add(numbers);
      },
      whileAsking: (ask) => ask(),
      settle: const Duration(milliseconds: 20),
    );
  });

  tearDown(() => sync.stop());

  Future<void> settled() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test(
    'sends the address book once after signing in, without asking',
    () async {
      await sync.start();
      expect(book.asked, 0);
      expect(sent, [
        ['077 123 4568', '+94 77 123 4568'],
      ]);

      // Locked and unlocked again: nothing new to send.
      sync.stop();
      await sync.start();
      expect(sent, hasLength(1));
    },
  );

  test('asks only when told to, e.g. before posting a status', () async {
    book.allowed = false;
    await sync.start();
    expect(book.asked, 0);
    expect(sent, isEmpty);

    expect(await sync.allow(), isFalse);
    expect(book.asked, 1);
    book.allowed = true; // allowed this time
    expect(await sync.allow(), isTrue);
    await sync.sync(); // the background send is queued before this one
    expect(sent, hasLength(1));
  });

  test(
    'sends it again when the address book changes, once per burst',
    () async {
      await sync.start();
      book.contacts = [
        ...book.contacts,
        (name: 'Sam', numbers: ['+44 7700 900123']),
      ];
      book.changed
        ..add(null)
        ..add(null)
        ..add(null);
      await settled();
      expect(sent, hasLength(2));
      expect(sent.last, contains('+44 7700 900123'));

      // A change that leaves the numbers as they were sends nothing.
      book.changed.add(null);
      await settled();
      expect(sent, hasLength(2));
    },
  );

  test('nothing without access, and no changes listened to', () async {
    book.allowed = false;
    await sync.start();
    expect(sent, isEmpty);
    expect(book.changed.hasListener, isFalse);
  });

  test('changes while locked wait for the next unlock', () async {
    await sync.start();
    sync.stop();
    expect(book.changed.hasListener, isFalse);
    book.contacts = [
      (name: 'Sam', numbers: ['+44 7700 900123']),
    ];
    book.changed.add(null);
    await settled();
    expect(sent, hasLength(1));

    await sync.start();
    expect(sent.last, ['+44 7700 900123']);
  });

  test(
    'a failed send is tried again; one from the contacts screen counts',
    () async {
      failing = true;
      await sync.start();
      expect(sent, isEmpty);
      failing = false;
      await sync.sync();
      expect(sent, hasLength(1));

      book.contacts = [
        (name: 'Sam', numbers: ['+44 7700 900123']),
      ];
      sync.sent(['+44 7700 900123']); // the contacts screen sent it
      await sync.sync();
      expect(sent, hasLength(1));
    },
  );
}
