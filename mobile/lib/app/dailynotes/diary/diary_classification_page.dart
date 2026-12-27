import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_editor/moodiary_editor.dart' show CategoryPickerSheet;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import 'diary_peers_page.dart';

/// Edits a local copy until the user explicitly saves the classification.
class DiaryClassificationPage extends ConsumerStatefulWidget {
  const DiaryClassificationPage({
    super.key,
    required this.diary,
    required this.repository,
    required this.editable,
    this.browse = false,
  });

  final Diary diary;
  final DiaryRepository repository;
  final bool editable;
  final bool browse;

  @override
  ConsumerState<DiaryClassificationPage> createState() =>
      _DiaryClassificationPageState();
}

class _DiaryClassificationPageState
    extends ConsumerState<DiaryClassificationPage> {
  final _input = TextEditingController();
  late String? _categoryId = widget.diary.categoryId;
  late final _tags = [...widget.diary.tags];
  bool _saving = false;
  String? _tagError;
  String? _error;

  bool get _changed =>
      _categoryId != widget.diary.categoryId ||
      !listEquals(_tags, widget.diary.tags) ||
      _input.text.trim().isNotEmpty;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _browse({String? tag}) {
    if (widget.editable || !widget.browse) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DiaryPeersPage(
          repository: widget.repository,
          sourceId: widget.diary.id,
          categoryId: _categoryId,
          tag: tag,
        ),
      ),
    );
  }

  Future<void> _pickCategory() async {
    FocusScope.of(context).unfocus();
    final (picked, category) = await CategoryPickerSheet.show(
      context: context,
      currentCategoryId: _categoryId,
    );
    if (!mounted || !picked) return;
    setState(() {
      _categoryId = category?.id;
      _error = null;
    });
  }

  bool _addTag() {
    final value = _input.text.trim();
    if (value.isEmpty) return true;
    final t = context.l10n.dailynotes;
    setState(() {
      _tagError = DiaryRepository.isInternalTag(value)
          ? t.diaryClassificationReserved
          : _tags.contains(value)
          ? t.diaryClassificationDuplicate
          : null;
      if (_tagError == null) {
        _tags.add(value);
        _input.clear();
      }
    });
    return _tagError == null;
  }

  Future<void> _confirmDiscard() async {
    final t = context.l10n.dailynotes;
    final discard = await MAlert.confirm(
      context,
      title: t.discardUnsavedTitle,
      confirmLabel: t.discardChanges,
      cancelLabel: t.keepEditing,
      isDestructive: true,
    );
    if (discard && mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (!widget.editable || _saving || !_changed || !_addTag()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final t = context.l10n.dailynotes;
    try {
      final saved = await widget.repository.classifyOrdinaryDiary(
        expected: widget.diary,
        categoryId: _categoryId,
        tags: _tags,
      );
      if (!mounted) return;
      if (saved != null) {
        Navigator.pop(context, saved);
        return;
      }
      _error = t.diaryClassificationStale;
    } catch (_) {
      _error = t.saveFailed;
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final t = labels.dailynotes;
    final category = ref.watch(categoryByIdProvider(_categoryId));
    final canEdit = widget.editable && !_saving;
    final browse = !widget.editable && widget.browse;
    final browseCategory = browse && (_categoryId == null || category != null);
    final visible = _tags.indexed.where(
      (entry) => !DiaryRepository.isInternalTag(entry.$2),
    );
    return PopScope<Diary>(
      canPop: !_saving && !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving && _changed) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(t.diaryClassification),
          actions: [
            if (widget.editable)
              TextButton(
                key: const ValueKey('diary-classification-save'),
                onPressed: canEdit && _changed ? _save : null,
                child: Text(_saving ? t.saving : t.save),
              ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!widget.editable) Text(t.diaryClassificationLocked),
              ListTile(
                key: const ValueKey('diary-classification-category'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(LucideIcons.folder),
                title: Text(t.diaryPrimaryCategory),
                subtitle: Text(
                  _categoryId == null
                      ? t.uncategorized
                      : category?.categoryName ?? labels.diary.unknownCategory,
                ),
                trailing: widget.editable || browseCategory
                    ? const Icon(LucideIcons.chevronRight)
                    : null,
                onTap: canEdit
                    ? _pickCategory
                    : browseCategory
                    ? _browse
                    : null,
              ),
              const Divider(),
              const SizedBox(height: 12),
              Text(
                t.noteTags,
                style: context.theme.typography.titleMedium.onSurface,
              ),
              const SizedBox(height: 12),
              if (visible.isEmpty && !widget.editable)
                Text(t.diaryClassificationNoTags),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (index, tag) in visible)
                    InputChip(
                      onPressed: browse && tag.trim().isNotEmpty
                          ? () => _browse(tag: tag)
                          : null,
                      // Keep the chip's resolved style without its single-line cap.
                      label: Builder(
                        builder: (context) => DefaultTextStyle(
                          style: DefaultTextStyle.of(context).style,
                          child: Text(tag),
                        ),
                      ),
                      deleteIcon: Icon(
                        LucideIcons.x,
                        key: ValueKey('diary-classification-remove-$index'),
                        size: 18,
                      ),
                      deleteButtonTooltipMessage: t
                          .diaryClassificationRemoveTag(tag: tag),
                      onDeleted: canEdit
                          ? () => setState(() => _tags.removeAt(index))
                          : null,
                    ),
                ],
              ),
              if (widget.editable) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('diary-classification-tag'),
                  controller: _input,
                  enabled: canEdit,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addTag(),
                  onChanged: (_) => setState(() => _tagError = null),
                  decoration: InputDecoration(
                    labelText: labels.diary.tagNameHint,
                    errorText: _tagError,
                    suffixIcon: IconButton(
                      tooltip: labels.diary.addTag,
                      icon: const Icon(LucideIcons.plus),
                      onPressed: canEdit && _input.text.trim().isNotEmpty
                          ? _addTag
                          : null,
                    ),
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      key: const ValueKey('diary-classification-error'),
                      style: TextStyle(color: context.theme.colors.error),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
