// The one DSH Host this app's native UI talks to: a `dsh web` on another
// machine, dialed over HTTPS with its launch token. Nothing here starts an
// engine, and the Host's certificate comes from the desktop plugin's own CA
// (plugins/dsh-remote-connection-desktop/tls/ca.crt), which no platform trust
// store knows, so the app carries that CA itself (main.dart's HttpOverrides).

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshLaunchUrl;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'remote_credentials.dart';

/// The Host dialed before the person saved another address.
const remoteDshDefaultUrl = 'https://10.144.144.2:13341';

/// The private CA that signs the endpoint's certificate, verbatim from the
/// desktop plugin's `tls/ca.crt` (the PEM, not a base64 wrapping).
const remoteDshCaPem = '''-----BEGIN CERTIFICATE-----
MIIE9jCCAt6gAwIBAgIIYAJU8Jv+ikYwDQYJKoZIhvcNAQELBQAwGTEXMBUGA1UE
AxMORFNIIFByaXZhdGUgQ0EwHhcNMjYxMjA2MTIzMjQwWhcNMzYxMjA2MTIzMjQw
WjAZMRcwFQYDVQQDEw5EU0ggUHJpdmF0ZSBDQTCCAiIwDQYJKoZIhvcNAQEBBQAD
ggIPADCCAgoCggIBAK9jtLnQZqAvNM+n9JCr/qTwohSGmDDlnjbJ0Np4YuoltAii
5SLPmAlBDZK4+43PKzbqNvOTIhCIWmw80GJd9NdntXDE4YwYv+lNW45y500a/ESr
UUxzhQlv0q80zuai+6LNEaB1BfSE7TfmfHx3ld/wuwPR74dPVdbSyrbpQzfxNKPf
jfNQf5exo6r5JKx98Hr9e3IQM9u68xt6riSaFXkUJzRKPQdTH0QdGmt33EmyonLF
BKygg69qDTP3panwl0b05P1Elkrg1Kuyi+gLJ3Nf/QUHY8NSokvkYEVScEDg/oET
MKentEKbecYO3p+GludE6HJKTVeG1VsDzqyNJrUmIHDyq0BBIm4GYzqhl0+o0v+m
YfERt81qYOb16dAuWyg0uLTBAv273vf2Yjai1mEFJvbzUccEb9JqP1O0Z5Ws9MUq
hswh342c2pcpaNldUASHvb7GPevskZwFkuYtaZYCFKzKGmQ9RzJUiElCs59ssABq
pQEGFzDq68rxLF/NJkrW8ynh6RAOUe8wG+hAxFWfMAdRR9GlgLuW5npXMzBP8Ts9
uS47Lk23LcZZyLRAf8MPUi3kJK7jmodX4r0ed0wUOJUA4WI3ZDsTPzkl0EkoG+S7
V+h5q/cevSO4RnIIYIS5Zjid86LajvTsJRJEJcF4qd0ClBCuVBHOITeoi8YBAgMB
AAGjQjBAMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQW
BBS2IWODTHLjHFE6SYU4VWP8TlX+MzANBgkqhkiG9w0BAQsFAAOCAgEAB3FzR/ZV
LJynjMO05ZrrmFqJdaWhuTDORxoEAB78Vd1+XbDQRj7cbRvywbhG0NR9cefyqFqK
bSCknrNiMyNKCJaeL6ikrq2gA71m3YeuXWsGq6hsqqEEWgw7GrfJ9DOVo/NbNOQb
TuuM2eeIGtz+NETNnGPYBa5oCsyyQ8H2MTEnIKInqLy3ZX9wZ4FXmTjZhIIIbPQR
bInCDL0GH0ngVcR/9iUClIUJU+9Tq5JvJVONwhzUbcJtpTQzxeDe8pdqBJX8L0pm
4E6ez2IJsEdsQpfpBFLU5p3NQswgNpN7bkeE1CsgGbLuxxpozs1rSbu2Xg0x7E/p
Qzx5iOikNshMSYoMAg+R5IfKCF/+K6xU8blfBfelrvQ50ThysXohDsghg5RP0TGv
BE9AIuY3ohmZvLbf5XjgNoU1JpyB06AZnjngmXlxeDbLN9xj3QfD6lb0x5z3Rpgp
Xud7IEetpoNJZYrQ6Qii14EJJSVJXemikabJqtWoBDgs9WZPJqVrcnHqaqiqTHM7
PEqBO3H4m9x1MNinony3UfDq4QJhFL6Yl4xdPHWFUTo8aWcYHk5L96lCKr/b98a+
gehSAUusoRStcfYVTnoAfzpjT7oqWs16to8vl1762/WpKwB5Ysx14tGWOaJWd8cL
BDJn2iHEoTOZx6BKLUTTwhSEhbOE2r9r4iA=
-----END CERTIFICATE-----''';

/// Where to dial and the launch token to log in with.
class RemoteEndpoint {
  const RemoteEndpoint(this.baseUri, this.token);

  /// Before anything was saved: the default address and no token, so no
  /// connection is attempted.
  static final defaults = RemoteEndpoint(Uri.parse(remoteDshDefaultUrl), null);

  /// `https://host:port` (plus a mount path); never carries the token.
  final Uri baseUri;

  /// The Host's launch token; null or empty until the person saves one.
  final String? token;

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
    return RemoteEndpoint.defaults;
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
