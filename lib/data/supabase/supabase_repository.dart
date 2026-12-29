import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/chat.dart';
import '../models/comment.dart';
import '../models/event.dart';
import '../models/folder.dart';
import '../models/item.dart';
import '../models/item_type.dart';
import '../models/message.dart';
import '../models/profile.dart';
import '../models/reaction.dart';
import '../models/space.dart';
import '../models/tag.dart';
import '../models/twin_slot.dart';
import '../models/upload_result.dart';
import '../models/user_settings.dart';
import '../repositories/twins_repository.dart';
import 'supabase_client_provider.dart';

/// Real backend implementation. Every method maps 1:1 onto the schema in
/// supabase/migrations. RLS on the server is the actual security boundary -
/// this class does not attempt to re-implement authorization client-side.
class SupabaseTwinsRepository implements TwinsRepository {
  final _authController = StreamController<Profile?>.broadcast();
  Profile? _cachedProfile;

  SupabaseTwinsRepository() {
    supa.auth.onAuthStateChange.listen((event) async {
      final user = event.session?.user;
      if (user == null) {
        _cachedProfile = null;
        _authController.add(null);
        return;
      }
      final profile = await _fetchOrCreateProfile(user.id);
      _cachedProfile = profile;
      _authController.add(profile);
    });
  }

  Future<Profile> _fetchOrCreateProfile(String userId) async {
    final row = await supa.from('profiles').select().eq('id', userId).maybeSingle();
    if (row != null) return Profile.fromJson(row);
    final email = supa.auth.currentUser?.email ?? 'twin';
    final inserted = await supa
        .from('profiles')
        .insert({'id': userId, 'display_name': email.split('@').first, 'username': email.split('@').first})
        .select()
        .single();
    return Profile.fromJson(inserted);
  }

  @override
  Stream<Profile?> authState() async* {
    // Emit the current session state immediately so the router's redirect
    // resolves on the first frame instead of hanging on the splash: the
    // broadcast controller above only replays events that fire AFTER a
    // listener subscribes, and onAuthStateChange's initial event can be missed.
    final user = supa.auth.currentUser;
    if (user == null) {
      yield null;
    } else {
      try {
        yield _cachedProfile ??= await _fetchOrCreateProfile(user.id);
      } catch (_) {
        yield null;
      }
    }
    yield* _authController.stream;
  }

  @override
  Profile? get currentProfile => _cachedProfile;


  @override
  Future<List<TwinSlot>> twinSlots() async {
    final rows = await supa.rpc('twin_slots') as List;
    return rows.map((r) => TwinSlot.fromJson(r as Map<String, dynamic>)).toList();
  }

  @override
  Future<Profile> claimTwinSlot({required int slot, required String displayName, required String password}) async {
    final email = await supa.rpc('claim_twin_slot', params: {
      'p_slot': slot,
      'p_display_name': displayName,
      'p_password': password,
    }) as String;
    return logIn(email: email, password: password);
  }

  @override
  Future<void> resetTwinPassword({required int slot, required String password}) =>
      supa.rpc('reset_twin_password', params: {'p_slot': slot, 'p_password': password});

  @override
  Future<Profile> logIn({required String email, required String password}) async {
    final res = await supa.auth.signInWithPassword(email: email, password: password);
    final user = res.user;
    if (user == null) throw Exception('Login failed');
    final profile = await _fetchOrCreateProfile(user.id);
    _cachedProfile = profile;
    return profile;
  }

  @override
  Future<void> logOut() => supa.auth.signOut();

  @override
  Future<void> registerDeviceToken(String token) => supa.rpc('register_device_token', params: {'p_token': token});

  @override
  Future<void> unregisterDeviceToken(String token) => supa.rpc('unregister_device_token', params: {'p_token': token});

