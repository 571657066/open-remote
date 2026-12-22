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

part of 'assist.dart';

class _PhoneAssist extends StatefulWidget {
  const _PhoneAssist({this.host});
  final Widget? host;

  @override
  State<_PhoneAssist> createState() => _PhoneAssistState();
}

class _PhoneAssistState extends State<_PhoneAssist> {
  final _id = TextEditingController();
  String? _pastedCode;

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  Future<void> _open(Widget page) async {
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
  }

  Future<List<String>>? _history;
  (String, String)? _historyOwner;

  void _start({bool view = false}) {
    if (!isValidAssistId(_id.text)) return;
    _open(_PartnerPage(id: _id.text, code: _pastedCode, view: view)).then((_) {
      if (mounted) setState(() => _history = null);
    });
    _pastedCode = null;
  }

  Future<void> _recent() async {
    FocusScope.of(context).unfocus();
    final g = AppScope.of(context);
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => _RecentPage(history: AssistRecents(g.server, g.userName))),
    );
    if (!mounted) return;
    setState(() => _history = null);
    if (id == null) return;
    _pastedCode = null;
    _id.text = formatAssistId(id);
    _start();
  }

  @override
  Widget build(BuildContext context) {
    final g = AppScope.of(context);
    final s = S.of(context);
    final owner = (g.server, g.userName);
    if (_historyOwner != owner) {
      _historyOwner = owner;
      _history = null;
    }
    final t = context.or.text;
    final c = context.or.colors;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 600;
        final split = box.maxWidth >= 900;
        final form = ORCard(
          radius: ORRadius.md,
          padding: const EdgeInsets.fromLTRB(
            ORSpace.inset,
            ORSpace.xl,
            ORSpace.inset,
            ORSpace.xl + 6,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.partnerTitle,
                style: t.headline.copyWith(fontSize: 16, height: 1.25, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: ORSpace.cardGap),
              Text(
                s.partnerHint,
                style: t.label.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w400),
              ),
              const SizedBox(height: ORSpace.xl),
              Text(s.partnerId, style: t.body.copyWith(fontSize: 13, height: 18 / 13)),
              const SizedBox(height: ORSpace.cardGap),
              _PartnerIdField(
                controller: _id,
                onInvite: (code) => _pastedCode = code,
                onSubmitted: _start,
              ),
              const SizedBox(height: ORSpace.xl),
              ValueListenableBuilder(
                valueListenable: _id,
                builder: (context, value, _) => ORButton(
                  label: s.startControl,
                  size: ORButtonSize.large,
                  expand: true,
                  onPressed: isValidAssistId(value.text) ? _start : null,
                ),
              ),
              const SizedBox(height: ORSpace.cardGap),
              if (wide)
                ValueListenableBuilder(
                  valueListenable: _id,
                  builder: (context, value, _) => ORButton(
                    label: s.viewOnly,
                    expand: true,
                    variant: ORButtonVariant.secondary,
                    onPressed: isValidAssistId(value.text) ? () => _start(view: true) : null,
                  ),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: TextButton(
                        onPressed: _recent,
                        child: Text(
                          s.recentAssist,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 14,
                      margin: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
                      color: c.divider,
                    ),
                    Flexible(
                      child: TextButton(
                        onPressed: () => _open(const PhoneFavoritesPage()),
                        child: Text(
                          s.favorites,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            form,
            if (wide) ...[
              const SizedBox(height: ORSpace.lg),
              Row(
                children: [
                  Expanded(child: Text(s.recentAssist, style: t.headline)),
                  TextButton(onPressed: _recent, child: Text(s.more)),
                ],
              ),
              FutureBuilder<List<String>>(
                key: ValueKey(owner),
                future: _history ??= AssistRecents(g.server, g.userName).read(),
                builder: (context, snapshot) {
                  final ids = snapshot.data ?? const [];
                  if (ids.isEmpty) return ORCard(child: Text(s.noRecentAssist));
                  return ORListGroup(
                    children: [
                      for (final id in ids.take(5))
                        ORListRow(
                          title: formatAssistId(id),
                          icon: AppIcons.desktop,
                          showChevron: true,
                          onTap: () {
                            _id.text = formatAssistId(id);
                            _pastedCode = null;
                            _start();
                          },
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        );
        return ORHomePage(
          title: s.assistTitle,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusScope.of(context).unfocus(),
            child: ORPullToRefresh(
              onRefresh: () async {
                await Future.wait([g.refreshAssistSettings(), g.refreshFavorites()]);
              },
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: split ? 1080 : 640),
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.symmetric(
                      horizontal: context.or.metrics.pagePadding,
                      vertical: ORSpace.lg - 1,
                    ),
                    children: [
                      if (split)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 400, child: left),
                            const SizedBox(width: ORSpace.xl),
                            const Expanded(child: AssistFavorites(twoColumns: true)),
                          ],
                        )
                      else ...[
                        left,
                        if (wide) ...[
                          const SizedBox(height: ORSpace.xl),
                          const AssistFavorites(twoColumns: false),
                        ],
                      ],
                      const SizedBox(height: ORSpace.lg),
                      if (widget.host != null)
                        widget.host!
                      else if (!ORRemote.viewerSupported)
                        Text(s.assistViewerUnsupported, style: t.label),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A single editable value preserves native selection, undo and number-pad
/// behavior. Group separators are formatting only, never part of the ID.
class _PartnerIdField extends StatefulWidget {
  const _PartnerIdField({
    required this.controller,
    required this.onInvite,
    required this.onSubmitted,
    this.large = false,
  });

  final TextEditingController controller;
  final ValueChanged<String?> onInvite;
  final VoidCallback onSubmitted;
  final bool large;

  @override
  State<_PartnerIdField> createState() => _PartnerIdFieldState();
}

class _PartnerIdFieldState extends State<_PartnerIdField> {
  bool _invalid = false;

  void _submit() {
    final valid = isValidAssistId(widget.controller.text);
    setState(() => _invalid = !valid);
    if (valid) widget.onSubmitted();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final invite = parseAssistInvite(data?.text ?? '');
    if (invite == null) {
      showOUToast(context, S.of(context).clipboardNoAssistId);
      return;
    }
    widget.controller.text = formatAssistId(invite.id);
    widget.onInvite(invite.code);
    setState(() => _invalid = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    return ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, value, _) => TextField(
        controller: widget.controller,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        style: widget.large
            ? t.title.copyWith(
                fontSize: 24,
                letterSpacing: 1,
                wordSpacing: 6,
                fontFeatures: const [FontFeature.tabularFigures()],
              )
            : t.body.copyWith(fontSize: 16, height: 1.25),
        decoration: InputDecoration(
          isDense: !widget.large,
          suffixIconConstraints: widget.large
              ? null
              : const BoxConstraints.tightFor(width: 44, height: 44),
          filled: true,
          fillColor: c.surfaceMuted,
          hintText: widget.large ? s.partnerIdPlaceholder : s.enterDeviceId,
          hintStyle: t.body.copyWith(color: c.textTertiary),
          errorText: _invalid ? s.invalidAssistId : null,
          contentPadding: const EdgeInsets.symmetric(horizontal: ORSpace.sm, vertical: ORSpace.md),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ORRadius.md),
            borderSide: BorderSide.none,
          ),
          suffixIcon: value.text.isEmpty
              ? IconButton(
                  tooltip: s.pasteFromClipboard,
                  onPressed: _paste,
                  icon: Icon(AppIcons.paste, color: c.accent, size: 20),
                )
              : IconButton(
                  tooltip: s.clearInput,
                  icon: Icon(AppIcons.cancel, color: c.textTertiary, size: 18),
                  onPressed: () {
                    widget.controller.clear();
                    widget.onInvite(null);
                    setState(() => _invalid = false);
                  },
                ),
        ),
        inputFormatters: [
          TextInputFormatter.withFunction((old, next) {
            final invite = parseAssistInvite(next.text);
            widget.onInvite(invite?.code);
            if (invite != null && next.text.length > 11) {
              final id = formatAssistId(invite.id);
              return TextEditingValue(
                text: id,
                selection: TextSelection.collapsed(offset: id.length),
              );
            }
            return const AssistIdInputFormatter().formatEditUpdate(old, next);
          }),
        ],
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}

class _PartnerPage extends StatefulWidget {
  const _PartnerPage({required this.id, this.code, this.view = false});
  final bool view;
  final String id;
  final String? code;

  @override
  State<_PartnerPage> createState() => _PartnerPageState();
}

class _PartnerPageState extends State<_PartnerPage> {
  late final _id = TextEditingController(text: widget.id);
  late final _code = TextEditingController(text: widget.code);
  final _codeFocus = FocusNode();
  late bool _view = widget.view;

  @override
  void dispose() {
    _id.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _connect() {
    final id = normalizeAssistId(_id.text);
    if (!isValidAssistId(id)) return;
    FocusScope.of(context).unfocus();
    final code = _code.text.trim();
    _code.clear();
    unawaited(
      openAssistSession(
        context,
        assistId: id,
        displayName: formatAssistId(id),
        verifyCode: code.isEmpty ? null : code,
        view: _view,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = context.or.text;
    final c = context.or.colors;
    return Scaffold(
      backgroundColor: c.background,
      appBar: ORTopBar.page(title: Text(s.enterAssistId)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.all(context.or.metrics.pagePadding),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  ORCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(s.partnerId, style: t.bodyStrong),
                        const SizedBox(height: ORSpace.sm),
                        _PartnerIdField(
                          controller: _id,
                          large: true,
                          onInvite: (code) => _code.text = code ?? '',
                          onSubmitted: _codeFocus.requestFocus,
                        ),
                        const SizedBox(height: ORSpace.lg),
                        Text(s.partnerCodeShort, style: t.bodyStrong),
                        const SizedBox(height: ORSpace.sm),
                        AssistVerificationField(controller: _code, focusNode: _codeFocus),
                      ],
                    ),
                  ),
                  const SizedBox(height: ORSpace.lg),
                  ORListGroup(
                    children: [
                      ORListRow(
                        title: s.viewOnly,
                        icon: AppIcons.visibility,
                        trailing: ORSwitch(
                          value: _view,
                          onChanged: (value) => setState(() => _view = value),
                        ),
                      ),
                      ValueListenableBuilder(
                        valueListenable: _id,
                        builder: (context, value, _) => ORListRow(
                          title: s.addFavorite,
                          icon: AppIcons.star,
                          showChevron: true,
                          onTap: !isValidAssistId(value.text)
                              ? null
                              : () => showAddFavoriteDialog(
                                  context,
                                  initialAssistId: value.text,
                                  initialCode: _code.text.trim(),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(ORSpace.lg),
              child: ValueListenableBuilder(
                valueListenable: _id,
                builder: (context, value, _) => ORButton(
                  expand: true,
                  label: s.connect,
                  size: ORButtonSize.large,
                  onPressed: isValidAssistId(value.text) ? _connect : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentPage extends StatefulWidget {
  const _RecentPage({required this.history});
  final AssistRecents history;

  @override
  State<_RecentPage> createState() => _RecentPageState();
}

class _RecentPageState extends State<_RecentPage> {
  late Future<List<String>> _ids = widget.history.read();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return FutureBuilder<List<String>>(
      future: _ids,
      builder: (context, snapshot) {
        final ids = snapshot.data ?? const [];
        return Scaffold(
          backgroundColor: context.or.colors.background,
          appBar: ORTopBar.page(
            title: Text(s.recentAssist),
            actions: [
              if (ids.isNotEmpty)
                ORButton(
                  label: s.clearHistory,
                  variant: ORButtonVariant.ghost,
                  size: ORButtonSize.small,
                  onPressed: () async {
                    await widget.history.clear();
                    if (mounted) setState(() => _ids = widget.history.read());
                  },
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: ids.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      child: OREmptyState(
                        icon: AppIcons.history,
                        title: s.noRecentAssist,
                        action: TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(s.startControl),
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: EdgeInsets.all(context.or.metrics.pagePadding),
                    children: [
                      ORListGroup(
                        children: [
                          for (final id in ids)
                            ORListRow(
                              title: formatAssistId(id),
                              icon: AppIcons.desktop,
                              showChevron: true,
                              onTap: () => Navigator.pop(context, id),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
