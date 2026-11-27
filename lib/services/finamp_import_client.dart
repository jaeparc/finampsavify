// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:http/http.dart' as http;

enum FinampImportState {
  idle,
  unavailable,
  queued,
  copying,
  added,
  present,
  conflict,
  failed;

  bool get active => this == queued || this == copying;
  bool get complete => this == added || this == present;
}

enum FinampImportError implements Exception { unauthorized, serverUnconfigured, unavailable }

class FinampImportStatus {
  const FinampImportStatus(this.state, {this.progress, this.etaSeconds});

  final FinampImportState state;
  final double? progress;
  final int? etaSeconds;
}

class FinampImportClient {
  FinampImportClient(this._http, this.address, this._password);

  final http.Client _http;
  final Uri address;
  final String _password;

  static Uri? parseAddress(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final segments = uri.pathSegments.toList();
    while (segments.isNotEmpty && segments.last.isEmpty) {
      segments.removeLast();
    }
    return uri.replace(pathSegments: [...segments, '']);
  }

  Future<FinampImportStatus> status(int trackId) => _send('GET', trackId);

  Future<FinampImportStatus> request(int trackId) => _send('POST', trackId);

  void close() => _http.close();

  Future<FinampImportStatus> _send(String method, int trackId) async {
    final request = http.Request(method, address.resolve('api/finamp/tracks/$trackId'))..followRedirects = false;
    if (_password.isNotEmpty) {
      if (address.scheme != 'https') throw FinampImportError.unauthorized;
      request.headers['X-App-Password'] = _password;
    }
    final response = await _http.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 12));
    switch (response.statusCode) {
      case 401:
      case 403:
        throw FinampImportError.unauthorized;
      case 503:
        throw FinampImportError.serverUnconfigured;
      case 200:
      case 202:
        break;
      default:
        throw FinampImportError.unavailable;
    }

    final Object? payload = jsonDecode(utf8.decode(response.bodyBytes));
    if (payload case {'state': final String value} && final Map<String, dynamic> fields) {
      final state = FinampImportState.values.byName(value);
      final copied = fields['copied'];
      final total = fields['total'];
      final eta = fields['eta'];
      return FinampImportStatus(
        state,
        progress: copied is int && total is int && total > 0 ? (copied / total).clamp(0.0, 1.0) : null,
        etaSeconds: eta is int && eta >= 0 ? eta : null,
      );
    }
    throw const FormatException('Invalid Finamp import status.');
  }
}