  /// Push to the other twin's phones (see the notify edge function).
  /// Best-effort and not awaited: a missing function or relay must never
  /// slow down or fail the save itself.
  void _notifyTwin(String kind, String id) {
    supa.functions.invoke('notify', body: {'kind': kind, 'id': id, 'tzOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes}).catchError((_) => FunctionResponse(status: 0));
  }


  @override
  Future<void> updatePassword(String newPassword) async {
    await supa.auth.updateUser(UserAttributes(password: newPassword));
  }

  @override
  Future<Profile> updateProfile({String? displayName, String? username, String? bio, String? avatarUrl, String? themeColor}) async {
    final userId = supa.auth.currentUser!.id;
    final payload = <String, dynamic>{
      if (displayName != null) 'display_name': displayName,
      if (username != null) 'username': username,
      if (bio != null) 'bio': bio,
      if (avatarUrl != null) 'avatar_path': avatarUrl,
      if (themeColor != null) 'theme_color': themeColor,
    };
    if (payload.isEmpty) return _cachedProfile!;
    final row = await supa.from('profiles').update(payload).eq('id', userId).select().single();
    final profile = Profile.fromJson(row);
    _cachedProfile = profile;
    // Screens reading the signed-in profile (edit profile, chat, item detail)
    // pick up the change without a restart.
    _authController.add(profile);
    return profile;
  }

  // ---- Space ----
  @override
  Future<TwinsSpace?> currentSpace() async {
    final userId = supa.auth.currentUser?.id;
    if (userId == null) return null;
    final membership = await supa.from('space_members').select('space_id').eq('user_id', userId).maybeSingle();
    if (membership == null) return null;
    final spaceId = membership['space_id'] as String;
    final row = await supa.from('spaces').select().eq('id', spaceId).single();
    return TwinsSpace.fromJson(row);
  }

  @override
  Stream<List<Profile>> watchSpaceMembers(String spaceId) async* {
    final rows = await supa.from('space_members').select('user_id').eq('space_id', spaceId) as List;
    final ids = rows.map((r) => (r as Map)['user_id'] as String).toList();
    yield* supa.from('profiles').stream(primaryKey: ['id']).inFilter('id', ids).map((rows) {
      // Twin 1 first, so avatars and lists keep a stable order.
      final sorted = [...rows]..sort((a, b) => ((a['slot'] as int?) ?? 9).compareTo((b['slot'] as int?) ?? 9));
      return sorted.map(Profile.fromJson).toList();
    });
  }

  @override
  Future<TwinsFolder?> getFolder(String folderId) async {
    final row = await supa.from('folders').select().eq('id', folderId).maybeSingle();
    return row == null ? null : TwinsFolder.fromJson(row);
  }

  @override
  Stream<List<TwinsFolder>> watchFolders(String spaceId, {String? parentId}) {
    final stream = supa.from('folders').stream(primaryKey: ['id']).eq('space_id', spaceId);
    return stream.map((rows) => rows
        .where((r) => r['parent_id'] == parentId)
        .map(TwinsFolder.fromJson)
        .toList()
      ..sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return a.position.compareTo(b.position);
      }));
  }

  @override
  Stream<List<TwinsFolder>> watchAllFolders(String spaceId) => supa
      .from('folders')
      .stream(primaryKey: ['id'])
      .eq('space_id', spaceId)
      .map((rows) => rows.map(TwinsFolder.fromJson).toList()..sort((a, b) => a.position.compareTo(b.position)));

