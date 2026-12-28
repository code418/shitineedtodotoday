import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'firebase_providers.dart';

/// Firestore's on-device copy of the owner's data.
abstract interface class LocalDataCache {
  /// Erases it. Only call with nobody signed in, so no screen is listening.
  Future<void> clear();
}

class FirestoreLocalDataCache implements LocalDataCache {
  FirestoreLocalDataCache(this._firestore);

  final FirebaseFirestore _firestore;

  @override
  Future<void> clear() async {
    // The cache can only be cleared while Firestore is stopped. The plugin
    // starts it again, with the same settings, on its next use.
    await _firestore.terminate();
    await _firestore.clearPersistence();
  }
}

final localDataCacheProvider = Provider<LocalDataCache>(
  (ref) => FirestoreLocalDataCache(ref.watch(firestoreProvider)),
);
