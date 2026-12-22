// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

import 'dart:async';
import 'dart:isolate';

import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../../strings.dart';
import 'control_center.dart';
import 'toolbar_menu.dart';
import 'session_chrome.dart';
import 'session_toolbar.dart';
import 'remote_models.dart';
import 'network_overlay.dart';

class ToolbarHost {
  final _port = ReceivePort();
  late final String name =
      'openremote.toolbar.${DateTime.now().microsecondsSinceEpoch}.${_port.sendPort.hashCode}';
  final Map<String, Object?> Function(String) read;
  final List<ORMenuEntry> Function()? menu;
  final _clients = <SendPort, DateTime>{};
  final _menu = ToolbarMenu();
  bool _closed = false;
  ToolbarHost(this.read, {this.menu}) {
    IsolateNameServer.registerPortWithName(_port.sendPort, name);
    _port.listen((event) {
      if (event case [String command, SendPort reply, double? value]) {
        if (command == 'leave') {
          _clients.remove(reply);
          return;
        }
        final fresh = !_clients.containsKey(reply);
        _clients[reply] = DateTime.now();
        if (command.startsWith('/')) {
          _menu.invoke(command, value);
        } else if (command != 'state') {
          read(command);
        }
        if (fresh || command != 'state') publish();
      }
    });
  }

  void publish() {
    if (_closed || _clients.isEmpty) return;
    final now = DateTime.now();
    _clients.removeWhere((_, seen) => now.difference(seen).inSeconds > 5);
    final state = {...read('state')};
    state['menu'] = _menu.snapshot(menu?.call() ?? []);
    for (final client in _clients.keys) {
      client.send(state);
    }
  }

  void dispose() {
    _closed = true;
    IsolateNameServer.removePortNameMapping(name);
    _port.close();
    _clients.clear();
  }
}

class DetachedToolbarApp extends StatefulWidget {
  const DetachedToolbarApp({
    super.key,
    this.host,
    this.channel = const MethodChannel('openremote_native/toolbar'),
  });
  final ToolbarHost? host;
  final MethodChannel channel;
  static const double barHeight = 32;
  @override
  State<DetachedToolbarApp> createState() => _DetachedState();
}

class _DetachedState extends State<DetachedToolbarApp> {
  MethodChannel get _native => widget.channel;
  final _inbox = ReceivePort();

  final _maximized = ValueNotifier(false);
  final _popoverKey = GlobalKey();
  Timer? _timer;
  Map _session = {}, _window = {};
  String _panel = '';
  bool? _syncedDark;
  void _action(String op) => unawaited(_native.invokeMethod<void>(op));
  void _send(String op, [double? value]) {
    final host = widget.host;
    if (host != null) {
      if (op != 'state' && op != 'leave') host.read(op);
      return;
    }
    final port = _window['port'] as String?;
    if (port != null) {
      IsolateNameServer.lookupPortByName(port)
          ?.send([op, _inbox.sendPort, value]);
    }
  }

  Future<void> _refresh() async {
    Map<String, dynamic>? data;
    try {
      data = await _native.invokeMapMethod<String, dynamic>('state');
    } on MissingPluginException {
      // View registration and removal can straddle a metrics update.
      return;
    }
    if (!mounted || data == null) return;
    if (widget.host != null && data['port'] != widget.host!.name) return;
    _maximized.value = data['maximized'] == true;
    if (_window.containsKey('full') &&
        (_window['full'] == true) != (data['full'] == true)) {
      _closePanel();
    }
    if (!mapEquals(_window, data)) setState(() => _window = data!);
    _send('state');
  }

  List<Rect>? _lastRects;
  void _panels(List<Rect> rects) {
    if (!mounted || listEquals(_lastRects, rects)) return;
    _lastRects = rects;
    unawaited(
      _native.invokeMethod<void>('panels', [
        for (final r in rects)
          [r.left.floor(), r.top.floor(), r.right.ceil(), r.bottom.ceil()],
      ]),
    );
  }

