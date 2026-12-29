// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../strings.dart';
import 'session/remote_models.dart';
import 'session/remote_stats_tracker.dart' show isRetryableBusyEvent;
import 'session/session_hint.dart';

/// Windows settings panel: GPU hardware encode/decode probe and one-click
/// installation of Microsoft's official HEVC Video Extensions.
class VideoCodecSettingsSection extends StatefulWidget {
  const VideoCodecSettingsSection({super.key});

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  State<VideoCodecSettingsSection> createState() =>
      _VideoCodecSettingsSectionState();
}

class _VideoCodecSettingsSectionState extends State<VideoCodecSettingsSection> {
  Map<String, Object?>? _support;
  bool _probing = false;
  bool _installing = false;
  String? _banner;
  bool _bannerError = false;
  String? _errorDetail;

  @override
  void initState() {
    super.initState();
    if (VideoCodecSettingsSection.supported) unawaited(_probe());
  }

  bool get _busy => _probing || _installing;

  static Map<String, Object?> _map(Object? value) =>
      value is Map ? value.cast<String, Object?>() : const {};

  Future<void> _probe() async {
    if (_busy) return;
    setState(() {
      _probing = true;
      _errorDetail = null;
    });
    final result = await OpenRemoteNative.videoCodecSupport();
    if (!mounted) return;
    setState(() {
      _probing = false;
      if (result != null) {
        _support = result;
      } else if (_support == null) {
        _banner = S.of(context).gpuCodecUnknown;
        _bannerError = true;
      }
    });
  }

  Future<void> _install({bool reinstall = false}) async {
    if (_busy) return;
    final s = S.of(context);
    setState(() {
      _installing = true;
      _banner = reinstall ? s.hevcReinstalling : s.hevcInstalling;
      _bannerError = false;
      _errorDetail = null;
    });
    final result = await OpenRemoteNative.installHevcDecoder(reinstall: reinstall);
    if (!mounted) return;
    final fresh = result == null ? null : _map(result['support']);
    final ok = result?['installOk'] == true;
    final error = result?['error'] as String?;
    final detail = result?['detail'] as String?;
    setState(() {
      _installing = false;
      if (fresh != null && fresh.isNotEmpty) _support = fresh;
      _bannerError = !ok;
      _banner = ok
          ? (reinstall ? s.hevcReinstallOk : s.hevcInstallOk)
          : error == 'timeout'
          ? s.hevcInstallTimeout
          : s.hevcInstallFailed;
      _errorDetail = ok || detail == null || detail.isEmpty ? null : detail;
    });
  }

  Future<void> _openDriverSite(String vendor) async {
    final url = switch (vendor) {
      'nvidia' => 'https://www.nvidia.com/Download/index.aspx?lang=cn',
      'amd' => 'https://www.amd.com/zh-cn/support',
      'intel' =>
        'https://www.intel.cn/content/www/cn/zh/download-center/home.html',
      _ => '',
    };
    if (url.isEmpty) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Widget _statusChip({
    required String label,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(ORRadius.md),
      ),
      child: Text(
        label,
        style: context.or.text.caption.copyWith(color: color, height: 1.2),
      ),
    );
  }

  Widget _codecRow({
    required String name,
    required Map<String, Object?> encode,
    required Map<String, Object?> decode,
    required bool isH265,
  }) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final encOk = encode['supported'] == true;
    final decOk = decode['supported'] == true;
    final dxva = decode['dxva'] == true;

    final String decLabel;
    final Color decColor;
    if (decOk && dxva) {
      decLabel = s.gpuCodecSupported;
      decColor = c.online;
    } else if (decOk) {
      decLabel = s.gpuCodecDecoderUsable;
      decColor = c.online;
    } else if (isH265 && dxva) {
      decLabel = s.gpuCodecHevcGpuOnly;
      decColor = c.warning;
    } else {
      decLabel = s.gpuCodecNotSupported;
      decColor = c.textTertiary;
    }

    final String encLabel = encOk ? s.gpuCodecSupported : s.gpuCodecNotSupported;

