import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_constants.dart';
import '../services/supabase_service.dart';

/// User closed the in-app Google account picker.
class GoogleSignInCancelled implements Exception {}

/// Query params for [AuthRepository.signInWithGoogle].
///
/// `prompt=select_account` is forwarded by Supabase Auth onto Google's
/// authorize URL. The PKCE code exchange then issues a new session. Its
/// access token carries `amr: [{method: oauth, timestamp: <unix seconds>}]`,
/// which is the evidence `delete-own-account` requires. Refreshing the
/// previous session does not move that timestamp.
Map<String, String>? googleOAuthQueryParams({required bool selectAccount}) {
  if (!selectAccount) return null;
  return const {'prompt': 'select_account'};
}

class AuthRepository {
  final _client = SupabaseService.client;

  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  Future<void> signUp({
    required String email,
    required String password,
    required String fullName,
    required String username,
  }) async {
    final res = await _client.auth.signUp(
      email: email,
      password: password,
      data: {'full_name': fullName, 'username': username, 'avatar_url': ''},
    );
    if (res.user == null) throw Exception('Sign up failed');
  }

  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    await _client.auth.signInWithPassword(email: email, password: password);
  }

  /// Opens Google account chooser in an in-app auth sheet, then
  /// exchanges the callback for a session before returning.
  ///
  /// supabase_flutter's [signInWithOAuth] forces the system browser for
  /// Google on Android. We build the URL ourselves and present it with
  /// ASWebAuthenticationSession / Chrome Auth Tab so the sheet closes
  /// and control returns to the app.
  Future<void> signInWithGoogle({bool selectAccount = false}) async {
    final res = await _client.auth.getOAuthSignInUrl(
      provider: OAuthProvider.google,
      redirectTo: AppConstants.oauthRedirectTo,
      queryParams: googleOAuthQueryParams(selectAccount: selectAccount),
    );

    late final String callback;
    try {
      callback = await FlutterWebAuth2.authenticate(
        url: res.url,
        callbackUrlScheme: AppConstants.oauthCallbackScheme,
      );
    } on PlatformException catch (e) {
      final code = e.code.toUpperCase();
      // Plugin versions differ on spelling / message wording.
      if (code == 'CANCELED' ||
          code == 'CANCELLED' ||
          code.contains('CANCEL') ||
          (e.message?.toLowerCase().contains('cancel') ?? false)) {
        throw GoogleSignInCancelled();
      }
      rethrow;
    }

    final trimmed = callback.trim();
    if (trimmed.isEmpty) {
      throw Exception('Google sign-in could not complete. Please try again.');
    }

    await _client.auth.getSessionFromUrl(Uri.parse(trimmed));
  }

  Future<void> signOut() => _client.auth.signOut();

  Future<void> resetPassword(String email) =>
      _client.auth.resetPasswordForEmail(email);

  Future<void> updateEmail(String newEmail) async {
    final res = await _client.auth.updateUser(
      UserAttributes(email: newEmail),
    );
    if (res.user == null) throw Exception('Failed to update email');
  }

  String? get currentEmail => _client.auth.currentUser?.email;

  /// True when the signed-in user has an email/password identity.
  bool get hasEmailPasswordIdentity {
    final user = _client.auth.currentUser;
    if (user == null) return false;
    final identities = user.identities;
    if (identities != null && identities.isNotEmpty) {
      return identities.any((i) => i.provider == 'email');
    }
    return user.appMetadata['provider'] == 'email';
  }

  /// True when the signed-in user is linked to Google OAuth.
  bool get hasGoogleIdentity {
    final user = _client.auth.currentUser;
    if (user == null) return false;
    final identities = user.identities;
    if (identities != null && identities.isNotEmpty) {
      return identities.any((i) => i.provider == 'google');
    }
    return user.appMetadata['provider'] == 'google';
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final email = _client.auth.currentUser?.email;
    if (email == null || email.isEmpty) {
      throw Exception('No email on this account.');
    }
    await _client.auth.signInWithPassword(
      email: email,
      password: currentPassword,
    );
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }

  Future<void> signOutOtherSessions() =>
      _client.auth.signOut(scope: SignOutScope.others);

  /// Deletes the caller's account via the `delete-own-account` Edge Function.
  /// - Email/password accounts send `{ password }` for server-side verification.
  /// - Google OAuth-only accounts re-authenticate with `prompt=select_account`
  ///   first. The access token sent to the server is the session from that
  ///   new grant, and deletion aborts if the user picks a different account.
  /// Clears the local session only after the server returns 2xx.
  Future<void> deleteAccount({String password = ''}) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You are not signed in.');
    }
    final originalUserId = user.id;
    final isEmailPassword = hasEmailPasswordIdentity;
    final isGoogleOnly = !isEmailPassword && hasGoogleIdentity;

    if (!isEmailPassword && !isGoogleOnly) {
      throw Exception('Unsupported account sign-in method for deletion.');
    }

    String? accessToken;
    Map<String, dynamic> body = const {};

    if (isEmailPassword) {
      if (user.email == null || user.email!.isEmpty) {
        throw Exception('No email on this account.');
      }
      if (password.isEmpty) {
        throw Exception('Enter your password.');
      }
      accessToken = _client.auth.currentSession?.accessToken;
      body = {'password': password};
    } else {
      await signInWithGoogle(selectAccount: true);
      final reauthUser = _client.auth.currentUser;
      if (reauthUser == null || reauthUser.id != originalUserId) {
        await _client.auth.signOut(scope: SignOutScope.local);
        throw Exception(
          'Signed in to a different account. Deletion cancelled.',
        );
      }
      accessToken = _client.auth.currentSession?.accessToken;
    }

    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Could not verify your session. Please try again.');
    }

    late final FunctionResponse response;
    try {
      response = await _client.functions.invoke(
        'delete-own-account',
        method: HttpMethod.post,
        headers: {'Authorization': 'Bearer $accessToken'},
        body: body,
      );
    } on FunctionException catch (e) {
      final details = e.details;
      final serverMessage =
          details is Map ? details['error']?.toString() : null;
      throw Exception(
        (serverMessage != null && serverMessage.trim().isNotEmpty)
            ? serverMessage
            : 'Could not delete account. Please try again.',
      );
    }
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      final serverMessage = data is Map ? data['error']?.toString() : null;
      throw Exception(
        (serverMessage != null && serverMessage.trim().isNotEmpty)
            ? serverMessage
            : 'Could not delete account. Please try again.',
      );
    }

    await _client.auth.signOut(scope: SignOutScope.local);
  }
}
