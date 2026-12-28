import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/folder.dart';
import '../../data/models/item.dart';
import '../../state/data_providers.dart';
import '../../state/repository_provider.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../widgets/buttons.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/toast.dart';
import '../../widgets/twins_bottom_sheet.dart';
import '../../widgets/twins_input.dart';
import '../../theme/palette.dart';

const _folderEmojis = [
  '📁', '😂', '✨', '🌍', '📦', '📚', '💚', '🎬', '🍔', '🏡',
  '🎵', '🎮', '✈️', '🛍️', '👗', '💄', '🐱', '🌸', '☕', '🍰',
  '🏋️', '🎨', '💡', '📝', '💌', '🎁', '⭐', '🔥', '🌙', '💻',
];

Future<void> showCreateFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String spaceId,
  required String? parentId,
}) async {
  final nameController = TextEditingController();
  var selectedColor = TwinsColors.folderPalette.first;
  var selectedIcon = _folderEmojis.first;

  await showTwinsBottomSheet(
    context: context,
    title: parentId == null ? 'New folder' : 'New subfolder',
    child: StatefulBuilder(
      builder: (context, setState) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TwinsInput(hint: 'Folder name', controller: nameController),
          const SizedBox(height: TwinsSpacing.md),
          _FolderLookPicker(
            icon: selectedIcon,
            color: selectedColor,
            onIcon: (e) => setState(() => selectedIcon = e),
            onColor: (c) => setState(() => selectedColor = c),
          ),
          const SizedBox(height: TwinsSpacing.lg),
          PrimaryButton(
            label: 'Create folder',
            onPressed: () async {
              if (nameController.text.trim().isEmpty) return;
              await ref.read(repositoryProvider).createFolder(
                    spaceId: spaceId,
                    parentId: parentId,
                    name: nameController.text.trim(),
                    colorValue: selectedColor.toARGB32(),
                    icon: selectedIcon,
                  );
              if (context.mounted) {
                Navigator.of(context).pop();
                showTwinsToast(context, 'Folder created ✨');
              }
            },
          ),
        ],
      ),
    ),
  );
}

Future<void> showEditFolderSheet(BuildContext context, WidgetRef ref, TwinsFolder folder) async {
  final controller = TextEditingController(text: folder.name);
  var selectedColor = folder.color;
  var selectedIcon = folder.icon;

  await showTwinsBottomSheet(
    context: context,
    title: 'Edit folder',
    child: StatefulBuilder(
      builder: (sheetContext, setState) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TwinsInput(hint: 'Folder name', controller: controller),
          const SizedBox(height: TwinsSpacing.md),
          _FolderLookPicker(
            icon: selectedIcon,
            color: selectedColor,
            onIcon: (e) => setState(() => selectedIcon = e),
            onColor: (c) => setState(() => selectedColor = c),
          ),
          const SizedBox(height: TwinsSpacing.lg),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              String? failure;
              try {
                // Only what changed here goes on top of the folder as it is
                // now, so the other twin's edits made meanwhile survive.
                final repo = ref.read(repositoryProvider);
                final latest = await repo.getFolder(folder.id);
                if (latest == null) {
                  failure = 'That folder was deleted.';
                } else {
                  await repo.updateFolder(latest.copyWith(
                    name: name == folder.name ? null : name,
                    color: selectedColor == folder.color ? null : selectedColor,
                    icon: selectedIcon == folder.icon ? null : selectedIcon,
                  ));
                  ref.invalidate(folderByIdProvider(folder.id));
                }
              } catch (_) {
                failure = "Couldn't save the folder. Try again.";
              }
              if (!sheetContext.mounted) return;
              Navigator.of(sheetContext).pop();
              if (failure != null && context.mounted) showTwinsToast(context, failure, isError: true);
            },
          ),
        ],
      ),
    ),
  );
}

class _FolderLookPicker extends StatelessWidget {
  final String icon;
  final Color color;
  final ValueChanged<String> onIcon;
  final ValueChanged<Color> onColor;

