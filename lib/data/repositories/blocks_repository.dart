import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// The people the user blocked (MOBILE_INTEGRATION §6 "Blocking").
class BlocksRepository {
  BlocksRepository(this._api);

  final ApiClient _api;

  /// Newest first.
  Future<List<User>> blocked() async {
    final body = await _api.get('/blocks');
    return [
      for (final json in body['users'] as List? ?? const [])
        User.fromJson((json as Map).cast()),
    ];
  }

  /// Stops new messages and calls in the one-to-one chat with [userId],
  /// both ways. Groups aren't affected.
  Future<void> block(String userId) =>
      _api.post('/blocks', body: {'userId': userId});

  Future<void> unblock(String userId) =>
      _api.delete('/blocks/${pathSegment(userId)}');
}

final blocksRepositoryProvider = Provider<BlocksRepository>(
  (ref) => BlocksRepository(ref.watch(apiClientProvider)),
);
