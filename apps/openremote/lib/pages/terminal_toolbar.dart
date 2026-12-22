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

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'terminal_sessions.dart';

const _keys = [
  '↑',
  '↓',
  '←',
  '→',
  'Ctrl+C',
  'Ctrl+D',
  'Ctrl+Z',
  'Ctrl+L',
  '粘贴',
  'Ctrl',
  'Alt',
  'Esc',
  'Tab',
  'Home',
  'End',
  'PgUp',
  'PgDn',
  'F1',
  'F2',
  'F3',
  'F4',
  'F5',
  'F6',
  'F7',
  'F8',
  'F9',
  'F10',
  'F11',
  'F12',
];
const _arrows = {
  '↑': (AppIcons.arrowUp, '向上'),
  '↓': (AppIcons.arrowDown, '向下'),
  '←': (AppIcons.back, '向左'),
  '→': (AppIcons.forward, '向右'),
};
const _preference = 'terminal.shortcutOrder';
const _enterPreference = 'terminal.composerEnter';

enum _Enter { send, newline, submit }

class TerminalToolbar extends StatefulWidget {
  const TerminalToolbar({
    super.key,
    required this.sessions,
    required this.paste,
    required this.keyboardVisible,
    required this.confirmMultiline,
  });
  final TerminalSessions sessions;
  final VoidCallback paste;
  final bool keyboardVisible;
  final Future<bool> Function(String) confirmMultiline;
  @override
  State<TerminalToolbar> createState() => _TerminalToolbarState();
}

