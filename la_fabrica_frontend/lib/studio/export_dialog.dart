import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/design_element.dart';
import '../models/design_project.dart';
import '../utils/file_picker_helper.dart';
import 'editor_controller.dart';
import 'geometry.dart';
import 'panels.dart';
import 'stage.dart' show kAccent;

Future<void> showExportDialog(BuildContext context, EditorController c) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext ctx) => _ExportDialog(controller: c),
  );
}

class _Resolution {
  const _Resolution(this.label, this.ratio);
  final String label;
  final double ratio;

  int get width => (kPrintW * ratio).round();
  int get height => (kPrintH * ratio).round();
  int get dpi => (kPrintW * ratio / kPrintInchesW).round();
}

const List<_Resolution> _resolutions = <_Resolution>[
  _Resolution('Standard', 4),
  _Resolution('High', 8),
  _Resolution('Print', 14),
];

String _safeName(String name) {
  final String s = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
  return s.isEmpty ? 'design' : s;
}

/// Plain-text specification for a printer or a teammate. Sizes are approximate.
String buildTechSpec(EditorController c) {
  const double unitsPerInch = kPrintW / kPrintInchesW;
  String inch(double units) => (units / unitsPerInch).toStringAsFixed(2);
  final StringBuffer b = StringBuffer();
  b.writeln('LA FABRICA - TECH SPEC');
  b.writeln('Design: ${c.project.name}');
  b.writeln('Garment: ${c.apparelType.label}');
  final GarmentColorway? cw = c.activeColorway;
  if (cw != null) b.writeln('Colourway: ${cw.name} (${hexOf(cw.color)})');
  b.writeln('Print area: about ${kPrintInchesW.round()} x ${kPrintInchesH.round()} in (sizes below are approximate)');
  b.writeln('Colour: sRGB. Your printer converts to CMYK.');
  b.writeln('');
  int i = 0;
  for (final DesignElement e in c.elements) {
    if (e.hidden) continue;
    i++;
    final Rect r = c.frameOf(e).bounds();
    final String where =
        'centre ${inch(r.center.dx)} in from left, ${inch(r.center.dy)} in from top; '
        'size ${inch(r.width)} x ${inch(r.height)} in; rotation ${e.rotation.round()} deg';
    switch (e.type) {
      case ElementType.text:
        final double pt = e.fontSize * e.scale / unitsPerInch * 72.0;
        b.writeln('$i. TEXT "${e.content.replaceAll('\n', ' / ')}" - about ${pt.round()} pt, '
            'weight ${e.fontWeight.value}, colour ${hexOf(e.color)}; $where');
      case ElementType.shape:
        b.writeln('$i. SHAPE ${e.shapeType.name} - colour ${hexOf(e.color)}; $where');
      case ElementType.image:
        b.writeln('$i. IMAGE${e.altText.isEmpty ? '' : ' "${e.altText}"'}; $where');
    }
  }
  if (i == 0) b.writeln('No artwork yet.');
  return b.toString();
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.controller});

  final EditorController controller;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  _Resolution _res = _resolutions[1];
  bool _busy = false;
  String? _status;
  String? _error;

  EditorController get c => widget.controller;

  Future<void> _download(ExportMode mode, double ratio, String suffix, String what) async {
    setState(() {
      _busy = true;
      _status = null;
      _error = null;
    });
    try {
      final Uint8List? bytes = await c.capture(mode, pixelRatio: ratio);
      if (bytes == null) throw Exception('No image data');
      FilePickerHelper.downloadPngWeb(bytes, '${_safeName(c.project.name)}_$suffix.png');
      if (mounted) setState(() => _status = '$what downloaded.');
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not create the file. Try a lower resolution or close other tabs.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool canDownload = kIsWeb && !_busy;
    return AlertDialog(
      backgroundColor: kPanelRaised,
      title: const Text('Export', style: TextStyle(color: kText)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (!kIsWeb)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Downloading files is available in the web app. You can still copy the tech spec.',
                    style: TextStyle(color: Color(0xffffd166)),
                  ),
                ),
              if (c.hasArtworkOutsidePrintArea)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Part of your artwork is outside the print area. It will be cut off in the print file.',
                    style: TextStyle(color: Color(0xffffd166)),
                  ),
                ),
              const Text('Print file', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              const Text(
                'Transparent PNG with only your artwork, cropped to the print area.',
                style: TextStyle(color: kMuted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final _Resolution r in _resolutions)
                    ChoiceChip(
                      label: Text('${r.label}: ${r.width} x ${r.height} px (about ${r.dpi} dpi)'),
                      selected: _res == r,
                      selectedColor: kAccent,
                      backgroundColor: kPanelBg,
                      side: const BorderSide(color: kPanelBorder),
                      labelStyle: TextStyle(color: _res == r ? Colors.black : kText, fontSize: 13),
                      onSelected: (_) => setState(() => _res = r),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'dpi assumes a 12 x 14 in print. Uploaded images are limited to 400 px, so a photo larger than about 1.3 in will look soft however you export.',
                style: TextStyle(color: kMuted, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: canDownload
                    ? () => _download(ExportMode.print, _res.ratio, 'print_${_res.width}x${_res.height}', 'Print file')
                    : null,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download print file'),
                style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
              ),
              const Divider(height: 28, color: kPanelBorder),
              const Text('Mock-up image', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              const Text(
                'PNG of the garment with your artwork. An illustration for sharing; real colour, fit and print size may differ.',
                style: TextStyle(color: kMuted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: canDownload ? () => _download(ExportMode.mockup, 3, 'mockup', 'Mock-up') : null,
                icon: const Icon(Icons.image_outlined, size: 18),
                label: const Text('Download mock-up (1440 x 1620 px)'),
                style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
              ),
              const Divider(height: 28, color: kPanelBorder),
              const Text('Tech spec', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              const Text(
                'Text summary of the garment, colours, sizes and positions to send to your printer.',
                style: TextStyle(color: kMuted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: buildTechSpec(c)));
                  if (mounted) setState(() => _status = 'Tech spec copied.');
                },
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: const Text('Copy tech spec'),
                style: OutlinedButton.styleFrom(foregroundColor: kText, side: const BorderSide(color: kPanelBorder)),
              ),
              const SizedBox(height: 12),
              if (_busy) const LinearProgressIndicator(color: kAccent),
              if (_status != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_status!, style: const TextStyle(color: Color(0xff9be564))),
                ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: const TextStyle(color: Color(0xffff8a80))),
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}
