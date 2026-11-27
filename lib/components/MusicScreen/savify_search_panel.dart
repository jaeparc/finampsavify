// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:convert';

import 'package:diacritic/diacritic.dart';
import 'package:finamp/components/MusicScreen/music_screen_tab_view.dart';
import 'package:finamp/models/finamp_models.dart';
import 'package:finamp/models/jellyfin_models.dart';
import 'package:finamp/models/music_slices.dart';
import 'package:finamp/services/finamp_import_client.dart';
import 'package:finamp/services/finamp_user_helper.dart';
import 'package:finamp/services/jellyfin_api_helper.dart';
import 'package:finamp/services/queue_service.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class SavifySearchPanel extends StatefulWidget {
  const SavifySearchPanel({super.key, required this.query, required this.onClose});

  final String query;
  final VoidCallback onClose;

  @override
  State<SavifySearchPanel> createState() => _SavifySearchPanelState();
}

class _SavifySearchPanelState extends State<SavifySearchPanel> {
  final _preferences = SharedPreferencesAsync();
  final _http = http.Client();
  static const _addressKey = 'finampImportServerAddress';
  static ({Uri address, String password})? _session;
  Uri? _address;
  Timer? _debounce;
  int _searchGeneration = 0;
  bool _searching = false;
  bool _configuring = false;
  bool _requesting = false;
  String _kind = 'all';
  String? _searchError;
  String? _progress;
  List<Map<String, dynamic>> _results = [];

