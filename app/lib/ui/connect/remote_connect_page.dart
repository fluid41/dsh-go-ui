// 连接远程主机:这个裁剪版只画外部 DSH Web 的原生 UI,连哪台机器、用什么令牌
// 登录都由人在这里粘贴(桌面端给出的 `https://host:port/?token=…`,只粘 token
// 也行,地址沿用默认的 remoteDshDefaultUrl)。
//
// 启动门(ui/shell/root_gate.dart)在没有令牌时显示这一页;`save()` 让
// remoteEndpointProvider 有了令牌,启动门自己换成 ModeHome,所以这一页保存
// 成功后不跳转 —— 它只是被替换掉。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/remote_endpoint.dart';
import '../common/field_paste.dart';
import '../onboarding/onboarding_scaffold.dart';
import '../shell/page_frame.dart' show GlassIconButton;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

// 这一页的文案还没有对应的 l10n key:layout 的字符串住在 lib/l10n/parts/
// *_zh.arb 里、由 tool/l10n_merge.py 生成 lib/l10n/gen/,这一版不动它,所以先
// 用中文字面量;对得上的 common* key(粘贴、没能保存)照旧从 l10n 取。

const _title = '连接远程主机';
const _message = '还没有远程主机的登录令牌。';
const _hint = '粘贴桌面端给出的链接；只粘 token 也行';
const _connectLabel = '连接';
const _defaultLabel = '默认';
const _currentLabel = '当前';
const _tokenStaysLocal = '令牌只保存在这台手机上，由系统加密';
const _noTokenHint = '这段里没有 token，请粘整段链接或单独粘 token';
const _savedNote = '已保存，正在连接…';

/// 全屏的「连接远程主机」:一栏地址/令牌输入、默认地址和已保存地址、连接按钮。
///
/// 骨架用 first-run 页面的 [OnboardingScaffold](背景、安全区、440dp 阅读栏、
/// 键盘弹出时可滚动),没有令牌时它就是 App 的第一个页面。
class RemoteConnectPage extends ConsumerStatefulWidget {
  const RemoteConnectPage({super.key});

  @override
  ConsumerState<RemoteConnectPage> createState() => _RemoteConnectPageState();
}

class _RemoteConnectPageState extends ConsumerState<RemoteConnectPage> with FieldPaste<RemoteConnectPage> {
  /// 保存过的地址和令牌还在读时最多等这么久:存储不回应也不让这一页一直空着。
  static const _loadWait = Duration(seconds: 2);

  final _text = TextEditingController();
  final _focus = FocusNode();

  /// 秘钥存储读完了(见 [initState])。
  bool _loaded = false;
  bool _saving = false;

  /// 输入框下的一行提示:存储没写成,或者粘进来的东西里没有 token。
  String? _notice;
  bool _noticeIsError = true;

  @override
  void initState() {
    super.initState();
    _text.addListener(_refresh);
    // 秘钥存储里的地址和令牌在启动门决定显示哪一页时可能还没读完:那之前先留
    // 一块空背景(和 ModeHome 等 uiMode 一样),配好的机器就不会先闪一下表单。
    unawaited(
      Future.any<void>([
        ref.read(remoteEndpointProvider.notifier).ready,
        Future<void>.delayed(_loadWait),
      ]).then((_) => _settle(), onError: (_, _) => _settle()),
    );
  }

