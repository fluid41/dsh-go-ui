import 'dart:async';

import 'package:flutter/services.dart';

import 'background_protection.dart';

/// Lifecycle of the on-device Linux runtime and the local DSH server.
enum RuntimePhase {
  notInstalled,
  installing,
  installed,
  starting,
  running,
  stopping,
  error;

  static RuntimePhase parse(Object? wire) =>
      RuntimePhase.values.firstWhere((p) => p.name == wire, orElse: () => RuntimePhase.error);

  bool get isBusy => this == installing || this == starting || this == stopping;
}

/// Which profile the local DSH boots: the user's `web`, or the rescue profile.
enum EngineMode {
  normal,
  safe;

  static EngineMode parse(Object? wire) => wire == 'safe' ? safe : normal;
}

/// Where the safe-mode state machine stands (Kotlin `SafeState`).
enum SafeModeState {
  /// Normal starts.
  off,

  /// Starts use the rescue profile until the user asks for normal mode.
  on,

  /// Back in normal mode on trial: a counted failure within two minutes returns to [on].
  probation;

  static SafeModeState parse(Object? wire) => switch (wire) {
    'on' => on,
    'probation' => probation,
    _ => off,
  };
}

/// How a run that nobody asked to stop ended (Kotlin `FailureKind`).
enum FailureKind {
  /// The shell could not execute DSH before its login line.
  launchFailed,

  /// DSH printed a fatal error before its login line.
  startupFailed,

  /// DSH printed a fatal error within two minutes of its login line.
  crashedEarly,

  /// DSH printed a fatal error after running longer than that.
  crashedLate,

  /// The process went away without a DSH fatal error (low memory, battery saver, ...).
  killed,

  /// The output mentions a full disk.
  noSpace;

  static FailureKind? parse(Object? wire) => FailureKind.values.where((k) => k.name == wire).firstOrNull;

  /// Counts toward the two consecutive failures that switch to safe mode.
  bool get counts => this == startupFailed || this == crashedEarly;

  /// A plugin or configuration problem (DSH itself reported it).
  bool get isFatal => this == startupFailed || this == crashedEarly || this == crashedLate;
}

/// The last unexpected exit of the local DSH, classified natively.
class RuntimeFailure {
  const RuntimeFailure({
    required this.kind,
    required this.at,
    this.exitCode = 0,
    this.safeMode = false,
    this.summary,
    this.requiredRows = const [],
    this.suspects = const [],
    this.recent = const [],
    this.diagnostics,
    this.upSeconds,
    this.causeUnknown = false,
  });

  static RuntimeFailure? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final kind = FailureKind.parse(raw['kind']);
    if (kind == null) return null;
    List<String> strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e is String && e.isNotEmpty) e,
          ]
        : const [];
    return RuntimeFailure(
      kind: kind,
      at: DateTime.fromMillisecondsSinceEpoch((raw['at'] as num?)?.toInt() ?? 0),
      exitCode: (raw['exitCode'] as num?)?.toInt() ?? 0,
      safeMode: raw['safeMode'] == true,
      summary: raw['summary'] as String?,
      requiredRows: strings(raw['requiredRows']),
      suspects: strings(raw['suspects']),
      recent: strings(raw['recent']),
      diagnostics: raw['diagnostics'] as String?,
      upSeconds: (raw['upSeconds'] as num?)?.toInt(),
      causeUnknown: raw['causeUnknown'] == true,
    );
  }

  final FailureKind kind;
  final DateTime at;
  final int exitCode;

  /// The failed run was itself a safe-mode run.
  final bool safeMode;

  /// First fatal line (English, from DSH).
  final String? summary;

  /// Built-in rows the startup audit names; broken, not necessarily the culprit.
  final List<String> requiredRows;

  /// Packages named by the crash output.
  final List<String> suspects;

  /// Bundles enabled or upgraded since the last good run.
  final List<String> recent;

  /// Guest path of DSH's startup diagnostics file.
  final String? diagnostics;
  final int? upSeconds;

  /// The native side only knows the run didn't end cleanly (HarmonyOS, where
  /// the engine shares the app's process: the system or the person ending the
  /// app looks the same as a crash), so nothing may name a cause.
  final bool causeUnknown;

  /// Crash-output suspects first, then recent changes.
  List<String> get culprits => {...suspects, ...recent}.toList();
}

