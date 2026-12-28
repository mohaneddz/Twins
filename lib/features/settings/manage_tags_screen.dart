import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '../../data/models/tag.dart';
import '../../state/auth_providers.dart';
import '../../state/data_providers.dart';
import '../../state/repository_provider.dart';
import '../../theme/palette.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/toast.dart';
import '../../widgets/twins_input.dart';

/// The space's tag catalog: the list ¡Twins! auto-tags from. Renaming or
/// deleting a tag here applies to every saved item that carries it.
class ManageTagsScreen extends ConsumerStatefulWidget {
  const ManageTagsScreen({super.key});

  @override
  ConsumerState<ManageTagsScreen> createState() => _ManageTagsScreenState();
}

class _ManageTagsScreenState extends ConsumerState<ManageTagsScreen> {
  final _controller = TextEditingController();
  bool _adding = false;

  static const _palette = [
    0xFF7EE7E1, 0xFFF6A5C0, 0xFFFFCC80, 0xFF90CAF9, 0xFFB39DDB, 0xFF80CBC4,
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add(String spaceId, int existingCount) async {
    final name = _clean(_controller.text);
    if (name.isEmpty) return;
    setState(() => _adding = true);
    await ref.read(repositoryProvider).createTag(spaceId, name, _palette[existingCount % _palette.length]);
    _controller.clear();
    if (mounted) setState(() => _adding = false);
  }

  Future<void> _rename(TwinsTag tag, List<TwinsTag> tags) async {
    final controller = TextEditingController(text: tag.name);
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename tag'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(prefixText: '#'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(controller.text), child: const Text('Save')),
        ],
      ),
    );
    final name = _clean(entered ?? '');
    if (!mounted || name.isEmpty || name == tag.name) return;
    if (tags.any((t) => t.name == name)) {
      showTwinsToast(context, '#$name already exists');
      return;
    }
    await ref.read(repositoryProvider).renameTag(tag.id, name);
    _refresh(tag.spaceId);
  }

  Future<void> _delete(TwinsTag tag) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete #${tag.name}?',
      message: 'It is removed from every saved item. The items themselves stay.',
    );
    if (!confirmed || !mounted) return;
    await ref.read(repositoryProvider).deleteTag(tag.id);
    _refresh(tag.spaceId);
  }

  void _refresh(String spaceId) {
    if (!mounted) return;
    ref.invalidate(tagsProvider(spaceId));
    ref.invalidate(itemTagsProvider);
    ref.invalidate(searchResultsProvider);
  }

  static String _clean(String raw) => raw.trim().toLowerCase().replaceFirst(RegExp(r'^#+'), '').trim();

  @override
  Widget build(BuildContext context) {
    final palette = context.twins;
    final spaceAsync = ref.watch(currentSpaceProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      body: spaceAsync.when(
        data: (space) {
          if (space == null) return const SizedBox.shrink();
          final tags = ref.watch(tagsProvider(space.id)).valueOrNull ?? const [];
          return ListView(
            padding: const EdgeInsets.all(TwinsSpacing.lg),
            children: [
              Text(
                'These are the tags ¡Twins! picks from automatically when you save '
                'something. Tap one to rename it; renaming or deleting applies to every saved item.',
                style: TwinsTypography.body(palette.textSecondary, size: 13),
              ),
              const SizedBox(height: TwinsSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: TwinsInput(
                      hint: 'Add a tag (e.g. recipes)',
                      controller: _controller,
                    ),
                  ),
                  const SizedBox(width: TwinsSpacing.sm),
                  IconButton.filled(
                    onPressed: _adding ? null : () => _add(space.id, tags.length),
                    icon: const Icon(PhosphorIconsBold.plus),
                  ),
                ],
              ),
              const SizedBox(height: TwinsSpacing.lg),
              if (tags.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: TwinsSpacing.xl),
                  child: Text('No tags yet.', style: TwinsTypography.body(palette.textSecondary)),
                )
              else
                for (final t in tags)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(backgroundColor: t.color, radius: 7),
                    title: Text('#${t.name}'),
                    onTap: () => _rename(t, tags),
                    trailing: IconButton(
                      tooltip: 'Delete tag',
                      icon: const Icon(PhosphorIconsRegular.trash, size: 20),
                      onPressed: () => _delete(t),
                    ),
                  ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const SizedBox.shrink(),
      ),
    );
  }
}
