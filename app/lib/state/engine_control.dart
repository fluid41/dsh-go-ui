import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_bridge.dart';

/// Multi-step engine actions on the local runtime state.
///
/// No local engine exists in this build, so every action is a no-op that leaves
/// the (always [RuntimePhase.notInstalled]) state alone and returns an empty
/// result. They take the [ProviderContainer] (not a WidgetRef) so they keep
/// working after the screen that started them is popped.
abstract final class EngineControl {
  /// Stops the local DSH, waits for exit, then requests a new start.
  /// An incomplete stop leaves the engine stopping; no new start is requested.
  /// [mode] null keeps the current mode (a restart in safe mode stays in safe mode).
  /// Returns false when the stop did not finish, so no start was requested.
  /// Without a local engine there is nothing to stop and no start to request.
  static Future<bool> restart(ProviderContainer container, {EngineMode? mode}) => Future.value(false);

  /// Changes the local index mode only after stopping, then requests a start
  /// in the existing normal/safe profile. A rejected stop or write cannot start.
  static Future<void> setWorkspaceRecovery(ProviderContainer container, {required bool enabled}) => Future.value();

  /// Starts the engine unless it is already starting or running.
  static Future<void> ensureStarted(ProviderContainer container) => Future.value();

  /// Whether the launch-time auto start should run. After two failures in a row with
  /// automatic safe mode turned off, the failure card waits for the user instead.
  /// In every other case `start()` itself picks the right mode, so callers need
  /// nothing else.
  static bool shouldAutoStart(RuntimeStatus status) =>
      !(status.safeState == SafeModeState.off && !status.autoSafe && status.strikes >= 2);

  /// What the launch-time start goes by. A run that merely didn't end cleanly
  /// (HarmonyOS, [RuntimeFailure.causeUnknown]: the system reclaiming the app
  /// reads the same) doesn't stop the next one until [shouldAutoStart] says so.
  static bool startsAtLaunch(RuntimeStatus status) {
    final unclean =
        status.phase == RuntimePhase.error &&
        status.error == null &&
        status.failure?.kind == FailureKind.killed &&
        status.failure!.causeUnknown;
    return (status.phase == RuntimePhase.installed || unclean) && shouldAutoStart(status);
  }

  /// Stops before renaming home-level files, then starts the safe profile.
  static Future<void> enterSafeMode(ProviderContainer container, {List<String> moveAside = const []}) => Future.value();

  /// Back to the user's own profile; failing again within two minutes returns to safe mode.
  static Future<void> leaveSafeMode(ProviderContainer container) => Future.value();

  /// Puts the main profile back to its last good plugin set, then starts in normal mode
  /// (from safe mode that is the two-minute trial). Needs no model, key or network.
  static Future<LastKnownGood> restoreLastKnownGood(ProviderContainer container) =>
      Future.value(const LastKnownGood.none());
}