/// Snapshot of the native runtime (see docs/architecture.md, "RuntimeStatus").
/// HarmonyOS's background grant, as its native side reports it. Android has none.
class RuntimeBackgroundTask {
  const RuntimeBackgroundTask({required this.phase, required this.foreground});

  /// The phase of the long-running task: the turn goes on, with no deadline.
  static const longRunningPhase = 7;

  final int phase;

  /// The app is on screen, so a task ending now is the return, not the system's doing.
  final bool foreground;

  bool get longRunning => phase == longRunningPhase;

  static RuntimeBackgroundTask? fromMap(Object? raw) => switch (raw) {
    {'phase': final num phase, 'foreground': final bool foreground} => RuntimeBackgroundTask(
      phase: phase.toInt(),
      foreground: foreground,
    ),
    _ => null,
  };
}

class RuntimeStatus {
  const RuntimeStatus({
    required this.phase,
    this.abi,
    this.bundledVersion,
    this.installedVersion,
    this.dshVersion,
    this.nodeVersion,
    this.baseUrl,
    this.token,
    this.managedSkillGeneration,
    this.error,
    this.mode = EngineMode.normal,
    this.workspaceRecovery = false,
    this.safeState = SafeModeState.off,
    this.safeReason,
    this.strikes = 0,
    this.autoSafe = true,
    this.failure,
    this.mainFailure,
    this.healthyAt,
    this.networkBlocked = false,
    this.networkBlockedAt,
    this.directEngineEnabled = false,
    this.directEngineAvailable = false,
    this.directEngineActive = false,
    this.directEngineFallbackReason,
    this.tawcEngineEnabled = false,
    this.tawcEngineAvailable = false,
    this.tawcEngineActive = false,
    this.tawcRecoveryAvailable = false,
    this.currentExecutionMode,
    this.launchSelectedMode,
    this.launchSpawned = false,
    this.launchFailureReason,
    this.tidyingFiles = false,
    this.resetPending = false,
    this.backgroundTask,
    this.longTaskEligible = false,
    this.continuedRun = false,
  });

  const RuntimeStatus.unknown() : this(phase: RuntimePhase.notInstalled);

  final RuntimePhase phase;

  /// Null where there's no such grant.
  final RuntimeBackgroundTask? backgroundTask;

  /// This build may ask HarmonyOS for a long-running task for a turn (debug and
  /// device builds have the permission, store builds don't). The system can still
  /// say no, or take it back.
  final bool longTaskEligible;
  final String? abi;
  final String? bundledVersion;
  final String? installedVersion;
  final String? dshVersion;
  final String? nodeVersion;
  final String? baseUrl;
  final String? token;

  /// Native grant generation for bundled-skill writes only (runtime ready and
  /// Flutter attachment). Unknown means the
  /// native transaction must reject admission; this is not general RPC authority.
  final int? managedSkillGeneration;
  final String? error;

  /// Mode of the running process, or the mode the next start will use.
  final EngineMode mode;

  /// Uses the persistent independent workspace index on this local runtime.
  /// This is a launch setting, not evidence that workspace services are ready.
  final bool workspaceRecovery;
  final SafeModeState safeState;

  /// Why safe mode is on: `manual`, `auto` (two failures in a row) or `probation` (normal mode failed again).
  final String? safeReason;

  /// Consecutive counted failures of the main profile.
  final int strikes;

  /// Switch to safe mode by itself after two consecutive failures (default on).
  final bool autoSafe;

  /// The last unexpected exit; cleared once a later run gets going.
  final RuntimeFailure? failure;

  /// The main profile's last failure: what safe mode is there to fix.
  final RuntimeFailure? mainFailure;

  /// When the current normal run will count as healthy (two minutes after its login line).
  final DateTime? healthyAt;

  /// Android reports this app's network blocked right now (e.g. a vendor background policy).
  final bool networkBlocked;

  /// When the latest such block started; kept after it lifts.
  final DateTime? networkBlockedAt;

  /// App-local launch option. Unknown/older runtimes remain on the default path.
  final bool directEngineEnabled;
  final bool directEngineAvailable;
  final bool directEngineActive;
  final String? directEngineFallbackReason;

