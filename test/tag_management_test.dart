import 'package:flutter_test/flutter_test.dart';
import 'package:twins/data/mock/mock_repository.dart';
import 'package:twins/data/mock/mock_seed.dart';

void main() {
  late MockTwinsRepository repo;

  setUp(() => repo = MockTwinsRepository());

  Future<String> taggedItem() async {
    final item = (await repo.watchAllItems(MockSeed.spaceId).first).first;
    await repo.setItemTags(spaceId: MockSeed.spaceId, itemId: item.id, tagNames: ['roadtrip']);
    return item.id;
  }

  test('renaming a tag renames it on the items that carry it', () async {
    final itemId = await taggedItem();
    final tag = (await repo.watchItemTags(itemId).first).single;

    await repo.renameTag(tag.id, 'journeys');

    expect((await repo.watchItemTags(itemId).first).single.name, 'journeys');
  });

  test('deleting a tag takes it off items and leaves the items', () async {
    final itemId = await taggedItem();
    final tag = (await repo.watchItemTags(itemId).first).single;

    await repo.deleteTag(tag.id);

    expect(await repo.watchItemTags(itemId).first, isEmpty);
    expect(await repo.getItem(itemId), isNotNull);
  });
}
