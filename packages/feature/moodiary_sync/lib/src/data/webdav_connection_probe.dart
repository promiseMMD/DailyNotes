import 'dart:convert';
import 'dart:io';

import 'package:moodiary_sync/src/data/nutstore_webdav_policy.dart';
import 'package:xml/xml.dart';

class WebDavProbeRejected implements Exception {
  const WebDavProbeRejected(this.statusCode);

  final int statusCode;
}

/// Verify access to the configured collection without creating remote state.
Future<void> probeWebDavConnection(List<String> options) async {
  final [url, username, password] = options;
  final endpoint = Uri.parse(url);
  if (endpoint.scheme != 'https' ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      username.isEmpty) {
    throw const FormatException('A valid HTTPS WebDAV endpoint is required.');
  }
  NutstoreWebDavPolicy.requireSafeEndpoint(url);
  const timeout = Duration(seconds: 12);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.openUrl('PROPFIND', endpoint).timeout(timeout);
    request.followRedirects = false;
    request.headers
      ..set('Depth', '0')
      ..contentType = ContentType('application', 'xml', charset: 'utf-8')
      ..set('Accept', 'application/xml, text/xml')
      ..set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('$username:$password'))}',
      );
    request.add(
      utf8.encode(
        '<D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/></D:prop></D:propfind>',
      ),
    );
    final response = await request.close().timeout(timeout);
    // A missing path, redirect or ordinary HTTP success is not a WebDAV
    // collection response. Never forward credentials to a redirect.
    if (response.statusCode != 207) {
      throw WebDavProbeRejected(response.statusCode);
    }
    if (!hasReadableWebDavCollection(
      await _readBody(response).timeout(timeout),
    )) {
      throw const FormatException('No readable WebDAV collection in response.');
    }
  } finally {
    client.close(force: true);
  }
}

Future<String> _readBody(HttpClientResponse response) async {
  final bytes = <int>[];
  await for (final chunk in response) {
    if (bytes.length + chunk.length > 128 * 1024) {
      throw const FormatException('WebDAV response too large.');
    }
    bytes.addAll(chunk);
  }
  return utf8.decode(bytes);
}

bool hasReadableWebDavCollection(String xml) {
  const dav = 'DAV:';
  final root = XmlDocument.parse(xml).rootElement;
  if (root.name.local != 'multistatus' || root.name.namespaceUri != dav) {
    return false;
  }
  final items = root.findElements('response', namespaceUri: dav);
  if (items.length != 1) return false;
  final item = items.single;
  if (item.getElement('href', namespaceUri: dav)?.innerText.trim().isNotEmpty !=
      true) {
    return false;
  }
  return item.findElements('propstat', namespaceUri: dav).any((property) {
    final status = property
        .getElement('status', namespaceUri: dav)
        ?.innerText
        .trim();
    if (status == null || !RegExp(r'^HTTP/[^ ]+ 200(?: |$)').hasMatch(status)) {
      return false;
    }
    return property
            .getElement('prop', namespaceUri: dav)
            ?.getElement('resourcetype', namespaceUri: dav)
            ?.getElement('collection', namespaceUri: dav) !=
        null;
  });
}
