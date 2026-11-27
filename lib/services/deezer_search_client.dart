// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:http/http.dart' as http;

class DeezerTrack {
  const DeezerTrack({required this.id, required this.title, required this.artist, this.album, this.isrc});

  final int id;
  final String title;
  final String artist;
  final String? album;
  final String? isrc;
}

class DeezerSearchClient {
  DeezerSearchClient(this._http);

  final http.Client _http;

  Future<List<DeezerTrack>> search(String query) async {
    final term = query.trim();
    if (term.isEmpty) return [];

    final uri = Uri.https('api.deezer.com', '/search', {'q': term, 'limit': '25'});
    final response = await _http.get(uri).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw http.ClientException('Deezer returned HTTP ${response.statusCode}.', uri);
    }

    final Object? payload = jsonDecode(utf8.decode(response.bodyBytes));
    if (payload case {'error': Object()}) {
      throw const FormatException('Deezer returned a catalogue error.');
    }
    if (payload case {'data': List<Object?> results}) {
      return [
        for (final result in results)
          if (result case {'id': final int id, 'title': final String title, 'artist': {'name': final String artist}}
              when title.trim().isNotEmpty && artist.trim().isNotEmpty)
            DeezerTrack(
              id: id,
              title: title,
              artist: artist,
              album: switch (result) {
                {'album': {'title': final String album}} => album,
                _ => null,
              },
              isrc: switch (result) {
                {'isrc': final String isrc} when isrc.trim().isNotEmpty => isrc,
                _ => null,
              },
            ),
      ];
    }
    throw const FormatException('Deezer returned an invalid search response.');
  }
}
