// SPDX-License-Identifier: MPL-2.0

import 'package:diacritic/diacritic.dart';
import 'package:finamp/components/MusicScreen/music_screen_tab_view.dart';
import 'package:finamp/extensions/localizations.dart';
import 'package:finamp/services/deezer_search_client.dart';
import 'package:finamp/services/finamp_import_client.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:finamp/services/finamp_user_helper.dart';
import 'package:finamp/services/jellyfin_api_helper.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'finamp_track_import_dialog.dart';

class DeezerSearchScreen extends StatefulWidget {
  const DeezerSearchScreen({super.key});

  @override
  State<DeezerSearchScreen> createState() => _DeezerSearchScreenState();
}

class _DeezerSearchScreenState extends State<DeezerSearchScreen> {
  final _query = TextEditingController();
  final _http = http.Client();
  late final _deezer = DeezerSearchClient(_http);
  Future<List<DeezerTrack>>? _results;
  static const _addressKey = 'finampImportServerAddress';
  static ({Uri address, String password})? _sessionCredentials;
  final _preferences = SharedPreferencesAsync();
  late final _addressLoaded = _loadAddress();
  Uri? _address;
  String get _password {
    final session = _sessionCredentials;
    return session != null && session.address == _address ? session.password : '';
  }

  @override
  void dispose() {
    _query.dispose();
    _http.close();
    super.dispose();
  }

  void _search() {
    final query = _query.text.trim();
    FocusScope.of(context).unfocus();
    final results = query.isEmpty ? null : _deezer.search(query);
    setState(() {
      _results = results;
    });
  }

  Future<bool?> _checkLibrary(DeezerTrack track) async {
    final user = GetIt.instance<FinampUserHelper>().currentUser;
    if (user == null || user.isLocal || FinampSettingsHelper.finampSettings.isOffline) {
      return null;
    }

    final candidates = await GetIt.instance<JellyfinApiHelper>()
        .getItems(includeItemTypes: 'Audio', searchTerm: track.title, fields: 'ProviderIds', limit: 50)
        .timeout(const Duration(seconds: 12));

    final trackIsrc = track.isrc?.trim().toUpperCase();
    return candidates?.any((item) {
      final providerIds = item.providerIds;
      if (providerIds != null && trackIsrc != null) {
        for (final entry in providerIds.entries) {
          if (entry.key.toLowerCase() != 'isrc') continue;
          if (entry.value case final String isrc when isrc.trim().isNotEmpty) {
            return trackIsrc == isrc.trim().toUpperCase();
          }
        }
      }
      return _normalize(item.name ?? '') == _normalize(track.title) &&
          (item.artists?.any((artist) => _normalize(artist) == _normalize(track.artist)) ?? false);
    });
  }

  String _normalize(String text) => removeDiacritics(text).toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> _loadAddress() async {
    try {
      _address = FinampImportClient.parseAddress(await _preferences.getString(_addressKey) ?? '');
    } catch (_) {
      _address = null;
    }
  }

  Future<void> _configureImport() async {
    await _addressLoaded;
    if (!mounted) return;
    final form = GlobalKey<FormState>();
    var address = _address?.toString() ?? '';
    var password = _password;
    final configuration = await showDialog<({Uri address, String password})>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.finampImportSettings),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: address,
                onChanged: (value) => address = value,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: context.l10n.finampImportAddress),
                validator: (value) => FinampImportClient.parseAddress(value ?? '') == null
                    ? context.l10n.finampImportAddressInvalid
                    : null,
              ),
              TextFormField(
                initialValue: password,
                onChanged: (value) => password = value,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.l10n.finampImportPasswordOptional,
                  helperText: context.l10n.finampImportPasswordSession,
                  helperMaxLines: 2,
                ),
                validator: (value) {
                  final server = FinampImportClient.parseAddress(address);
                  if ((value ?? '').trim().isNotEmpty && server?.scheme == 'http') {
                    return context.l10n.finampImportPasswordRequiresHttps;
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() != true) return;
              Navigator.of(
                context,
              ).pop((address: FinampImportClient.parseAddress(address)!, password: password.trim()));
            },
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    if (!mounted || configuration == null) return;
    _address = configuration.address;
    _sessionCredentials = configuration;
    try {
      await _preferences.setString(_addressKey, configuration.address.toString());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.finampImportAddressNotSaved)));
      }
    }
  }

  Future<void> _showTrack(DeezerTrack track) async {
    await _addressLoaded;
    if (!mounted) return;
    final address = _address;
    final importer = address == null ? null : FinampImportClient(http.Client(), address, _password);
    final userHelper = GetIt.instance<FinampUserHelper>();
    final userId = userHelper.currentUser?.id;
    final configure = await showDialog<bool>(
      context: context,
      builder: (_) => FinampTrackImportDialog(
        track: track,
        importer: importer,
        lookup: () async => userHelper.currentUser?.id == userId ? _checkLibrary(track) : null,
        onIndexed: () {
          if (userHelper.currentUser?.id == userId) musicScreenRefreshStream.add(null);
        },
      ),
    );
    if ((configure ?? false) && mounted) await _configureImport();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.deezerSearch),
        actions: [
          IconButton(onPressed: _configureImport, icon: const Icon(Icons.settings), tooltip: l10n.finampImportSettings),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: l10n.deezerSearchHint,
                suffixIcon: IconButton(onPressed: _search, icon: const Icon(Icons.search), tooltip: l10n.search),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<DeezerTrack>>(
              future: _results,
              builder: (context, snapshot) {
                if (_results == null) return const SizedBox.shrink();
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return Center(child: Text(l10n.deezerSearchFailed, textAlign: TextAlign.center));

                final tracks = snapshot.data ?? [];
                if (tracks.isEmpty) return Center(child: Text(l10n.noSearchResults));
                return ListView.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    final album = track.album;
                    return ListTile(
                      key: ValueKey(track.id),
                      title: Text(track.title),
                      subtitle: Text(album == null || album.isEmpty ? track.artist : '${track.artist} · $album'),
                      onTap: () => _showTrack(track),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
