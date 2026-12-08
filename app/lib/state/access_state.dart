// System permissions by what they are for: first run's 「想让 DSH Go 帮你做哪些
// 事」 (lib/ui/onboarding/access_step.dart) and 设置 › 系统权限
// (lib/ui/settings/system_access_page.dart) read and open the same items here.
//
// Nothing here detects or opens anything on its own: the readings come from
// the channels the rest of the app already uses (the notify channel, the pet
// overlay channel and the voice plugin), so a grant seen here is the grant the
// feature sees.
//
// feature → items (this app decides the last one):
//
//   桌宠与悬浮窗     overlay
//   语音输入        mic
//   回复提醒        notifications (HarmonyOS, which has no other way to them)

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay_channel.dart';
import '../pets/pet_prefs.dart';
import '../runtime/runtime_state.dart';
import '../voice/voice_bridge.dart' show VoicePermission;
import 'android_features.dart';
import 'notify_state.dart';
import 'voice_model_state.dart' show VoiceModelController, voiceModelDefaultBytes;
import 'voice_state.dart';

/// The offline voice model's download in MB as the voice settings show it,
/// said before it is chosen (the voice feature downloads it once).
final voiceModelApproxMb = (voiceModelDefaultBytes / 1000000).round();

/// First run's answer about voice input, which [VoiceModelController] picks
/// up: true when 语音输入 was picked (it starts the download once), false when
/// the page was confirmed without it, absent when the page was skipped.
const onboardingWantsVoiceKey = VoiceModelController.onboardingKey;

/// What a person picks on first run: things DSH Go does, not permission names.
/// What [os] offers is [accessFeaturesFor]'s, never all of these.
enum AccessFeature { pet, voice, alerts }

/// What first run and 系统权限 offer on [os], in their order. HarmonyOS and iOS
/// have only what works there: their files and windows over other apps aren't
/// reachable, which leaves notifications their own feature.
List<AccessFeature> accessFeaturesFor(String os) => switch (os) {
  'ohos' => const [AccessFeature.alerts, AccessFeature.voice],
  _ when androidSystemFeaturesOn(os) => const [AccessFeature.pet, AccessFeature.voice],
  _ => const [AccessFeature.alerts, AccessFeature.voice],
};

/// Whether 语音输入 on [os] means the offline model's download: HarmonyOS and
/// iOS use the system's recogniser and have no model.
bool accessVoiceDownloads(String os) => androidSystemFeaturesOn(os);

/// One system permission or maker's switch, in the order first run walks
/// them: the system's own dialogs first, then settings pages, the makers'
/// pages after the system's, and the floating window last (with
/// accessibility on, the pet needs no other permission).
enum AccessItem {
  mic,
  notifications,
  overlay;

  /// Asked for on [os] with a system dialog: the answer is back when the call
  /// returns. HarmonyOS and iOS ask for notifications that way; Android's come
  /// with their channels, and this opens their settings page.
  bool dialogOn(String os) =>
      this == mic || (this == notifications && !androidSystemFeaturesOn(os));
}

/// Where an item stands.
enum AccessState {
  /// Detected on.
  on,

  /// Detected off.
  off,

  /// The person went to check it and says it is set.
  visited,

  /// Not visited yet.
  unknown;

  /// Nothing left to do for it.
  bool get settled => this == on || this == visited;
}

/// What [feature] needs, in walk order.
List<AccessItem> accessItemsFor(AccessFeature feature) {
  final items = switch (feature) {
    AccessFeature.pet => [AccessItem.overlay],
    AccessFeature.voice => [AccessItem.mic],
    AccessFeature.alerts => [AccessItem.notifications],
  };
  return [
    for (final item in AccessItem.values)
      if (items.contains(item)) item,
  ];
}

/// Everything [features] need, each item once, in walk order.
List<AccessItem> accessWalk(Iterable<AccessFeature> features) {
  final wanted = {for (final f in features) ...accessItemsFor(f)};
  return [
    for (final item in AccessItem.values)
      if (wanted.contains(item)) item,
  ];
}

/// What the phone says right now. A null grant: this phone can't tell (no
/// native side), and the item isn't offered.
class AccessReadings {
  const AccessReadings({
    this.mic,
    this.notifications,
    this.overlay,
    this.metered,
  });

  final bool? mic;
  final bool? notifications;

  /// The pet can be drawn over other apps (the permission, or accessibility).
  final bool? overlay;

  /// On mobile data (a download costs the person).
  final bool? metered;

