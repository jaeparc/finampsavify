// SPDX-License-Identifier: MPL-2.0

import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/screens/deezer_search_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _app = MaterialApp(
  theme: ThemeData(splashFactory: InkRipple.splashFactory),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: const DeezerSearchScreen(),
);

void main() {
  setUp(() {
    final original = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
  });

  testWidgets('submitting a Deezer search updates the results without a Flutter error', (tester) async {
    await http.runWithClient(
      () async {
        await tester.pumpWidget(_app);
        await tester.enterText(find.byType(TextField), 'Justice');
        await tester.tap(find.byIcon(Icons.search));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.text('D.A.N.C.E.'), findsOneWidget);
      },
      () => MockClient((request) async {
        expect(request.url.queryParameters['q'], 'Justice');
        return http.Response('{"data":[{"id":1,"title":"D.A.N.C.E.","artist":{"name":"Justice"}}]}', 200);
      }),
    );
  });

  testWidgets('music server settings save an HTTP address with the password left blank', (tester) async {
    await tester.pumpWidget(_app);
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'http://192.168.1.20:5000');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(await SharedPreferencesAsync().getString('finampImportServerAddress'), 'http://192.168.1.20:5000');
  });
}
