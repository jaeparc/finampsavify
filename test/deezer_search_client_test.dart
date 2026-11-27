// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:finamp/services/deezer_search_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('sends the catalogue query and decodes track metadata as UTF-8', () async {
    final httpClient = MockClient((request) async {
      expect(request.url.scheme, 'https');
      expect(request.url.host, 'api.deezer.com');
      expect(request.url.path, '/search');
      expect(request.url.queryParameters['q'], 'Édith & orchestre');
      return http.Response.bytes(
        utf8.encode('''
        {"data":[
          {"id":1,"title":"La Foule","artist":{"name":"Édith Piaf"},"album":{"title":"Récital"},"isrc":"FRZ000000001"},
          {"id":2,"title":"Incomplete"}
        ]}
      '''),
        200,
      );
    });
    addTearDown(httpClient.close);

    final tracks = await DeezerSearchClient(httpClient).search(' Édith & orchestre ');
    expect(tracks.single.title, 'La Foule');
    expect(tracks.single.artist, 'Édith Piaf');
    expect(tracks.single.album, 'Récital');
    expect(tracks.single.isrc, 'FRZ000000001');
  });

  test('surfaces a catalogue error returned with HTTP 200', () async {
    final httpClient = MockClient((_) async => http.Response('{"error":{"code":4},"data":[]}', 200));
    addTearDown(httpClient.close);

    await expectLater(DeezerSearchClient(httpClient).search('Piaf'), throwsFormatException);
  });
}
