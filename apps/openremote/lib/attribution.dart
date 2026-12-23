// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart'
    show LicenseEntry, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import 'strings.dart';

const attributionPhrase = 'Powered by OpenRemote';
const attributionCopyright = 'Copyright (c) 2026 pepedd864';
const sourceUrl = 'https://github.com/pepedd864/open-remote';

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
    applicationLegalese:
        '$attributionCopyright\nGPL-3.0-only\n$sourceUrl\n\n${S.of(context).fontNotice}',
  );
}
