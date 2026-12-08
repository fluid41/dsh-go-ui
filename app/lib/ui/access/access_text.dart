// Names, icons and one-line reasons for the system-permission items
// (lib/state/access_state.dart).

import 'package:flutter/widgets.dart';

import '../../l10n/l10n.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../theme/app_icons.dart';

extension AccessFeatureText on AccessFeature {
  IconData get icon => switch (this) {
    AccessFeature.pet => AppIcons.pet,
    AccessFeature.voice => AppIcons.voice,
    AccessFeature.alerts => AppIcons.notifications,
  };

  String title(L10n l10n) => switch (this) {
    AccessFeature.pet => l10n.accessFeaturePet,
    AccessFeature.voice => l10n.accessFeatureVoice,
    AccessFeature.alerts => l10n.accessFeatureAlerts,
  };

  /// What it needs, in one line.
  String needs(L10n l10n) => switch (this) {
    AccessFeature.pet => l10n.accessFeaturePetNeeds,
    AccessFeature.voice => l10n.accessFeatureVoiceNeeds,
    AccessFeature.alerts => l10n.accessFeatureAlertsNeeds,
  };
}

extension AccessItemText on AccessItem {
  IconData get icon => switch (this) {
    AccessItem.mic => AppIcons.voice,
    AccessItem.notifications => AppIcons.notifications,
    AccessItem.overlay => AppIcons.overlayPermission,
  };

  /// The switch as the system names it.
  String title(L10n l10n) => switch (this) {
    AccessItem.mic => l10n.accessMicTitle,
    AccessItem.notifications => l10n.accessNotifyTitle,
    AccessItem.overlay => l10n.accessOverlayTitle,
  };

  /// Why, in one line. On HarmonyOS and iOS an alert can only go out while the
  /// app runs.
  String why(L10n l10n, {required String os}) => switch (this) {
    AccessItem.mic => l10n.accessMicWhy,
    AccessItem.notifications => androidSystemFeaturesOn(os) ? l10n.accessNotifyWhy : l10n.harmonyNotifyWhy,
    AccessItem.overlay => l10n.accessOverlayWhy,
  };
}

extension AccessStateText on AccessState {
  String label(L10n l10n) => switch (this) {
    AccessState.on => l10n.accessStateOn,
    AccessState.off => l10n.accessStateOff,
    AccessState.visited => l10n.accessStateVisited,
    AccessState.unknown => l10n.accessStateUnknown,
  };
}
