import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../state/auth_providers.dart';
import '../../state/data_providers.dart';
import '../../theme/spacing.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/folder_glyph.dart';
import '../folders/folder_dialogs.dart';

class ManageFoldersScreen extends ConsumerWidget {
  const ManageFoldersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spaceAsync = ref.watch(currentSpaceProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Manage folders')),
      body: spaceAsync.when(
        data: (space) {
          if (space == null) return const SizedBox.shrink();
          final foldersAsync = ref.watch(allFoldersProvider(space.id));
          return foldersAsync.when(
            data: (folders) {
              if (folders.isEmpty) {
                return const EmptyState(emoji: '📁', title: 'No folders yet');
              }
              final tree = folderTree(folders);
              return ListView.separated(
                padding: const EdgeInsets.all(TwinsSpacing.lg),
                itemCount: tree.length,
                separatorBuilder: (_, __) => const SizedBox(height: TwinsSpacing.xs),
                itemBuilder: (context, index) {
                  final (folder, depth) = tree[index];
                  return ListTile(
                    contentPadding: EdgeInsets.only(left: depth * 20.0),
                    leading: SizedBox(
                      width: 46,
                      height: 38,
                      child: FolderGlyph(
                        color: folder.color,
                        bodyPadding: EdgeInsets.zero,
                        child: Center(child: Text(folder.icon, style: const TextStyle(fontSize: 16))),
                      ),
                    ),
                    title: Text(folder.name),
                    subtitle: Text('${folder.itemCount} items'),
                    trailing: IconButton(
                      icon: const Icon(Icons.more_horiz),
                      onPressed: () => showFolderOptionsSheet(context, ref, folder),
                    ),
                    onTap: () => showFolderOptionsSheet(context, ref, folder),
                  );
                },
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => const SizedBox.shrink(),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const SizedBox.shrink(),
      ),
      floatingActionButton: spaceAsync.maybeWhen(
        data: (space) => space == null
            ? null
            : FloatingActionButton(
                onPressed: () => showCreateFolderSheet(context, ref, spaceId: space.id, parentId: null),
                child: const Icon(Icons.add),
              ),
        orElse: () => null,
      ),
    );
  }
}