  const _FolderLookPicker({required this.icon, required this.color, required this.onIcon, required this.onColor});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in {..._folderEmojis, icon})
              GestureDetector(
                onTap: () => onIcon(e),
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: icon == e ? context.twins.accent.withValues(alpha: 0.25) : Colors.transparent,
                  child: Text(e, style: const TextStyle(fontSize: 18)),
                ),
              ),
          ],
        ),
        const SizedBox(height: TwinsSpacing.md),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final c in {...TwinsColors.folderPalette, color})
              GestureDetector(
                onTap: () => onColor(c),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: color == c ? Border.all(color: context.twins.textPrimary, width: 2) : null,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Files [items] into any number of folders. A row is ticked when every item
/// is in that folder (a dash when only some are); tapping applies right away,
/// adding to all of them, or removing from all of them when it was ticked.
Future<void> showAddToFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String spaceId,
  required List<TwinsItem> items,
}) async {
  final membership = {for (final item in items) item.id: item.folderIds.toSet()};
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetContext).size.height * 0.7),
        child: Consumer(
          builder: (context, ref, _) => StatefulBuilder(
            builder: (context, setState) {
              final folders = ref.watch(allFoldersProvider(spaceId)).valueOrNull;
              Future<void> toggle(TwinsFolder folder) async {
                final inAll = membership.values.every((ids) => ids.contains(folder.id));
                setState(() {
                  for (final ids in membership.values) {
                    inAll ? ids.remove(folder.id) : ids.add(folder.id);
                  }
                });
                final repo = ref.read(repositoryProvider);
                for (final entry in membership.entries) {
                  await repo.setItemFolders(entry.key, entry.value.toList());
                  ref.invalidate(itemByIdProvider(entry.key));
                }
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(TwinsSpacing.md),
                    child: Text(
                      items.length == 1 ? 'Add to folder' : 'Add ${items.length} items to folder',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: Theme.of(context).colorScheme.onSurface),
                    ),
                  ),
                  if (folders == null)
                    Padding(
                      padding: EdgeInsets.all(TwinsSpacing.xl),
                      child: CircularProgressIndicator(color: context.twins.accent),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final (folder, depth) in folderTree(folders))
                            CheckboxListTile(
                              tristate: true,
                              value: switch (membership.values.where((ids) => ids.contains(folder.id)).length) {
                                0 => false,
                                final n when n == membership.length => true,
                                _ => null,
                              },
                              onChanged: (_) => toggle(folder),
                              activeColor: context.twins.accent,
                              controlAffinity: ListTileControlAffinity.trailing,
                              contentPadding: EdgeInsets.only(left: TwinsSpacing.md + depth * 20.0, right: TwinsSpacing.sm),
                              secondary: Text(folder.icon, style: const TextStyle(fontSize: 22)),
                              title: Text(folder.name),
                            ),
                          ListTile(
                            leading: Icon(Icons.add, color: context.twins.accent),
                            title: const Text('New folder'),
                            onTap: () => showCreateFolderSheet(context, ref, spaceId: spaceId, parentId: null),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: TwinsSpacing.sm),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

/// Folders in display order, each child right under its parent, with its depth.
List<(TwinsFolder, int)> folderTree(List<TwinsFolder> folders) {
  final result = <(TwinsFolder, int)>[];
  void visit(String? parentId, int depth) {
    for (final folder in folders.where((f) => f.parentId == parentId)) {
      result.add((folder, depth));
      visit(folder.id, depth + 1);
    }
  }

  visit(null, 0);
  return result;
}

Future<void> showFolderOptionsSheet(BuildContext context, WidgetRef ref, TwinsFolder folder) async {
  await showTwinsBottomSheet(
    context: context,
    title: folder.name,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: Icon(folder.isPinned ? Icons.push_pin : Icons.push_pin_outlined),
          title: Text(folder.isPinned ? 'Unpin folder' : 'Pin folder'),
          onTap: () async {
            await ref.read(repositoryProvider).updateFolder(folder.copyWith(isPinned: !folder.isPinned));
            ref.invalidate(folderByIdProvider(folder.id));
            if (context.mounted) Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.edit_outlined),
          title: const Text('Edit name, icon and colour'),
          onTap: () {
            Navigator.of(context).pop();
            showEditFolderSheet(context, ref, folder);
          },
        ),
        ListTile(
          leading: const Icon(Icons.create_new_folder_outlined),
          title: const Text('New subfolder'),
          onTap: () {
            Navigator.of(context).pop();
            showCreateFolderSheet(context, ref, spaceId: folder.spaceId, parentId: folder.id);
          },
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline, color: TwinsColors.danger),
          title: const Text('Delete folder', style: TextStyle(color: TwinsColors.danger)),
          onTap: () async {
            Navigator.of(context).pop();
            final confirmed = await showConfirmDialog(
              context,
              title: 'Delete "${folder.name}"?',
              message: 'This deletes the folder and everything inside it. This cannot be undone.',
            );
            if (confirmed) {
              await ref.read(repositoryProvider).deleteFolder(folder.id);
              if (context.mounted) {
                showTwinsToast(context, 'Folder deleted');
              }
            }
          },
        ),
      ],
    ),
  );
}
