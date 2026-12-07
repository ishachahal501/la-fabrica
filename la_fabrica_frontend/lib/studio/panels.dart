import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/design_element.dart';
import '../models/design_project.dart';
import 'editor_controller.dart';
import 'geometry.dart';
import 'stage.dart';

const Color kPanelBg = Color(0xff181a18);
const Color kPanelRaised = Color(0xff1f221f);
const Color kPanelBorder = Color(0xff353935);
const Color kText = Color(0xfff2f3ee);
const Color kMuted = Color(0xffb4b8ae);

// =============================================================================================
// Small building blocks
// =============================================================================================

/// Rebuilds only when the selected value changes (not on every drag frame).
class ControllerSelector<T> extends StatefulWidget {
  const ControllerSelector({
    super.key,
    required this.controller,
    required this.select,
    required this.builder,
  });

  final EditorController controller;
  final T Function() select;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<ControllerSelector<T>> createState() => _ControllerSelectorState<T>();
}

class _ControllerSelectorState<T> extends State<ControllerSelector<T>> {
  late T _value;

  @override
  void initState() {
    super.initState();
    _value = widget.select();
    widget.controller.addListener(_onChange);
  }

  void _onChange() {
    final T v = widget.select();
    if (v != _value) setState(() => _value = v);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

class PanelSection extends StatelessWidget {
  const PanelSection({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kPanelRaised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kPanelBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: kMuted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.size = 20,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: size,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        foregroundColor: active ? Colors.black : kText,
        backgroundColor: active ? kAccent : Colors.transparent,
        disabledForegroundColor: const Color(0xff7d827a),
      ),
      icon: Icon(icon),
    );
  }
}

class NumField extends StatefulWidget {
  const NumField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.suffix = '',
    this.min = -9999,
    this.max = 9999,
    this.decimals = 0,
    this.enabled = true,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final String suffix;
  final double min;
  final double max;
  final int decimals;
  final bool enabled;

  @override
  State<NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<NumField> {
  late final TextEditingController _ctl;
  final FocusNode _focus = FocusNode();

  String _fmt(double v) => v.toStringAsFixed(widget.decimals);

  @override
  void initState() {
    super.initState();
    _ctl = TextEditingController(text: _fmt(widget.value));
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(covariant NumField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus) {
      final String t = _fmt(widget.value);
      if (_ctl.text != t) _ctl.text = t;
    }
  }

  void _commit() {
    final double? v = double.tryParse(_ctl.text.trim());
    if (v == null) {
      _ctl.text = _fmt(widget.value);
      return;
    }
    final double clamped = v.clamp(widget.min, widget.max).toDouble();
    if ((clamped - widget.value).abs() > 0.0001) widget.onChanged(clamped);
    _ctl.text = _fmt(clamped);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctl,
      focusNode: _focus,
      enabled: widget.enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
      onSubmitted: (_) => _commit(),
      style: const TextStyle(color: kText, fontSize: 14),
      decoration: InputDecoration(
        labelText: widget.label,
        suffixText: widget.suffix.isEmpty ? null : widget.suffix,
        isDense: true,
        labelStyle: const TextStyle(color: kMuted),
        suffixStyle: const TextStyle(color: kMuted),
        enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: kPanelBorder)),
        focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: kAccent, width: 2)),
        border: const OutlineInputBorder(),
      ),
    );
  }
}

class LabeledSlider extends StatelessWidget {
  const LabeledSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.valueText,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final String valueText;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(width: 74, child: Text(label, style: const TextStyle(color: kMuted, fontSize: 13))),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: kAccent,
              thumbColor: kAccent,
              inactiveTrackColor: kPanelBorder,
              overlayColor: const Color(0x33d9ee57),
            ),
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              semanticFormatterCallback: (double v) => '$label $valueText',
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(valueText, textAlign: TextAlign.end, style: const TextStyle(color: kText, fontSize: 13)),
        ),
      ],
    );
  }
}

class _NamedColor {
  const _NamedColor(this.name, this.color);
  final String name;
  final Color color;
}