  @override
  Future<TwinsFolder> createFolder({
    required String spaceId,
    String? parentId,
    required String name,
    required int colorValue,
    required String icon,
  }) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('create_folder', params: {
      'p_space_id': spaceId,
      'p_parent_id': parentId,
      'p_name': name,
      'p_color': '0x${colorValue.toRadixString(16).padLeft(8, '0').toUpperCase()}',
      'p_icon': icon,
    }) as Map<String, dynamic>;
    return TwinsFolder.fromJson(row);
  }

  @override
  Future<TwinsFolder> updateFolder(TwinsFolder folder) async {
    final row = await supa.from('folders').update(folder.toJson()).eq('id', folder.id).select().single();
    return TwinsFolder.fromJson(row);
  }

  @override
  Future<void> deleteFolder(String folderId) => supa.from('folders').delete().eq('id', folderId);

  // ---- Items ----
  @override
  Stream<List<TwinsItem>> watchItems(String spaceId, {String? folderId, ItemType? type}) {
    final stream = supa.from('items').stream(primaryKey: ['id']).eq('space_id', spaceId);
    return stream.map((rows) {
      // folderId null means "not filed anywhere".
      var list = rows.where((r) {
        final ids = (r['folder_ids'] as List?) ?? const [];
        return folderId == null ? ids.isEmpty : ids.contains(folderId);
      });
      if (type != null) list = list.where((r) => r['type'] == type.name);
      return list.map(TwinsItem.fromJson).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    });
  }

  @override
  Stream<List<TwinsItem>> watchAllItems(String spaceId) {
    final stream = supa.from('items').stream(primaryKey: ['id']).eq('space_id', spaceId);
    return stream.map((rows) => rows.map(TwinsItem.fromJson).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt)));
  }

  @override
  Stream<List<TwinsItem>> watchRecentItems(String spaceId, {int limit = 10}) {
    final stream = supa.from('items').stream(primaryKey: ['id']).eq('space_id', spaceId);
    return stream.map((rows) {
      final list = rows.map(TwinsItem.fromJson).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list.take(limit).toList();
    });
  }

  @override
  Future<TwinsItem?> getItem(String itemId) async {
    final row = await supa.from('items').select().eq('id', itemId).maybeSingle();
    return row == null ? null : TwinsItem.fromJson(row);
  }

  @override
  Future<TwinsItem> createItem(TwinsItem draft) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('create_item', params: {
      'p_space_id': draft.spaceId,
      'p_folder_ids': draft.folderIds,
      'p_type': draft.type.name,
      'p_platform': draft.platform.name,
      'p_source_url': draft.sourceUrl,
      'p_storage_path': draft.storagePath,
      'p_thumbnail_url': draft.thumbnailUrl,
      'p_title': draft.title,
      'p_description': draft.description,
      'p_content': draft.content,
      'p_metadata': draft.metadata,
      'p_duration_ms': draft.durationMs,
    }) as Map<String, dynamic>;
    final created = TwinsItem.fromJson(row);
    _notifyTwin('item', created.id);
    return created;
  }

  @override
  Future<TwinsItem> updateItem(TwinsItem item) async {
    final row = await supa.from('items').update(item.toJson()).eq('id', item.id).select().single();
    return TwinsItem.fromJson(row);
  }

  @override
  Future<void> setItemFolders(String itemId, List<String> folderIds) =>
      supa.from('items').update({'folder_ids': folderIds}).eq('id', itemId);

  @override
  Future<void> deleteItem(String itemId) => supa.from('items').delete().eq('id', itemId);

  @override
  Future<List<TwinsItem>> searchItems(
    String spaceId,
    String query, {
    ItemType? type,
    int limit = 60,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    // Ranked search lives in the search_items() RPC (migration 0009) so the
    // weighted tsvector and trigram indexes actually get used - the previous
    // multi-column `ilike` could not hit an index and ranked nothing.
    final rows = await supa.rpc('search_items', params: {
      'p_space_id': spaceId,
      'p_query': trimmed,
      'p_type': type?.name,
      'p_limit': limit,
    });
    return (rows as List).map((r) => TwinsItem.fromJson(r as Map<String, dynamic>)).toList();
  }

  // ---- Search history ----
  @override
  Future<List<String>> recentSearches(String spaceId, {int limit = 8}) async {
    final userId = supa.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await supa
        .from('search_history')
        .select('query')
        .eq('space_id', spaceId)
        .eq('user_id', userId)
        .order('searched_at', ascending: false)
        .limit(limit);
    return (rows as List).map((r) => (r as Map<String, dynamic>)['query'] as String).toList();
  }

  @override
  Future<void> recordSearch(String spaceId, String query) async {
    if (query.trim().isEmpty) return;
    await supa.rpc('record_search', params: {'p_space_id': spaceId, 'p_query': query.trim()});
  }

  @override
  Future<void> clearSearchHistory(String spaceId) async {
    final userId = supa.auth.currentUser?.id;
    if (userId == null) return;
    await supa.from('search_history').delete().eq('space_id', spaceId).eq('user_id', userId);
  }

  // ---- Tags ----
  @override
  Stream<List<TwinsTag>> watchTags(String spaceId) {
    return supa.from('tags').stream(primaryKey: ['id']).eq('space_id', spaceId).map(
        (rows) => rows.map(TwinsTag.fromJson).toList());
  }

  @override
  Future<TwinsTag> createTag(String spaceId, String name, int colorValue) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('create_tag', params: {
      'p_space_id': spaceId,
      'p_name': name,
      'p_color': '0x${colorValue.toRadixString(16).padLeft(8, '0').toUpperCase()}',
    }) as Map<String, dynamic>;
    return TwinsTag.fromJson(row);
  }

  @override
  Future<void> renameTag(String tagId, String name) =>
      supa.from('tags').update({'name': name}).eq('id', tagId);

  @override
  Future<void> deleteTag(String tagId) => supa.from('tags').delete().eq('id', tagId);

  static const _tagPalette = [
    0xFF7EE7E1, 0xFFF6A5C0, 0xFFFFCC80, 0xFF90CAF9, 0xFFB39DDB, 0xFF80CBC4,
  ];

  @override
  Future<List<TwinsTag>> ensureTags(String spaceId, List<String> names) async {
    final wanted = [
      for (final n in names)
        if (TwinsTag.cleanName(n).isNotEmpty) n,
    ];
    if (wanted.isEmpty) return const [];

    final existing = (await supa.from('tags').select().eq('space_id', spaceId) as List)
        .map((r) => TwinsTag.fromJson(r as Map<String, dynamic>))
        .toList();
    final toCreate = {
      for (final n in wanted)
        if (TwinsTag.find(existing, n) == null) TwinsTag.cleanName(n),
    }.toList();
    if (toCreate.isNotEmpty) {
      // Runs as a security-definer RPC - see migration 0013's header comment
      // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
      final rows = await supa.rpc('create_tags_bulk', params: {
        'p_space_id': spaceId,
        'p_names': toCreate,
        'p_colors': [
          for (var i = 0; i < toCreate.length; i++)
            '0x${_tagPalette[(existing.length + i) % _tagPalette.length].toRadixString(16).padLeft(8, '0').toUpperCase()}',
        ],
      }) as List;
      existing.addAll(rows.map((r) => TwinsTag.fromJson(r as Map<String, dynamic>)));
    }
    // Deduplicated: two spellings of one tag would break item_tags' primary key.
    return {
      for (final n in wanted)
        if (TwinsTag.find(existing, n) case final tag?) tag.id: tag,
    }.values.toList();
  }

  @override
  Stream<List<TwinsTag>> watchItemTags(String itemId) {
    // item_tags has no updated_at to stream cheaply, so key on the join rows
    // and resolve tag details per emission.
    return supa.from('item_tags').stream(primaryKey: ['item_id', 'tag_id']).eq('item_id', itemId).asyncMap((rows) async {
      final ids = rows.map((r) => r['tag_id'] as String).toList();
      if (ids.isEmpty) return <TwinsTag>[];
      final tagRows = await supa.from('tags').select().inFilter('id', ids) as List;
      return tagRows.map((r) => TwinsTag.fromJson(r as Map<String, dynamic>)).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
    });
  }

  @override
  Future<void> setItemTags({
    required String spaceId,
    required String itemId,
    required List<String> tagNames,
  }) async {
    final tags = await ensureTags(spaceId, tagNames);
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    await supa.rpc('set_item_tags', params: {
      'p_item_id': itemId,
      'p_tag_ids': [for (final t in tags) t.id],
    });
  }

  // ---- Comments ----
  @override
  Stream<List<TwinsComment>> watchComments(String itemId) {
    return supa.from('item_comments').stream(primaryKey: ['id']).eq('item_id', itemId).map(
        (rows) => rows.map(TwinsComment.fromJson).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt)));
  }

  @override
  Future<TwinsComment> addComment({
    required String itemId,
    required String body,
    String? parentId,
    int? mediaTimestampMs,
  }) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('add_comment', params: {
      'p_item_id': itemId,
      'p_body': body,
      'p_parent_id': parentId,
      'p_media_timestamp_ms': mediaTimestampMs,
    }) as Map<String, dynamic>;
    return TwinsComment.fromJson(row);
  }

  // ---- Chats ----
  @override
  Stream<List<TwinsChat>> watchChats(String spaceId) {
    return supa.from('chats').stream(primaryKey: ['id']).eq('space_id', spaceId).map(
        (rows) => rows.map(TwinsChat.fromJson).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)));
  }

  @override
  Future<TwinsChat> createChat({required String spaceId, String? name}) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('create_chat', params: {
      'p_space_id': spaceId,
      'p_name': name,
    }) as Map<String, dynamic>;
    return TwinsChat.fromJson(row);
  }

  @override
  Future<TwinsChat> renameChat(String chatId, String name) async {
    final row = await supa.from('chats').update({'name': name, 'name_source': 'manual'}).eq('id', chatId).select().single();
    return TwinsChat.fromJson(row);
  }

  @override
  Future<void> autoNameChat(String chatId, String name, {required int messageCount}) => supa
      .from('chats')
      .update({'name': name, 'name_source': 'auto', 'named_at_count': messageCount})
      .eq('id', chatId)
      // never overwrite a name someone typed meanwhile
      .or('name_source.is.null,name_source.eq.auto');

  @override
  Future<void> deleteChat(String chatId) => supa.from('chats').delete().eq('id', chatId);

  // ---- Messages ----
  @override
  Stream<List<TwinsMessage>> watchMessages(String chatId) {
    return supa.from('messages').stream(primaryKey: ['id']).eq('chat_id', chatId).map(
        (rows) => rows.map(TwinsMessage.fromJson).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt)));
  }

  @override
  Future<TwinsMessage> sendMessage({
    required String spaceId,
    required String chatId,
    required String body,
    String? attachedItemId,
    String? attachedEventId,
    String? replyToId,
  }) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012). Also
    // bumps the chat's updated_at server-side so the chat list resorts by
    // recency.
    final row = await supa.rpc('send_message', params: {
      'p_space_id': spaceId,
      'p_chat_id': chatId,
      'p_body': body,
      'p_attached_item_id': attachedItemId,
      'p_reply_to_id': replyToId,
      'p_attached_event_id': attachedEventId,
    }) as Map<String, dynamic>;
    final sent = TwinsMessage.fromJson(row);
    _notifyTwin('message', sent.id);
    return sent;
  }

  @override
  Stream<List<TwinsMessage>> watchRecentMessages(String spaceId, {int limit = 15}) {
    return supa.from('messages').stream(primaryKey: ['id']).eq('space_id', spaceId).map((rows) {
      final sorted = rows.map(TwinsMessage.fromJson).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return sorted.take(limit).toList();
    });
  }

  // ---- Calendar ----
  @override
  Stream<List<TwinsEvent>> watchEvents(String spaceId) {
    return supa.from('events').stream(primaryKey: ['id']).eq('space_id', spaceId).map(
        (rows) => rows.map(TwinsEvent.fromJson).toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt)));
  }

  @override
  Future<TwinsEvent> createEvent({
    required String spaceId,
    required String title,
    required DateTime startsAt,
    DateTime? endsAt,
    bool allDay = false,
    int? remindMinutes,
    String? notes,
    String? itemId,
    String? chatId,
  }) async {
    final row = await supa.rpc('create_event', params: {
      'p_space_id': spaceId,
      'p_title': title,
      'p_starts_at': startsAt.toUtc().toIso8601String(),
      'p_ends_at': endsAt?.toUtc().toIso8601String(),
      'p_all_day': allDay,
      'p_remind_minutes': remindMinutes,
      'p_notes': notes,
      'p_item_id': itemId,
      'p_chat_id': chatId,
    }) as Map<String, dynamic>;
    final event = TwinsEvent.fromJson(row);
    _notifyTwin('event', event.id);
    return event;
  }

  @override
  Future<TwinsEvent> updateEvent(TwinsEvent event) async {
    final row = await supa.from('events').update(event.toJson()).eq('id', event.id).select().single();
    _notifyTwin('event_update', event.id);
    return TwinsEvent.fromJson(row);
  }

  @override
  Future<void> cancelEvent(String eventId) async {
    await supa.from('events').update({'cancelled_at': DateTime.now().toUtc().toIso8601String()}).eq('id', eventId);
    _notifyTwin('event_cancel', eventId);
  }

  // ---- Reactions ----
  @override
  Stream<List<TwinsReaction>> watchReactions(String spaceId, ReactionTargetType type, String targetId) {
    return supa
        .from('reactions')
        .stream(primaryKey: ['id'])
        .eq('target_id', targetId)
        .map((rows) => rows.where((r) => r['target_type'] == type.name).map(TwinsReaction.fromJson).toList());
  }

  @override
  Future<void> toggleReaction({
    required String spaceId,
    required ReactionTargetType targetType,
    required String targetId,
    required String emoji,
  }) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (same RLS-on-INSERT bug as createSpace/createInvite in 0012). The
    // select-then-branch toggle logic now lives server-side, atomically.
    await supa.rpc('toggle_reaction', params: {
      'p_space_id': spaceId,
      'p_target_type': targetType.name,
      'p_target_id': targetId,
      'p_emoji': emoji,
    });
  }

  // ---- Settings ----
  @override
  Future<TwinsUserSettings> getSettings(String userId) async {
    final row = await supa.from('user_settings').select().eq('user_id', userId).maybeSingle();
    return row == null ? TwinsUserSettings(userId: userId) : TwinsUserSettings.fromJson(row);
  }

  @override
  Future<TwinsUserSettings> updateSettings(TwinsUserSettings settings) async {
    // Runs as a security-definer RPC - see migration 0013's header comment
    // (an upsert whose row doesn't exist yet hits the same RLS-on-INSERT
    // bug as createSpace/createInvite in 0012).
    final row = await supa.rpc('upsert_user_settings', params: {
      'p_theme': settings.theme.name,
      'p_default_folder_id': settings.defaultFolderId,
      'p_default_sort': settings.defaultSort,
      'p_media_quality': settings.mediaQuality,
      'p_notifications_enabled': settings.notificationsEnabled,
    }) as Map<String, dynamic>;
    return TwinsUserSettings.fromJson(row);
  }

  @override
  Future<void> clearSpace(String spaceId, ClearScope what) async {
    if (what == ClearScope.items || what == ClearScope.all) {
      // Uploaded files first: once the rows are gone nothing points at them.
      final rows = await supa.from('items').select('storage_path').eq('space_id', spaceId).not('storage_path', 'is', null);
      final paths = rows.map((r) => r['storage_path'] as String).toList();
      for (var i = 0; i < paths.length; i += 100) {
        await supa.storage.from('spaces').remove(paths.sublist(i, i + 100 > paths.length ? paths.length : i + 100));
      }
    }
    await supa.rpc('clear_space', params: {'p_space_id': spaceId, 'p_what': what.name});
  }

  // ---- Export ----
  @override
  Future<Map<String, dynamic>> exportSpace(String spaceId) async {
    final folders = await supa.from('folders').select().eq('space_id', spaceId);
    final items = await supa.from('items').select().eq('space_id', spaceId);
    final comments = await supa.from('item_comments').select().eq('space_id', spaceId);
    final messages = await supa.from('messages').select().eq('space_id', spaceId);
    return {
      'space_id': spaceId,
      'folders': folders,
      'items': items,
      'comments': comments,
      'messages': messages,
    };
  }

  // ---- Storage ----
  static const _signedUrlTtlSeconds = 60 * 60 * 24 * 365; // 1 year

  @override
  Future<UploadResult> uploadFile({
    required String spaceId,
    required String localPath,
    required String fileName,
    void Function(double progress)? onProgress,
  }) async {
    final bytes = await File(localPath).readAsBytes();
    final ext = fileName.contains('.') ? fileName.substring(fileName.lastIndexOf('.')) : '';
    // Object name is relative to the `spaces` bucket. The first path segment
    // must be the space id: the storage RLS policy (migration 0006) checks
    // `is_space_member((storage.foldername(name))[1]::uuid)`, so a leading
    // literal like `spaces/` here would fail the ::uuid cast and block uploads.
    final path = '$spaceId/items/${const Uuid().v4()}$ext';
    final mimeType = lookupMimeType(fileName) ?? 'application/octet-stream';

    onProgress?.call(0);
    await supa.storage.from('spaces').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: false),
        );
    onProgress?.call(1);

    final url = await supa.storage.from('spaces').createSignedUrl(path, _signedUrlTtlSeconds);
    return UploadResult(storagePath: path, url: url);
  }

  @override
  Future<String?> rehostImage({required String spaceId, required String url}) async {
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      final mimeType = res.headers['content-type']?.split(';').first.trim() ?? '';
      if (res.statusCode != 200 || !mimeType.startsWith('image/') || res.bodyBytes.length > 8 * 1024 * 1024) {
        return null;
      }
      final ext = extensionFromMime(mimeType) ?? 'jpg';
      final path = '$spaceId/items/previews/${const Uuid().v4()}.$ext';
      await supa.storage.from('spaces').uploadBinary(
            path,
            res.bodyBytes,
            fileOptions: FileOptions(contentType: mimeType, upsert: false),
          );
      return await supa.storage.from('spaces').createSignedUrl(path, _signedUrlTtlSeconds);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> uploadAvatar({required String userId, required String localPath}) async {
    final bytes = await File(localPath).readAsBytes();
    final fileName = localPath.split(Platform.pathSeparator).last;
    final ext = fileName.contains('.') ? fileName.substring(fileName.lastIndexOf('.')) : '.jpg';
    final path = '$userId/${const Uuid().v4()}$ext';
    final mimeType = lookupMimeType(fileName) ?? 'image/jpeg';

    await supa.storage.from('avatars').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: true),
        );
    // The avatars bucket is public (see migration 0006), so a stable public
    // URL works directly - no signing/expiry to manage.
    return supa.storage.from('avatars').getPublicUrl(path);
  }
}