    String? note;
    if (isH265 && !decOk && dxva) {
      note = s.gpuCodecHevcGpuOnly;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ORSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(name, style: t.body.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: ORSpace.sm,
            runSpacing: ORSpace.xs,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${s.gpuCodecEncode}：', style: t.caption),
                  _statusChip(
                    label: encLabel,
                    color: encOk ? c.online : c.textTertiary,
                    background: encOk ? c.accentSoft : c.pillBackground,
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${s.gpuCodecDecode}：', style: t.caption),
                  _statusChip(
                    label: decLabel,
                    color: decColor,
                    background: decOk || (isH265 && dxva)
                        ? c.accentSoft
                        : c.pillBackground,
                  ),
                ],
              ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(
              note,
              style: t.caption.copyWith(color: c.warning),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;

    if (!VideoCodecSettingsSection.supported) {
      return Text(s.gpuCodecNotSupported, style: t.body);
    }

    final gpuNames = _support?['gpuNames'] is List
        ? (_support!['gpuNames'] as List).whereType<String>().toList()
        : const <String>[];
    final vendor = _support?['gpuVendor'] as String? ?? 'other';
    final driver = _support?['driverVersion'] as String? ?? '';
    final encode = _map(_support?['encode']);
    final decode = _map(_support?['decode']);
    final h265Decode = _map(decode['h265']);
    final h265Ready = h265Decode['supported'] == true;
    final h265Dxva = h265Decode['dxva'] == true;

    final bannerColor = _banner == null
        ? c.textSecondary
        : _bannerError
        ? c.danger
        : _installing
        ? c.accent
        : c.online;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ORCard(
          padding: const EdgeInsets.all(ORSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.memory_rounded, color: c.accent, size: 22),
                  const SizedBox(width: ORSpace.sm),
                  Expanded(
                    child: Text(
                      gpuNames.isEmpty
                          ? (_probing ? s.gpuCodecProbing : s.gpuCodecUnknown)
                          : gpuNames.join(' / '),
                      style: t.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${s.gpuCodecDriverLine}：${driver.isEmpty ? s.gpuCodecUnknown : driver}',
                style: t.caption.copyWith(color: c.textSecondary),
              ),
              if (_probing || _installing) ...[
                const SizedBox(height: ORSpace.sm),
                const LinearProgressIndicator(minHeight: 2),
              ],
            ],
          ),
        ),
        const SizedBox(height: ORSpace.md),
        ORCard(
          padding: const EdgeInsets.symmetric(horizontal: ORSpace.md, vertical: ORSpace.xs),
          child: Column(
            children: [
              _codecRow(
                name: 'H.264',
                encode: _map(encode['h264']),
                decode: _map(decode['h264']),
                isH265: false,
              ),
              const ORDivider(),
              _codecRow(
                name: 'H.265',
                encode: _map(encode['h265']),
                decode: _map(decode['h265']),
                isH265: true,
              ),
              const ORDivider(),
              _codecRow(
                name: 'AV1',
                encode: _map(encode['av1']),
                decode: _map(decode['av1']),
                isH265: false,
              ),
            ],
          ),
        ),
        if (!h265Ready) ...[
          const SizedBox(height: ORSpace.md),
          ORCard(
            padding: const EdgeInsets.all(ORSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  h265Dxva ? s.gpuCodecHevcGpuOnly : s.gpuCodecNotSupported,
                  style: t.body.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  s.hevcInstallNote,
                  style: t.caption.copyWith(color: c.textSecondary, height: 1.45),
                ),
                const SizedBox(height: ORSpace.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ORButton(
                    label: s.hevcOneClickInstall,
                    icon: Icons.download_rounded,
                    loading: _installing,
                    size: ORButtonSize.small,
                    onPressed: _busy ? null : () => unawaited(_install()),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: ORSpace.md),
        ORCard(
          padding: const EdgeInsets.all(ORSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.codecBasicsTitle, style: t.body.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                s.codecBasicsHardware,
                style: t.caption.copyWith(color: c.textSecondary, height: 1.45),
              ),
              const SizedBox(height: 6),
              Text(
                s.codecBasicsFormats,
                style: t.caption.copyWith(color: c.textSecondary, height: 1.45),
              ),
            ],
          ),
        ),
        if (_banner != null) ...[
          const SizedBox(height: ORSpace.md),
          Text(_banner!, style: t.caption.copyWith(color: bannerColor)),
          if (_errorDetail != null) ...[
            const SizedBox(height: 4),
            SelectableText(
              _errorDetail!,
              maxLines: 3,
              style: t.caption.copyWith(color: c.textTertiary, fontSize: 11),
            ),
          ],
        ],
        const SizedBox(height: ORSpace.md),
        Wrap(
          spacing: ORSpace.sm,
          runSpacing: ORSpace.xs,
          children: [
            ORButton(
              label: s.gpuCodecRecheck,
              icon: Icons.refresh_rounded,
              variant: ORButtonVariant.secondary,
              size: ORButtonSize.small,
              loading: _probing,
              onPressed: _busy ? null : () => unawaited(_probe()),
            ),
            ORButton(
              label: s.hevcOneClickReinstall,
              icon: Icons.restart_alt_rounded,
              variant: ORButtonVariant.secondary,
              size: ORButtonSize.small,
              loading: _installing,
              onPressed: _busy ? null : () => unawaited(_install(reinstall: true)),
            ),
            if (vendor != 'other')
              ORButton(
                label: s.gpuCodecDriverUpdate,
                icon: Icons.open_in_new_rounded,
                variant: ORButtonVariant.secondary,
                size: ORButtonSize.small,
                onPressed: _busy ? null : () => unawaited(_openDriverSite(vendor)),
              ),
          ],
        ),
      ],
    );
  }
}

