import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/about/about_screen.dart';
import 'package:inaivo/features/customers/phone_dial.dart';
import 'package:inaivo/features/shell/app_shell.dart' show navGroups;
import 'role_parity_test.dart';

void main() {
  test('the version on the About page is the version being built', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: $kAppVersion+$kAppBuild\n'));
  });

  test('About is the last menu entry for every role', () {
    final last = navGroups.last.items.last;
    expect(last.label, 'About');
    for (final user in [adminUser, officeUser, salesUser, customerUser]) { expect(last.visibleTo(user), isTrue, reason: user.role); }
  });

  testWidgets('shows the developer contact and opens the dialler and mail', (t) async {
    size(t, 420, 2200);
    final opened = <Uri>[];
    final before = dialLauncher;
    dialLauncher = (u) async { opened.add(u); return true; };
    addTearDown(() => dialLauncher = before);
    await t.pumpWidget(host(const AboutScreen(), customerUser, Server({})));
    await t.pumpAndSettle();
    for (final text in [kDeveloperName, kDeveloperPhone, kDeveloperEmail, 'What it does', 'Version $kAppVersion (build $kAppBuild)']) { expect(find.text(text), findsOneWidget, reason: text); }
    await t.tap(find.byKey(const Key('about-call')));
    await t.tap(find.byKey(const Key('about-email')));
    await t.pump();
    expect(opened.map((u) => u.toString()), ['tel:$kDeveloperPhone', 'mailto:$kDeveloperEmail']);
  });
}
