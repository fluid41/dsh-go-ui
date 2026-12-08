import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'background_protection.dart';
import 'runtime_bridge.dart';

final runtimeBridgeProvider = Provider<RuntimeBridge>((ref) => RuntimeBridge());

/// [RuntimeBridge.batteryExempt]; invalidate to read it again.
final batteryExemptProvider = FutureProvider<bool?>((ref) => ref.watch(runtimeBridgeProvider).batteryExempt());

/// Re-read after native status changes and when returning from system settings.
/// Native failures must settle the pending update, not wait for automatic retries.
final backgroundProtectionProvider = FutureProvider.autoDispose<BackgroundProtection?>((ref) {
  ref.watch(localRuntimeProvider.select((s) => s.status));
  return ref.watch(runtimeBridgeProvider).backgroundProtection();
}, retry: (_, _) => null);

/// A one-off message from the runtime (e.g. "已用安全模式启动"); [seq] tells repeats apart.
class RuntimeNotice {
  const RuntimeNotice(this.seq, this.text);
  final int seq;
  final String text;
}

/// What the engine reported about moving saved paths when the app's container changed
/// (runtime/ios/storage/preload.mjs). Only ever said on iOS, and said again at every start while
/// it's still true.
enum RelocationIssue {
  /// Old history whose original location can't be proven: it's kept as it is, not repaired.
  originUnavailable('[IOS_RELOCATION_ORIGIN_UNAVAILABLE]'),

  /// Some conversations couldn't be moved and were set aside with the reason.
  sessionIsolated('[IOS_RELOCATION_SESSION_ISOLATED]');

  const RelocationIssue(this.code);

  /// How Node prints the warning's code. The rest of the line isn't for matching on.
  final String code;

  String get text => switch (this) {
    RelocationIssue.originUnavailable => appL10n.iosRelocationOriginUnavailable,
    RelocationIssue.sessionIsolated => appL10n.iosRelocationSessionIsolated,
  };
}

/// What the UI needs to know about the local runtime.
class LocalRuntimeState {
  const LocalRuntimeState({
    this.status = const RuntimeStatus.unknown(),
    this.progress,
    this.loaded = false,
    this.notice,
    this.available = true,
    this.relocation = const {},
  });

  final RuntimeStatus status;
  final RuntimeProgressEvent? progress;

  /// False until the first status arrives from the native side.
  final bool loaded;

  /// The latest notice; shown once by `SafeModeNoticeListener`.
  final RuntimeNotice? notice;

  /// False when this build has no native runtime at all (no `dsh/runtime`
  /// handler, e.g. HarmonyOS before its engine host lands): only remote hosts.
  final bool available;

  /// What this start of the engine reported; cleared when the next one begins.
  final Set<RelocationIssue> relocation;

  LocalRuntimeState copyWith({
    RuntimeStatus? status,
    RuntimeProgressEvent? progress,
    bool clearProgress = false,
    bool? loaded,
    RuntimeNotice? notice,
    bool? available,
    Set<RelocationIssue>? relocation,
  }) => LocalRuntimeState(
    status: status ?? this.status,
    progress: clearProgress ? null : (progress ?? this.progress),
    loaded: loaded ?? this.loaded,
    notice: notice ?? this.notice,
    available: available ?? this.available,
    relocation: relocation ?? this.relocation,
  );
}

/// A restart acknowledgement is not a completed filesystem reset.
enum RuntimeResetOutcome { completed, pendingReopen }

enum RuntimeResetCommitState { notCommitted, unknown, committed }

class RuntimeResetFailure implements Exception {
  const RuntimeResetFailure(this.commitState, this.cause);
  final RuntimeResetCommitState commitState;
  final Object cause;
  bool get committed => commitState == RuntimeResetCommitState.committed;
  @override
  String toString() => 'RuntimeResetFailure: ${commitState.name}';
}

/// A committed or uncertain request must not be treated as a rolled-back reset.
class RuntimeResetPending extends RuntimeResetFailure {
  const RuntimeResetPending(Object cause, {RuntimeResetCommitState commitState = RuntimeResetCommitState.committed})
    : super(commitState, cause);
  Object? get reopenError => committed ? cause : null;
}

/// This build has no on-device engine at all: the state stays at
/// [RuntimePhase.notInstalled] with nothing installed and no channel behind it, so
/// every action below is a no-op waiting for nothing.
class LocalRuntimeController extends Notifier<LocalRuntimeState> {
  @override
  LocalRuntimeState build() =>
      const LocalRuntimeState(status: RuntimeStatus.unknown(), loaded: true, available: false);

  Future<void> install() => Future.value();

  /// Installs without what a reset kept but could not put back.
  Future<void> installDroppingKept() => Future.value();

  /// The API key is not passed here: it is written to DSH's own credential store
  /// after connecting (see connection_state.dart), so it can change without a restart.
  /// Keeps the current mode: in safe mode this starts safe mode again.
  Future<void> start() => Future.value();

  /// Starts in [mode]; [EngineMode.normal] from safe mode begins the two-minute trial.
  Future<void> startIn(EngineMode mode) => Future.value();

  Future<void> stop() => Future.value();

  Future<void> reset() => Future.value();

  /// Deletes without automatically reinstalling; [keep] returns on an explicit install.
  Future<void> resetKeeping(ResetKeep keep) => Future.value();

  /// The HarmonyOS reset entry may opt in; uninstall continues using [resetKeeping].
  Future<RuntimeResetOutcome> resetAndReinstall(ResetKeep keep) => Future.value(RuntimeResetOutcome.completed);
}

final localRuntimeProvider = NotifierProvider<LocalRuntimeController, LocalRuntimeState>(LocalRuntimeController.new);

/// The engine log tail. This build has no local engine and no native log stream,
/// so it is always empty and keeps no subscription open.
class LocalRuntimeLogsController extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
}

final localRuntimeLogsProvider = NotifierProvider<LocalRuntimeLogsController, List<String>>(
  LocalRuntimeLogsController.new,
);