  @override
  void dispose() {
    _text.removeListener(_refresh);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 输入一变就重建(「连接」按不按得了看输入),并收起上一句提示:那是上一次按
  /// 「连接」的结论。
  void _refresh() => setState(() => _notice = null);

  void _settle() {
    if (mounted && !_loaded) setState(() => _loaded = true);
  }

  Future<void> _paste() async {
    final text = (await readClipboard())?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  /// 交给 [RemoteEndpointController.save]:链接、token、只给地址都认。
  Future<void> _connect() async {
    final input = _text.text.trim();
    if (input.isEmpty || _saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _notice = null;
    });
    final saved = await ref.read(remoteEndpointProvider.notifier).save(input);
    // 成功时令牌已经出现,启动门正把这一页换成首页(mounted 已为 false)。
    if (!mounted) return;
    // 只粘了一个地址:地址记下了,可没有令牌就还连不上,得说一声。
    final String? notice;
    final isError = !saved || !ref.read(remoteEndpointProvider).hasToken;
    if (!saved) {
      notice = context.l10n.commonSaveFailedRetry;
    } else if (!ref.read(remoteEndpointProvider).hasToken) {
      notice = _noTokenHint;
    } else {
      // 从设置里推上来的时候这一页不会被替换:说一句已保存,不用再按一次。
      notice = _savedNote;
    }
    setState(() {
      _saving = false;
      _notice = notice;
      _noticeIsError = isError;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 从设置、抽屉里被推上来时(这一页也是「重新填写连接」的入口)给一个返回键;
    // 作为启动门的第一页时底下没有可返回的路由,不显示。
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    // 只有作为启动门的第一页时才等秘钥存储读完:那之前留一块空背景,配好的
    // 机器不会先闪一下表单。被推上来时地址早就读完了,直接给表单。
    if (!_loaded && !canPop) return const AppBackdrop(child: SizedBox.expand());
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final endpoint = ref.watch(remoteEndpointProvider);
    final input = _text.text.trim();
    final ready = input.isNotEmpty && !_saving;
    // 存过的地址和默认地址不同时两个都列出来:一个是兜底,一个是现在用的。
    final current = endpoint.baseUri.toString();
    final currentIsCustom = _noTrailingSlash(current) != _noTrailingSlash(remoteDshDefaultUrl);
    return OnboardingScaffold(
      leading: canPop
          ? GlassIconButton(
              icon: AppIcons.back,
              tooltip: l10n.commonBack,
              grouped: false,
              onPressed: () => Navigator.of(context).maybePop(),
            )
          : null,
      children: [
        const Spacer(),
        const OnboardingHeader(icon: AppIcons.remoteHost, title: _title, message: _message),
        const SizedBox(height: 28),
        // 约三行的固定高度(expands):链接是一整行,长不长的粘贴都在里面滚,
        // 页面骨架的高度不跟着输入变。
        SizedBox(
          height: 96,
          child: TextField(
            key: const ValueKey('remote-connect-input'),
            controller: _text,
            focusNode: _focus,
            expands: true,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_connect()),
            style: AppType.mono(size: 14, color: scheme.onSurface, height: 1.4),
            decoration: InputDecoration(
              hintText: _hint,
              hintStyle: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(AppIcons.lock, size: 15, color: colors.textTertiary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_tokenStaysLocal, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
            ),
            TextButton(onPressed: _saving ? null : () => unawaited(_paste()), child: Text(l10n.commonPaste)),
          ],
        ),
        const SizedBox(height: 12),
        GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusLg,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _AddressLine(label: _defaultLabel, address: remoteDshDefaultUrl),
              if (currentIsCustom) ...[
                const SizedBox(height: 10),
                _AddressLine(label: _currentLabel, address: current, active: true),
              ],
            ],
          ),
        ),
        if (_notice case final notice?) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  _noticeIsError ? AppIcons.warning : AppIcons.success,
                  size: 15,
                  color: _noticeIsError ? colors.danger : colors.success,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  notice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _noticeIsError ? colors.danger : colors.success,
                  ),
                ),
              ),
            ],
          ),
        ],
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        FilledButton(
          key: const ValueKey('remote-connect-submit'),
          onPressed: ready ? _connect : null,
          child: _saving
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: scheme.onPrimary),
                )
              : Text(_connectLabel),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// 比较地址用:默认地址写的是不带结尾斜杠的样子。
String _noTrailingSlash(String url) => url.endsWith('/') ? url.substring(0, url.length - 1) : url;

/// 地址一行:左边一个小标签,右边等宽字体的完整地址(太长就换行,不省略)。
class _AddressLine extends StatelessWidget {
  const _AddressLine({required this.label, required this.address, this.active = false});

  final String label;
  final String address;

  /// 现在用的那个(不是默认地址):亮一档。
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 36,
          child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            address,
            style: AppType.mono(size: 13, color: active ? theme.colorScheme.onSurface : colors.textTertiary),
          ),
        ),
      ],
    );
  }
}
