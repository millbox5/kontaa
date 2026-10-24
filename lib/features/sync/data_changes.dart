import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bumped whenever a sync run applies remote rows to the local database.
///
/// Screen data providers watch it so a background pull (periodic, realtime or
/// post-sign-in) fans out into a UI refresh without any screen knowing that
/// sync exists.
final dataVersionProvider = StateProvider<int>((ref) => 0);
