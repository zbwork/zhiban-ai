import '../../chat/widgets/prompt_input/rich_prompt_controller.dart';
import 'package:flutter/material.dart';

/// Templates edit text only; uploaded files and their order remain intact.
void applyLocalSkillExample(
  RichPromptController composer,
  String example, {
  required bool replace,
}) {
  if (!replace) {
    final hasText = composer.textWithoutAttachmentTokens.trim().isNotEmpty;
    composer.activateTrailingTextBlock();
    final next = '${composer.text}${hasText ? '\n\n' : ''}$example';
    composer.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    return;
  }
  final draft = composer.snapshotDraft();
  final first = draft.blocks.indexWhere((block) => block.isText);
  final blocks = [
    for (var i = 0; i < draft.blocks.length; i++)
      draft.blocks[i].isText
          ? draft.blocks[i].copyWith(text: i == first ? example : '')
          : draft.blocks[i],
  ];
  composer.restoreDraft(
    RichComposerDraftPayload(
      blocks: blocks,
      attachments: draft.attachments,
      activeTextBlockIndex: first,
      selectionBase: example.length,
      selectionExtent: example.length,
    ),
  );
}
