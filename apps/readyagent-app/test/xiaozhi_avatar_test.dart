import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/chat/widgets/messages/components/chat_avatar.dart';
import 'package:readyagent_client/pages/digital_employee/widgets/agent_avatar.dart';
import 'package:readyagent_client/pages/local_workspace/services/builtin_employee.dart';

void main() {
  testWidgets('Xiaozhi portrait loads offline in chat and employee cards',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Row(children: [
        ChatAvatar(url: BuiltinEmployee.avatarUrl),
        AgentAvatar(url: BuiltinEmployee.avatarUrl, size: 40),
      ]),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CachedNetworkImage), findsNothing);
    final portraits = tester.widgetList<Image>(find.byType(Image));
    expect(portraits, hasLength(2));
    for (final portrait in portraits) {
      final asset = portrait.image as AssetImage;
      expect(asset.assetName, 'assets/images/xiaozhi_avatar.png');
      expect(asset.package, 'readyagent_client');
      await tester.runAsync(() async {
        final data = await asset
            .obtainKey(const ImageConfiguration())
            .then((key) => key.bundle.load(key.name));
        expect(data.lengthInBytes, greaterThan(0));
      });
    }
    expect(tester.takeException(), isNull);
  });
}
