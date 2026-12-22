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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';

enum DeviceTool { files, watch, terminal, portMapping, wake, restart, shutdown }

extension DeviceToolPresentation on DeviceTool {
  String label(S s) => switch (this) {
    DeviceTool.files => s.fileTransfer,
    DeviceTool.watch => s.viewMode,
    DeviceTool.terminal => s.terminal,
    DeviceTool.portMapping => s.portMapping,
    DeviceTool.wake => s.wakeDevice,
    DeviceTool.restart => s.restartDevice,
    DeviceTool.shutdown => s.shutdownDevice,
  };

  IconData get icon => switch (this) {
    DeviceTool.files => ORDeviceCenterIcons.fileTransfer,
    DeviceTool.watch => ORDeviceCenterIcons.viewMode,
    DeviceTool.terminal => ORDeviceCenterIcons.terminal,
    DeviceTool.portMapping => ORDeviceCenterIcons.portMapping,
    DeviceTool.wake => ORDeviceCenterIcons.power,
    DeviceTool.restart => ORDeviceCenterIcons.restart,
    DeviceTool.shutdown => ORDeviceCenterIcons.powerOff,
  };
}

const _compactTools = [
  DeviceTool.files,
  DeviceTool.watch,
  DeviceTool.terminal,
  DeviceTool.portMapping,
  DeviceTool.restart,
  DeviceTool.shutdown,
];

List<DeviceTool> deviceToolOrder(bool phone, [List<String>? saved]) {
  final defaults = phone ? _compactTools : DeviceTool.values;
  final known = {
    for (final tool in defaults)
      if (tool != DeviceTool.portMapping || ORRemote.supported) tool.name: tool,
  };
  return [
    for (final name in saved ?? const <String>[]) ?known.remove(name),
    ...known.values,
  ];
}

Future<DeviceTool?> showDeviceTools(
  BuildContext context, {
  required bool phone,
  required List<DeviceTool> order,
  required Set<DeviceTool> Function(BuildContext) available,
  required ValueChanged<List<DeviceTool>> onOrderChanged,
}) {
  Widget panel(BuildContext _) => _DeviceToolsPanel(
    phone: phone,
    order: order,
    available: available,
    onOrderChanged: onOrderChanged,
  );
  if (phone) {
    return Navigator.of(context)
        .push(MaterialPageRoute<DeviceTool>(builder: panel));
  }
  return showOUDialog<DeviceTool>(context, builder: panel);
}

class _DeviceToolsPanel extends StatefulWidget {
  const _DeviceToolsPanel({
    required this.phone,
    required this.order,
    required this.available,
    required this.onOrderChanged,
  });

  final bool phone;
  final List<DeviceTool> order;
  final Set<DeviceTool> Function(BuildContext) available;
  final ValueChanged<List<DeviceTool>> onOrderChanged;

  @override
  State<_DeviceToolsPanel> createState() => _DeviceToolsPanelState();
}

class _DeviceToolsPanelState extends State<_DeviceToolsPanel> {
  late final _order = widget.order.toList();
  bool _editing = false;

  void _toggleEditing() {
    if (_editing) widget.onOrderChanged(List.unmodifiable(_order));
    setState(() => _editing = !_editing);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final m = context.or.metrics;
    final available = widget.available(context);
    final edit = ORButton(
      label: _editing ? s.done : s.reorderTools,
      onPressed: _toggleEditing,
      variant: _editing ? ORButtonVariant.primary : ORButtonVariant.ghost,
      size: ORButtonSize.small,
    );

    Widget row(int index, DeviceTool tool) {
      final enabled = available.contains(tool);
      final color = enabled || _editing ? c.textPrimary : c.textTertiary;
      final label = tool.label(s);
      return ORPressable(
        key: ValueKey(tool),
        semanticLabel: label,
        onTap: enabled && !_editing
            ? () => Navigator.of(context).pop(tool)
            : null,
        builder: (context, press) => DecoratedBox(
          decoration: BoxDecoration(
            color: press.pressed
                ? c.pressed
                : press.hovered
                ? c.hover
                : c.surfaceMuted,
            borderRadius: BorderRadius.circular(ORRadius.md),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ORSpace.md,
              vertical: ORSpace.sm,
            ),
            child: Row(
              children: [
                Icon(tool.icon, color: color, size: 22),
                const SizedBox(width: ORSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: t.body.copyWith(color: color)),
                      if (!enabled && !_editing)
                        Text(s.deviceToolUnavailable, style: t.caption),
                    ],
                  ),
                ),
                if (_editing)
                  ReorderableDragStartListener(
                    index: index,
                    child: SizedBox.square(
                      dimension: 36,
                      child: Icon(
                        AppIcons.dragHandle,
                        color: c.textSecondary,
                      ),
                    ),
                  )
                else
                  SizedBox.square(
                    dimension: 36,
                    child: enabled
                        ? Icon(
                            ORIcons.chevronRight,
                            size: 16,
                            color: c.textSecondary,
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final listPadding = widget.phone
        ? EdgeInsets.fromLTRB(
            m.pagePadding,
            ORSpace.md,
            m.pagePadding,
            ORSpace.xl,
          )
        : EdgeInsets.zero;

    final list = _editing
        ? ReorderableListView.builder(
            shrinkWrap: !widget.phone,
            primary: false,
            padding: listPadding,
            buildDefaultDragHandles: false,
            itemCount: _order.length,
            itemBuilder: (_, index) => Padding(
              key: ValueKey(_order[index]),
              padding: const EdgeInsets.only(bottom: ORSpace.xs),
              child: row(index, _order[index]),
            ),
            onReorderItem: (oldIndex, newIndex) => setState(() {
              _order.insert(newIndex, _order.removeAt(oldIndex));
            }),
          )
        : ListView.separated(
            shrinkWrap: !widget.phone,
            primary: false,
            padding: listPadding,
            itemCount: _order.length,
            itemBuilder: (_, index) => row(index, _order[index]),
            separatorBuilder: (_, _) => const SizedBox(height: ORSpace.xs),
          );

    if (widget.phone) {
      return Scaffold(
        backgroundColor: c.background,
        appBar: ORTopBar.page(
          title: Text(s.moreTools),
          actions: [edit],
        ),
        body: SafeArea(top: false, child: list),
      );
    }
    return ORDialog(
      title: s.moreTools,
      width: 480,
      scrollBody: false,
      closeTooltip: s.close,
      actions: [
        edit,
        ORButton(
          label: s.close,
          variant: ORButtonVariant.secondary,
          size: ORButtonSize.small,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
      child: list,
    );
  }
}
