import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart' show StoredImage;
import 'package:inaivo/features/users/user_detail_screen.dart';
import 'package:inaivo/widgets/tags.dart';

import 'role_parity_test.dart' show Server, adminUser, host, size;

/// User detail: the person's photo (same file as the list), the role badge and the inactive banner. MOCKED API, fictional people.
Map<String, dynamic> _user(String role, {String? photo, String status = 'ACTIVE', String? shop}) => {
  'id': 'u9', 'fullName': 'Sana Salesman', 'phone': '9000000009', 'email': null, 'role': role, 'status': status, 'lastLoginAt': null, 'createdAt': '2026-01-01T00:00:00Z',
  'mustChangePassword': false, 'shopName': shop, 'routeName': null, 'avatarFileId': photo, 'passwordChangedAt': null, 'customer': null, 'salesman': null,
};

void main() {
  for (final w in [360.0, 768.0]) {
    testWidgets('detail at ${w.toInt()}px shows the photo, the role badge and the status; an inactive account says it cannot sign in', (t) async {
      size(t, w, 2000);
      await t.pumpWidget(host(const UserDetailScreen(id: 'u9'), adminUser, Server({'/users/u9': _user('SALESMAN', photo: 'f-1', status: 'INACTIVE'), '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}})));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final hero = find.byKey(const ValueKey('user-hero'));
      expect(hero, findsOneWidget);
      expect(find.descendant(of: hero, matching: find.byType(StoredImage)), findsOneWidget);
      expect(t.widget<StoredImage>(find.descendant(of: hero, matching: find.byType(StoredImage))).fileId, 'f-1');
      expect(find.descendant(of: hero, matching: find.byType(RoleBadge)), findsOneWidget);
      expect(find.text('This account is inactive. The person cannot sign in.'), findsOneWidget);
    });
  }
  testWidgets('a person without a photo gets their initials in the same place (no broken image, no gap)', (t) async {
    size(t, 390, 2000);
    await t.pumpWidget(host(const UserDetailScreen(id: 'u9'), adminUser, Server({'/users/u9': _user('CUSTOMER', shop: 'Chandra Stores'), '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}})));
    await t.pumpAndSettle();
    expect(t.widget<StoredImage>(find.byType(StoredImage).first).fileId, isNull);
    expect(find.text('CS'), findsWidgets);        // initials of the shop name
    expect(find.text('This account is inactive. The person cannot sign in.'), findsNothing);
  });
}
