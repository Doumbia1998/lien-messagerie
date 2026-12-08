import 'package:axis/ui/swipe_to_reply.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<int> swipe(WidgetTester t, double dx) async {
    var n = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: SwipeToReply(onReply: () => n++, child: const SizedBox(width: 300, height: 60, child: Text('Salut')))),
    ));
    await t.drag(find.text('Salut'), Offset(dx, 0));
    await t.pumpAndSettle();
    return n;
  }

  testWidgets('glisser assez loin vers la droite : répondre', (t) async => expect(await swipe(t, 120), 1));
  testWidgets('petit glissement : rien', (t) async => expect(await swipe(t, 20), 0));
  testWidgets('vers la gauche : rien', (t) async => expect(await swipe(t, -120), 0));
}