  /// The tawcroot launch, on by default (native `TawcrootLaunch`); one of it and Direct is on at most.
  final bool tawcEngineEnabled;
  final bool tawcEngineAvailable;
  final bool tawcEngineActive;

  /// Android can offer the opt-in launcher for the most recent PRoot failure.
  final bool tawcRecoveryAvailable;

  /// Native process observation, never inferred from the saved direct preference.
  final String? currentExecutionMode;

  /// Latest attempt, including attempts that failed before spawning a process.
  final String? launchSelectedMode;
  final bool launchSpawned;
  final String? launchFailureReason;

  /// The start in progress has been turning PRoot's fake hard links into real
  /// files for more than a moment (once per install, before Direct launch).
  final bool tidyingFiles;

  /// A reset was committed and hasn't finished (HarmonyOS): it finishes as the
  /// app opens, and nothing starts until it has.
  final bool resetPending;

  /// iOS: the system is letting the engine keep running while the app is away.
  final bool continuedRun;

  Map<String, Object?> get launchDiagnostics => {
    'directEngineEnabled': directEngineEnabled,
    'directEngineAvailable': directEngineAvailable,
    'directEngineActive': directEngineActive,
    'directEngineFallbackReason': directEngineFallbackReason,
    'tawcEngineEnabled': tawcEngineEnabled,
    'tawcEngineAvailable': tawcEngineAvailable,
    'tawcEngineActive': tawcEngineActive,
    'currentExecutionMode': currentExecutionMode,
    'launchSelectedMode': launchSelectedMode,
    'launchSpawned': launchSpawned,
    'launchFailureReason': launchFailureReason,
  };

  bool get isRunning => phase == RuntimePhase.running && baseUrl != null && token != null;

  /// The install stopped because what a reset kept could not go back (Kotlin
  /// `KeepFailed`); `install(dropKept: true)` gives it up and carries on.
  bool get keepFailed => phase == RuntimePhase.error && (error?.startsWith('install failed: keep: ') ?? false);

  /// The engine is (or will next start) in safe mode.
  bool get inSafeMode => mode == EngineMode.safe;

  /// Normal mode on trial after leaving safe mode.
  bool get onProbation => safeState == SafeModeState.probation;

  factory RuntimeStatus.fromMap(Map<Object?, Object?> map) => RuntimeStatus(
    phase: RuntimePhase.parse(map['phase']),
    backgroundTask: RuntimeBackgroundTask.fromMap(map['transientTask']),
    longTaskEligible: map['longTaskEligible'] == true,
    abi: map['abi'] as String?,
    bundledVersion: map['bundledVersion'] as String?,
    installedVersion: map['installedVersion'] as String?,
    dshVersion: map['dshVersion'] as String?,
    nodeVersion: map['nodeVersion'] as String?,
    baseUrl: map['baseUrl'] as String?,
    token: map['token'] as String?,
    managedSkillGeneration: switch (map['managedSkillGeneration']) {
      final int value when value > 0 => value,
      _ => null,
    },
    error: map['error'] as String?,
    mode: EngineMode.parse(map['mode']),
    workspaceRecovery: map['workspaceRecovery'] == true,
    safeState: SafeModeState.parse(map['safeState']),
    safeReason: map['safeReason'] as String?,
    strikes: (map['strikes'] as num?)?.toInt() ?? 0,
    autoSafe: map['autoSafe'] != false,
    failure: RuntimeFailure.fromMap(map['failure']),
    mainFailure: RuntimeFailure.fromMap(map['mainFailure']),
    healthyAt: switch (map['healthyAt']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      _ => null,
    },
    networkBlocked: map['networkBlocked'] == true,
    networkBlockedAt: switch (map['networkBlockedAt']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      _ => null,
    },
    directEngineEnabled: map['directEngineEnabled'] == true,
    directEngineAvailable: map['directEngineAvailable'] == true,
    directEngineActive: map['directEngineActive'] == true,
    directEngineFallbackReason: map['directEngineFallbackReason'] as String?,
    tawcEngineEnabled: map['tawcEngineEnabled'] == true,
    tawcEngineAvailable: map['tawcEngineAvailable'] == true,
    tawcEngineActive: map['tawcEngineActive'] == true,
    tawcRecoveryAvailable: map['tawcRecoveryAvailable'] == true,
    currentExecutionMode: map['currentExecutionMode'] as String?,
    launchSelectedMode: map['launchSelectedMode'] as String?,
    launchSpawned: map['launchSpawned'] == true,
    launchFailureReason: map['launchFailureReason'] as String?,
    tidyingFiles: map['tidyingFiles'] == true,
    resetPending: map['resetPending'] == true,
    continuedRun: map['continuedRun'] == true,
  );
}

