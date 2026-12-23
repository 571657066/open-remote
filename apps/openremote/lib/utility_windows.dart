// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';

import 'ctl/cli_installer.dart' show isFlutterTest;

import 'pages/notifications.dart';
import 'process_session_window.dart';
import 'session_window.dart' show notifyTerminalListRefresh;
import 'state.dart';

const _utilityTypes = {'notifications'};

bool get desktopUtilityWindowsSupported =>
    !kIsWeb &&
    !isFlutterTest &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        ProcessSessionWindows.supported);

String? utilityWindowType(String arguments) {
  if (arguments.isEmpty) return null;
  try {
    final decoded = jsonDecode(arguments);
    if (decoded is Map) {
      final type = decoded['type'];
      if (type is String && _utilityTypes.contains(type)) return type;
    }
  } on FormatException {
    return null;
  }
  return null;
}

bool isNotificationsWindow(String arguments) =>
    utilityWindowType(arguments) == 'notifications';

bool isUtilityWindow(String arguments) =>
    utilityWindowType(arguments) != null;

Map<String, Object?> notificationsWindowPayload(AppState state) => {
  'loggedIn': state.loggedIn,
  'notifications': [for (final n in state.notifications) n.toJson()],
  'readIds': state.readNotificationIds.toList(),
};

List<ServerNotification> parseNotificationsPayload(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final entry in raw) ?ServerNotification.fromJson(entry),
  ];
}

Set<String> parseReadIdsPayload(Object? raw) {
  if (raw is! List) return const {};
  return {
    for (final entry in raw)
      if (entry is String && entry.isNotEmpty) entry,
  };
}

Map<String, String> _appearanceArgs(ORAppearance a) => {
  'mode': a.themeMode.name,
  'lang': a.locale?.languageCode ?? 'system',
  'accent': a.accent.name,
};

final _openingUtilityTypes = <String>{};

Future<bool> _openDesktopUtilityWindow({
  required String type,
  required String windowsKey,
  required ORAppearance appearance,
  required Map<String, Object?> extraArgs,
  String? updateMethod,
  Map<String, Object?>? updatePayload,
}) async {
  final appearanceMap = _appearanceArgs(appearance);

  if (ProcessSessionWindows.supported) {
    try {
      final wasOpen = ProcessSessionWindows.isOpen(windowsKey);
      await ProcessSessionWindows.open(windowsKey, {
        'type': type,
        ...appearanceMap,
        ...extraArgs,
      });
      if (wasOpen && updateMethod != null && updatePayload != null) {
        unawaited(
          ProcessSessionWindows.invoke(
            windowsKey,
            updateMethod,
            updatePayload,
          ).catchError((_) => null),
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
    if (!_openingUtilityTypes.add(type)) return true;
    try {
      for (final window in await WindowController.getAll()) {
        if (utilityWindowType(window.arguments) == type) {
          if (updateMethod != null && updatePayload != null) {
            try {
              await window.invokeMethod<void>(updateMethod, updatePayload);
            } catch (_) {}
          }
          await window.show();
          return true;
        }
      }
      String? mainWindowId;
      try {
        mainWindowId = (await WindowController.fromCurrentEngine()).windowId;
      } catch (_) {}
      await WindowController.create(
        WindowConfiguration(
          hiddenAtLaunch: true,
          arguments: jsonEncode({
            'type': type,
            if (mainWindowId != null && mainWindowId.isNotEmpty)
              'mainWindowId': mainWindowId,
            ...appearanceMap,
            ...extraArgs,
          }),
        ),
      );
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      _openingUtilityTypes.remove(type);
    }
  }

  return false;
}

/// Opens the standalone "消息中心" window on desktop, or brings the existing
/// one forward. Falls back to an in-app route on mobile, web, and widget tests.
Future<void> openMessageCenter(BuildContext context) {
  final state = AppScope.of(context);
  if (state.connected && state.loggedIn) {
    unawaited(state.refreshNotifications());
  }
  if (!desktopUtilityWindowsSupported) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const MessageCenterPage()),
    );
  }
  final payload = notificationsWindowPayload(state);
  return _openDesktopUtilityWindow(
    type: 'notifications',
    windowsKey: ProcessSessionWindows.notificationsWindowKey,
    appearance: state.appearance,
    extraArgs: payload,
    updateMethod: 'notifications',
    updatePayload: payload,
  ).then((opened) async {
    if (opened || !context.mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(builder: (_) => const MessageCenterPage()),
    );
  });
}

