// SPDX-License-Identifier: MPL-2.0

import 'package:finamp/services/finamp_import_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('uses the HTTPS server prefix and sends credentials only without redirects', () async {
    final address = FinampImportClient.parseAddress(' https://music.example.test/flask/ ')!;
    final importer = FinampImportClient(
      MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.toString(), 'https://music.example.test/flask/api/finamp/tracks/31');
        expect(request.headers['X-App-Password'], 'test-only');
        expect(request.followRedirects, isFalse);
        return http.Response('{"state":"copying","copied":25,"total":100,"eta":7}', 202);
      }),
      address,
      'test-only',
    );
    addTearDown(importer.close);

    final result = await importer.request(31);
    expect(result.state, FinampImportState.copying);
    expect(result.progress, .25);
    expect(result.etaSeconds, 7);
  });

  test('allows local HTTP without a password header', () async {
    final address = FinampImportClient.parseAddress('http://192.168.1.20:5000')!;
    final importer = FinampImportClient(
      MockClient((request) async {
        expect(request.url.toString(), 'http://192.168.1.20:5000/api/finamp/tracks/31');
        expect(request.headers['X-App-Password'], isNull);
        expect(request.followRedirects, isFalse);
        return http.Response('{"state":"idle"}', 200);
      }),
      address,
      '',
    );
    addTearDown(importer.close);
    expect((await importer.status(31)).state, FinampImportState.idle);
  });

  test('blocks a password over HTTP before sending the request', () async {
    final importer = FinampImportClient(
      MockClient((_) async => fail('The request must not reach the HTTP transport')),
      FinampImportClient.parseAddress('http://192.168.1.20:5000')!,
      'test-only',
    );
    addTearDown(importer.close);
    await expectLater(importer.status(31), throwsA(FinampImportError.unauthorized));
  });

  test('rejects embedded credentials and distinguishes password rejection', () async {
    expect(FinampImportClient.parseAddress('https://user:secret@music.example.test'), isNull);
    final importer = FinampImportClient(
      MockClient((_) async => http.Response('{"error":"unauthorized"}', 401)),
      FinampImportClient.parseAddress('https://music.example.test')!,
      'test-only',
    );
    addTearDown(importer.close);
    await expectLater(importer.status(31), throwsA(FinampImportError.unauthorized));
  });
}
