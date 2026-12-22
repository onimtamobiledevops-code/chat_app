import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/calls/view/call_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const nimal = User(
    id: '+94771234568',
    name: 'Nimal',
    photoUrl: 'https://example.com/nimal.jpg',
  );
  const known = {'+94771234568': nimal};

  group("who's on a call, for their name and photo", () {
    test('by their user id', () {
      expect(
        identify(identity: '+94771234568', name: 'N', known: known),
        nimal,
      );
    });

    test('by the phone number in an identity for one device', () {
      for (final identity in [
        '+94771234568:2',
        '+94771234568_2',
        '94771234568',
        'user-+94771234568',
      ]) {
        expect(
          identify(identity: identity, name: '', known: known).photoUrl,
          nimal.photoUrl,
          reason: identity,
        );
      }
    });

    test("by the user id or photo in the room's metadata", () {
      expect(
        identify(
          identity: 'abc',
          name: '',
          metadata: '{"userId": "+94771234568"}',
          known: known,
        ),
        nimal,
      );
      final stranger = identify(
        identity: '+94770000000',
        name: 'Kasun',
        attributes: const {'profileImageUrl': 'https://example.com/k.jpg'},
        known: known,
      );
      expect(stranger.id, '+94770000000');
      expect(stranger.name, 'Kasun');
      expect(stranger.photoUrl, 'https://example.com/k.jpg');
    });

    test('by name when nothing else tells, if only one has it', () {
      expect(identify(identity: 'abc', name: 'Nimal', known: known), nimal);
      final two = {
        ...known,
        '+94770000001': const User(id: '+94770000001', name: 'Nimal'),
      };
      final unsure = identify(identity: 'abc', name: 'Nimal', known: two);
      expect(unsure.id, 'abc');
      expect(unsure.photoUrl, isNull);
    });

    test('nobody known: the name LiveKit gives, or the number', () {
      final user = identify(identity: '+94770000002', name: '', known: known);
      expect(user.id, '+94770000002');
      expect(user.name, '+94770000002');
    });
  });
}
