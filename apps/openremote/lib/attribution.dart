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

const _project = 'OpenRemote';

/// Keep raw license text intact and index shared notices under every package.
Future<Map<String, List<String>>> loadLicenseCatalog() async {
  final entries = <String, List<String>>{};
  for (final stream in [bundledLicenses(), LicenseRegistry.licenses]) {
    await for (final entry in stream) {
      final text = entry is LicenseEntryWithLineBreaks
          ? entry.text
          : entry.paragraphs.map((p) => p.text).join('\n\n');
      for (final package in entry.packages) {
        (entries[package] ??= []).add(text);
      }
    }
  }
  return entries;
}

void showOpenRemoteLicenses(BuildContext context, {required bool phone}) {
  if (phone) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => _LicensePage(
          title: S.of(context).licenses,
          child: const _CatalogLoader(),
        ),
      ),
    );
    return;
  }
  showOUDialog<void>(
    context,
    builder: (context) => ORDialog(
      title: S.of(context).licenses,
      closeTooltip: S.of(context).close,
      width: 760,
      scrollBody: false,
      child: const SizedBox(height: 430, child: _CatalogLoader(desktop: true)),
    ),
  );
}

class _LicensePage extends StatelessWidget {
  const _LicensePage({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.or.colors.background,
    appBar: ORTopBar.page(
      compact: true,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.or.metrics.pagePadding,
              vertical: ORSpace.md,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _CatalogLoader extends StatefulWidget {
  const _CatalogLoader({this.desktop = false});
  final bool desktop;

  @override
  State<_CatalogLoader> createState() => _CatalogLoaderState();
}

class _CatalogLoaderState extends State<_CatalogLoader> {
  late var _catalog = loadLicenseCatalog();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _catalog,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        final s = S.of(context);
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s.licenseLoadError, style: context.or.text.label),
              const SizedBox(height: ORSpace.sm),
              ORButton(
                label: s.retry,
                onPressed: () =>
                    setState(() => _catalog = loadLicenseCatalog()),
              ),
            ],
          ),
        );
      }
      if (!snapshot.hasData) return const Center(child: ORLoading());
      return LicenseBrowser(
        catalog: snapshot.requireData,
        desktop: widget.desktop,
      );
    },
  );
}

class LicenseBrowser extends StatefulWidget {
  const LicenseBrowser({
    super.key,
    required this.catalog,
    required this.desktop,
  });
  final Map<String, List<String>> catalog;
  final bool desktop;

  @override
  State<LicenseBrowser> createState() => _LicenseBrowserState();
}

