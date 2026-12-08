// The remote DSH Host's address and launch token, kept apart in the platform
// secret store (Keystore / HUKS), never in shared preferences: the token buys
// a session cookie on the Host, so it is a password like the other secrets.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../secrets/secure_storage.dart';

/// The saved parts of the endpoint. They are stored separately so a new
/// address can be saved without dropping the token, and the other way round.
class RemoteCredentials {
  const RemoteCredentials([this._storage = const AppSecureStorage()]);

  final AppSecureStorage _storage;

  static const _urlKey = 'remote_endpoint_url';
  static const _tokenKey = 'remote_endpoint_token';

  /// The stored address and token; null when nothing usable is stored, or when
  /// the store cannot be read (the person then saves one again).
  Future<({String url, String? token})?> read() async {
    try {
      final url = await _storage.read(key: _urlKey);
      if (url == null || url.isEmpty) return null;
      final token = await _storage.read(key: _tokenKey);
      return (url: url, token: token == null || token.isEmpty ? null : token);
    } catch (_) {
      // A vault that cannot be decrypted holds nothing this run can use.
      return null;
    }
  }

  /// Writes both parts; a null or empty [token] deletes the stored one.
  Future<void> save(String url, String? token) async {
    await _storage.write(key: _urlKey, value: url);
    await _storage.write(key: _tokenKey, value: token == null || token.isEmpty ? null : token);
  }
}

final remoteCredentialsProvider = Provider<RemoteCredentials>((ref) => const RemoteCredentials());
