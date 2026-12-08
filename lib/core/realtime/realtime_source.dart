import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// A listener the Firestore rules turned away (`permission-denied`).
class RealtimeDenied implements Exception {
  const RealtimeDenied();

  @override
  String toString() => 'Firestore: permission denied';
}

/// The Firestore documents the server writes for the app to watch while
/// it's open (MOBILE_INTEGRATION §13). Timestamps come out as [DateTime].
abstract class RealtimeSource {
  /// Signs in to Firebase as [phone], unless it already is: with a custom
  /// token from [token]. `false` when there's no token (an empty app after
  /// a wrong PIN).
  Future<bool> signIn(String phone, Future<String?> Function() token);

  Future<void> signOut();

  /// The document at [path], `null` while there is none.
  Stream<Map<String, dynamic>?> document(String path);

  /// The documents in the collection at [path].
  Stream<List<Map<String, dynamic>>> collection(String path);
}

class FirestoreRealtime implements RealtimeSource {
  // Asked for when used, so building this needs no Firebase yet.
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  @override
  Future<bool> signIn(String phone, Future<String?> Function() token) async {
    final current = await _auth.currentUser?.getIdTokenResult();
    // The rules only take the server's token, with the number as a claim:
    // a Firebase phone sign-in isn't enough.
    if (current?.claims?['chatPhone'] == phone) return true;
    final custom = await token();
    if (custom == null || custom.isEmpty) return false;
    await _auth.signInWithCustomToken(custom);
    return true;
  }

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Stream<Map<String, dynamic>?> document(String path) => _denied(
    _firestore.doc(path).snapshots().map((snap) => _plain(snap.data())),
  );

  @override
  Stream<List<Map<String, dynamic>>> collection(String path) => _denied(
    _firestore
        .collection(path)
        .snapshots()
        .map((snap) => [for (final doc in snap.docs) _plain(doc.data()) ?? {}]),
  );

  static Stream<T> _denied<T>(Stream<T> stream) => stream.handleError(
    (Object e) => throw e is FirebaseException && e.code == 'permission-denied'
        ? const RealtimeDenied()
        : e,
  );

  static Map<String, dynamic>? _plain(Map<String, dynamic>? data) =>
      data?.map((key, value) => MapEntry(key, _value(value)));

  static Object? _value(Object? value) => switch (value) {
    Timestamp() => value.toDate(),
    Map() => {
      for (final entry in value.entries) '${entry.key}': _value(entry.value),
    },
    List() => [for (final item in value) _value(item)],
    _ => value,
  };
}
