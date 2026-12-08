import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../remote/link_status.dart';
import '../remote/network_watch.dart';
import '../runtime/container_paths.dart';
import 'workspaces_state.dart';
import 'hosts_state.dart';
import 'permission_default_repair.dart';
import 'remote_endpoint.dart';

/// A connected DSH host: the DSH Web endpoint this build talks to.
class HostConnection {
  const HostConnection({
    required this.client,
    String? label,
    required this.isLocal,
    this.kind = HostKind.local,
    this.hostId,
    this.name,
    this.workingDirectory,
  }) : _label = label;

  final DshClient client;

  /// A fixed label; null builds it from [kind] and [name].
  final String? _label;

  /// The host's own name; null for 本机 or when not known.
  final String? name;

  /// Shown in the chat header: "本机", "电脑 · SSH", "家里的 Mac · 远程".
  /// Built on read, so it follows a language switch on a live connection.
  String get label => _label ?? hostLabel(kind, name);
  final bool isLocal;
  final HostKind kind;
  final String? hostId;

  /// Default cwd for new sessions on a remote host (absolute, `~` resolved);
  /// null lets the remote DSH pick.
  final String? workingDirectory;
}

typedef LocalClientConnector = Future<DshClient> Function({required Uri baseUri, String? token});

/// [DshClient.connect]; tests swap it to decide when a connect finishes.
final localClientConnectorProvider = Provider<LocalClientConnector>(
  (ref) => ({required baseUri, token}) => _dial(baseUri, token),
);

/// Dials [baseUri], logging in first when the pasted line carried a token.
///
/// A Host that needs no sign-in answers unauthenticated requests, so a token
/// is a property of the pasted line, not a requirement of this app.
Future<DshClient> _dial(Uri baseUri, String? token) {
  if (token == null || token.isEmpty) {
    return Future.value(DshClient(DshConnection(baseUri), backgroundLists: true));
  }
  return DshClient.connect(baseUri: baseUri, token: token, backgroundLists: true, startMux: false);
}

/// Connects to the DSH Host of [remoteEndpointProvider] once it has an address.
/// The Host is another machine; this app only draws its native UI.
class LocalConnectionController extends AsyncNotifier<HostConnection?> {
  @override
  Future<HostConnection?> build() async {
    // This build's ref: `ref` always points at the newest build, so only
    // `r.mounted` tells that a token change superseded this one.
    final r = ref;
    // Riverpod's own retries give up after a while; resume and network
    // changes try a failed connect again.
    final kicks = r.read(networkKicksProvider).listen((_) {
      if (!r.mounted) return;
      final mux = state.value?.client.mux;
      if (state.hasError && !state.isLoading) {
        r.invalidateSelf();
      } else if (mux?.state == DshConnectionState.reconnecting) {
        // Back on screen (after a phone task, say) while the link waits out a
        // backoff of up to 10 s: try now, on the same client, so the chat and
        // her room just catch up instead of sitting on 「重新连接中」.
        mux!.reconnect();
      }
    });
    r.onDispose(() => unawaited(kicks.cancel()));
    final endpoint = r.watch(remoteEndpointProvider);
    final token = endpoint.token;
    // No address yet: nothing to dial, and the person is still pasting one.
    if (!endpoint.hasBaseUri) return null;

    if (ContainerPaths.enabled) {
      final paths = await ContainerPaths.refresh();
      if (!r.mounted) return null;
      if (r.read(activeHostProvider).isLocal) {
        await r.read(workspacePrefsProvider.notifier).relocate(paths);
      }
      if (!r.mounted) return null;
    }

    final client = await r.read(localClientConnectorProvider)(baseUri: endpoint.baseUri, token: token);
    if (!r.mounted) {
      await client.close();
      return null;
    }
    r.onDispose(() => unawaited(client.close()));
    (Object, StackTrace)? readyFailure;
    final ready = client.mux.ready(timeout: const Duration(seconds: 20));
    unawaited(
      ready.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          readyFailure = (error, stack);
          // Error/retry states retain their previous value. Retire our published
          // connection before closing it, without changing an unpublished build.
          if (r.mounted && identical(state.value?.client, client)) {
            state = const AsyncData(null);
          }
          unawaited(client.close());
        },
      ),
    );

    if (!r.mounted) return null;
    if (readyFailure case final failure?) Error.throwWithStackTrace(failure.$1, failure.$2);
    // Another machine, not 本机: the host list still calls this slot local, so
    // the label is fixed here instead of built from the kind.
    final connection = HostConnection(client: client, label: appL10n.commonRemoteHost, isLocal: false);
    // HTTP is usable now; keep build pending so ready failures retain Riverpod's retry policy.
    state = AsyncData(connection);
    await ready;
    if (!r.mounted) return null;
    // Another machine holds its own provider keys: the vault on this phone is
    // never pushed into it.
    // An Auto default an older app saved keeps DSH's permission presets from
    // starting; it comes out once, with a restart.
    unawaited(clearAutoDefaultPreset(r.container));

    return connection;
  }
}