Future<SharedPreferences> _freshPreferences() async {
  final prefs = await SharedPreferences.getInstance();
  // A session window can be its own process with an older copy.
  await prefs.reload();
  return prefs;
}

/// A saved "codec:way" choice; "auto" when unset.
class VideoChoice {
  const VideoChoice._(this._key);

  /// How this device encodes when it is controlled.
  static const encoder = VideoChoice._('host.videoEncoder');

  /// What this device asks for, and how it decodes it, when controlling.
  static const decoder = VideoChoice._('viewer.videoDecoder');

  final String _key;

  Future<String> load() async {
    try {
      final saved = (await _freshPreferences()).getString(_key);
      if (isVideoChoice(saved)) return saved!;
    } catch (_) {}
    return 'auto';
  }

  Future<void> save(String choice) async =>
      (await SharedPreferences.getInstance()).setString(_key, choice);

  /// Decode on the CPU, for graphics drivers that garble the picture.
  static Future<bool> softwareDecode() async =>
      splitVideoChoice(await decoder.load()).$2 == 'software';
}

/// Requests the codec of [VideoChoice.decoder] once per connection. A remote device that
/// lacks the codec stays on its automatic choice.
class StartupVideoCodec {
  String? _wanted, _requested, _id;
  Timer? _retry;
  int _retries = 0;

  Future<void> load() async {
    cancel();
    final (codec, _) = splitVideoChoice(await VideoChoice.decoder.load());
    _wanted = codec == 'auto' ? null : codec;
  }

  /// The codec to request now, or null when there is nothing to do yet.
  String? take(RemoteStats stats) {
    final wanted = _wanted;
    if (wanted == null ||
        _retry != null ||
        stats.pending ||
        stats.codecPending ||
        stats.codecOptions.isEmpty) {
      return null;
    }
    _wanted = null;
    // A colour mode carries its own codec.
    if (stats.usesColorStream ||
        stats.codecPreference == wanted ||
        !stats.canSelectCodec(wanted)) {
      return null;
    }
    return _requested = wanted;
  }

  void sent(String id) => _id = id;

  /// Whether [event] is a busy reply to the startup request; [again] runs when
  /// it is time to call [take] once more.
  bool retry(Map<String, Object?> event, void Function() again) {
    if (_id == null || event['id'] != _id) return false;
    _id = null;
    if (event['kind'] != 'codec-error' ||
        _retries >= 16 ||
        !isRetryableBusyEvent(event)) {
      return false;
    }
    _retries++;
    _wanted = _requested;
    _retry = Timer(const Duration(milliseconds: 500), () {
      _retry = null;
      again();
    });
    return true;
  }

  /// Also called when the user picks a codec in the session.
  void cancel() {
    _retry?.cancel();
    _retry = null;
    _wanted = _requested = _id = null;
    _retries = 0;
  }
}

/// Tells the user when this device cannot decode the picture, or only can on
/// the CPU, and offers H.264 for this connection.
class DecodeNotice {
  // Null until loaded: then nothing is known about what the user chose.
  String? _choice;
  bool _softwareShown = false;
  VoidCallback? _remove;

  /// Also when the codec changes or the session goes away.
  void dismiss() {
    _remove?.call();
    _remove = null;
  }

  Future<void> load() async {
    dismiss();
    _choice = null;
    _softwareShown = false;
    _choice = await VideoChoice.decoder.load();
  }

  /// Once per connection, unless the user asked for H.265 or for the CPU.
  void softwareH265(BuildContext context, RemoteStats stats, VoidCallback useH264) {
    final decoder = stats.decoder ?? '';
    if (_softwareShown ||
        _choice != 'auto' ||
        !decoder.startsWith('H.265') ||
        !decoder.contains('CPU') ||
        stats.codecOptions.isEmpty ||
        stats.codecPending ||
        splitVideoChoice(stats.codecPreference).$1 == 'h265') {
      return;
    }
    _softwareShown = true;
    final s = S.of(context);
    final offered = stats.codecOptions.containsKey('h264');
    _remove = showSessionHint(
      context,
      s.softwareH265Notice,
      actionLabel: offered ? s.useH264 : null,
      onAction: offered ? useH264 : null,
      hold: const Duration(seconds: 10),
    );
  }

  void failed(BuildContext context, RemoteStats stats, VoidCallback useH264) {
    final s = S.of(context);
    final offered = stats.codec != 'h264' && stats.codecOptions.containsKey('h264');
    final software =
        (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS) &&
        splitVideoChoice(_choice ?? 'auto').$2 != 'software';
    _remove = showSessionHint(
      context,
      s.decodeFailed,
      kind: SessionHintKind.error,
      tip: offered
          ? null
          : software
          ? s.decodeFailedSoftware
          : s.decodeFailedReconnect,
      actionLabel: offered ? s.useH264 : null,
      onAction: offered ? useH264 : null,
      hold: const Duration(seconds: 15),
    );
  }
}