class _TerminalToolbarState extends State<TerminalToolbar> {
  final _draft = TextEditingController();
  bool _compose = false, _collapsed = false;
  _Enter _enter = _Enter.send;
  final _editor = FocusNode();
  List<String> _order = _keys;
  TerminalSessions get sessions => widget.sessions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs
        .getStringList(_preference)
        ?.where(_keys.contains)
        .toSet()
        .toList();
    if (!mounted) return;
    final action = prefs.getString(_enterPreference);
    setState(() {
      if (saved != null && saved.isNotEmpty) _order = saved;
      _enter = _Enter.values.firstWhere(
        (e) => e.name == action,
        orElse: () => _Enter.send,
      );
    });
  }

  @override
  void dispose() {
    _editor.dispose();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _customize() async {
    final chosen = [..._order];
    var enter = _enter;
    final result = await showOUSheet<List<String>>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('输入设置', style: context.or.text.title),
              const SizedBox(height: ORSpace.md),
              Text('编辑时按回车', style: context.or.text.bodyStrong),
              const SizedBox(height: ORSpace.sm),
              ORSegmented<_Enter>(
                segments: const [
                  ORSegment(value: _Enter.send, label: '发送'),
                  ORSegment(value: _Enter.newline, label: '换行'),
                  ORSegment(value: _Enter.submit, label: '发送并换行'),
                ],
                value: enter,
                onChanged: (mode) => change(() => enter = mode),
              ),
              const SizedBox(height: ORSpace.sm),
              Text(switch (enter) {
                _Enter.send => '将文字送入终端，不追加回车。',
                _Enter.newline => '在草稿中换行，点发送按钮再送入终端。',
                _Enter.submit => '发送后再向终端按一次回车，可能立即执行命令。',
              }, style: context.or.text.label),
              const SizedBox(height: ORSpace.lg),
              Text('自定义快捷键', style: context.or.text.bodyStrong),
              const SizedBox(height: ORSpace.sm),
              Text(
                '按选择顺序排列。点按已选按键可移除，再次选择可移到末尾。',
                style: context.or.text.label,
              ),
              const SizedBox(height: ORSpace.md),
              Wrap(
                spacing: ORSpace.xs,
                runSpacing: ORSpace.xs,
                children: [
                  for (final key in [
                    ...chosen,
                    ..._keys.where((k) => !chosen.contains(k)),
                  ])
                    ORShortcutKey(
                      key: ValueKey(key),
                      label: key,
                      tooltip: _arrows[key]?.$2,
                      icon: _arrows[key]?.$1,
                      selected: chosen.contains(key),
                      onTap: () => change(() {
                        if (!chosen.remove(key)) chosen.add(key);
                      }),
                    ),
                ],
              ),
              const SizedBox(height: ORSpace.md),
              Row(
                children: [
                  ORButton(
                    label: '恢复默认',
                    variant: ORButtonVariant.ghost,
                    onPressed: () => change(
                      () => chosen
                        ..clear()
                        ..addAll(_keys),
                    ),
                  ),
                  const Spacer(),
                  ORButton(
                    label: '保存',
                    onPressed: chosen.isEmpty
                        ? null
                        : () => Navigator.pop(context, chosen),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _order = result;
      _enter = enter;
    });
    sessions.setModifiers(control: false, alternate: false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_preference, result);
    await prefs.setString(_enterPreference, enter.name);
  }

  void _press(String key) {
    switch (key) {
      case 'Ctrl':
        sessions.setModifiers(control: !sessions.ctrl);
      case 'Alt':
        sessions.setModifiers(alternate: !sessions.alt);
      case '粘贴':
        widget.paste();
      default:
        sessions.render({'kind': 'key', 'label': key});
    }
  }

  void _keyboard(bool show) {
    sessions.render({'kind': 'focus', 'show': show});
    // Showing is owned by the focused WebView, never by a stale Flutter client.
    if (!show) SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  // Insert into the draft only. Selecting a phrase never runs a command.
  Future<void> _phrases(BuildContext anchor) async {
    final theme = Theme.of(anchor);
    final text = await showOUDialog<String>(
      anchor,
      builder: (menu) => Theme(
        data: theme,
        child: ORDialog(
          title: '快捷短语',
          actions: [
            ORButton(
              label: '输入设置',
              variant: ORButtonVariant.ghost,
              onPressed: () => Navigator.pop(menu, ''),
            ),
          ],
          closeTooltip: '取消',
          child: Wrap(
            spacing: ORSpace.sm,
            runSpacing: ORSpace.sm,
            children: [
              for (final phrase in [
                'pwd',
                'cd ..',
                'ls -la',
                'git status',
                'dir',
              ])
                ORButton(
                  label: phrase,
                  variant: ORButtonVariant.secondary,
                  onPressed: () => Navigator.pop(menu, phrase),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || text == null) return;
    if (text.isEmpty) {
      // The sheet can restore focus before the new action reaches EditableText.
      // Reconnect the IME only after the updated draft field has been laid out.
      _editor.canRequestFocus = false;
      await _customize();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) {
        _editor.canRequestFocus = true;
        _editor.requestFocus();
      }
      return;
    }
    _editor.requestFocus();
    final value = _draft.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    _draft.value = TextEditingValue(
      text: value.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  bool get _composing =>
      _draft.value.composing.isValid && !_draft.value.composing.isCollapsed;

  bool get _canSend =>
      sessions.writable && !_composing && _draft.text.isNotEmpty;

  Future<void> _send({bool submit = false}) async {
    if (!_canSend) return;
    // Multiline text can execute even without a trailing Enter in a shell
    // without bracketed paste. Keep the terminal's existing paste safeguard.
    final text = _draft.text;
    if (text.contains('\n')) {
      final id = sessions.active;
      if (!await widget.confirmMultiline(text) ||
          !mounted ||
          !_canSend ||
          sessions.active != id ||
          _draft.text != text) {
        return;
      }
    }
    sessions.render({
      'kind': 'paste',
      'text': text,
      if (submit) 'submit': true,
    });
    _draft.clear();
    setState(() => _compose = false);
  }

  void _onReturn() {
    if (_enter != _Enter.newline) _send(submit: _enter == _Enter.submit);
  }

  void _edit() {
    sessions.render({'kind': 'focus', 'show': false});
    setState(() => _compose = true);
  }

  Widget _composer(BuildContext context) {
    final c = context.or.colors;
    return ORShortcutSurface(
      expanded: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: ORSpace.xs),
              child: Focus(
                canRequestFocus: false,
                onKeyEvent: (_, event) {
                  if (_composing ||
                      _enter == _Enter.newline ||
                      HardwareKeyboard.instance.isShiftPressed ||
                      (event.logicalKey != LogicalKeyboardKey.enter &&
                          event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
                    return KeyEventResult.ignored;
                  }
                  if (event is KeyDownEvent) _onReturn();
                  return KeyEventResult.handled;
                },
                child: TextField(
                  key: ValueKey(_enter),
                  controller: _draft,
                  focusNode: _editor,
                  autofocus: true,
                  keyboardType: TextInputType.multiline,
                  textInputAction: _enter == _Enter.newline
                      ? TextInputAction.newline
                      : TextInputAction.send,
                  minLines: 1,
                  maxLines: 5,
                  textAlignVertical: TextAlignVertical.top,
                  style: context.or.text.body.copyWith(
                    fontSize: 16,
                    color: c.textPrimary,
                  ),
                  cursorColor: c.accent,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  decoration: const InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: ORSpace.xs),
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(
                      RegExp(r'[\x00-\x09\x0B-\x1F\x7F]'),
                    ),
                    LengthLimitingTextInputFormatter(65536),
                  ],
                  // Flutter's default editing completion clears the composing
                  // range before onSubmitted. Inspect it while it is still live.
                  onEditingComplete: _onReturn,
                ),
              ),
            ),
          ),
          const SizedBox(height: ORSpace.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ORShortcutAction(
                icon: AppIcons.close,
                tooltip: '取消编辑',
                onPressed: () => setState(() => _compose = false),
              ),
              ORShortcutAction(
                icon: AppIcons.notes,
                tooltip: '快捷短语',
                onPressed: () => _phrases(context),
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _draft,
                builder: (context, _, _) => ORShortcutAction(
                  icon: AppIcons.send,
                  tooltip: '发送文字',
                  primary: true,
                  onPressed: _canSend ? () => _send() : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.keyboardVisible;
    if (_collapsed) {
      return Align(
        alignment: Alignment.centerRight,
        heightFactor: 1,
        child: ORShortcutSurface(
          child: ORShortcutAction(
            icon: AppIcons.chevronUp,
            tooltip: '展开快捷键',
            onPressed: () => setState(() => _collapsed = false),
          ),
        ),
      );
    }
    if (_compose) return _composer(context);
    return LayoutBuilder(
      builder: (context, box) {
        // Reserve the fade after Ctrl+C, plus a clear gap before fixed controls.
        const interruptWidth = 54.0;
        const reserved =
            ORSpace.sm * 3 + interruptWidth + ORShortcutBar.fadeWidth;
        final cell = ((box.maxWidth - reserved) / 7).clamp(24.0, 36.0);
        return ORShortcutBar(
          keys: [
            for (final key in _order)
              ORShortcutKey(
                label: key,
                width: _arrows.containsKey(key)
                    ? cell
                    : key == 'Ctrl+C'
                    ? interruptWidth
                    : null,
                tooltip: _arrows[key]?.$2,
                icon: _arrows[key]?.$1,
                selected:
                    key == 'Ctrl' && sessions.ctrl ||
                    key == 'Alt' && sessions.alt,
                onTap: () => _press(key),
              ),
          ],
          actions: [
            const SizedBox(width: ORSpace.sm),
            ORShortcutAction(
              icon: AppIcons.sms,
              tooltip: '编辑输入',
              size: cell,
              onPressed: _edit,
              onLongPress: () {
                _edit();
                _phrases(context);
              },
            ),
            ORShortcutAction(
              icon: visible
                  ? AppIcons.keyboardHide
                  : AppIcons.keyboardAlt,
              tooltip: visible ? '隐藏键盘' : '显示键盘',
              size: cell,
              onPressed: () => _keyboard(!visible),
              onLongPress: _customize,
            ),
            ORShortcutAction(
              icon: AppIcons.chevronDown,
              tooltip: '收起快捷键',
              size: cell,
              onPressed: () => setState(() => _collapsed = true),
            ),
          ],
        );
      },
    );
  }
}