  bool? granted(AccessItem item) => switch (item) {
    AccessItem.mic => mic,
    AccessItem.notifications => notifications,
    AccessItem.overlay => overlay,
  };
}

/// [item]'s state from [readings]; null when this phone can't tell (the
/// item is left out). A maker's switch is [AccessState.visited] once the
/// person said so, whatever the phone.
AccessState? accessStateOf(AccessItem item, AccessReadings readings, Set<AccessItem> visited) {
  return switch (readings.granted(item)) {
    true => AccessState.on,
    false => AccessState.off,
    null => null,
  };
}

// ── Reading and opening ─────────────────────────────────────────────────────

/// Reads every item and opens where each is turned on.
abstract class AccessDriver {
  Future<AccessReadings> read();

  /// The system dialog for [item], else its settings page; [again] after a
  /// denial goes to the page a dialog can no longer be raised from. False
  /// when nothing opened.
  Future<bool> open(AccessItem item, {bool again = false});
}

/// The real phone: the same channels the features use.
class SystemAccessDriver implements AccessDriver {
  SystemAccessDriver(this.ref);

  final Ref ref;

  static const _voice = MethodChannel('dsh/voice');

  static Future<T?> _safe<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      // No native side (tests, desktop), or it failed: unknown.
      return null;
    }
  }

  Future<bool?> _readMic() => _safe(
    () async => switch (await _voice.invokeMethod<String>('permission')) {
      'granted' => true,
      'denied' => false,
      _ => null,
    },
  );

  Future<bool?> _readNotifications() => _safe(() async {
    final s = await ref.read(notifyChannelProvider).status();
    return s.native ? s.enabled : null;
  });

  @override
  Future<AccessReadings> read() async {
    // Only what [accessFeaturesFor] offers there: the rest has no native side.
    // Unread, none can show as off.
    if (!androidSystemFeaturesOn(ref.read(operatingSystemProvider))) {
      final mic = _readMic();
      final notify = _readNotifications();
      final readings = AccessReadings(mic: await mic, notifications: await notify);
      ref.invalidate(notifySystemStatusProvider);
      return readings;
    }
    final bridge = ref.read(runtimeBridgeProvider);
    final pet = ref.read(petOverlayProvider.notifier);
    final mic = _readMic();
    final notify = _readNotifications();
    final metered = _safe(bridge.networkMetered);
    final overlay = _safe(pet.refresh);
    final petStatus = await overlay;
    // Keep the pages that show the same facts in step.
    ref.invalidate(notifySystemStatusProvider);
    return AccessReadings(
      mic: await mic,
      notifications: await notify,
      overlay: petStatus == null || !petStatus.native ? null : petStatus.permission.usable,
      metered: await metered,
    );
  }

  @override
  Future<bool> open(AccessItem item, {bool again = false}) async {
    final opened = await _safe<bool>(() async {
      switch (item) {
        case AccessItem.mic:
          final voice = ref.read(voiceBridgeProvider);
          // Denied for good: only the app's permission page can turn it on.
          if (await voice.requestPermission() == VoicePermission.blocked) await voice.openSettings();
          return true;
        case AccessItem.notifications:
          final notify = ref.read(notifyChannelProvider);
          if (again || androidSystemFeaturesOn(ref.read(operatingSystemProvider))) return notify.openSettings();
          // The system's dialog; refused, the step says so and 重试 comes back
          // here with [again], for the settings a dialog can no longer reach.
          await notify.requestPermission();
          return true;
        case AccessItem.overlay:
          // On with it: the pet is what the permission is for.
          await ref.read(petOverlayProvider.notifier).turnOn();
          return true;
      }
    });
    return opened ?? false;
  }
}

final accessDriverProvider = Provider<AccessDriver>((ref) => SystemAccessDriver(ref));

/// The latest readings; [AccessReadingsController.refresh] reads again (on
/// coming back from system settings).
final accessReadingsProvider = AsyncNotifierProvider<AccessReadingsController, AccessReadings>(
  AccessReadingsController.new,
);

class AccessReadingsController extends AsyncNotifier<AccessReadings> {
  @override
  Future<AccessReadings> build() => ref.read(accessDriverProvider).read();

  /// Reads again, keeping the last readings on screen meanwhile.
  Future<AccessReadings> refresh() async {
    final readings = await ref.read(accessDriverProvider).read();
    if (ref.mounted) state = AsyncData(readings);
    return readings;
  }
}

/// The makers' switches the person went to and said are set: no API reports
/// them, so this is the only record (`system_access_visited`).
final accessVisitedProvider = NotifierProvider<AccessVisitedController, Set<AccessItem>>(AccessVisitedController.new);

