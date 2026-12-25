// Fork only. The "where will you watch?" block of the request sheet: asks the
// homelab which version each kind of device would get, lets the viewer tick
// the devices they will watch on, and holds the request back until the answer
// is in. The homelab words every option, so the texts here are only the frame
// around them, in the family's language.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/versoes/homelab_versions_client.dart';
import '../focus/focusable_wrapper.dart';

abstract final class _Texts {
  static const heading = 'Onde você vai assistir?';
  static const searching = 'Procurando as melhores versões…';
  static const unreachable =
      'Não consegui consultar as versões agora. O pedido segue do jeito normal.';
  static const noVersion =
      'Ainda não há versão pronta. Ao pedir, o sistema baixa assim que aparecer.';
  static const sameAsPrefix = 'Mesma versão de ';
  static const mayTakeLonger = 'Pode demorar um pouco mais para ficar pronta';
  static const showAll = 'Ver todas as versões';
  static const hideAll = 'Esconder a lista';
  static const notRecommended = 'Não recomendada';
  static const pinned = 'Fixada';
}

/// What the sheet needs from the block: whether the request may go out yet,
/// and the choice to store once it does.
class SeerrDeviceVersionsController extends ChangeNotifier {
  final HomelabVersionsClient? _client;
  final int tmdbId;
  final bool isTv;
  StreamSubscription<DeviceOptions>? _sub;

  DeviceOptions? _options;
  final Set<String> _selected = {};
  String? _pinned;

  SeerrDeviceVersionsController({
    required this._client,
    required this.tmdbId,
    required this.isTv,
  });

  /// Whether this server has the versions API at all. Without it the sheet
  /// is the stock one.
  bool get enabled => _client != null;

  DeviceOptions? get options => _options;
  Set<String> get selected => _selected;
  String? get pinned => _pinned;

  bool get isSearching =>
      enabled &&
      (_options == null || _options!.state == DeviceOptionsState.searching);

  bool get failed => _options?.state == DeviceOptionsState.failed;

  List<DeviceProfileChoice> get profiles => _options?.profiles ?? const [];

  bool get hasAnyOption => profiles.any((p) => p.option != null);

  /// The request waits for the lookup, and for a movie with options it needs
  /// at least one device ticked.
  bool get blocksSubmit {
    if (!enabled) return false;
    if (isSearching) return true;
    if (failed || isTv || !hasAnyOption) return false;
    return _selected.isEmpty && _pinned == null;
  }

  /// The button reads "request anyway" when nothing was found, so nobody
  /// thinks the request is lost.
  bool get nothingFound =>
      enabled && !isSearching && !failed && !isTv && !hasAnyOption;

  void start() {
    final client = _client;
    if (client == null || _sub != null) return;
    // The title page may have started this lookup already; it carries on.
    _sub = SharedVersionsLookup.watch(client, tmdbId: tmdbId, isTv: isTv)
        .listen((options) {
          final first =
              _options?.state != DeviceOptionsState.ready &&
              options.state == DeviceOptionsState.ready;
          _options = options;
          if (first) {
            _selected
              ..clear()
              ..addAll(
                options.profiles
                    .where((p) => p.isDefault && p.option != null)
                    .map((p) => p.id),
              );
          }
          notifyListeners();
        });
  }

  void toggle(String profileId) {
    if (!_selected.remove(profileId)) _selected.add(profileId);
    notifyListeners();
  }

  void pin(String? versionId) {
    _pinned = _pinned == versionId ? null : versionId;
    notifyListeners();
  }

  /// Stores the choice on the homelab before the request leaves. Gives up
  /// after a few seconds, since the request matters more than the choice.
  Future<void> reserve() async {
    final client = _client;
    if (client == null || isTv || failed) return;
    if (_selected.isEmpty && _pinned == null) return;
    await client
        .reserve(
          tmdbId: tmdbId,
          isTv: isTv,
          profiles: _selected.toList()..sort(),
          pinned: _pinned,
        )
        .timeout(const Duration(seconds: 5), onTimeout: () => false);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _client?.close();
    super.dispose();
  }
}

