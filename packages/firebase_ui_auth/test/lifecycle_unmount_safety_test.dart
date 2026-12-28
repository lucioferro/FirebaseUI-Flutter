// Copyright 2026, the Chromium project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:firebase_ui_localizations/firebase_ui_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

class _AsyncLifecycleUser extends MockUser {
  final deleteCompleter = Completer<void>();
  final updateNameCompleter = Completer<void>();
  final reloadCompleter = Completer<void>();

  @override
  final uid = 'lifecycle-user';

  @override
  String? displayName = 'Initial Name';

  @override
  Future<void> delete() => deleteCompleter.future;

  @override
  Future<void> updateDisplayName(String? value) => updateNameCompleter.future;

  @override
  Future<void> reload() => reloadCompleter.future;
}

void main() {
  testWidgets(
    'DeleteAccountButton does not call setState after unmount during delete',
    (tester) async {
      final user = _AsyncLifecycleUser();
      final auth = MockAuth()..user = user;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [FirebaseUILocalizations.delegate],
          home: Scaffold(
            body: DeleteAccountButton(
              auth: auth,
              showDeleteConfirmationDialog: false,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(DeleteAccountButton));
      await tester.pump();

      // Simulate auth session listener redirecting away while delete() is in flight.
      await tester.pumpWidget(const SizedBox.shrink());
      user.deleteCompleter.complete();
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EditableUserDisplayName does not call setState after unmount during save',
    (tester) async {
      final user = _AsyncLifecycleUser();
      final auth = MockAuth()..user = user;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [FirebaseUILocalizations.delegate],
          home: Scaffold(body: EditableUserDisplayName(auth: auth)),
        ),
      );

      await tester.tap(find.byIcon(Icons.edit));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Updated Name');
      await tester.tap(find.byIcon(Icons.check));
      await tester.pump();

      // Unmount while updateDisplayName is still in flight.
      await tester.pumpWidget(const SizedBox.shrink());
      user.updateNameCompleter.complete();
      user.reloadCompleter.complete();
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
  );
}
