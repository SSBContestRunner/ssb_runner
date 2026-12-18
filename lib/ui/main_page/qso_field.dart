import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// One cell of the QSO console: call, RST, sent or received exchange.
class QsoField extends StatelessWidget {
  const new({
    super.key,
    required this.style,
    required this.content,
    required this.editing,
  });

  /// Box of one console field: size, hatch and fill.
  final ({
    double height,
    bool striped,
    Color? fillColor,
    double horizontalPadding,
  })
  style;

  /// Static content of one console field.
  final ({Key? fieldKey, String label, String? suffix, Widget? suffixIcon})
  content;

  /// Everything that makes the field editable.
  final ({
    TextEditingController controller,
    FocusNode? focusNode,
    bool readOnly,
    bool locked,
    bool focusable,
    TextCapitalization textCapitalization,
    List<TextInputFormatter>? inputFormatters,
    ValueChanged<String>? onChanged,
  })
  editing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = style.fillColor ?? scheme.surfaceContainerLowest;
    // The prototype gives fixed cells a stronger outline than editable ones.
    final borderColor = style.striped
        ? scheme.outline.withValues(alpha: 0.42)
        : scheme.outlineVariant;

    final field = SizedBox(
      height: style.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (style.striped)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: CustomPaint(
                painter: _DiagonalHatchPainter(
                  background: fill,
                  hatch: scheme.onSurface.withValues(
                    alpha: scheme.brightness == Brightness.dark ? 0.05 : 0.034,
                  ),
                ),
              ),
            ),
          _buildTextField(context, fill: fill, borderColor: borderColor),
        ],
      ),
    );

    return ExcludeFocus(excluding: !editing.focusable, child: field);
  }

  Widget _buildTextField(
    BuildContext context, {
    required Color fill,
    required Color borderColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      key: content.fieldKey,
      textInputAction: TextInputAction.none,
      autocorrect: false,
      enableSuggestions: false,
      // Desktop/web single-line fields otherwise select everything on refocus,
      // so the next Space replaces the whole draft before formatters run.
      selectAllOnFocus: false,
      controller: editing.controller,
      focusNode: editing.focusNode,
      readOnly: editing.readOnly || editing.locked,
      canRequestFocus: editing.focusable,
      textCapitalization: editing.textCapitalization,
      inputFormatters: editing.inputFormatters,
      onChanged: editing.onChanged,
      style: AppDataText.style(
        context,
        fontSize: style.height <= 58 ? 20 : 22,
        color: editing.readOnly ? scheme.onSurfaceVariant : scheme.onSurface,
        metrics: const AppDataTextMetrics(letterSpacing: 1.2),
      ),
      textAlignVertical: TextAlignVertical.center,
      decoration: _decoration(context, fill: fill, borderColor: borderColor),
    );
  }

  InputDecoration _decoration(
    BuildContext context, {
    required Color fill,
    required Color borderColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return InputDecoration(
      labelText: content.label,
      suffixText: content.suffix,
      suffixIcon: content.suffixIcon,
      suffixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
      suffixStyle: Theme.of(context).textTheme.bodySmall,
      // The striped cell paints its own background so the hatch shows
      // through; the plain cells keep the decorated fill.
      filled: !style.striped,
      fillColor: style.striped ? null : fill,
      isDense: true,
      contentPadding: EdgeInsets.fromLTRB(
        style.horizontalPadding,
        20,
        style.horizontalPadding,
        8,
      ),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      labelStyle: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.4),
      floatingLabelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: editing.readOnly ? scheme.onSurfaceVariant : scheme.primary,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        backgroundColor: fill,
      ),
    );
  }
}

/// Faint 45° stripes behind fixed-value cells, matching the prototype's
/// `repeating-linear-gradient(45deg, … 6px, hatch 6px 7px)`.
class _DiagonalHatchPainter extends CustomPainter {
  const new({required this.background, required this.hatch});

  final Color background;
  final Color hatch;

  /// 7px spacing measured perpendicular to the stripes = 7·√2 along x.
  static const _step = 9.9;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);

    final paint = Paint()
      ..color = hatch
      ..strokeWidth = 1;
    for (var offset = -size.height; offset < size.width; offset += _step) {
      canvas.drawLine(
        Offset(offset, 0),
        Offset(offset + size.height, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DiagonalHatchPainter oldDelegate) =>
      oldDelegate.background != background || oldDelegate.hatch != hatch;
}
