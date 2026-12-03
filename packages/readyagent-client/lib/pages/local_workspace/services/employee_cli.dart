import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:readyagent_ui/widgets/ui_select.dart';

import '../../../config/client_assets.dart';

abstract final class EmployeeCli {
  static List<UiSelectOption<String>> get options => [
        UiSelectOption(
          value: 'codex',
          label: 'Codex',
          leading: Image.asset(
            ClientAssets.path('assets/icons/providers/codex-app-transparent.png'),
            width: 20,
            height: 20,
            excludeFromSemantics: true,
          ),
        ),
        UiSelectOption(
          value: 'claude',
          label: 'Claude Code',
          leading: SvgPicture.asset(
            ClientAssets.path('assets/icons/providers/claude-code.svg'),
            width: 20,
            height: 20,
            excludeFromSemantics: true,
          ),
        ),
      ];

  /// Older local employees without an explicit Claude selection use Codex.
  static String from(Object? value) => value == 'claude' ? 'claude' : 'codex';
}