final localConnectionProvider = AsyncNotifierProvider<LocalConnectionController, HostConnection?>(
  LocalConnectionController.new,
);

// ── Connection status ────────────────────────────────────────────────────────

/// Network changes and app resumes; the connection re-checks on each.
final networkKicksProvider = Provider<Stream<void>>((ref) => networkKicks());

/// [localConnectionProvider] as the link status the shell shows for the active
/// host: connecting, connected, or failed with a retryable error.
final hostLinkStatusProvider = StreamProvider.autoDispose.family<HostLinkStatus, HostRef>((ref, host) {
  if (!host.isLocal) return Stream.value(HostLinkStatus.idle);
  return Stream.value(_linkStatusOf(ref.watch(localConnectionProvider)));
});

HostLinkStatus _linkStatusOf(AsyncValue<HostConnection?> connection) => switch (connection) {
  AsyncData(:final value) => value == null ? HostLinkStatus.idle : const HostLinkStatus(HostLinkPhase.connected),
  AsyncError(:final error) => HostLinkStatus(
    HostLinkPhase.failed,
    error: HostLinkError(
      HostLinkErrorKind.other,
      error is HostLinkError ? error.message : appL10n.commonConnectionFailed,
      retryable: true,
    ),
  ),
  _ => const HostLinkStatus(HostLinkPhase.connecting),
};

/// Display name of a host as currently known.
final hostNameProvider = Provider.autoDispose.family<String?, HostRef>((ref, host) {
  return switch (host.kind) {
    HostKind.local => appL10n.commonThisPhone,
    // No saved SSH or relay host to look a name up in any more: the stored
    // preference's own name is all there is.
    HostKind.ssh || HostKind.relay => host.name,
  };
});

/// Passive observations of the active connection. Exported values contain enum
/// names, booleans and numbers, never host identifiers or raw errors.
/// Reading a snapshot does not observe or rebuild any connection provider.
class ConnectionDiagnostics {
  static const _unobserved = <String, Object?>{'host': 'not_observed', 'state': 'not_observed'};
  Map<String, Object?> _value = _unobserved;
  final _changes = StreamController<void>.broadcast();
  ProviderSubscription<HostRef>? _hostSubscription;

  Map<String, Object?> get snapshot => Map.unmodifiable(_value);

  /// Passive notifications from connections already observed by their normal
  /// callers. Subscribing never creates or retries a connection.
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() {
    _value = _unobserved;
    _hostSubscription?.close();
    _hostSubscription = null;
    unawaited(_changes.close());
  }

  void _observe(Ref ref, HostRef host, AsyncValue<HostConnection?> connection) {
    // Install only from a normal observation, after activeHost is already in
    // use. Reading a diagnostics snapshot alone never installs this listener.
    _hostSubscription ??= ref.container.listen(activeHostProvider, (previous, next) {
      if (previous == next) return;
      _value = _unobserved;
      _changed();
    });
    final value = <String, Object?>{
      'host': host.kind.name,
      'state': switch (connection) {
        AsyncData(:final value) => value == null ? 'disconnected' : 'connected',
        AsyncError() => 'failed',
        _ => 'connecting',
      },
      'observedAtEpochMs': DateTime.now().millisecondsSinceEpoch,
      if (connection.error case final error?) ...{
        'errorKind': error is HostLinkError ? error.kind.name : 'other',
        'retryable': error is HostLinkError ? error.retryable : true,
      },
    };
    _value = value;
    _changed();
    ref.onDispose(() {
      if (!identical(_value, value)) return;
      _value = _unobserved;
      _changed();
    });
  }
}

final connectionDiagnosticsProvider = Provider((ref) {
  final diagnostics = ConnectionDiagnostics();
  ref.onDispose(diagnostics.dispose);
  return diagnostics;
});

/// The host the chat UI talks to.
///
/// `AsyncData(null)` while not connected, loading while connecting, the
/// [HostConnection] once ready.
final activeConnectionProvider = Provider<AsyncValue<HostConnection?>>((ref) {
  final host = ref.watch(activeHostProvider);
  final connection = _connectionForHost(ref, host);
  ref.read(connectionDiagnosticsProvider)._observe(ref, host, connection);
  // Rebuilds can retain the previous value after its client has been disposed.
  return connection;
});

AsyncValue<HostConnection?> _connectionForHost(Ref ref, HostRef host) {
  switch (host.kind) {
    case HostKind.local:
      return ref.watch(localConnectionProvider);
    // Saved SSH and relay hosts are not reachable in this build. A stored host
    // preference for one shows as not connected, rather than falling back to
    // 本机 — which would silently be a different host than the one saved.
    case HostKind.ssh || HostKind.relay:
      return const AsyncData(null);
  }
}