/// What "恢复上次正常的配置" would change in the main profile.
class LastKnownGood {
  const LastKnownGood({
    required this.available,
    this.at,
    this.disable = const [],
    this.enable = const [],
    this.changed = const [],
    this.patchChanged = false,
    this.empty = true,
  });

  const LastKnownGood.none() : this(available: false);

  factory LastKnownGood.fromMap(Map<Object?, Object?> map) {
    List<String> strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e is String) e,
          ]
        : const [];
    return LastKnownGood(
      available: map['available'] == true,
      at: switch (map['at']) {
        final num ms when ms > 0 => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
        _ => null,
      },
      disable: strings(map['disable']),
      enable: strings(map['enable']),
      changed: strings(map['changed']),
      patchChanged: map['patchChanged'] == true,
      empty: map['empty'] != false,
    );
  }

  /// A snapshot exists and the main profile exists.
  final bool available;
  final DateTime? at;

  /// Bundles that would be turned off (added or upgraded since).
  final List<String> disable;

  /// Bundles that would be turned back on.
  final List<String> enable;

  /// Of [disable]: upgraded in place since (can only be turned off, not downgraded).
  final List<String> changed;

  /// The settings layer (`cordis.patch.yml`) would go back to the snapshot's.
  final bool patchChanged;

  /// Restoring would change nothing.
  final bool empty;

  /// Restoring is possible and would change something.
  bool get useful => available && !empty;
}

/// A home-level file that applies to every profile, the safe one included.
class SafeHazard {
  const SafeHazard({required this.path, required this.kind, required this.detail});

  factory SafeHazard.fromMap(Map<Object?, Object?> map) => SafeHazard(
    path: map['path'] as String? ?? '',
    kind: map['kind'] as String? ?? '',
    detail: map['detail'] as String? ?? '',
  );

  /// Guest path, e.g. `/root/.dsh/.env`.
  final String path;

  /// `homePatch`, `homeEnv` or `cwdEnv`.
  final String kind;

  /// One Chinese sentence.
  final String detail;
}

/// Whether the Linux environment can see the phone's shared storage.
class StorageAccess {
  const StorageAccess({
    required this.granted,
    required this.permission,
    required this.legacy,
    this.guestPath = '/sdcard',
  });

  factory StorageAccess.fromMap(Map<Object?, Object?> map) => StorageAccess(
    granted: map['granted'] == true,
    permission: map['permission'] == true,
    legacy: map['legacy'] == true,
    guestPath: map['guestPath'] as String? ?? '/sdcard',
  );

  final bool granted;

  /// The runtime permission is granted (may still need "All files access" when not [legacy]).
  final bool permission;
  final bool legacy;
  final String guestPath;
}

sealed class RuntimeEvent {
  const RuntimeEvent();
}

class RuntimeStatusEvent extends RuntimeEvent {
  const RuntimeStatusEvent(this.status);
  final RuntimeStatus status;
}

class RuntimeProgressEvent extends RuntimeEvent {
  const RuntimeProgressEvent({required this.step, required this.done, required this.total});
  final String step;
  final int done;
  final int total;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0, 1).toDouble();
}

class RuntimeLogEntry {
  const RuntimeLogEntry(this.seq, this.line, this.stream);

  factory RuntimeLogEntry.fromMap(Map<Object?, Object?> raw) =>
      RuntimeLogEntry(raw['seq'] as int, raw['line'] as String, raw['stream'] as String);

  final int seq;
  final String line;
  final String stream;
}

class RuntimeLogsEvent extends RuntimeEvent {
  const RuntimeLogsEvent(this.entries);
  final List<RuntimeLogEntry> entries;
}

