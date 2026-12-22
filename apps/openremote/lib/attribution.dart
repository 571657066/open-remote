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

import 'package:flutter/foundation.dart'
    show LicenseEntry, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

const attributionPhrase = 'Powered by OpenRemote';
const attributionCopyright = 'Copyright (c) 2026 pepedd864';
const sourceUrl = 'https://github.com/pepedd864/open-remote';

/// Display Exhibit B without delaying startup or intercepting remote input.
/// Keep the child mounted while the notice disappears.
class AttributionFrame extends StatefulWidget {
  const AttributionFrame({super.key, required this.child});
  final Widget child;

  @override
  State<AttributionFrame> createState() => _AttributionFrameState();
}

class _AttributionFrameState extends State<AttributionFrame> {
  Timer? _timer;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _timer = Timer(const Duration(seconds: 4), () {
          setState(() => _visible = false);
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_visible)
        IgnorePointer(
          child: SafeArea(
            minimum: const EdgeInsets.all(16),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xF0212732),
                    borderRadius: BorderRadius.circular(ORRadius.md),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Text(
                      '$attributionPhrase\n$attributionCopyright\n$sourceUrl',
                      style: TextStyle(
                        inherit: false,
                        fontSize: 13,
                        height: 1.4,
                        color: Colors.white,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Flutter supplies its own package notices. Add bundled non-Dart dependencies.
Stream<LicenseEntry> bundledLicenses() async* {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  for (final path in manifest.listAssets().toList()..sort()) {
    if (!(path.startsWith('assets/legal/') && path.endsWith('.txt')) &&
        !(path.startsWith('assets/terminal/') &&
            path.endsWith('-LICENSE.txt'))) {
      continue;
    }
    final name = path
        .split('/')
        .last
        .replaceFirst(RegExp(r'(-LICENSE)?\.txt$'), '');
    final label = switch (name) {
      'font' => 'JetBrains Mono',
      'LGPL-2.1' => 'FFmpeg (LGPL-2.1-or-later)',
      'Go' => 'Go, Pion & MttVDD',
      'xterm' => 'xterm.js',
      _ => name,
    };
    yield LicenseEntryWithLineBreaks([
      label,
    ], await rootBundle.loadString(path));
  }
}

bool _registered = false;

void showOpenRemoteLicenses(BuildContext context) {
  if (!_registered) {
    LicenseRegistry.addLicense(bundledLicenses);
    _registered = true;
  }
  showLicensePage(
    context: context,
    applicationName: 'OpenRemote',
    applicationIcon: const ORBrandMark(size: 48),
    applicationLegalese: '$attributionCopyright\nCPAL-1.0\n$sourceUrl',
  );
}
