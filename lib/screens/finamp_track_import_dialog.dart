// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:finamp/extensions/localizations.dart';
import 'package:finamp/services/deezer_search_client.dart';
import 'package:finamp/services/finamp_import_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class FinampTrackImportDialog extends StatefulWidget {
  const FinampTrackImportDialog({
    super.key,
    required this.track,
    required this.importer,
    required this.lookup,
    this.onIndexed,
  });

  final DeezerTrack track;
  final FinampImportClient? importer;
  final Future<bool?> Function() lookup;
  final VoidCallback? onIndexed;

  @override
  State<FinampTrackImportDialog> createState() => _FinampTrackImportDialogState();
}

class _FinampTrackImportDialogState extends State<FinampTrackImportDialog> {
  late final _lookup = widget.lookup;
  late final Future<bool?> _initialLookup;
  bool? _libraryMatch;
  bool _checking = true;
  bool _busy = false;
  bool _indexing = false;
  bool _indexTimedOut = false;
  FinampImportStatus? _status;
  FinampImportError? _error;

  @override
  void initState() {
    super.initState();
    _initialLookup = _checkLibrary();
    if (widget.importer != null) unawaited(_follow());
  }

  @override
  void dispose() {
    if (!_busy) widget.importer?.close();
    super.dispose();
  }

  Future<bool?> _checkLibrary() async {
    bool? match;
    try {
      match = await _lookup();
    } catch (_) {
      match = null;
    }
    if (mounted) {
      setState(() {
        _libraryMatch = match;
        _checking = false;
      });
    }
    return match;
  }

  Future<void> _follow({bool submit = false}) async {
    final importer = widget.importer;
    if (importer == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _indexTimedOut = false;
    });
    final trackId = widget.track.id;
    final onIndexed = widget.onIndexed;
    final elapsed = Stopwatch()..start();
    try {
      var status = await (submit ? importer.request(trackId) : importer.status(trackId));
      while (true) {
        if (mounted) setState(() => _status = status);
        if (!status.state.active) break;
        if (!mounted && elapsed.elapsed >= const Duration(minutes: 5)) return;
        await Future<void>.delayed(const Duration(seconds: 2));
        status = await importer.status(trackId);
      }
      if (status.state.complete) await _waitForIndex(onIndexed);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is FinampImportError ? e : FinampImportError.unavailable);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      } else {
        importer.close();
      }
    }
  }

  Future<void> _waitForIndex(VoidCallback? onIndexed) async {
    if (mounted) setState(() => _indexing = true);
    var match = await _initialLookup;
    for (var attempt = 0; match != true && attempt < 10; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      match = await _checkLibrary();
    }
    if (mounted) {
      setState(() {
        _indexing = false;
        _indexTimedOut = match != true;
      });
    }
    if (match ?? false) onIndexed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = _status;
    final progress = status?.progress;
    final eta = status?.etaSeconds;
    final canSubmit =
        !_busy &&
        _error == null &&
        !_checking &&
        _libraryMatch == false &&
        (status?.state == FinampImportState.idle || status?.state == FinampImportState.failed);

    return AlertDialog(
      title: Text(widget.track.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_checking)
            const LinearProgressIndicator()
          else if (!_indexing && !_indexTimedOut)
            Text(switch (_libraryMatch) {
              true => l10n.deezerTrackInJellyfin,
              false => l10n.deezerTrackNoJellyfinMatch,
              null => l10n.deezerTrackJellyfinUnavailable,
            }),
          if (widget.importer != null) const SizedBox(height: 12),
          if (_error case final error?)
            Text(l10n.finampImportError(error.name))
          else if (status != null) ...[
            if (status.state != FinampImportState.idle) Text(l10n.finampImportStatus(status.state.name)),
            if (status.state.active) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: progress),
              if (progress != null)
                Text(NumberFormat.percentPattern(Localizations.localeOf(context).toLanguageTag()).format(progress)),
              if (eta != null) Text(l10n.finampImportEta(eta)),
            ],
          ] else if (_busy && !_checking)
            const LinearProgressIndicator(),
          if (_indexing) Text(l10n.finampImportIndexing),
          if (_indexTimedOut) Text(l10n.finampImportIndexPending),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
        if (widget.importer == null && _libraryMatch != true)
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.finampImportSettings)),
        if (!_busy && (_error != null || _indexTimedOut || (_libraryMatch == null && !_checking)))
          TextButton(
            onPressed: () async {
              if (_libraryMatch == null && !_indexTimedOut) await _checkLibrary();
              if (mounted && (_error != null || _indexTimedOut)) await _follow();
            },
            child: Text(l10n.retry),
          ),
        if (canSubmit) FilledButton(onPressed: () => _follow(submit: true), child: Text(l10n.finampImportRequest)),
      ],
    );
  }
}
