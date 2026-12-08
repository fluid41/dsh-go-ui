import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'dev/frame_probe.dart';
import 'diagnostics/app_error_log.dart';
import 'feel/feel.dart';
import 'launch/launch_state.dart';
import 'links/page_links.dart' show registerPageLink, tavernPageLink;
import 'runtime/local_paths.dart';
import 'state/locale_state.dart';
import 'ui/common/third_party_licenses.dart';
import 'ui/fx/metal/metal_shader.dart';
import 'ui/fx/waves/distortion_wave.dart';
import 'ui/settings/font_licenses.dart';
import 'ui/tavern/tavern_home_page.dart';
import 'ui/theme/theme.dart';

Future<void> main() => runWithFrameProbe(_startApp);

Future<void> _startApp() async {
  if (!frameProbeEnabled) SteadyFrameBinding();
  WidgetsFlutterBinding.ensureInitialized();
  appErrorCapture.install();
  // The remote DSH Host's certificate is signed by the desktop plugin's private
  // CA, which no platform trust store knows. `DshClient.connect` takes no
  // HttpClient and `DshConnection` opens its own, but every `HttpClient()`
  // resolves its SecurityContext through `HttpOverrides.current`, so the extra
  // anchor has to be installed here, before anything connects.
  HttpOverrides.global = _RemoteDshHttpOverrides();
  // The first frame is already in the chosen language (设置 → 语言), and is the launch
  // window's own picture (启动画面, lib/launch/launch_state.dart).
  await Future.wait([AppLanguageController.load(), LaunchController.begin(), LocalPaths.load()]);
  // MIT / OFL notices must ship with the APK, not just the sources.
  // 声音与触感: the stored choices and the launch sound first; the remaining 16 WAVs
  // and shader warmups defer until after the first frame / launch settles.
  unawaited(Feel.load(deferRest: true));
  registerThirdPartyLicenses();
  registerFontLicenses();
  // dshgo://open/tavern: the page lives in ui/, which links/ does not import.
  registerPageLink(tavernPageLink, () => const TavernHomePage());
  // Edge-to-edge with transparent system bars; pages refine the icon brightness
  // through AnnotatedRegion(dshSystemOverlay(...)).
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(dshSystemOverlay(PlatformDispatcher.instance.platformBrightness));
  runApp(const ProviderScope(child: DshApp()));
  _scheduleDeferredWarmup();
}

void _scheduleDeferredWarmup() {
  void runWarmup() {
    unawaited(Feel.loadRestSounds());
    // The effects' shaders load off the launch path so the first wave or metal
    // word is ready without contending with cold start or the whale motion.
    unawaited(DistortionWave.precache());
    unawaited(MetalShader.load());
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    final launch = LaunchController.active.value;
    if (launch == null || launch.phase == LaunchPhase.leaving || launch.phase == LaunchPhase.gone) {
      runWarmup();
      return;
    }
    void onLaunch() {
      if (launch.phase == LaunchPhase.leaving || launch.phase == LaunchPhase.gone) {
        launch.removeListener(onLaunch);
        runWarmup();
      }
    }

    launch.addListener(onLaunch);
  });
}

/// The desktop plugin's private CA (`dsh-remote-connection-desktop/tls/ca.crt`).
/// A self-signed LAN endpoint publishes no chain any platform store knows, so
/// the build carries the anchor rather than trusting everything.
const _remoteDshCaPem = '''-----BEGIN CERTIFICATE-----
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

/// Trusts [_remoteDshCaPem] in every `HttpClient` the app opens.
class _RemoteDshHttpOverrides extends HttpOverrides {
  _RemoteDshHttpOverrides() : _security = _trusted();

  final SecurityContext _security;

  /// The platform roots plus the endpoint's CA: the Host is self-signed, while
  /// the app's other HTTPS traffic (community, market) keeps its usual roots.
  static SecurityContext _trusted() =>
      SecurityContext(withTrustedRoots: true)..setTrustedCertificatesBytes(utf8.encode(_remoteDshCaPem));

  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(_security);
}
