import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../compact_capability_icon.dart';

/// Shared selected-skill badge for chat composers.
class SelectedSkillTag extends StatelessWidget {
  const SelectedSkillTag({
    required this.label,
    required this.iconUrl,
    required this.onRemove,
    super.key,
  });

  final String label;
  final String iconUrl;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.primary.withValues(alpha: .18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(width: 8),
          CompactCapabilityIcon(
            iconUrl: iconUrl,
            size: 16,
            borderRadius: 4,
            fallback: Icon(
              CupertinoIcons.sparkles,
              size: 13,
              color: scheme.primary,
            ),
          ),
          const SizedBox(width: 5),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: scheme.primary,
              ),
            ),
          ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
                child: Icon(
                  CupertinoIcons.xmark,
                  size: 12,
                  color: scheme.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
