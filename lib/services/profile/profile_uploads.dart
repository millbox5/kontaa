import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/features/auth/cloud_account_repository.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

/// Signatures and the school letterhead are saved on this computer first and
/// sent to the school server when it can be reached. These flags remember
/// what is still waiting, so a change made offline goes up after the next
/// successful sync.
class ProfileUploads {
  ProfileUploads._();

  static const String _signaturePrefix = 'pending.signature.';
  static const String _letterhead = 'pending.letterhead';

  /// Saves [userId]'s signature here and tries to share it straight away.
  /// Returns null when the server has it, else why it is still waiting.
  static Future<String?> saveSignature(
    AppData data,
    CloudAccountRepository accounts, {
    required String userId,
    required String? signature,
  }) async {
    await data.users.setSignature(userId, signature);
    await data.school.putSetting('$_signaturePrefix$userId', '1');
    return _sendSignature(data, accounts, userId);
  }

  /// Marks the letterhead as changed and tries to share it straight away.
  static Future<String?> letterheadChanged(
    AppData data,
    CloudAccountRepository accounts,
  ) async {
    await data.school.putSetting(_letterhead, '1');
    return _sendLetterhead(data, accounts);
  }

  /// Sends whatever is still waiting. Called after a successful sync.
  static Future<void> flush(
    AppData data,
    CloudAccountRepository accounts,
  ) async {
    try {
      final me = await data.school.setting(AuthStorageKeys.userId) ?? '';
      if (me.isNotEmpty &&
          await data.school.setting('$_signaturePrefix$me') != null) {
        await _sendSignature(data, accounts, me);
      }
      if (await data.school.setting(_letterhead) != null) {
        await _sendLetterhead(data, accounts);
      }
    } on Object catch (error) {
      AppLogger.debug('Profile uploads will retry later: $error');
    }
  }

  static Future<String?> _sendSignature(
    AppData data,
    CloudAccountRepository accounts,
    String userId,
  ) async {
    // The server stores a signature for the account that sends it, so only
    // the signed-in person's own signature can go up from here.
    final me = await data.school.setting(AuthStorageKeys.userId) ?? '';
    if (me != userId) {
      return 'It will be shared the next time you sign in with your email.';
    }
    final user = await data.users.findById(userId);
    if (user == null) return 'That account no longer exists.';
    final failure = await accounts.uploadSignature(user.signature ?? '');
    if (failure == null) {
      await data.school.removeSetting('$_signaturePrefix$userId');
    }
    return failure;
  }

  static Future<String?> _sendLetterhead(
    AppData data,
    CloudAccountRepository accounts,
  ) async {
    final school = await data.school.current();
    if (school == null) return 'Finish the school setup first.';
    final failure = await accounts.uploadLetterhead(school);
    if (failure == null) await data.school.removeSetting(_letterhead);
    return failure;
  }
}
