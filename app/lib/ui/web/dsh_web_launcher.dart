import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../../state/plugins_state.dart' show installedPluginsProvider;
import '../../state/remote_endpoint.dart';
import '../../state/settings_state.dart';
import '../../state/ui_mode_state.dart';
import 'web_target.dart';
import 'web_view_page.dart';

/// Where the active host's DSH Web can be opened from.
sealed class DshWebAccess {
  const DshWebAccess();
}

/// 本机: the DSH Web UI of the endpoint this build talks to, served by the
/// other machine over HTTPS with its launch token.
final class LocalDshWeb extends DshWebAccess {
  const LocalDshWeb(this.url);
  final Uri url;
}

/// No web page for this host right now; [reason] says why.
final class NoDshWeb extends DshWebAccess {
  const NoDshWeb(this.reason);
  final String reason;
}

/// [endpoint]'s DSH Web at its root (behind the reverse proxy's mount path, if
/// any). A launch token, when the pasted line had one, rides on the URL the
/// page opens with; the Host turns it into a cookie.
Uri remoteWebUri(RemoteEndpoint endpoint) {
  final base = endpoint.baseUri;
  final token = endpoint.token;
  return base.replace(
    path: base.path.endsWith('/') ? base.path : '${base.path}/',
    queryParameters: token == null || token.isEmpty ? null : {'token': token},
  );
}

/// The active host's DSH Web, if it has one the app can reach.
final dshWebAccessProvider = Provider.autoDispose<DshWebAccess>((ref) {
  final host = ref.watch(activeHostProvider);
  switch (host.kind) {
    case HostKind.local:
      final endpoint = ref.watch(remoteEndpointProvider);
      if (!endpoint.hasBaseUri) {
        return NoDshWeb(appL10n.webConnectHostFirst(appL10n.commonRemoteHost));
      }
      return LocalDshWeb(remoteWebUri(endpoint));
    // A stored SSH or relay host has no page in this build.
    case HostKind.ssh || HostKind.relay:
      return NoDshWeb(appL10n.remoteUnavailable);
  }
});

/// A page that decides how it is left for DSH Web: [openDshWeb] from inside
/// it (its rows that say 「在网页版编辑此项」) hands the target to [onOpen]
/// instead, which lands it and goes there when the page can be left — a page
/// whose own edits DSH Web would otherwise race (plugin_config_page.dart).
class DshWebOpenScope extends InheritedWidget {
  const DshWebOpenScope({super.key, required this.onOpen, required super.child});

  final void Function(DshWebTarget target) onOpen;

  static DshWebOpenScope? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<DshWebOpenScope>();

  @override
  bool updateShouldNotify(DshWebOpenScope oldWidget) => false;
}

/// Opens the active host's official DSH Web, landing on [target]. In
/// 网页模式 the home page itself goes there (no second page on top). Inside
/// a [DshWebOpenScope] the page around decides.
void openDshWeb(BuildContext context, WidgetRef ref, {DshWebTarget target = const DshWebTarget()}) {
  if (DshWebOpenScope.maybeOf(context) case final scope?) {
    scope.onOpen(target);
    return;
  }
  // A plugin's entry id is no name its card has: name its bundle.
  if (target.pluginItem.isNotEmpty) target = target.withPluginNames(ref.read(installedPluginsProvider).value);
  if (ref.read(uiModeProvider).web) {
    ref.read(webOpenProvider.notifier).request(target);
    return;
  }
  final Widget page;
  switch (ref.read(dshWebAccessProvider)) {
    case LocalDshWeb(:final url):
      page = WebViewPage(
        // A new endpoint or layout switch: a new page.
        key: ValueKey(url),
        url: url,
        title: context.l10n.webTitle,
        subtitle: context.l10n.commonRemoteHost,
        externalDisabledReason: context.l10n.webLocalAppOnly,
        // Android suspends the page in the background and its socket drops.
        reloadAfterBackground: const Duration(seconds: 60),
        dshWeb: true,
        phoneLayout: ref.read(settingsProvider).webPhoneLayout,
        openTarget: target,
      );
    case NoDshWeb(:final reason):
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(reason)));
      return;
  }
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}
