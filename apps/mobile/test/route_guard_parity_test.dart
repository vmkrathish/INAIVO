import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Route guards must match the web app's `Guard anyOf={[...]}` routes (apps/web/src/App.tsx) for all four roles.
/// UI visibility only: FastAPI and the database enforce every permission again.
Map<String, Set<String>> _web(String src) {
  final out = <String, Set<String>>{};
  for (final line in src.split('\n')) {
    final m = RegExp(r'<Route path="([^"]+)" element=\{<Guard anyOf=\{\[([^\]]*)\]\}>').firstMatch(line);
    if (m == null) continue;
    out['/${m[1]}'] = RegExp(r'"([^"]+)"').allMatches(m[2]!).map((x) => x[1]!).toSet();
  }
  return out;
}

Map<String, Set<String>> _flutter(String src) {
  final out = <String, Set<String>>{};
  for (final line in src.split('\n')) {
    final m = RegExp(r"GoRoute\(path: '([^']+)'.*?Gate\(anyOf: (?:const )?\[([^\]]*)\]").firstMatch(line);
    if (m == null) continue;
    out[m[1]!] = RegExp(r"'([^']+)'").allMatches(m[2]!).map((x) => x[1]!).toSet();
  }
  return out;
}

Map<String, Set<String>> _rolePermissions(String src) {
  final out = <String, Set<String>>{};
  for (final role in ['ADMIN', 'OFFICE_STAFF', 'SALESMAN', 'CUSTOMER']) {
    final m = RegExp('Role\\.$role: frozenset\\(\\{([^}]*)\\}\\)').firstMatch(src)!;
    out[role] = RegExp(r'"([a-z:\-]+)"').allMatches(m[1]!).map((x) => x[1]!).toSet();
  }
  return out;
}

void main() {
  final webFile = File('../web/src/App.tsx');
  final routerFile = File('lib/routing/router.dart');
  final permsFile = File('../../backend/app/security/permissions.py');
  final present = webFile.existsSync() && routerFile.existsSync() && permsFile.existsSync();

  group('route guards match the web app', () {
    test('every page the web app guards is guarded identically in Flutter', () {
      final web = _web(webFile.readAsStringSync()), app = _flutter(routerFile.readAsStringSync());
      expect(web, isNotEmpty);
      // Agency is the one agreed difference: the app lets every role read it (the administrator alone edits); the web page is still admin only.
      expect(app.remove('/agency'), equals({'agency:read'})); web.remove('/agency');
      for (final e in web.entries) {
        if (e.key.contains('/:') && !app.containsKey(e.key)) fail('Flutter route ${e.key} has no Gate; web requires ${e.value}');
        expect(app[e.key], equals(e.value), reason: 'route ${e.key}: Flutter Gate permissions differ from the web Guard');
      }
    });

    test('for ADMIN, OFFICE_STAFF, SALESMAN and CUSTOMER, Flutter opens a page only when the web does', () {
      final web = _web(webFile.readAsStringSync()), app = _flutter(routerFile.readAsStringSync());
      final roles = _rolePermissions(permsFile.readAsStringSync());
      app.remove('/agency'); web.remove('/agency');
      for (final role in roles.keys) {
        for (final path in web.keys) {
          bool open(Set<String> any) => any.isEmpty || any.any(roles[role]!.contains);
          expect(open(app[path]!), open(web[path]!), reason: '$role on $path');
        }
      }
    });

    test('salesman is sent back from a product detail page, as on the web', () {
      expect(routerFile.readAsStringSync(), contains("path: '/products/:id', redirect:"));
      expect(routerFile.readAsStringSync(), contains("== 'SALESMAN' ? '/products'"));
    });

    test('office staff cannot open the staff user lists, admin can (user:create:staff is admin-only)', () {
      final roles = _rolePermissions(permsFile.readAsStringSync());
      expect(roles['ADMIN'], contains('user:create:staff'));
      expect(roles['OFFICE_STAFF'], isNot(contains('user:create:staff')));
      expect(roles['SALESMAN']!.contains('product:write') || roles['CUSTOMER']!.contains('product:write'), isFalse);
    });
  }, skip: present ? false : 'needs the whole monorepo checked out');
}