const List<_NamedColor> _palette = <_NamedColor>[
  _NamedColor('White', Color(0xffffffff)),
  _NamedColor('Cream', Color(0xfff3f0e6)),
  _NamedColor('Light grey', Color(0xffc9ccc4)),
  _NamedColor('Grey', Color(0xff7d827a)),
  _NamedColor('Charcoal', Color(0xff2b2e2b)),
  _NamedColor('Black', Color(0xff181a18)),
  _NamedColor('Lime', Color(0xffd9ee57)),
  _NamedColor('Yellow', Color(0xfff5c518)),
  _NamedColor('Orange', Color(0xfff28a2e)),
  _NamedColor('Red', Color(0xffd93a2b)),
  _NamedColor('Pink', Color(0xffe86aa6)),
  _NamedColor('Purple', Color(0xff7b4fc9)),
  _NamedColor('Blue', Color(0xff2f6fe0)),
  _NamedColor('Teal', Color(0xff1fa39a)),
  _NamedColor('Green', Color(0xff2e9e4f)),
  _NamedColor('Brown', Color(0xff8c4a2f)),
];

class ColorPicker extends StatefulWidget {
  const ColorPicker({super.key, required this.color, required this.onChanged});

  final Color color;
  final ValueChanged<Color> onChanged;

  @override
  State<ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<ColorPicker> {
  late final TextEditingController _hex;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _hex = TextEditingController(text: hexOf(widget.color));
    _focus.addListener(() {
      if (!_focus.hasFocus) _apply();
    });
  }

  @override
  void didUpdateWidget(covariant ColorPicker old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.color != widget.color) _hex.text = hexOf(widget.color);
  }

  void _apply() {
    final Color? c = parseHexColor(_hex.text);
    if (c == null) {
      _hex.text = hexOf(widget.color);
    } else if (c != widget.color) {
      widget.onChanged(c);
    }
  }

  @override
  void dispose() {
    _hex.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final _NamedColor n in _palette)
              Semantics(
                button: true,
                selected: n.color == widget.color,
                label: n.name,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => widget.onChanged(n.color),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: n.color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: n.color == widget.color ? kAccent : const Color(0xff6a6f66),
                        width: n.color == widget.color ? 3 : 1,
                      ),
                    ),
                    child: n.color == widget.color
                        ? Icon(
                            Icons.check,
                            size: 14,
                            color: n.color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: 150,
          child: TextField(
            controller: _hex,
            focusNode: _focus,
            onSubmitted: (_) => _apply(),
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(9),
            ],
            style: const TextStyle(color: kText, fontSize: 14, fontFamily: 'monospace'),
            decoration: const InputDecoration(
              labelText: 'Hex colour',
              isDense: true,
              labelStyle: TextStyle(color: kMuted),
              enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: kPanelBorder)),
              focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: kAccent, width: 2)),
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ],
    );
  }
}

// =============================================================================================
// Add tools (vertical rail on wide screens, row on narrow screens)
// =============================================================================================

class AddToolbar extends StatelessWidget {
  const AddToolbar({
    super.key,
    required this.controller,
    required this.onPickImage,
    this.vertical = true,
  });

  final EditorController controller;
  final VoidCallback onPickImage;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final List<Widget> tools = <Widget>[
      _ToolButton(icon: Icons.title_rounded, label: 'Text', tooltip: 'Add text (T)', onTap: controller.addText),
      PopupMenuButton<ShapeType>(
        tooltip: 'Add a shape',
        color: kPanelRaised,
        onSelected: controller.addShape,
        itemBuilder: (BuildContext context) => const <PopupMenuEntry<ShapeType>>[
          PopupMenuItem<ShapeType>(value: ShapeType.rectangle, child: Text('Rectangle (R)')),
          PopupMenuItem<ShapeType>(value: ShapeType.square, child: Text('Square')),
          PopupMenuItem<ShapeType>(value: ShapeType.circle, child: Text('Circle (O)')),
          PopupMenuItem<ShapeType>(value: ShapeType.line, child: Text('Line (L)')),
        ],
        child: const _ToolFace(icon: Icons.category_outlined, label: 'Shape'),
      ),
      _ToolButton(icon: Icons.image_outlined, label: 'Image', tooltip: 'Upload an image (I)', onTap: onPickImage),
    ];
    return vertical
        ? Column(mainAxisSize: MainAxisSize.min, children: tools)
        : Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: tools);
  }
}