class SeerrDeviceVersionsSection extends StatefulWidget {
  final SeerrDeviceVersionsController controller;

  /// Lets a remote land on the first device when nothing above takes focus.
  final bool autofocus;

  const SeerrDeviceVersionsSection({
    super.key,
    required this.controller,
    this.autofocus = false,
  });

  @override
  State<SeerrDeviceVersionsSection> createState() =>
      _SeerrDeviceVersionsSectionState();
}

class _SeerrDeviceVersionsSectionState
    extends State<SeerrDeviceVersionsSection> {
  bool _showAll = false;

  SeerrDeviceVersionsController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(SeerrDeviceVersionsSection old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  static const _quiet = TextStyle(color: Colors.white54, fontSize: 12);
  static const _body = TextStyle(color: Colors.white70, fontSize: 14);

  @override
  Widget build(BuildContext context) {
    if (!_c.enabled) return const SizedBox.shrink();
    final options = _c.options;
    final children = <Widget>[];

    if (!_c.isTv) {
      children.add(
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Text(
            _Texts.heading,
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    if (_c.isSearching) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Expanded(child: Text(_Texts.searching, style: _body)),
            ],
          ),
        ),
      );
    } else if (_c.failed) {
      children.add(_notice(_Texts.unreachable));
    } else if (options != null) {
      final names = {for (final p in options.profiles) p.id: p.name};
      var first = widget.autofocus;
      for (final profile in options.profiles) {
        if (profile.option == null && profile.sameAs == null) continue;
        children.add(_deviceRow(profile, names, autofocus: first));
        first = false;
      }
      if (options.notice != null) {
        children.add(_notice(options.notice!));
      } else if (!_c.isTv && !_c.hasAnyOption) {
        children.add(_notice(_Texts.noVersion));
      }
      if (options.versions.isNotEmpty) children.addAll(_allVersions(options));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _notice(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    child: Text(text, style: _body),
  );

  Widget _deviceRow(
    DeviceProfileChoice profile,
    Map<String, String> names, {
    bool autofocus = false,
  }) {
    final selected = _c.selected.contains(profile.id);
    final option = profile.option;
    final sameAs = profile.sameAs;
    final lines = <Widget>[];
    if (sameAs != null) {
      lines.add(
        Text('${_Texts.sameAsPrefix}${names[sameAs] ?? sameAs}', style: _quiet),
      );
    } else if (option != null) {
      if (option.note.isNotEmpty) {
        lines.add(Text(option.note, style: _body));
      }
      if (option.summary.isNotEmpty) {
        lines.add(Text(option.summary, style: _quiet));
      }
      if (!option.ready) {
        lines.add(const Text(_Texts.mayTakeLonger, style: _quiet));
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        checked: selected,
        child: FocusableWrapper(
          semanticLabel: profile.name,
          autofocus: autofocus,
          onSelect: () => _c.toggle(profile.id),
          borderRadius: 10,
          disableScale: true,
          autoScroll: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? AppColorScheme.accent.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.05),
              borderRadius: AppRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? Icons.check_box : Icons.check_box_outline_blank,
                  color: selected ? AppColorScheme.accent : Colors.white38,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      ...lines,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _allVersions(DeviceOptions options) {
    final widgets = <Widget>[
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => setState(() => _showAll = !_showAll),
          child: Text(_showAll ? _Texts.hideAll : _Texts.showAll),
        ),
      ),
    ];
    if (!_showAll) return widgets;
    for (final v in options.versions) {
      final pinned = _c.pinned == v.id;
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: FocusableWrapper(
            semanticLabel: v.summary,
            onSelect: v.notRecommended ? null : () => _c.pin(v.id),
            borderRadius: 8,
            disableScale: true,
            autoScroll: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: pinned
                    ? AppColorScheme.accent.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: AppRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    size: 18,
                    color: v.notRecommended ? Colors.white24 : Colors.white54,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      v.summary,
                      style: TextStyle(
                        color: v.notRecommended ? Colors.white38 : Colors.white,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    v.notRecommended
                        ? _Texts.notRecommended
                        : pinned
                        ? _Texts.pinned
                        : v.note,
                    style: _quiet,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return widgets;
  }
}
