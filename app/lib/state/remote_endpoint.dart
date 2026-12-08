// The one DSH Host this app's native UI talks to: a `dsh web` on another
// machine, dialed over HTTPS with its launch token. Nothing here starts an
// engine, and the Host's certificate comes from the desktop plugin's own CA
// (plugins/dsh-remote-connection-desktop/tls/ca.crt), which no platform trust
// store knows, so the app carries that CA itself (main.dart's HttpOverrides).

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshLaunchUrl;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'remote_credentials.dart';


/// Where to dial and the launch token to log in with.
class RemoteEndpoint {
  const RemoteEndpoint(this.baseUri, this.token);

  /// Nothing saved yet: no address and no token, so nothing is dialed. The
  /// app ships with no Host: the address is whatever the person pastes.
  static final empty = RemoteEndpoint(Uri(), null);

  /// `https://host:port` (plus a mount path); never carries the token.
  final Uri baseUri;

  /// The Host's launch token, when the pasted line carried one.
  final String? token;

  /// Whether there is an address to dial (see [empty]).
  bool get hasBaseUri => baseUri.host.isNotEmpty;

  bool get hasToken => token?.isNotEmpty ?? false;

  @override
  bool operator ==(Object other) => other is RemoteEndpoint && other.baseUri == baseUri && other.token == token;

  @override
  int get hashCode => Object.hash(baseUri, token);

  /// Never the token: enough to tell a configured endpoint from an empty one.
  @override
  String toString() => 'RemoteEndpoint($baseUri, ${hasToken ? 'with token' : 'no token'})';
}

/// The address and token a pasted line means. The `token` query parameter is
/// taken out of the URL: the client logs in with `GET /?token=`, so a token
/// left on [baseUri] would ride along on every request instead.
///
/// [fallback] supplies the address for a bare token and the token for a URL
/// that has none, so pasting one part keeps the other.
({Uri baseUri, String? token}) parseRemoteEndpointInput(String input, RemoteEndpoint fallback) {
  final text = input.trim();
  final launch = DshLaunchUrl.tryParse(text);
  if (launch != null) return (baseUri: launch.baseUri, token: launch.token);
  final uri = Uri.tryParse(text);
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
    return (baseUri: _dialable(uri), token: fallback.token);
  }
  return (baseUri: fallback.baseUri, token: text.isEmpty ? null : text);
}

/// [uri] as a base to dial: no query, no fragment, no user info, and a root
/// path dropped the way [DshLaunchUrl] normalizes it.
Uri _dialable(Uri uri) =>
    Uri(scheme: uri.scheme, host: uri.host, port: uri.port, path: uri.path == '/' ? '' : uri.path);

/// The endpoint the app connects to: the saved credentials once they load, and
/// after every save; the default address and no token before that.
class RemoteEndpointController extends Notifier<RemoteEndpoint> {
  late Future<void> _loaded;

  @override
  RemoteEndpoint build() {
    _loaded = _load();
    return RemoteEndpoint.empty;
  }

  /// The saved credentials have been read (a failed read counts as none).
  Future<void> get ready => _loaded;

  Future<void> _load() async {
    final saved = await ref.read(remoteCredentialsProvider).read();
    if (!ref.mounted || saved == null) return;
    final uri = Uri.tryParse(saved.url);
    // A stored address that no longer parses is no endpoint: keep the default.
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    state = RemoteEndpoint(_dialable(uri), saved.token);
  }

  /// Saves what the person pasted (see [parseRemoteEndpointInput]) and applies
  /// it, which reconnects. Returns whether the secret store took it; a failed
  /// write still applies for this run.
  Future<bool> save(String input) async {
    // A read still in flight must not overwrite what is being saved now.
    await _loaded;
    if (!ref.mounted) return false;
    final parts = parseRemoteEndpointInput(input, state);
    final next = RemoteEndpoint(parts.baseUri, parts.token);
    state = next;
    try {
      await ref.read(remoteCredentialsProvider).save(next.baseUri.toString(), next.token);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final remoteEndpointProvider = NotifierProvider<RemoteEndpointController, RemoteEndpoint>(
  RemoteEndpointController.new,
);
