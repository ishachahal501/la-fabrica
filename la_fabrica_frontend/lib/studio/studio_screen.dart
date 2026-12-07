import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/design_element.dart';
import '../models/design_project.dart';
import '../utils/file_picker_helper.dart';
import 'editor_controller.dart';
import 'export_dialog.dart';
import 'panels.dart';
import 'stage.dart';

/// The design studio. Replaces the old single-file editor with the same entry point shape:
/// `StudioScreen(project: ...)`.
class StudioScreen extends StatefulWidget {
  const StudioScreen({super.key, required this.project});

  final DesignProject project;

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  late final EditorController c;
  final FocusNode _focus = FocusNode(debugLabel: 'studio');
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    c = EditorController(project: widget.project)..load();
  }

  @override
  void dispose() {
    c.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---- actions -------------------------------------------------------------------------

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : const Color(0xff2b2e2b),
      ),
    );
  }

  Future<void> _pickImage() async {
    if (!kIsWeb) {
      _toast('Image upload is available in the web app.', error: true);
      return;
    }
    final Uint8List? bytes = await FilePickerHelper.pickImageBytes();
    if (bytes == null) return;
    final String? err = await c.addImage(bytes);
    if (err != null) _toast(err, error: true);
  }

  Future<void> _replaceImage(DesignElement e) async {
    final Uint8List? bytes = await FilePickerHelper.pickImageBytes();
    if (bytes == null) return;
    final String? err = await c.replaceImage(e, bytes);
    if (err != null) _toast(err, error: true);
  }

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    final bool ok = await c.flush();
    if (!mounted) return;
    if (!ok) {
      final bool? leave = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          backgroundColor: kPanelRaised,
          title: const Text('Your latest changes are not saved', style: TextStyle(color: kText)),
          content: Text(
            c.saveMessage ?? 'The server could not be reached.',
            style: const TextStyle(color: kMuted),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay and retry')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Leave without saving', style: TextStyle(color: Color(0xffff8a80))),
            ),
          ],
        ),
      );
      if (leave != true) {
        if (mounted) setState(() => _leaving = false);
        return;
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _showShortcuts() {
    const List<List<String>> rows = <List<String>>[
      <String>['Ctrl / Cmd + Z', 'Undo'],
      <String>['Ctrl / Cmd + Shift + Z  or  Ctrl + Y', 'Redo'],
      <String>['Ctrl / Cmd + S', 'Save now (changes also save automatically)'],
      <String>['Ctrl / Cmd + D', 'Duplicate selection'],
      <String>['Ctrl / Cmd + E', 'Export'],
      <String>['Arrow keys (Shift = 10x)', 'Nudge selection when canvas is focused'],
      <String>['[  and  ]', 'Send backward / bring forward (Shift = to back / front)'],
      <String>['+  -  0', 'Zoom in, zoom out, fit to screen'],
      <String>['Space + drag', 'Move around the canvas'],
      <String>['Ctrl + scroll', 'Zoom at the pointer'],
      <String>['Shift while dragging', 'Lock to one direction / rotate in 15 degree steps'],
      <String>['Alt while dragging', 'Switch off snapping'],
      <String>['Esc', 'Deselect'],
    ];
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: kPanelRaised,
        title: const Text('Keyboard shortcuts', style: TextStyle(color: kText)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final List<String> r in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          flex: 5,
                          child: Text(r[0], style: const TextStyle(color: kAccent, fontSize: 13, fontFamily: 'monospace')),
                        ),
                        Expanded(flex: 6, child: Text(r[1], style: const TextStyle(color: kText, fontSize: 13))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: <Widget>[TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  void _openSheet(Widget Function() content) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kPanelBg,
      builder: (BuildContext ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.62,
        child: content(),
      ),
    );
  }

  void _editText(bool narrow) {
    if (narrow) {
      _openSheet(() => InspectorPanel(controller: c, onReplaceImage: _replaceImage));
      WidgetsBinding.instance.addPostFrameCallback((_) => c.requestTextEdit());
    } else {
      c.requestTextEdit();
    }
  }

  // ---- keyboard ------------------------------------------------------------------------

  /// Do not run editor shortcuts while a text field owns keyboard focus.
  bool _isTextInputFocused() {
    FocusNode? focus = FocusManager.instance.primaryFocus;
    while (focus != null) {
      final BuildContext? context = focus.context;
      if (context != null) {
        final Widget widget = context.widget;
        if (widget is EditableText || widget is TextField) return true;
      }
      focus = focus.parent;
    }
    return false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      if (event.logicalKey == LogicalKeyboardKey.space) c.setSpaceHeld(false);
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    final bool ctrl =
        HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final bool shift = HardwareKeyboard.instance.isShiftPressed;
    final LogicalKeyboardKey key = event.logicalKey;
    final bool typing = _isTextInputFocused();

    if (typing) {
      // While a text input owns focus, every key (including Ctrl/Cmd
      // combinations) belongs to that input. Do not run editor commands.
      return KeyEventResult.ignored;
    }

    if (ctrl) {
      if (key == LogicalKeyboardKey.keyZ) {
        shift ? c.redo() : c.undo();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyY) {
        c.redo();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyS) {
        c.save();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        c.duplicateSelected();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyE) {
        showExportDialog(context, c);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit0) {
        c.fitView();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.space) {
      c.setSpaceHeld(true);
      return KeyEventResult.handled;
    }
    // Deletion is intentionally available only through the explicit Delete
    // button in the inspector/layers panel. Backspace remains text-editing only.
    final double step = shift ? 10.0 : 1.0;
    if (key == LogicalKeyboardKey.arrowLeft) {
      c.nudge(-step, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      c.nudge(step, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      c.nudge(0, -step);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      c.nudge(0, step);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (c.focusMode) {
        c.toggleFocusMode();
      } else {
        c.select(null);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

    final DesignElement? sel = c.selected;
    if (key == LogicalKeyboardKey.bracketRight && sel != null) {
      c.moveLayer(sel, 1, toEdge: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketLeft && sel != null) {
      c.moveLayer(sel, -1, toEdge: shift);
      return KeyEventResult.handled;
    }
    // Single-letter tool shortcuts are intentionally omitted so ordinary
    // keyboard input can never unexpectedly add tools or switch editor modes.
    if (key == LogicalKeyboardKey.digit0) {
      c.fitView();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add) {
      c.setZoom(c.zoom * 1.2);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
      c.setZoom(c.zoom / 1.2);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---- build ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    final bool narrow = width < 760;
    final bool wide = width >= 1100;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: kPanelBg,
        body: SafeArea(
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: Column(
              children: <Widget>[
                if (_leaving) const LinearProgressIndicator(minHeight: 3, color: kAccent),
                StudioTopBar(
                  controller: c,
                  compact: width < 1000,
                  onBack: _leave,
                  onExport: () => showExportDialog(context, c),
                  onShortcuts: _showShortcuts,
                ),
                Expanded(
                  child: ControllerSelector<LoadState>(
                    controller: c,
                    select: () => c.loadState,
                    builder: (BuildContext context, LoadState state) {
                      if (state == LoadState.loading) {
                        return const Center(child: CircularProgressIndicator(color: kAccent));
                      }
                      if (state == LoadState.failed) return _failedView();
                      return ControllerSelector<bool>(
                        controller: c,
                        select: () => c.focusMode,
                        builder: (BuildContext context, bool focusMode) =>
                            _workspace(narrow: narrow, wide: wide, focusMode: focusMode),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _failedView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.cloud_off_outlined, color: kMuted, size: 44),
            const SizedBox(height: 12),
            Text(
              c.loadError ?? 'Could not load this design.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: kText, fontSize: 16),
            ),
            const SizedBox(height: 6),
            const Text(
              'Nothing was changed. Your saved design is safe.',
              style: TextStyle(color: kMuted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              children: <Widget>[
                FilledButton(
                  onPressed: c.load,
                  style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
                  child: const Text('Try again'),
                ),
                OutlinedButton(
                  onPressed: _leave,
                  style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
                  child: const Text('Back to designs'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _workspace({required bool narrow, required bool wide, required bool focusMode}) {
    final Widget stage = Listener(
      onPointerDown: (_) => _focus.requestFocus(),
      child: CanvasStage(controller: c, onEditText: () => _editText(narrow)),
    );

    if (narrow) {
      return Column(
        children: <Widget>[
          Expanded(child: stage),
          if (!focusMode) _narrowBar(),
        ],
      );
    }

    final Widget rail = Container(
      width: 76,
      color: kPanelBg,
      padding: const EdgeInsets.only(top: 12),
      child: AddToolbar(controller: c, onPickImage: _pickImage),
    );
    final Widget inspector = Container(
      width: wide ? 330 : 300,
      decoration: const BoxDecoration(
        color: kPanelBg,
        border: Border(left: BorderSide(color: kPanelBorder)),
      ),
      child: wide
          ? InspectorPanel(controller: c, onReplaceImage: _replaceImage)
          : Column(
              children: <Widget>[
                Expanded(flex: 3, child: InspectorPanel(controller: c, onReplaceImage: _replaceImage)),
                const Divider(height: 1, color: kPanelBorder),
                Expanded(flex: 2, child: LayersPanel(controller: c)),
              ],
            ),
    );
    final Widget layers = Container(
      width: 250,
      decoration: const BoxDecoration(
        color: kPanelBg,
        border: Border(right: BorderSide(color: kPanelBorder)),
      ),
      child: LayersPanel(controller: c),
    );

    return Row(
      children: <Widget>[
        if (!focusMode) rail,
        if (!focusMode && wide) layers,
        Expanded(child: stage),
        if (!focusMode) inspector,
      ],
    );
  }

  Widget _narrowBar() {
    return Container(
      height: 64,
      decoration: const BoxDecoration(
        color: kPanelBg,
        border: Border(top: BorderSide(color: kPanelBorder)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: AddToolbar(controller: c, onPickImage: _pickImage, vertical: false),
          ),
          _BarButton(
            icon: Icons.layers_outlined,
            label: 'Layers',
            onTap: () => _openSheet(() => LayersPanel(controller: c)),
          ),
          _BarButton(
            icon: Icons.tune_rounded,
            label: 'Edit',
            onTap: () => _openSheet(() => InspectorPanel(controller: c, onReplaceImage: _replaceImage)),
          ),
        ],
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 64,
        height: 60,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, color: kText, size: 24),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(color: kText, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

// =============================================================================================
// Top bar
// =============================================================================================

class StudioTopBar extends StatelessWidget {
  const StudioTopBar({
    super.key,
    required this.controller,
    required this.compact,
    required this.onBack,
    required this.onExport,
    required this.onShortcuts,
  });

  final EditorController controller;
  final bool compact;
  final VoidCallback onBack;
  final VoidCallback onExport;
  final VoidCallback onShortcuts;

  @override
  Widget build(BuildContext context) {
    final EditorController c = controller;
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: kPanelBg,
        border: Border(bottom: BorderSide(color: kPanelBorder)),
      ),
      child: ListenableBuilder(
        listenable: c,
        builder: (BuildContext context, Widget? _) {
          final bool ready = c.loadState == LoadState.ready;
          final Widget titleText = Text(
            c.project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700),
          );
          final List<Widget> items = <Widget>[
            IconAction(icon: Icons.arrow_back_rounded, tooltip: 'Back to designs', onPressed: onBack),
            const SizedBox(width: 4),
            if (compact)
              Expanded(child: titleText)
            else
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: titleText),
            const SizedBox(width: 10),
            if (ready) SaveStatus(controller: c, compact: compact),
            if (!compact) const Spacer(),
            if (ready) ...<Widget>[
              IconAction(icon: Icons.undo_rounded, tooltip: 'Undo (Ctrl+Z)', onPressed: c.canUndo ? c.undo : null),
              IconAction(icon: Icons.redo_rounded, tooltip: 'Redo (Ctrl+Shift+Z)', onPressed: c.canRedo ? c.redo : null),
              if (!compact) ...<Widget>[
                const SizedBox(width: 8),
                IconAction(icon: Icons.remove_rounded, tooltip: 'Zoom out (-)', onPressed: () => c.setZoom(c.zoom / 1.2)),
                SizedBox(
                  width: 52,
                  child: Text(
                    '${(c.zoom * 100).round()}%',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kText, fontSize: 13),
                  ),
                ),
                IconAction(icon: Icons.add_rounded, tooltip: 'Zoom in (+)', onPressed: () => c.setZoom(c.zoom * 1.2)),
                IconAction(icon: Icons.fit_screen_outlined, tooltip: 'Fit to screen (0)', onPressed: c.fitView),
                const SizedBox(width: 8),
                IconAction(
                  icon: Icons.fullscreen_rounded,
                  tooltip: c.focusMode ? 'Show panels (F)' : 'Focus mode: hide panels (F)',
                  active: c.focusMode,
                  onPressed: c.toggleFocusMode,
                ),
                IconAction(icon: Icons.keyboard_alt_outlined, tooltip: 'Keyboard shortcuts (?)', onPressed: onShortcuts),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: c.save,
                  style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
                  child: const Text('Save'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onExport,
                  style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
                  child: const Text('Export'),
                ),
              ] else
                PopupMenuButton<String>(
                  tooltip: 'More',
                  color: kPanelRaised,
                  icon: const Icon(Icons.more_vert_rounded, color: kText),
                  onSelected: (String v) {
                    switch (v) {
                      case 'save':
                        c.save();
                      case 'export':
                        onExport();
                      case 'fit':
                        c.fitView();
                      case 'zoomin':
                        c.setZoom(c.zoom * 1.2);
                      case 'zoomout':
                        c.setZoom(c.zoom / 1.2);
                      case 'focus':
                        c.toggleFocusMode();
                      case 'keys':
                        onShortcuts();
                    }
                  },
                  itemBuilder: (BuildContext context) => const <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(value: 'save', child: Text('Save now')),
                    PopupMenuItem<String>(value: 'export', child: Text('Export')),
                    PopupMenuItem<String>(value: 'fit', child: Text('Fit to screen')),
                    PopupMenuItem<String>(value: 'zoomin', child: Text('Zoom in')),
                    PopupMenuItem<String>(value: 'zoomout', child: Text('Zoom out')),
                    PopupMenuItem<String>(value: 'focus', child: Text('Hide or show tools')),
                    PopupMenuItem<String>(value: 'keys', child: Text('Keyboard shortcuts')),
                  ],
                ),
            ],
          ];
          return Row(children: items);
        },
      ),
    );
  }
}

class SaveStatus extends StatelessWidget {
  const SaveStatus({super.key, required this.controller, required this.compact});

  final EditorController controller;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final EditorController c = controller;
    String text;
    Color color;
    IconData icon;
    if (c.saveState == SaveState.error) {
      text = 'Not saved';
      color = const Color(0xffff8a80);
      icon = Icons.error_outline;
    } else if (c.saveState == SaveState.saving) {
      text = 'Saving...';
      color = kMuted;
      icon = Icons.sync;
    } else if (c.dirty) {
      text = 'Unsaved changes';
      color = const Color(0xffffd166);
      icon = Icons.edit_outlined;
    } else {
      text = 'All changes saved';
      color = const Color(0xff9be564);
      icon = Icons.check_circle_outline;
    }

    final Widget label = Semantics(
      liveRegion: true,
      label: text,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          if (!compact) ...<Widget>[
            const SizedBox(width: 6),
            Text(text, style: TextStyle(color: color, fontSize: 13)),
          ],
        ],
      ),
    );

    if (c.saveState == SaveState.error) {
      return Tooltip(
        message: c.saveMessage ?? 'Could not save',
        child: InkWell(
          onTap: c.save,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[label, const SizedBox(width: 6), const Text('Retry', style: TextStyle(color: kAccent, fontSize: 13))],
            ),
          ),
        ),
      );
    }
    return label;
  }
}
