// Copyright 2022, the Chromium project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:firebase_auth/firebase_auth.dart' as fba;
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'dart:async';

/// All possible states of the email verification process.
enum EmailVerificationState {
  /// An initial state of the email verification process.
  unresolved,

  /// A state that indicates that the user has not yet verified the email.
  unverified,

  /// A state that indicates that the user has cancelled the email verification
  /// process.
  dismissed,

  /// A state that indicates that email is being sent.
  sending,

  /// A state that indicates that user needs to follow the link and the app
  /// awaits a valid deep link.
  pending,

  /// A state that indicates that the verification email was successfully sent.
  sent,

  /// A state that indicates that the user has verified its email.
  verified,

  /// A state that indiicates that email verification failed. Likely the
  /// received link is invalid and verification email should be sent again.
  failed,
}

/// A [ValueNotifier] that manages the email verification process.
class EmailVerificationController extends ValueNotifier<EmailVerificationState>
    with WidgetsBindingObserver {
  /// {@macro ui.auth.auth_controller.auth}
  final fba.FirebaseAuth auth;

  final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  bool _disposed = false;

  EmailVerificationController(this.auth, {AppLinks? appLinks})
    : _appLinks = appLinks ?? AppLinks(),
      super(EmailVerificationState.unresolved) {
    final user = auth.currentUser;

    if (user != null) {
      if (user.emailVerified) {
        value = EmailVerificationState.verified;
      } else {
        value = EmailVerificationState.unverified;
      }
    }

    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _disposed = true;
    _linkSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reloadOnResume());
    }
  }

  Future<void> _reloadOnResume() async {
    try {
      await reload();
    } on fba.FirebaseAuthException {
      // Transient resume errors (such as offline/network failures) must not
      // surface as uncaught async crashes; the user can still retry manually.
    }
  }

  /// An instance of user that is currently signed in.
  fba.User get user => auth.currentUser!;

  /// Current [EmailVerificationState].
  EmailVerificationState get state => value;

  /// Contains an [Exception] if [state] is [EmailVerificationState.failed].
  Exception? error;

  bool _isMobile(TargetPlatform platform) {
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  bool _isActiveFor(fba.User user) =>
      !_disposed && auth.currentUser?.uid == user.uid;

  /// Reloads firebase user and updates the [state].
  ///
  /// Does nothing when no user is signed in. This runs on every app resume,
  /// which includes resuming with no user at all: returning from a cancelled
  /// OAuth sign in brings the app back to the foreground while
  /// [fba.FirebaseAuth.currentUser] is still null.
  Future<void> reload() async {
    final user = auth.currentUser;
    if (_disposed || user == null) return;

    try {
      await user.reload();
    } on fba.FirebaseAuthException catch (e) {
      if (!_isActiveFor(user) || e.code == 'no-current-user') return;
      rethrow;
    }

    final refreshedUser = auth.currentUser;
    if (_disposed || refreshedUser == null || refreshedUser.uid != user.uid) {
      return;
    }

    if (refreshedUser.email == null) {
      value = EmailVerificationState.unresolved;
    } else if (refreshedUser.emailVerified) {
      value = EmailVerificationState.verified;
    } else {
      value = EmailVerificationState.unverified;
    }
  }

  /// Indicates that email verification process was cancelled.
  void dismiss() {
    value = EmailVerificationState.dismissed;
    _linkSubscription?.cancel();
  }

  /// Sends an email with a link to verify the user's email address.
  Future<void> sendVerificationEmail(
    TargetPlatform platform,
    fba.ActionCodeSettings? actionCodeSettings,
  ) async {
    final user = auth.currentUser;
    if (_disposed || user == null) return;

    value = EmailVerificationState.sending;
    try {
      await user.sendEmailVerification(actionCodeSettings);
    } on Exception catch (e) {
      if (!_isActiveFor(user)) return;
      error = e;
      value = EmailVerificationState.failed;
      return;
    }

    if (!_isActiveFor(user)) return;
    if (_isMobile(platform)) {
      value = EmailVerificationState.pending;

      _linkSubscription?.cancel();

      _linkSubscription = _appLinks.uriLinkStream.listen(
        (Uri uri) async {
          if (!_isActiveFor(user)) return;
          try {
            final code = uri.queryParameters['oobCode'];
            if (code != null) {
              await auth.checkActionCode(code);
              if (!_isActiveFor(user)) return;
              await auth.applyActionCode(code);
              if (!_isActiveFor(user)) return;
              await user.reload();
              if (!_isActiveFor(user)) return;
              value = EmailVerificationState.verified;
              _linkSubscription?.cancel();
            }
          } on Exception catch (err) {
            if (!_isActiveFor(user)) return;
            error = err;
            value = EmailVerificationState.failed;
            _linkSubscription?.cancel();
          }
        },
        onError: (error) {
          if (!_isActiveFor(user)) return;
          this.error = error is Exception ? error : Exception(error.toString());
          value = EmailVerificationState.failed;
          _linkSubscription?.cancel();
        },
      );
    } else {
      value = EmailVerificationState.sent;
    }
  }
}