  void _measureFloatingPopover() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _panel.isEmpty || _panel == 'center' || _panel == 'security') {
        return;
      }
      final box = _popoverKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final topLeft = box.localToGlobal(Offset.zero);
      _panels([topLeft & box.size]);
    });
  }

  void _closePanel({bool notifyNative = true}) {
    if (_panel.isEmpty) return;
    _lastRects = null;
    setState(() => _panel = '');
    if (notifyNative) _action('collapse');
  }

  void _open(String name) {
    _lastRects = null;
    setState(() => _panel = _panel == name ? '' : name);
    if (_panel == 'center' || _panel == 'security') _send('center');
    _action(_panel.isEmpty ? 'collapse' : 'expand');
    if (_panel == 'layout' || _panel == 'stats') {
      _measureFloatingPopover();
    }
  }

  void _syncDark(bool dark) {
    if (_syncedDark == dark) return;
    _syncedDark = dark;
    unawaited(_native.invokeMethod<void>('setDark', {'dark': dark}).catchError((_) {}));
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == 'collapse' && mounted) {
      _closePanel(notifyNative: false);
    }
  }

  @override
  void initState() {
    super.initState();
    _native.setMethodCallHandler(_onNativeCall);
    _inbox.listen((data) {
      if (data is Map && mounted) {
        setState(() => _session = {..._session, ...data});
      }
    });
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _native.setMethodCallHandler(null);
    _timer?.cancel();
    _inbox.close();
    _send('leave');
    _maximized.dispose();
    super.dispose();
  }

  RemoteStats _buildStats(Map d, DateTime since) {
    final slot = (_window['slot'] as num?)?.toInt() ?? 0;
    final winStatsMap = d['windowStats'];
    final Map? slotStats =
        (slot > 0 && winStatsMap is Map) ? winStatsMap[slot] as Map? : null;
    final nativeFps = (_window['fps'] as num?)?.toDouble();
    final slotFps = (slotStats?['fps'] as num?)?.toDouble();
    final fps = (slotFps != null && slotFps > 0)
        ? slotFps
        : (nativeFps != null && nativeFps > 0)
            ? nativeFps
            : (d['fps'] as num?)?.toDouble() ?? nativeFps;
    final sentBps = (slotStats?['sentBps'] as num?)?.toInt() ?? 0;
    final kbps = sentBps > 0
        ? sentBps / 1000.0
        : (d['kbps'] as num?)?.toDouble();
    final winLat = (slotStats?['frameLatencyMs'] as num?)?.toDouble() ??
        (_window['frameLatencyMs'] as num?)?.toDouble();
    final frameLatencyMs = winLat ?? (d['frameLatencyMs'] as num?)?.toDouble();
    final vw = (slotStats?['videoWidth'] as num?)?.toDouble() ??
        (_window['videoWidth'] as num?)?.toDouble() ??
        0;
    final vh = (slotStats?['videoHeight'] as num?)?.toDouble() ??
        (_window['videoHeight'] as num?)?.toDouble() ??
        0;
    final dw = (d['sizeWidth'] as num?)?.toDouble() ?? 0;
    final dh = (d['sizeHeight'] as num?)?.toDouble() ?? 0;
    final Size? size = (vw > 0 && vh > 0)
        ? Size(vw, vh)
        : (dw > 0 && dh > 0)
            ? Size(dw, dh)
            : null;
    final dec = (slotStats?['decoder'] as String?)?.isNotEmpty == true
        ? slotStats!['decoder'] as String
        : (_window['decoder'] as String?)?.isNotEmpty == true
            ? _window['decoder'] as String
            : d['decoder'] as String?;
    final enc = (slotStats?['encoder'] as String?)?.isNotEmpty == true
        ? slotStats!['encoder'] as String
        : d['encoder'] as String?;
    final codec = (slotStats?['codec'] as String?)?.isNotEmpty == true
        ? slotStats!['codec'] as String
        : d['codec'] as String?;
    return RemoteStats(
      route: d['route'] as String?,
      protocol: d['protocol'] as String?,
      address: d['address'] as String?,
      remoteType: d['remoteType'] as String?,
      fps: fps,
      kbps: kbps,
      rtt: (d['rtt'] as num?)?.toInt(),
      loss: (d['loss'] as num?)?.toDouble(),
      size: size,
      codec: codec,
      encoder: enc,
      decoder: dec,
      frameLatencyMs: frameLatencyMs,
      since: since,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.host != null) _session = widget.host!.read('state');
    final data = _session;
    final rawDark = data['dark'] ?? _window['dark'];
    final dark = rawDark is bool
        ? rawDark
        : View.of(context).platformDispatcher.platformBrightness ==
            Brightness.dark;
    _syncDark(dark);
    final rawProfile = data['profile'] ?? _window['profile'];
    final rawAccent = data['accent'] ?? _window['accent'];
    final rawLang = data['lang'] ?? _window['lang'];
    final nativeBackdrop = _window['nativeBackdrop'] == true;
    final baseProfile = rawProfile is int && rawProfile >= 0 && rawProfile < ORHost.values.length
        ? ORPlatformProfile.forHost(ORHost.values[rawProfile])
        : ORPlatformProfile.detect();
    return ORWindowActions(
      drag: () => _action('drag'),
      toggle: () => _action('maximize'),
      minimize: () => _action('minimize'),
      close: () => _action('close'),
      maximized: _maximized,
      child: ORPlatformScope(
        profile: baseProfile.withNativeBackdrop(nativeBackdrop),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ORTheme.build(
            brightness: dark ? Brightness.dark : Brightness.light,
            accent: ORAccent.values[rawAccent is int && rawAccent >= 0 && rawAccent < ORAccent.values.length
                ? rawAccent
                : ORAccent.blue.index],
          ),
          locale: rawLang is String && rawLang.isNotEmpty ? Locale(rawLang) : null,
          supportedLocales: const [Locale('zh'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(builder: _body),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final s = S.of(context), c = context.or.colors, d = _session;
    final micOn = d['mic'] == true, micStarting = d['micStarting'] == true;
    final isApp = _window['app'] == true;
    final nativeBackdrop = _window['nativeBackdrop'] == true;
    final showMenu = _panel == 'center' || _panel == 'security';
    final entries = showMenu
        ? widget.host?.menu?.call() ??
              ToolbarMenu.restore(d['menu'] ?? const [], _send)
        : const <ORMenuEntry>[];
    final securityIndex = entries.indexWhere(
      (e) => e is ORMenuItem && e.label == s.security,
    );
    final caption = (_window['title'] as String? ?? '').split(' · ');
    final device = (d['device'] as String?)?.isNotEmpty == true
        ? d['device'] as String
        : (_window['device'] as String?)?.isNotEmpty == true
            ? _window['device'] as String
            : caption.first;
    final label = caption.length > 1
        ? caption.skip(1).join(' · ')
        : s.sessionDisplays;
    final since = DateTime.fromMillisecondsSinceEpoch(
      (d['since'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
    );
    final stats = _buildStats(d, since);
    final slot = (_window['slot'] as num?)?.toInt() ?? 0;
    Uint8List? appIconBytes;
    if (isApp && slot > 0 && d['windowIcons'] is Map) {
      final raw = (d['windowIcons'] as Map)[slot];
      if (raw is Uint8List && raw.isNotEmpty) appIconBytes = raw;
    }
    Widget button(
      String text,
      IconData icon,
      VoidCallback? action, {
      bool active = false,
    }) => Tooltip(
      message: text,
      preferBelow: false,
      child: SessionBarChip(
        slim: true,
        onTap: action,
        child: Icon(
          icon,
          size: 15,
          color: action == null
              ? c.textTertiary
              : active
              ? c.online
              : c.textSecondary,
        ),
      ),
    );
    final currentMode = d['mode'] as String? ?? 'single';
    if (_panel == 'layout' || _panel == 'stats') {
      _measureFloatingPopover();
    }
    return Material(
      color: Colors.transparent,
      child: Column(
        children: [
          SizedBox(
            height: DetachedToolbarApp.barHeight,
            child: SessionToolbar(
              height: DetachedToolbarApp.barHeight,
              device: device,
              leading: 0,
              leadingWidget: defaultTargetPlatform == TargetPlatform.macOS
                  ? ORMacTrafficLights(
                      onClose: () {
                        _closePanel();
                        _action('close');
                      },
                      onMinimize: () {
                        _closePanel();
                        _action('minimize');
                      },
                      onFullScreen: () {
                        _closePanel();
                        _action('full');
                      },
                      onZoom: () {
                        _closePanel();
                        _action('maximize');
                      },
                    )
                  : null,
              opaqueVideo: !nativeBackdrop,
              trailing: defaultTargetPlatform != TargetPlatform.macOS
                  ? const ORWindowCaptionButtons(size: 24, maximize: true)
                  : null,
              security: _maximized,
              warning: () => d['warning'] == true,
              onSecurity: (_) => _open('security'),
              tabs: (_) => SessionTabStrip(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onPanStart: (_) => _action('drag'),
                      child: SessionTab(
                        slim: true,
                        leading: appIconBytes != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Image.memory(
                                  appIconBytes,
                                  width: 14,
                                  height: 14,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                ),
                              )
                            : null,
                        icon: appIconBytes == null
                            ? (isApp
                                ? AppIcons.window
                                : _window['virtual'] == true ||
                                      (d['virtualIds'] is List &&
                                          (d['virtualIds'] as List).contains(
                                            _window['display'],
                                          ))
                                ? AppIcons.addToQueue
                                : AppIcons.desktop)
                            : null,
                        label: label,
                        selected: true,
                        maxLabelWidth: 160,
                      ),
                    ),
                    button(
                      s.multiScreen,
                      currentMode == 'split'
                          ? AppIcons.viewQuilt
                          : AppIcons.gridView,
                      () => _open('layout'),
                      active: _panel == 'layout',
                    ),
                    if (!isApp)
                      button(
                        s.addVirtualDisplay,
                        AppIcons.add,
                        d['add'] == true ? () => _send('add') : null,
                      ),
                  ],
                ),
              ),
              signal: (compact) => SessionSignal(
                slim: true,
                stats: stats,
                isLive: true,
                since: since,
                compact: compact,
                onTap: () => _open('stats'),
              ),
              microphone: button(
                micStarting ? s.cancelMic : micOn ? s.closeMic : s.openMic,
                micOn ? AppIcons.mic : AppIcons.micOff,
                d['canMic'] == true
                    ? () => _send(micOn || micStarting ? 'mic-off' : 'mic-on')
                    : null,
                active: micOn,
              ),
              menuOpen: showMenu,
              onCenter: () => _open('center'),
            ),
          ),
          if (showMenu)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(''),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: LayoutBuilder(
                    builder: (context, bounds) => Align(
                      alignment: Alignment.topRight,
                      child: sessionControlCenter(
                        s,
                        entries,
                        key: ValueKey(_panel),
                        onPanels: _panels,
                        initialOpen:
                            _panel == 'security' && securityIndex >= 0
                            ? securityIndex
                            : null,
                        anchorX: bounds.maxWidth,
                        maxHeight: bounds.maxHeight,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (_panel == 'layout' || _panel == 'stats')
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(''),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                  child: Align(
                    alignment: _panel == 'layout'
                        ? Alignment.topCenter
                        : Alignment.topRight,
                    child: GestureDetector(
                      onTap: () {},
                      child: SingleChildScrollView(
                        child: KeyedSubtree(
                          key: _popoverKey,
                          child: _panel == 'layout'
                              ? ORMenuPanel(
                                  width: 210,
                                  entries: [
                                    ORMenuHeader(s.multiScreen),
                                    for (final item in {
                                      'single': s.switchDesktopTabs,
                                      'merged': s.combineDesktop,
                                      'split': s.splitScreens,
                                    }.entries)
                                      ORMenuItem(
                                        label: item.value,
                                        checked: currentMode == item.key,
                                        enabled: d['layout'] == true,
                                        onTap: () {
                                          _open('');
                                          _send(item.key);
                                        },
                                      ),
                                  ],
                                )
                              : ORPopoverCard(
                                  width: 260,
                                  padding: const EdgeInsets.all(ORSpace.md),
                                  showArrow: false,
                                  child: SessionNetworkOverlay(
                                    stats: stats,
                                    showAutoQuality: false,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