class RuntimeLogSnapshot {
  const RuntimeLogSnapshot(this.entries, this.throughSeq);
  final List<RuntimeLogEntry> entries;
  final int throughSeq;
}

/// One-off message from the native side, e.g. "已用安全模式启动".
class RuntimeNoticeEvent extends RuntimeEvent {
  const RuntimeNoticeEvent(this.text);
  final String text;
}

/// See [RuntimeBridge.backgroundSettings].
class BackgroundSettingsInfo {
  const BackgroundSettingsInfo({this.vendor, this.label});
  final String? vendor;
  final String? label;
}

/// What 「重置运行环境」 keeps of the old /root (Kotlin `ResetKeep`); the next
/// install puts it back.
class ResetKeep {
  const ResetKeep({this.uiAndSkills = false, this.pluginsAndSettings = false});

  /// `$DSH_HOME/dsh-go` (ui.json) and the user's skills.
  final bool uiAndSkills;

  /// Installed plugins with their settings, `cordis.patch.yml` and `.env`.
  final bool pluginsAndSettings;

  /// The reset dialog's starting choice.
  static const suggested = ResetKeep(uiAndSkills: true);

  List<String> get wire => [if (uiAndSkills) 'uiAndSkills', if (pluginsAndSettings) 'pluginsAndSettings'];

  ResetKeep copyWith({bool? uiAndSkills, bool? pluginsAndSettings}) => ResetKeep(
    uiAndSkills: uiAndSkills ?? this.uiAndSkills,
    pluginsAndSettings: pluginsAndSettings ?? this.pluginsAndSettings,
  );

  @override
  bool operator ==(Object other) =>
      other is ResetKeep && other.uiAndSkills == uiAndSkills && other.pluginsAndSettings == pluginsAndSettings;

  @override
  int get hashCode => Object.hash(uiAndSkills, pluginsAndSettings);

  @override
  String toString() => 'ResetKeep(${wire.join(', ')})';
}

/// Transaction outcome plus whether its native runtime scope is still current.
class ManagedSkillInstallResponse {
  const ManagedSkillInstallResponse({this.result, this.current = false, this.reason});
  final String? result;
  final bool current;
  final String? reason;
}

/// Dart side of the `dsh/runtime` platform channels implemented in Kotlin.
///
/// No local engine exists in this build, so every method is a stub: it returns an
/// empty result at once and never calls a platform channel, opens no stream of
/// its events and leaves no timer behind.
class RuntimeBridge {
  RuntimeBridge({MethodChannel? methods, EventChannel? events});

  /// Closes at once: this build has no runtime events to report.
  Stream<RuntimeEvent> get events => const Stream<RuntimeEvent>.empty();

  Future<RuntimeStatus> status() => Future.value(const RuntimeStatus.unknown());

  /// Serializes local bundled-skill IO with native rootfs activation/reset. A
  /// retired request can have completed an earlier file commit: no rollback is
  /// implied by [ManagedSkillInstallResponse.current] being false. Tokens stay
  /// private to this channel and must never be logged.
  Future<ManagedSkillInstallResponse> installManagedSkill({
    required String requestId,
    required String expectedRoot,
    required String expectedToken,
    required int? expectedGeneration,
    required String name,
    required Map<String, String> files,
  }) => Future.value(const ManagedSkillInstallResponse());

  /// Exact cancellation; the worker retains its slot until physical IO exits.
  Future<void> cancelManagedSkill(String requestId) => Future.value();

  /// [dropKept]: give up what a reset kept but cannot be put back.
  Future<void> install({bool dropKept = false}) => Future.value();

  /// [phoneStorage] mounts the phone's shared storage at /sdcard (needs [requestStorage] first).
  /// [mode] null keeps the current mode; [EngineMode.normal] while in safe mode starts the
  /// two-minute trial back in normal mode. [visualReplies] writes the dsh-ui section
  /// into the managed AGENTS.md.
  Future<void> start({
    Map<String, String> env = const {},
    bool phoneStorage = false,
    EngineMode? mode,
    bool visualReplies = true,
  }) => Future.value();

  Future<LastKnownGood> lastKnownGood() => Future.value(const LastKnownGood.none());