class _ToolFace extends StatelessWidget {
  const _ToolFace({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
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
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: _ToolFace(icon: icon, label: label),
      ),
    );
  }
}

// =============================================================================================
// Layers
// =============================================================================================

String layerLabel(DesignElement e) {
  switch (e.type) {
    case ElementType.text:
      final String t = e.content.replaceAll('\n', ' ').trim();
      return t.isEmpty ? 'Empty text' : t;
    case ElementType.shape:
      return switch (e.shapeType) {
        ShapeType.circle => 'Circle',
        ShapeType.square => 'Square',
        ShapeType.rectangle => 'Rectangle',
        ShapeType.line => 'Line',
      };
    case ElementType.image:
      return e.altText.isEmpty ? 'Image' : e.altText;
  }
}

IconData layerIcon(DesignElement e) {
  switch (e.type) {
    case ElementType.text:
      return Icons.title_rounded;
    case ElementType.shape:
      return switch (e.shapeType) {
        ShapeType.circle => Icons.circle_outlined,
        ShapeType.line => Icons.horizontal_rule_rounded,
        _ => Icons.crop_square_rounded,
      };
    case ElementType.image:
      return Icons.image_outlined;
  }
}

class LayersPanel extends StatelessWidget {
  const LayersPanel({super.key, required this.controller});

  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final EditorController c = controller;
    return ListenableBuilder(
      listenable: c,
      builder: (BuildContext context, Widget? _) {
        final int n = c.elements.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Semantics(
                header: true,
                child: Text(
                  'LAYERS ($n)',
                  style: const TextStyle(
                    color: kMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
            Expanded(
              child: n == 0
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Nothing here yet.', style: TextStyle(color: kMuted, fontSize: 13)),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      itemCount: n,
                      // onReorderItem already adjusts the target index for the removed item;
                      // reorderLayers expects the unadjusted one, so convert back.
                      onReorderItem: (int oldIndex, int newIndex) =>
                          c.reorderLayers(oldIndex, newIndex > oldIndex ? newIndex + 1 : newIndex),
                      itemBuilder: (BuildContext context, int index) {
                        final DesignElement e = c.elements[n - 1 - index];
                        return _LayerRow(
                          key: ValueKey<String>(e.id),
                          controller: c,
                          element: e,
                          index: index,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({super.key, required this.controller, required this.element, required this.index});

  final EditorController controller;
  final DesignElement element;
  final int index;

  @override
  Widget build(BuildContext context) {
    final EditorController c = controller;
    final DesignElement e = element;
    final bool isSel = c.selectedId == e.id;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: isSel ? const Color(0x33d9ee57) : kPanelRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isSel ? kAccent : kPanelBorder),
      ),
      child: Row(
        children: <Widget>[
          ReorderableDragStartListener(
            index: index,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 12),
              child: Icon(Icons.drag_indicator, color: kMuted, size: 18, semanticLabel: 'Drag to reorder'),
            ),
          ),
          Icon(layerIcon(e), color: e.hidden ? kMuted : kText, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              onTap: () => c.select(e.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  layerLabel(e),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: e.hidden ? kMuted : kText,
                    fontSize: 14,
                    fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          IconAction(
            icon: e.hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
            tooltip: e.hidden ? 'Show layer' : 'Hide layer',
            onPressed: () => c.toggleHidden(e),
            size: 18,
          ),
          IconAction(
            icon: e.locked ? Icons.lock_outline : Icons.lock_open_outlined,
            tooltip: e.locked ? 'Unlock layer' : 'Lock layer',
            onPressed: () => c.toggleLock(e),
            size: 18,
          ),
        ],
      ),
    );
  }
}

// =============================================================================================
// Inspector
// =============================================================================================

class InspectorPanel extends StatefulWidget {
  const InspectorPanel({super.key, required this.controller, required this.onReplaceImage});

  final EditorController controller;
  final void Function(DesignElement element) onReplaceImage;

  @override
  State<InspectorPanel> createState() => _InspectorPanelState();
}

class _InspectorPanelState extends State<InspectorPanel> {
  final TextEditingController _textCtl = TextEditingController();
  final TextEditingController _altCtl = TextEditingController();
  final FocusNode _textFocus = FocusNode();
  final FocusNode _altFocus = FocusNode();
  String? _boundId;
  late int _lastTick;

  EditorController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _lastTick = c.textFocusTick;
    c.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    c.removeListener(_sync);
    _textCtl.dispose();
    _altCtl.dispose();
    _textFocus.dispose();
    _altFocus.dispose();
    super.dispose();
  }

  void _sync() {
    final DesignElement? e = c.selected;
    if (e == null) {
      _boundId = null;
      return;
    }
    if (_boundId != e.id) {
      _boundId = e.id;
      _textCtl.text = e.content;
      _altCtl.text = e.altText;
    } else {
      if (!_textFocus.hasFocus && _textCtl.text != e.content) _textCtl.text = e.content;
      if (!_altFocus.hasFocus && _altCtl.text != e.altText) _altCtl.text = e.altText;
    }
    if (c.textFocusTick != _lastTick) {
      _lastTick = c.textFocusTick;
      if (e.type == ElementType.text) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _textFocus.requestFocus();
          _textCtl.selection = TextSelection(baseOffset: 0, extentOffset: _textCtl.text.length);
        });
      }
    }
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        labelStyle: const TextStyle(color: kMuted),
        enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: kPanelBorder)),
        focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: kAccent, width: 2)),
        border: const OutlineInputBorder(),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (BuildContext context, Widget? _) {
        final DesignElement? e = c.selected;
        return ListView(
          padding: const EdgeInsets.only(top: 12, bottom: 24),
          children: e == null ? _garmentSections(context) : _elementSections(context, e),
        );
      },
    );
  }

  // ---- nothing selected: garment settings ----------------------------------------------

  List<Widget> _garmentSections(BuildContext context) {
    return <Widget>[
      PanelSection(
        title: 'Garment',
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final ApparelType t in ApparelType.values)
                ChoiceChip(
                  avatar: Icon(t.icon, size: 16, color: c.apparelType == t ? Colors.black : kText),
                  label: Text(t.label),
                  selected: c.apparelType == t,
                  selectedColor: kAccent,
                  backgroundColor: kPanelBg,
                  side: const BorderSide(color: kPanelBorder),
                  labelStyle: TextStyle(color: c.apparelType == t ? Colors.black : kText, fontSize: 13),
                  onSelected: (_) => c.setApparelType(t),
                ),
            ],
          ),
        ],
      ),
      PanelSection(
        title: 'Colourways',
        children: <Widget>[
          for (final GarmentColorway cw in c.colorways)
            Semantics(
              button: true,
              selected: cw.id == c.activeColorwayId,
              label: 'Colourway ${cw.name}',
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => c.switchColorway(cw),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: cw.id == c.activeColorwayId ? kAccent : kPanelBorder),
                    color: cw.id == c.activeColorwayId ? const Color(0x22d9ee57) : Colors.transparent,
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: cw.color,
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xff6a6f66)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(cw.name, style: const TextStyle(color: kText, fontSize: 14), overflow: TextOverflow.ellipsis),
                      ),
                      if (cw.id == c.activeColorwayId) const Icon(Icons.check, color: kAccent, size: 18),
                      if (!cw.isPrimary)
                        IconAction(
                          icon: Icons.delete_outline,
                          tooltip: 'Remove colourway ${cw.name}',
                          size: 18,
                          onPressed: () => c.removeColorway(cw),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => _addColorwayDialog(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add colourway'),
            style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
          ),
        ],
      ),
      PanelSection(
        title: 'Helpers',
        children: <Widget>[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            activeThumbColor: kAccent,
            title: const Text('Snap to guides', style: TextStyle(color: kText, fontSize: 14)),
            value: c.snapEnabled,
            onChanged: (bool v) {
              c.snapEnabled = v;
              c.notifyView();
            },
          ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: () {
              final String msg = c.optimizeContrast();
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
            },
            icon: const Icon(Icons.contrast, size: 18),
            label: const Text('Fix text contrast for this garment'),
            style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
          ),
          const SizedBox(height: 10),
          const Text(
            'Tip: click an item on the canvas to edit it. Hold Space and drag to move around, Ctrl + scroll to zoom.',
            style: TextStyle(color: kMuted, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    ];
  }

  Future<void> _addColorwayDialog(BuildContext context) async {
    final TextEditingController name = TextEditingController();
    Color picked = const Color(0xff2b2e2b);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setLocal) => AlertDialog(
          backgroundColor: kPanelRaised,
          title: const Text('Add colourway', style: TextStyle(color: kText)),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextField(
                  controller: name,
                  autofocus: true,
                  style: const TextStyle(color: kText),
                  decoration: _decoration('Name (for example Sand)'),
                ),
                const SizedBox(height: 14),
                ColorPicker(color: picked, onChanged: (Color v) => setLocal(() => picked = v)),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    final String label = name.text.trim().isEmpty ? 'Colourway ${c.colorways.length + 1}' : name.text.trim();
    // The dialog closes with an animation; dispose after it has finished.
    Future<void>.delayed(const Duration(milliseconds: 400), name.dispose);
    if (ok == true) c.addColorway(label, picked);
  }

  // ---- an element is selected ----------------------------------------------------------

  List<Widget> _elementSections(BuildContext context, DesignElement e) {
    final ElementFrame frame = c.frameOf(e);
    final bool isText = e.type == ElementType.text;
    final bool isShape = e.type == ElementType.shape;
    final bool isImage = e.type == ElementType.image;

    return <Widget>[
      PanelSection(
        title: layerLabelKind(e),
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              IconAction(icon: Icons.copy_outlined, tooltip: 'Duplicate (Ctrl+D)', onPressed: c.duplicateSelected),
              IconAction(
                icon: e.locked ? Icons.lock_outline : Icons.lock_open_outlined,
                tooltip: e.locked ? 'Unlock' : 'Lock position',
                active: e.locked,
                onPressed: () => c.toggleLock(e),
              ),
              IconAction(
                icon: Icons.visibility_off_outlined,
                tooltip: 'Hide layer',
                onPressed: () => c.toggleHidden(e),
              ),
              IconAction(icon: Icons.delete_outline, tooltip: 'Delete (Delete key)', onPressed: c.deleteSelected),
            ],
          ),
        ],
      ),
      PanelSection(
        title: 'Arrange',
        children: <Widget>[
          Wrap(
            spacing: 2,
            children: <Widget>[
              IconAction(icon: Icons.align_horizontal_left, tooltip: 'Align left', onPressed: e.locked ? null : () => c.align('left')),
              IconAction(icon: Icons.align_horizontal_center, tooltip: 'Centre horizontally', onPressed: e.locked ? null : () => c.align('center_h')),
              IconAction(icon: Icons.align_horizontal_right, tooltip: 'Align right', onPressed: e.locked ? null : () => c.align('right')),
              IconAction(icon: Icons.align_vertical_top, tooltip: 'Align top', onPressed: e.locked ? null : () => c.align('top')),
              IconAction(icon: Icons.align_vertical_center, tooltip: 'Centre vertically', onPressed: e.locked ? null : () => c.align('center_v')),
              IconAction(icon: Icons.align_vertical_bottom, tooltip: 'Align bottom', onPressed: e.locked ? null : () => c.align('bottom')),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 2,
            children: <Widget>[
              IconAction(icon: Icons.flip_to_front, tooltip: 'Bring to front (Shift+])', onPressed: () => c.moveLayer(e, 1, toEdge: true)),
              IconAction(icon: Icons.arrow_upward, tooltip: 'Bring forward (])', onPressed: () => c.moveLayer(e, 1)),
              IconAction(icon: Icons.arrow_downward, tooltip: 'Send backward ([)', onPressed: () => c.moveLayer(e, -1)),
              IconAction(icon: Icons.flip_to_back, tooltip: 'Send to back (Shift+[)', onPressed: () => c.moveLayer(e, -1, toEdge: true)),
            ],
          ),
        ],
      ),
      PanelSection(
        title: 'Position and size',
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: NumField(
                  label: 'Centre X',
                  value: frame.center.dx,
                  enabled: !e.locked,
                  onChanged: (double v) => c.edit(e, (DesignElement x) => c.setCenter(x, Offset(v, c.frameOf(x).center.dy)), group: 'x'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NumField(
                  label: 'Centre Y',
                  value: frame.center.dy,
                  enabled: !e.locked,
                  onChanged: (double v) => c.edit(e, (DesignElement x) => c.setCenter(x, Offset(c.frameOf(x).center.dx, v)), group: 'y'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LabeledSlider(
            label: 'Size',
            value: e.scale * 100,
            min: 10,
            max: 400,
            valueText: '${(e.scale * 100).round()}%',
            onChanged: e.locked ? (double v) {} : (double v) => c.edit(e, (DesignElement x) => x.scale = v / 100.0, group: 'scale'),
          ),
          LabeledSlider(
            label: 'Rotation',
            value: e.rotation,
            min: -180,
            max: 180,
            valueText: '${e.rotation.round()} deg',
            onChanged: e.locked ? (double v) {} : (double v) => c.edit(e, (DesignElement x) => x.rotation = v.roundToDouble(), group: 'rot'),
          ),
          LabeledSlider(
            label: 'Opacity',
            value: e.opacity * 100,
            min: 5,
            max: 100,
            valueText: '${(e.opacity * 100).round()}%',
            onChanged: (double v) => c.edit(e, (DesignElement x) => x.opacity = v / 100.0, group: 'opacity'),
          ),
        ],
      ),
      if (isText)
        PanelSection(
          title: 'Text',
          children: <Widget>[
            TextField(
              controller: _textCtl,
              focusNode: _textFocus,
              minLines: 2,
              maxLines: 5,
              style: const TextStyle(color: kText, fontSize: 15),
              decoration: _decoration('Text'),
              onChanged: (String v) => c.edit(e, (DesignElement x) => x.content = v, group: 'text'),
            ),
            const SizedBox(height: 10),
            LabeledSlider(
              label: 'Font size',
              value: e.fontSize,
              min: 8,
              max: 160,
              valueText: '${e.fontSize.round()}',
              onChanged: (double v) => c.edit(e, (DesignElement x) => x.fontSize = v.roundToDouble(), group: 'fs'),
            ),
            const SizedBox(height: 6),
            SegmentedButton<FontWeight>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                foregroundColor: kText,
                selectedForegroundColor: Colors.black,
                selectedBackgroundColor: kAccent,
                side: const BorderSide(color: kPanelBorder),
              ),
              segments: const <ButtonSegment<FontWeight>>[
                ButtonSegment<FontWeight>(value: FontWeight.w400, label: Text('Regular')),
                ButtonSegment<FontWeight>(value: FontWeight.w700, label: Text('Bold')),
                ButtonSegment<FontWeight>(value: FontWeight.w900, label: Text('Black')),
              ],
              selected: <FontWeight>{_nearestWeight(e.fontWeight)},
              onSelectionChanged: (Set<FontWeight> s) => c.edit(e, (DesignElement x) => x.fontWeight = s.first),
            ),
            const SizedBox(height: 8),
            SegmentedButton<TextAlign>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                foregroundColor: kText,
                selectedForegroundColor: Colors.black,
                selectedBackgroundColor: kAccent,
                side: const BorderSide(color: kPanelBorder),
              ),
              segments: const <ButtonSegment<TextAlign>>[
                ButtonSegment<TextAlign>(value: TextAlign.left, icon: Icon(Icons.format_align_left), tooltip: 'Align text left'),
                ButtonSegment<TextAlign>(value: TextAlign.center, icon: Icon(Icons.format_align_center), tooltip: 'Centre text'),
                ButtonSegment<TextAlign>(value: TextAlign.right, icon: Icon(Icons.format_align_right), tooltip: 'Align text right'),
              ],
              selected: <TextAlign>{_nearestAlign(e.textAlign)},
              onSelectionChanged: (Set<TextAlign> s) => c.edit(e, (DesignElement x) => x.textAlign = s.first),
            ),
            const SizedBox(height: 12),
            ColorPicker(color: e.color, onChanged: (Color v) => c.edit(e, (DesignElement x) => x.color = v)),
          ],
        ),
      if (isShape)
        PanelSection(
          title: 'Shape',
          children: <Widget>[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final ShapeType t in ShapeType.values)
                  ChoiceChip(
                    label: Text(_shapeName(t)),
                    selected: e.shapeType == t,
                    selectedColor: kAccent,
                    backgroundColor: kPanelBg,
                    side: const BorderSide(color: kPanelBorder),
                    labelStyle: TextStyle(color: e.shapeType == t ? Colors.black : kText, fontSize: 13),
                    onSelected: (_) => c.edit(e, (DesignElement x) => x.shapeType = t),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: NumField(
                    label: 'Width',
                    value: e.width,
                    min: 4,
                    max: 600,
                    onChanged: (double v) => c.edit(e, (DesignElement x) => x.width = v, group: 'w'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: NumField(
                    label: 'Height',
                    value: e.height,
                    min: 4,
                    max: 600,
                    enabled: e.shapeType == ShapeType.rectangle || e.shapeType == ShapeType.circle,
                    onChanged: (double v) => c.edit(e, (DesignElement x) => x.height = v, group: 'h'),
                  ),
                ),
              ],
            ),
            if (e.shapeType == ShapeType.line) ...<Widget>[
              const SizedBox(height: 8),
              LabeledSlider(
                label: 'Thickness',
                value: e.strokeWidth,
                min: 1,
                max: 40,
                valueText: e.strokeWidth.round().toString(),
                onChanged: (double v) => c.edit(e, (DesignElement x) => x.strokeWidth = v.roundToDouble(), group: 'stroke'),
              ),
            ],
            const SizedBox(height: 12),
            ColorPicker(color: e.color, onChanged: (Color v) => c.edit(e, (DesignElement x) => x.color = v)),
          ],
        ),
      if (isImage)
        PanelSection(
          title: 'Image',
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: () => widget.onReplaceImage(e),
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Replace image'),
              style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _altCtl,
              focusNode: _altFocus,
              style: const TextStyle(color: kText, fontSize: 14),
              decoration: _decoration('Describe this image (alt text)'),
              onChanged: (String v) => c.edit(e, (DesignElement x) => x.altText = v, group: 'alt'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Uploads are reduced to 400 px, so keep photos small on the shirt: large placements print soft.',
              style: TextStyle(color: kMuted, fontSize: 12, height: 1.4),
            ),
          ],
        ),
    ];
  }

  String layerLabelKind(DesignElement e) => switch (e.type) {
        ElementType.text => 'Text layer',
        ElementType.shape => 'Shape layer',
        ElementType.image => 'Image layer',
      };

  String _shapeName(ShapeType t) => switch (t) {
        ShapeType.circle => 'Circle',
        ShapeType.square => 'Square',
        ShapeType.rectangle => 'Rectangle',
        ShapeType.line => 'Line',
      };

  FontWeight _nearestWeight(FontWeight w) {
    if (w.value <= 500) return FontWeight.w400;
    if (w.value <= 750) return FontWeight.w700;
    return FontWeight.w900;
  }

  TextAlign _nearestAlign(TextAlign a) {
    if (a == TextAlign.left || a == TextAlign.start) return TextAlign.left;
    if (a == TextAlign.right || a == TextAlign.end) return TextAlign.right;
    return TextAlign.center;
  }
}