class _LicenseBrowserState extends State<LicenseBrowser> {
  String _query = '';
  String _selected = _project;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = context.or.text;
    final names =
        widget.catalog.keys
            .where(
              (name) => name != _project && name.toLowerCase().contains(_query),
            )
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (_project.toLowerCase().contains(_query) &&
        widget.catalog.containsKey(_project)) {
      names.insert(0, _project);
    }
    final selected = names.contains(_selected) ? _selected : names.firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final split = widget.desktop && box.maxWidth >= 500;
        void open(String name) {
          if (split) {
            setState(() => _selected = name);
            return;
          }
          FocusScope.of(context).unfocus();
          final detail = _LicenseText(texts: widget.catalog[name]!);
          if (widget.desktop) {
            showOUDialog<void>(
              context,
              builder: (context) => ORDialog(
                title: name,
                closeTooltip: s.back,
                scrollBody: false,
                child: detail,
              ),
            );
            return;
          }
          Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => _LicensePage(title: name, child: detail),
            ),
          );
        }

        final list = _packageList(context, names, split, selected, open);
        if (!split) return list;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: box.maxWidth * 0.31, child: list),
            const SizedBox(width: ORSpace.lg),
            Expanded(
              child: selected == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          selected == _project
                              ? 'OpenRemote · GPL-3.0-only'
                              : selected,
                          style: t.headline,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (selected == _project)
                          Text(
                            s.fontNotice,
                            style: t.caption.copyWith(
                              color: context.or.colors.textSecondary,
                            ),
                          ),
                        const SizedBox(height: ORSpace.sm),
                        Expanded(
                          child: _LicenseText(
                            key: ValueKey(selected),
                            texts: widget.catalog[selected]!,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _packageList(
    BuildContext context,
    List<String> names,
    bool split,
    String? selected,
    ValueChanged<String> open,
  ) {
    final s = S.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ORTextField(
          prefixIcon: AppIcons.search,
          placeholder: s.searchLicenses,
          dense: split,
          onChanged: (value) {
            if (_scroll.hasClients) _scroll.jumpTo(0);
            setState(() => _query = value.trim().toLowerCase());
          },
        ),
        const SizedBox(height: ORSpace.md),
        Expanded(
          child: names.isEmpty
              ? Center(
                  child: Text(
                    s.noLicenseResults,
                    style: context.or.text.label,
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: names.length,
                  itemBuilder: (context, i) {
                    final name = names[i];
                    void onTap() => open(name);
                    if (split) {
                      return _desktopRow(
                        context,
                        name,
                        selected == name,
                        onTap,
                      );
                    }
                    if (name == _project) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: ORSpace.lg),
                        child: ORListGroup(
                          footer: s.fontNotice,
                          children: [
                            ORListRow(
                              title: name,
                              subtitle: 'GPL-3.0-only',
                              showChevron: true,
                              onTap: onTap,
                            ),
                          ],
                        ),
                      );
                    }
                    final first = i == 0 || names[i - 1] == _project;
                    final last = i == names.length - 1;
                    final radius = Radius.circular(
                      context.or.metrics.cardRadius,
                    );
                    final count = widget.catalog[name]!.length;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (first)
                          Padding(
                            padding: const EdgeInsets.only(
                              left: ORSpace.xs,
                              bottom: ORSpace.sm,
                            ),
                            child: Text(
                              s.thirdPartyLicenses,
                              style: context.or.text.label,
                            ),
                          ),
                        ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: first ? radius : Radius.zero,
                            bottom: last ? radius : Radius.zero,
                          ),
                          child: ColoredBox(
                            color: context.or.colors.surface,
                            child: Column(
                              children: [
                                ORListRow(
                                  title: name,
                                  showChevron: true,
                                  onTap: onTap,
                                  trailing: count > 1
                                      ? Text(
                                          s.licenseCount(count),
                                          style: context.or.text.caption,
                                        )
                                      : null,
                                ),
                                if (!last) const ORDivider(indent: ORSpace.lg),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _desktopRow(
    BuildContext context,
    String name,
    bool active,
    VoidCallback onTap,
  ) {
    final c = context.or.colors;
    final t = context.or.text;
    final count = widget.catalog[name]!.length;
    return ORPressable(
      onTap: onTap,
      semanticLabel: name,
      selected: active,
      builder: (context, state) {
        final highlighted = state.hovered || state.focused || state.pressed;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ORRadius.sm),
            color: active
                ? c.accentSoft
                : highlighted
                ? c.hover
                : null,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: ORSpace.md,
            vertical: ORSpace.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(
                    color: active ? c.accent : c.textPrimary,
                  ),
                ),
              ),
              if (count > 1) Text('$count', style: t.caption),
            ],
          ),
        );
      },
    );
  }
}

class _LicenseText extends StatelessWidget {
  const _LicenseText({super.key, required this.texts});
  final List<String> texts;

  // Reflow hard-wrapped prose for narrow panes. Keep blank lines, indentation,
  // headings, lists and the original bundled documents intact.
  static final _wrap = RegExp(
    r'^[^\r\n]{55,}[^.:;!?\r\n]\r?\n(?=[a-zA-Z])',
    multiLine: true,
  );

  static String _forDisplay(String text) =>
      text.replaceAllMapped(_wrap, (line) => '${line[0]!.trimRight()} ');

  @override
  Widget build(BuildContext context) => ORCard(
    clip: true,
    padding: EdgeInsets.zero,
    child: ListView.separated(
      primary: false,
      padding: const EdgeInsets.all(ORSpace.lg),
      itemCount: texts.length,
      separatorBuilder: (_, _) => const Padding(
        padding: EdgeInsets.symmetric(vertical: ORSpace.lg),
        child: ORDivider(),
      ),
      itemBuilder: (context, i) => SelectableText(
        _forDisplay(texts[i]),
        textAlign: TextAlign.start,
        style: context.or.text.body.copyWith(height: 1.5),
      ),
    ),
  );
}
