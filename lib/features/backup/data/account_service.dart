import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// The signed-in user.
class Account {
  const Account({required this.uid, this.email, this.usesPassword = false});
  final String uid;
  final String? email;

  /// Signed in with email and password (re-authentication asks for it).
  final bool usesPassword;
}

/// Why signing in (or deleting the account) failed; shown in the UI.
enum AccountError {
  cancelled,
  network,
  wrongCredentials,
  emailInUse,
  weakPassword,
  invalidEmail,
  tooManyRequests,
  unavailable,
  unknown,
}

class AccountException implements Exception {
  const AccountException(this.error, [this.detail]);
  final AccountError error;
  final Object? detail;
  @override
  String toString() => 'AccountException($error, $detail)';
}

abstract interface class AccountService {
  /// False when Firebase could not be set up (no accounts at all).
  bool get available;
  Account? get current;
  Stream<Account?> changes();
  Future<Account> signInWithGoogle();
  Future<Account> signInWithEmail(String email, String password);
  Future<Account> createAccount(String email, String password);
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();

  /// Deletes the Firebase user. Firebase asks for a recent sign-in first:
  /// Google users are asked to pick their account again, password users
  /// type their password ([askPassword]; null cancels).
  Future<void> deleteUser({required Future<String?> Function() askPassword});
}

/// Firebase Authentication with Google (Credential Manager) and email.
class FirebaseAccountService implements AccountService {
  bool _googleReady = false;

  @override
  bool get available {
    try {
      return Firebase.apps.isNotEmpty;
    } on Object {
      return false; // tests and builds without Firebase
    }
  }

  FirebaseAuth get _auth => FirebaseAuth.instance;

  static Account? _account(User? u) => u == null
      ? null
      : Account(
          uid: u.uid,
          email: u.email,
          usesPassword: u.providerData.any((p) => p.providerId == 'password'),
        );

  @override
  Account? get current => available ? _account(_auth.currentUser) : null;

  @override
  Stream<Account?> changes() =>
      available ? _auth.authStateChanges().map(_account) : Stream.value(null);

  Future<AuthCredential> _googleCredential() async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      // The web client id comes from google-services.json.
      await google.initialize();
      _googleReady = true;
    }
    try {
      final account = await google.authenticate();
      return GoogleAuthProvider.credential(
        idToken: account.authentication.idToken,
      );
    } on GoogleSignInException catch (e) {
      throw AccountException(
        e.code == GoogleSignInExceptionCode.canceled
            ? AccountError.cancelled
            : AccountError.unknown,
        e,
      );
    }
  }

  @override
  Future<Account> signInWithGoogle() => _guard(() async {
    final cred = await _auth.signInWithCredential(await _googleCredential());
    return _account(cred.user)!;
  });

  @override
  Future<Account> signInWithEmail(String email, String password) =>
      _guard(() async {
        final cred = await _auth.signInWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
        return _account(cred.user)!;
      });

  @override
  Future<Account> createAccount(String email, String password) =>
      _guard(() async {
        final cred = await _auth.createUserWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
        return _account(cred.user)!;
      });

  @override
  Future<void> sendPasswordReset(String email) =>
      _guard(() => _auth.sendPasswordResetEmail(email: email.trim()));

  @override
  Future<void> signOut() async {
    await _auth.signOut();
    if (_googleReady) {
      try {
        await GoogleSignIn.instance.signOut();
      } on Object catch (e) {
        debugPrint('Google sign-out failed: $e');
      }
    }
  }

  @override
  Future<void> deleteUser({required Future<String?> Function() askPassword}) =>
      _guard(() async {
        final user = _auth.currentUser;
        if (user == null) return;
        try {
          await user.delete();
        } on FirebaseAuthException catch (e) {
          if (e.code != 'requires-recent-login') rethrow;
          final AuthCredential cred;
          if (_account(user)!.usesPassword) {
            final password = await askPassword();
            if (password == null) {
              throw const AccountException(AccountError.cancelled);
            }
            cred = EmailAuthProvider.credential(
              email: user.email ?? '',
              password: password,
            );
          } else {
            cred = await _googleCredential();
          }
          await user.reauthenticateWithCredential(cred);
          await user.delete();
        }
      });

  Future<T> _guard<T>(Future<T> Function() body) async {
    if (!available) throw const AccountException(AccountError.unavailable);
    try {
      return await body();
    } on AccountException {
      rethrow;
    } on FirebaseAuthException catch (e) {
      throw AccountException(switch (e.code) {
        'network-request-failed' => AccountError.network,
        'wrong-password' ||
        'user-not-found' ||
        'invalid-credential' ||
        'invalid-login-credentials' ||
        'user-mismatch' => AccountError.wrongCredentials,
        'email-already-in-use' ||
        'account-exists-with-different-credential' => AccountError.emailInUse,
        'weak-password' => AccountError.weakPassword,
        'invalid-email' || 'missing-email' => AccountError.invalidEmail,
        'too-many-requests' => AccountError.tooManyRequests,
        _ => AccountError.unknown,
      }, e);
    } on Exception catch (e) {
      throw AccountException(AccountError.unknown, e);
    }
  }
}

final accountServiceProvider = Provider<AccountService>(
  (ref) => FirebaseAccountService(),
);

final accountProvider = StreamProvider<Account?>(
  (ref) => ref.watch(accountServiceProvider).changes(),
);
