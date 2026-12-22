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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/session_protocol.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('downshift notice is brief and passes taps through', (tester) async {
    late BuildContext viewer;
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.light),
      home: Builder(builder: (context) {
        viewer = context;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: const SizedBox.expand(),
        );
      }),
    ));
    const event = {'height': 720, 'fps': 30};
    showAdaptationNotice(viewer, event);
    await tester.pump();
    expect(find.textContaining('720p'), findsNothing);
    showAdaptationNotice(viewer, {...event, 'adaptationNotice': true});
    await tester.pump();
    final label = find.textContaining('720p');
    expect(label, findsOneWidget);
    await tester.tapAt(tester.getCenter(label));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(label, findsNothing);
  });
}
