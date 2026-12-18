import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/widgets/kit.dart';

void main() {
  testWidgets('a search field keeps its own semantics node instead of merging with the card title and the empty-state text beside it', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SectionCard(title: 'Products', child: Column(children: [
      SearchField(hint: 'Add a product: search by name, code or brand', onChanged: (_) {}),
      const EmptyState(title: 'No products yet', body: 'Search above to add the first product.'),
    ]))))));
    final node = tester.getSemantics(find.byType(TextField));
    expect(node.hasFlag(SemanticsFlag.isTextField), isTrue);
    expect(node.label, isNot(contains('No products yet')));
    expect(node.label, isNot(contains('Products\n')));
    expect(node.rect.height, lessThan(80), reason: 'the field node must be the field itself, not the whole card (a tall merged node stopped typing in a semantics-enabled browser)');
    handle.dispose();
  });
}