class AccessVisitedController extends Notifier<Set<AccessItem>> {
  static const prefsKey = 'system_access_visited';

  @override
  Set<AccessItem> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final names = prefs.getStringList(prefsKey) ?? const [];
      if (!ref.mounted) return;
      state = {...state, for (final n in names) ?AccessItem.values.asNameMap()[n]};
    } catch (_) {}
  }

  Future<void> mark(AccessItem item) async {
    if (state.contains(item)) return;
    state = {...state, item};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, [for (final i in state) i.name]);
    } catch (_) {}
  }
}

// ── First run ───────────────────────────────────────────────────────────────

/// First run's picks while it walks them (`onboarding_access`), so a launch
/// after the app was killed in system settings comes back to the same walk.
class AccessSetup {
  const AccessSetup({this.loaded = false, this.features, this.skipped = const {}});

  final bool loaded;

  /// Picked, and being walked; null before the pick (or after a skip).
  final Set<AccessFeature>? features;

  /// Items passed over with 「跳过」.
  final Set<AccessItem> skipped;
}

final accessSetupProvider = NotifierProvider<AccessSetupController, AccessSetup>(AccessSetupController.new);

class AccessSetupController extends Notifier<AccessSetup> {
  static const prefsKey = 'onboarding_access';

  Future<void>? _finishing;

  @override
  AccessSetup build() {
    unawaited(_load());
    return const AccessSetup();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (!ref.mounted) return;
      if (raw == null) {
        state = const AccessSetup(loaded: true);
        return;
      }
      final map = jsonDecode(raw) as Map<String, Object?>;
      Set<T> names<T extends Enum>(Object? list, List<T> values) => {
        if (list is List)
          for (final n in list) ?values.asNameMap()[n],
      };
      state = AccessSetup(
        loaded: true,
        features: names(map['features'], AccessFeature.values),
        skipped: names(map['skipped'], AccessItem.values),
      );
    } catch (_) {
      if (ref.mounted) state = const AccessSetup(loaded: true);
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final features = state.features;
      if (features == null) {
        await prefs.remove(prefsKey);
      } else {
        await prefs.setString(
          prefsKey,
          jsonEncode({
            'features': [for (final f in features) f.name],
            'skipped': [for (final i in state.skipped) i.name],
          }),
        );
      }
    } catch (_) {}
  }

  /// 「开启所选」: the walk starts, and the voice answer is written for the
  /// voice feature to pick up (never yes where there is no model to fetch,
  /// [accessVoiceDownloads]).
  Future<void> choose(Set<AccessFeature> features) async {
    state = AccessSetup(loaded: true, features: {...features});
    await _save();
    try {
      final prefs = await SharedPreferences.getInstance();
      final os = ref.read(operatingSystemProvider);
      await prefs.setBool(onboardingWantsVoiceKey, features.contains(AccessFeature.voice) && accessVoiceDownloads(os));
    } catch (_) {}
  }

  Future<void> skip(AccessItem item) async {
    state = AccessSetup(loaded: true, features: state.features, skipped: {...state.skipped, item});
    await _save();
  }

  /// The step is over.
  Future<void> clear() async {
    state = const AccessSetup(loaded: true);
    await _save();
  }

  /// 「继续」 on the summary: what was picked is turned on from readings taken
  /// now (an item turned on from the summary counts), and the step is over
  /// only once the settings that changes are written — killed before then,
  /// the next launch comes back to the step. Asked again meanwhile, it is the
  /// same run.
  Future<void> finish() => _finishing ??= _finish().whenComplete(() => _finishing = null);

  Future<void> _finish() async {
    final readings = await ref.read(accessReadingsProvider.notifier).refresh();
    await apply(readings);
    await clear();
  }

  /// Turns on what was picked, as far as the phone allows: the default pet
  /// unless one was chosen, its floating window once it can be drawn. Each on
  /// its own: one that fails (no native side) leaves the others.
  Future<void> apply(AccessReadings readings) async {
    final features = state.features ?? const <AccessFeature>{};
    Future<T?> attempt<T>(Future<T> Function() step) async {
      try {
        return await step();
      } catch (_) {
        return null;
      }
    }

    if (features.contains(AccessFeature.pet)) {
      await attempt(ref.read(petPrefsProvider.notifier).adoptDefault);
      if (readings.overlay == true && !ref.read(petOverlayProvider).working) {
        await attempt(ref.read(petOverlayProvider.notifier).turnOn);
      }
    }
  }
}