/// Keeps open standalone utility windows (notifications) synced with [state],
/// and handles RPC actions sent back from child windows (notifications and
/// terminal refresh).
VoidCallback? syncUtilityWindows(AppState state) {
  if (!desktopUtilityWindowsSupported) return null;

  Future<Object?> handleAction(String method, Object? arguments) async {
    switch (method) {
      case 'notifications.markRead':
        if (arguments is Map && arguments['id'] is String) {
          state.markNotificationRead(arguments['id'] as String);
        }
        return null;
      case 'notifications.markAllRead':
        state.markNotificationsRead();
        return null;
      case 'notifications.sync':
        return notificationsWindowPayload(state);
      case 'terminal.refresh':
        if (arguments is Map && arguments['device'] is String) {
          notifyTerminalListRefresh(arguments['device'] as String);
        }
        return null;
      default:
        return null;
    }
  }

  if (ProcessSessionWindows.supported) {
    ProcessSessionWindows.onUtilityAction = handleAction;
    ProcessSessionWindows.onTerminalRefresh = notifyTerminalListRefresh;
  } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
    unawaited(() async {
      try {
        final controller = await WindowController.fromCurrentEngine();
        await controller.setWindowMethodHandler(
          (call) => handleAction(call.method, call.arguments),
        );
      } catch (_) {}
    }());
  }

  var lastNotifications = jsonEncode(notificationsWindowPayload(state));

  void pushTo(String type, String windowsKey, String method, Map<String, Object?> payload) {
    if (ProcessSessionWindows.supported) {
      if (ProcessSessionWindows.isOpen(windowsKey)) {
        ProcessSessionWindows.invoke(windowsKey, method, payload).ignore();
      }
      return;
    }
    unawaited(() async {
      try {
        for (final window in await WindowController.getAll()) {
          if (utilityWindowType(window.arguments) != type) continue;
          try {
            await window.invokeMethod<void>(method, payload);
          } catch (_) {}
        }
      } catch (_) {}
    }());
  }

  void push() {
    final nextNotifications = jsonEncode(notificationsWindowPayload(state));
    if (nextNotifications != lastNotifications) {
      lastNotifications = nextNotifications;
      if (!state.loggedIn) {
        unawaited(closeMessageCenterWindow());
      } else {
        pushTo(
          'notifications',
          ProcessSessionWindows.notificationsWindowKey,
          'notifications',
          notificationsWindowPayload(state),
        );
      }
    }
  }

  state.addListener(push);
  return () {
    state.removeListener(push);
    if (ProcessSessionWindows.supported) {
      ProcessSessionWindows.onUtilityAction = null;
      ProcessSessionWindows.onTerminalRefresh = null;
    }
  };
}

Future<void> _closeUtilityWindows(Set<String> types) async {
  if (ProcessSessionWindows.supported) {
    final map = {
      'notifications': ProcessSessionWindows.notificationsWindowKey,
    };
    for (final type in types) {
      final key = map[type];
      if (key == null || !ProcessSessionWindows.isOpen(key)) continue;
      ProcessSessionWindows.invoke(key, 'close')
          .timeout(const Duration(seconds: 1))
          .ignore();
    }
    return;
  }
  if (defaultTargetPlatform != TargetPlatform.macOS || kIsWeb) return;
  try {
    for (final window in await WindowController.getAll()) {
      final type = utilityWindowType(window.arguments);
      if (type == null || !types.contains(type)) continue;
      window
          .invokeMethod<void>('close')
          .timeout(const Duration(seconds: 1))
          .ignore();
    }
  } on MissingPluginException {
    return;
  } on PlatformException {
    return;
  }
}

Future<void> closeMessageCenterWindow() =>
    _closeUtilityWindows(const {'notifications'});

Future<void> closeUtilityWindows() => _closeUtilityWindows(_utilityTypes);