  bool get _french => Localizations.localeOf(context).languageCode == 'fr';
  String _text(String french, String english) => _french ? french : english;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await _preferences.getString(_addressKey);
    if (!mounted) return;
    setState(() => _address = FinampImportClient.parseAddress(saved ?? ''));
    _schedule();
  }

  @override
  void didUpdateWidget(covariant SavifySearchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _http.close();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(String method, String path, [Map<String, Object?>? data]) async {
    final address = _address;
    if (address == null) throw StateError(_text('Configure Savify+.', 'Configure Savify+.'));
    final password = _session?.address == address ? _session!.password : '';
    final request = http.Request(method, address.resolve(path))..followRedirects = false;
    if (password.isNotEmpty && address.scheme == 'https') request.headers['X-App-Password'] = password;
    if (data != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(data);
    }
    final response = await _http.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 45));
    final payload = tryDecode(response.bodyBytes);
    if (response.statusCode >= 200 && response.statusCode < 300 && payload != null) return payload;
    throw StateError(
      payload?['error']?.toString() ??
          _text('Savify+ a répondu HTTP ${response.statusCode}.', 'Savify+ returned HTTP ${response.statusCode}.'),
    );
  }

  Map<String, dynamic>? tryDecode(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map<String, dynamic> ? value : null;
    } on FormatException {
      return null;
    }
  }

  void _schedule() {
    _debounce?.cancel();
    final generation = ++_searchGeneration;
    final query = widget.query.trim();
    setState(() {
      _results = [];
      _searchError = null;
      _searching = _address != null && query.length >= 2;
    });
    if (_searching) {
      _debounce = Timer(const Duration(milliseconds: 400), () => unawaited(_search(query, generation)));
    }
  }

  Future<void> _search(String query, int generation) async {
    try {
      final payload = await _request('GET', 'api/catalog/search?q=${Uri.encodeQueryComponent(query)}');
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = (payload['results'] as List).whereType<Map<String, dynamic>>().toList();
        _searching = false;
      });
    } catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchError = error is StateError
            ? error.message.toString()
            : _text('Recherche indisponible.', 'Search unavailable.');
        _searching = false;
      });
    }
  }

  Future<void> _configure() async {
    if (_configuring) return;
    _configuring = true;
    var address = _address?.toString() ?? '';
    var password = '';
    final key = GlobalKey<FormState>();
    final configuration = await showDialog<({Uri address, String password})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Savify+'),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: address,
                decoration: InputDecoration(labelText: _text('Adresse du serveur', 'Server address')),
                onChanged: (value) => address = value,
                validator: (value) => FinampImportClient.parseAddress(value ?? '') == null
                    ? _text('Adresse invalide', 'Invalid address')
                    : null,
              ),
              TextFormField(
                obscureText: true,
                decoration: InputDecoration(labelText: _text('Mot de passe (facultatif)', 'Password (optional)')),
                onChanged: (value) => password = value,
                validator: (value) =>
                    (value ?? '').isNotEmpty && FinampImportClient.parseAddress(address)?.scheme != 'https'
                    ? _text('HTTPS requis pour le mot de passe.', 'HTTPS is required for passwords.')
                    : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState?.validate() ?? false) {
                Navigator.pop(context, (address: FinampImportClient.parseAddress(address)!, password: password));
              }
            },
            child: Text(_text('Enregistrer', 'Save')),
          ),
        ],
      ),
    );
    _configuring = false;
    if (!mounted || configuration == null) return;
    _session = configuration;
    setState(() => _address = configuration.address);
    await _preferences.setString(_addressKey, configuration.address.toString());
    if (mounted) _schedule();
  }

  String _key(String value) =>
      removeDiacritics(value).toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  Future<BaseItemDto?> _indexed(Map<String, dynamic> job) async {
    final title = job['title'] as String;
    final artist = (job['artist'] as String).split(';').first.trim();
    final album = job['album'] as String? ?? '';
    final items = await GetIt.instance<JellyfinApiHelper>()
        .getItems(includeItemTypes: 'Audio', searchTerm: title, recursive: true, limit: 50)
        .timeout(const Duration(seconds: 12));
    final matches = (items ?? [])
        .where(
          (item) =>
              _key(item.name ?? '') == _key(title) &&
              (album.isEmpty || _key(item.album ?? '') == _key(album)) &&
              [
                ...?item.artists,
                ...?item.artistItems?.map((credit) => credit.name ?? ''),
              ].expand((name) => name.split(';')).any((name) => _key(name) == _key(artist)),
        )
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  Future<bool> _confirmDownload(Map<String, dynamic> result, bool album) async {
    List<Map<String, dynamic>> tracks = [];
    if (album) {
      setState(() => _progress = _text('Chargement de l’album…', 'Loading album…'));
      final preview = await _request('POST', 'api/album/preview', {
        'url': "https://www.deezer.com/album/${result['id']}",
      });
      tracks = (preview['tracks'] as List).cast<Map<String, dynamic>>();
    }
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(result['title'].toString()),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (album) ...[
                  Text("${result['artist']} · ${tracks.length} ${_text('pistes', 'tracks')}"),
                  const SizedBox(height: 8),
                  for (final (index, track) in tracks.indexed)
                    Text("${index + 1}. ${track['title']} — ${track['artist']}"),
                  const SizedBox(height: 12),
                ],
                Text(
                  _text(
                    'Confirme que tu disposes des autorisations nécessaires pour le téléchargement.',
                    'Confirm you have permission to download.',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(album ? _text('Télécharger l’album', 'Download album') : _text('Télécharger', 'Download')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<BaseItemDto?> _waitForTrack(
    Map<String, dynamic> job,
    DateTime deadline,
    bool Function() current,
    String prefix,
  ) async {
    final id = job['id'];
    while (current() && DateTime.now().isBefore(deadline)) {
      final status = job['status'];
      if (status == 'Échec') return null;
      final downloaded = status == 'Téléchargé' || status == 'Déjà présent';
      if (downloaded) {
        setState(() => _progress = prefix + _text('En attente de l’indexation…', 'Waiting for library indexing…'));
        final item = await _indexed(job);
        if (!current()) return null;
        if (item != null) return item;
      } else {
        setState(
          () => _progress =
              prefix +
              (status == 'En attente'
                  ? _text('En file chez Savify+…', 'Queued in Savify+…')
                  : _text('Téléchargement en cours…', 'Downloading…')),
        );
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      if (current() && !downloaded) {
        final state = await _request('GET', 'api/jobs/$id');
        job = state['job'] as Map<String, dynamic>;
      }
    }
    return null;
  }

  Future<void> _download(Map<String, dynamic> result) async {
    if (_requesting) return;
    setState(() {
      _requesting = true;
      _progress = null;
    });
    final user = GetIt.instance<FinampUserHelper>().currentUser;
    bool current() => mounted && GetIt.instance<FinampUserHelper>().currentUser?.id == user?.id;
    try {
      final album = result['kind'] == 'album';
      if (!await _confirmDownload(result, album) || !current()) {
        if (current()) setState(() => _progress = null);
        return;
      }
      setState(() => _progress = _text('Envoi de la demande…', 'Sending request…'));
      final reply = await _request('POST', 'api/catalog/download', {
        'id': result['id'],
        'kind': result['kind'],
        'authorized': true,
      });
      if (!current()) return;
      final jobs = (reply['jobs'] as List).cast<Map<String, dynamic>>();
      final queue = GetIt.instance<QueueService>();
      final deadline = DateTime.now().add(const Duration(minutes: 15));
      QueueItemSource? source;
      int ready = 0;
      String? failure;
      for (final (index, job) in jobs.indexed) {
        if (!current()) return;
        if (source != null && queue.getCurrentTrack()?.source.id != source.id) {
          setState(() => _progress = _text('Téléchargement suivi dans Savify+.', 'Download continues in Savify+.'));
          return;
        }
        final prefix = album ? '${index + 1}/${jobs.length} · ' : '';
        final item = await _waitForTrack(job, deadline, current, prefix);
        if (!current()) return;
        if (item == null) {
          if (DateTime.now().isAfter(deadline)) break;
          final state = await _request('GET', "api/jobs/${job['id']}");
          if (state['job'] case {'status': 'Échec', 'message': final String message}) failure ??= message;
          continue;
        }
        if (source == null) {
          source = album
              ? QueueItemSource.rawId(
                  type: QueueItemSourceType.unknown,
                  name: QueueItemSourceName(
                    type: QueueItemSourceNameType.preTranslated,
                    pretranslatedName: result['title'].toString(),
                  ),
                  id: "savify-album-${jobs.first['id']}",
                )
              : QueueItemSource.fromBaseItem(item);
          await queue.startPlayback(items: [item], source: source);
        } else {
          if (queue.getCurrentTrack()?.source.id != source.id) {
            musicScreenRefreshStream.add(null);
            setState(() => _progress = _text('Téléchargement suivi dans Savify+.', 'Download continues in Savify+.'));
            return;
          }
          await queue.addToQueue(PlayableSlice.simple([item], source));
        }
        ready++;
        musicScreenRefreshStream.add(null);
      }
      if (current()) {
        setState(
          () => _progress = ready == 0
              ? (failure ??
                    _text(
                      'Vérifie la file Savify+ et le scan Navidrome.',
                      'Check the Savify+ queue and Navidrome scan.',
                    ))
              : album
              ? '$ready/${jobs.length} ${_text("pistes ajoutées à la lecture", "tracks added to playback")}'
              : _text('Lecture lancée.', 'Playback started.'),
        );
      }
    } catch (error) {
      if (current()) {
        setState(
          () => _progress = error is StateError
              ? error.message.toString()
              : _text('La demande n’a pas pu aboutir.', 'The request could not be completed.'),
        );
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleResults = _results.where((item) => _kind == 'all' || item['kind'] == _kind).toList();
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(_text('Résultats Savify+', 'Savify+ results')),
            subtitle: _progress == null ? null : Text(_progress!),
            trailing: Wrap(
              children: [
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: 'Savify+',
                  onPressed: _requesting ? null : _configure,
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: widget.onClose),
              ],
            ),
          ),
          if (_address != null)
            Wrap(
              spacing: 8,
              children: [
                for (final (kind, label) in [
                  ('all', _text('Tout', 'All')),
                  ('track', _text('Pistes', 'Tracks')),
                  ('album', _text('Albums', 'Albums')),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _kind == kind,
                    onSelected: (selected) {
                      if (selected) setState(() => _kind = kind);
                    },
                  ),
              ],
            ),
          if (_address == null)
            TextButton(onPressed: _configure, child: Text(_text('Configurer Savify+', 'Configure Savify+')))
          else if (_searching)
            const LinearProgressIndicator()
          else if (_searchError != null)
            Padding(padding: const EdgeInsets.all(8), child: Text(_searchError!))
          else if (visibleResults.isEmpty && widget.query.trim().length >= 2)
            Padding(padding: const EdgeInsets.all(8), child: Text(_text('Aucun résultat.', 'No results.')))
          else if (visibleResults.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .28),
              child: ListView(
                shrinkWrap: true,
                children: visibleResults
                    .map(
                      (result) => ListTile(
                        dense: true,
                        leading: Icon(result['kind'] == 'album' ? Icons.album : Icons.music_note),
                        title: Text(result['title'].toString()),
                        subtitle: Text(
                          [
                            result['artist'],
                            if (result['kind'] == 'album') _text('Album', 'Album'),
                            if (result['album'] case final String album when album.isNotEmpty) album,
                            if (result['track_count'] case final int tracks) '$tracks ${_text("pistes", "tracks")}',
                          ].join(' · '),
                        ),
                        onTap: _requesting ? null : () => _download(result),
                      ),
                    )
                    .toList(),
              ),
            ),
        ],
      ),
    );
  }
}
