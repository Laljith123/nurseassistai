import 'package:flutter/material.dart';

/// A small, colour-stable tag pill. The same tag always gets the same colour
/// everywhere (chat, notes, graph), so nurses learn to spot them.
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.tag,
    this.onTap,
    this.onDeleted,
    this.selected = false,
    this.dense = false,
    this.count,
  });

  final String tag;
  final VoidCallback? onTap;
  final VoidCallback? onDeleted;
  final bool selected;
  final bool dense;
  final int? count;

  static Color colorFor(String tag, Brightness brightness) {
    const palette = [
      Color(0xFF00796B),
      Color(0xFF1565C0),
      Color(0xFF6A1B9A),
      Color(0xFFAD5A00),
      Color(0xFFC2185B),
      Color(0xFF2E7D32),
      Color(0xFF4527A0),
      Color(0xFF00838F),
    ];
    final hash = tag.codeUnits.fold<int>(
      7,
      (h, c) => (h * 31 + c) & 0x7fffffff,
    );
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final color = colorFor(tag, brightness);
    final bg = selected
        ? color
        : color.withValues(alpha: brightness == Brightness.dark ? 0.22 : 0.1);
    final fg = selected ? Colors.white : color;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 8 : 10,
            vertical: dense ? 2 : 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '#$tag${count != null ? '  $count' : ''}',
                style: TextStyle(
                  color: brightness == Brightness.dark && !selected
                      ? Color.lerp(fg, Colors.white, 0.45)
                      : fg,
                  fontSize: dense ? 11.5 : 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (onDeleted != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  onTap: onDeleted,
                  child: Icon(
                    Icons.close_rounded,
                    size: dense ? 12 : 14,
                    color: fg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
