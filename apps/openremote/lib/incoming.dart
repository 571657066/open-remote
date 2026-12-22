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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import 'macos_app.dart';
import 'pages/controlled.dart' show platformOf;
import 'permissions.dart';
import 'state.dart';
import 'strings.dart';

/// Root navigator, for dialogs raised by app state (incoming requests).
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Asks the user about incoming requests ("… 请求远程控制本机") and explains
/// missing permissions. Sits above the navigator.
class IncomingRequestListener extends StatefulWidget {
  const IncomingRequestListener({
    super.key,
    required this.state,
    required this.child,
  });
  final AppState state;
  final Widget child;

  @override
  State<IncomingRequestListener> createState() =>
      _IncomingRequestListenerState();
}

class _IncomingRequestListenerState extends State<IncomingRequestListener> {
  IncomingRequest? _shown;
  NavigatorState? _requestNavigator;
  Route<dynamic>? _activeRequestRoute;
  bool _problemShown = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final g = widget.state;
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    if (_shown != null && !identical(_currentRequest(_shown!), _shown)) {
      final route = _activeRequestRoute;
      if (route != null && route.isActive) {
        _requestNavigator?.removeRoute(route);
      }
      _shown = null;
      _activeRequestRoute = null;
    }
    final request =
        g.incomingRequest ?? g.incomingFilesRequest ?? g.incomingTerminal;
    if (_shown == null && request != null) {
      _shown = request;
      _requestNavigator = navigator;
      unawaited(_ask(navigator.context, request));
      if (MacApp.supported) unawaited(MacApp.showIncomingRequest());
    }
    final problem = g.hostProblem;
    if (problem != null && !_problemShown) {
      _problemShown = true;
      unawaited(_explain(navigator.context, problem));
    }
  }

  IncomingRequest? _currentRequest(IncomingRequest request) =>
      request.terminalId != null
      ? widget.state.incomingTerminal
      : request.files
      ? widget.state.incomingFilesRequest
      : widget.state.incomingRequest;

  Future<void> _ask(BuildContext context, IncomingRequest request) async {
    final g = widget.state;
    final answer = await showOUDialog<String>(
      context,
      builder: (context) {
        if (identical(_shown, request)) {
          _activeRequestRoute = ModalRoute.of(context);
        }
        final s = S.of(context);
        final baseName = request.name.isEmpty
            ? (request.assist ? s.externalAssist : s.unknownDevice)
            : request.name;
        final displayName = request.local
            ? '$baseName · ${s.lanPairTitle}'
            : request.assist && request.requesterUser.isNotEmpty
            ? '$baseName (${request.requesterUser})'
            : baseName;
        final title = request.terminalId != null
            ? s.incomingTerminal(displayName)
            : request.files
            ? s.incomingFiles(displayName)
            : request.assist
            ? (request.control
                  ? s.incomingAssistControl(displayName)
                  : s.incomingAssistView(displayName))
            : (request.control
                  ? s.incomingControl(displayName)
                  : s.incomingView(displayName));
        final hint = request.replacing
            ? s.lanReplaceHint
            : request.terminalId != null
            ? (request.local ? s.lanTerminalHint : s.incomingTerminalHint)
            : request.files
            ? s.incomingFilesHint
            : request.assist
            ? (request.verified
                  ? s.incomingAssistVerifiedHint
                  : s.incomingAssistUnverifiedHint)
            : s.incomingHint;
        final platform = platformOf(request.platform);
        return ORDialog(
          title: title,
          icon: platform.glyph,
          hero: platform == ORDevicePlatform.linux
              ? ORPlatformIcon(platform: platform, size: 56)
              : null,
          width: 420,
          closeTooltip: s.deny,
          actions: [
            ORButton(
              label: s.deny,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(context, 'deny'),
            ),
            if (request.control)
              ORButton(
                label: s.acceptViewOnly,
                variant: ORButtonVariant.secondary,
                onPressed: () => Navigator.pop(context, 'view'),
              ),
            ORButton(
              label: s.accept,
              onPressed: () => Navigator.pop(
                context,
                request.terminalId != null
                    ? 'terminal'
                    : request.files
                    ? 'files'
                    : request.control
                    ? 'control'
                    : 'view',
              ),
            ),
          ],
          child: Text(hint, style: context.or.text.label),
        );
      },
    );
    if (!mounted ||
        !identical(_shown, request) ||
        !identical(_currentRequest(request), request)) {
      return;
    }
    _shown = null;
    _activeRequestRoute = null;
    if (request.files) {
      await g.answerFilesRequest(answer == 'files');
    } else {
      await g.answerRequest(answer ?? 'deny', request: request);
    }
  }

  Future<void> _explain(BuildContext context, String problem) async {
    await showPermissionGuideDialog(
      context,
      kind: problem == 'permission-screen'
          ? HostPermissionKind.screen
          : HostPermissionKind.input,
    );
    _problemShown = false;
    widget.state.clearHostProblem();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