  /// Puts the main profile's plugin list and settings layer back to the last good run's;
  /// resolves with what changed. Needs the engine stopped (or in safe mode).
  Future<LastKnownGood> restoreLastKnownGood() => Future.value(const LastKnownGood.none());

  /// HarmonyOS: whether this build may schedule system reminders: `granted`,
  /// `denied` or `unsupported`.
  Future<String?> reminderAccess() => Future.value();

  Future<List<SafeHazard>> safePreflight() => Future.value(const <SafeHazard>[]);

  /// Renames the given preflight files to `<name>.off-<time>`; returns the new guest paths.
  Future<List<String>> moveAside(List<String> paths) => Future.value(const <String>[]);

  Future<void> clearFailure() => Future.value();

  Future<void> setAutoSafe(bool enabled) => Future.value();

  /// Selects the local workspace index for subsequent starts. Native code
  /// verifies the engine is stopped; this call does not start or stop it.
  Future<void> setWorkspaceRecovery(bool enabled) => Future.value();

  /// Takes effect on the next start; native code rejects changes while active.
  Future<void> setDirectEngine(bool enabled) => Future.value();
  Future<void> setTawcEngine(bool enabled) => Future.value();

  /// Output around the last failure, tokens masked.
  Future<List<String>> failureLog() => Future.value(const <String>[]);

  Future<StorageAccess> storageStatus() =>
      Future.value(const StorageAccess(granted: false, permission: false, legacy: false));

  /// Shows the system storage permission prompt; resolves with the resulting access.
  Future<StorageAccess> requestStorage() =>
      Future.value(const StorageAccess(granted: false, permission: false, legacy: false));

  /// Opens Android's "All files access" page for this app (fallback when legacy access is off).
  Future<bool> openAllFilesAccess() => Future.value(false);

  /// Optional native background protection; old hosts expose no switches.
  Future<BackgroundProtection?> backgroundProtection() => Future.value();

  Future<BackgroundProtection?> setBackgroundProtection({
    bool? audioEnabled,
    bool? locationEnabled,
    bool? taskEnabled,
  }) => Future.value();

  /// Opens the relevant system settings, without assuming permission was granted.
  Future<bool> openBackgroundProtectionSettings() => Future.value(false);

  /// Whether Android leaves DSH out of battery optimization; null without the native side.
  Future<bool?> batteryExempt() => Future.value();

  /// Asks for the exemption (the system dialog, else the closest settings page); false if none opened.
  Future<bool?> requestBatteryExempt() => Future.value();

  /// The phone maker (`vivo`, `xiaomi`, `huawei`, `honor`, `oppo`, `samsung`, null for the
  /// rest) and the app's name as the system settings list it; null without the native side.
  Future<BackgroundSettingsInfo?> backgroundSettings() => Future.value();

  /// Opens the maker's background-running page, else the app's system details page:
  /// `vendor`, `details`, or null when nothing opened.
  Future<String?> openBackgroundSettings() => Future.value();

  /// Opens the maker's page for one of its own switches ([vendorSwitch]: `background`,
  /// `autostart`, `popup`), else the app's system details page: `vendor`, `details`, or null
  /// when nothing opened (also without the native side).
  Future<String?> openVendorSettings(String vendorSwitch) => Future.value();

  /// Whether the active network is metered (mobile data); null when unknown or without the
  /// native side.
  Future<bool?> networkMetered() => Future.value();

  Future<void> stop() => Future.value();

  /// HarmonyOS: closes the app and opens it again, the only way to another engine start.
  Future<void> reopenApp() => Future.value();

  /// iOS and Android: report a local turn to the native background protection owner.
  Future<void> setTurnRunning(bool running) => Future.value();

  /// Deletes the runtime with everything in /root except [keep].
  Future<void> reset({ResetKeep keep = const ResetKeep()}) => Future.value();

  /// Explicit HarmonyOS reset intent. Existing uninstall calls keep the old wire.
  Future<void> resetAndReinstall({ResetKeep keep = const ResetKeep()}) => Future.value();

  Future<List<String>> logs({int lines = 500}) => Future.value(const <String>[]);

  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) => Future.value(const RuntimeLogSnapshot([], 0));
}
