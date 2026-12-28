// Copyright 2022, the Chromium project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fba;
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:firebase_ui_localizations/firebase_ui_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

class _VerificationUser extends MockUser {
  final reloadResult = Completer<void>();
  final sendResult = Completer<void>();
  int reloadCount = 0;

  @override
  final uid = 'verification-user';

  @override
  final email = 'user@example.com';

  @override
  bool emailVerified = false;

  @override
  Future<void> reload() {
    reloadCount++;
    return reloadResult.future;
  }

  @override
  Future<void> sendEmailVerification([fba.ActionCodeSettings? settings]) =>
      sendResult.future;
}

void main() {
  // The controller registers a lifecycle observer in its constructor.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EmailVerificationController', () {
    test('reload does nothing when no user is signed in', () async {
      final auth = MockAuth();
      final controller = EmailVerificationController(
        auth,
        appLinks: MockAppLinks(),
      );

      addTearDown(controller.dispose);

      // reload() runs on every app resume, including resumes that happen with
      // no user at all, such as returning from a cancelled OAuth sign in.
      // It used to read auth.currentUser! and throw an unhandled TypeError.
      await expectLater(controller.reload(), completes);
      expect(controller.state, EmailVerificationState.unresolved);
    });

    test('ignores a reload response after the user signs out', () async {
      final user = _VerificationUser();
      final auth = MockAuth()..user = user;
      final controller = EmailVerificationController(
        auth,
        appLinks: MockAppLinks(),
      );
      addTearDown(controller.dispose);

      final reload = controller.reload();
      auth.user = null;
      user.reloadResult.complete();
      await reload;

      expect(controller.state, EmailVerificationState.unverified);
    });

    test('ignores a verification email response after disposal', () async {
      final user = _VerificationUser();
      final controller = EmailVerificationController(
        MockAuth()..user = user,
        appLinks: MockAppLinks(),
      );

      final send = controller.sendVerificationEmail(
        TargetPlatform.windows,
        null,
      );
      expect(controller.state, EmailVerificationState.sending);
      controller.dispose();
      user.sendResult.complete();
      await send;

      expect(controller.state, EmailVerificationState.sending);
    });

    test(
      'swallows transient FirebaseAuthException during app resume reload',
      () async {
        Object? uncaughtError;
        late EmailVerificationController controller;

        await runZonedGuarded(
          () async {
            final user = _VerificationUser();
            final auth = MockAuth()..user = user;
            controller = EmailVerificationController(
              auth,
              appLinks: MockAppLinks(),
            );
            addTearDown(controller.dispose);

            controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
            user.reloadResult.completeError(
              fba.FirebaseAuthException(code: 'network-request-failed'),
            );
            await Future<void>.delayed(Duration.zero);
          },
          (error, _) {
            uncaughtError = error;
          },
        );

        expect(uncaughtError, isNull);
        expect(controller.state, EmailVerificationState.unverified);
      },
    );
  });

  testWidgets(
    'ignores an in-flight reload when verification screen is removed',
    (tester) async {
      final user = _VerificationUser()..sendResult.complete();
      final auth = MockAuth()..user = user;
      var verified = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          localizationsDelegates: const [FirebaseUILocalizations.delegate],
          home: EmailVerificationScreen(
            auth: auth,
            actions: [EmailVerifiedAction(() => verified = true)],
          ),
        ),
      );
      await tester.pump();

      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(user.reloadCount, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      user.emailVerified = true;
      user.reloadResult.complete();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(verified, isFalse);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(user.reloadCount, 1);
    },
  );
}
