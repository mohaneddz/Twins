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

/// What Settings → Clear data wipes; see migration 0019.
enum ClearScope { items, folders, chats, all }

/// Data access abstraction. [SupabaseTwinsRepository] backs the running app;
/// [MockTwinsRepository] is a fake used only by the test suite. UI code
/// should only ever depend on this interface.
abstract class TwinsRepository {
  // ---- Auth ----
  Stream<Profile?> authState();
  Profile? get currentProfile;
  /// Both account slots of this project, readable before anyone logs in.
  Future<List<TwinSlot>> twinSlots();

  /// Creates the account for an empty [slot] and signs in as it. The first
  /// twin's claim creates the space; the second joins it.
  Future<Profile> claimTwinSlot({required int slot, required String displayName, required String password});
  Future<Profile> logIn({required String email, required String password});
  Future<void> logOut();

  /// Push notification address of this phone, for the signed-in twin.
  Future<void> registerDeviceToken(String token);
  Future<void> unregisterDeviceToken(String token);

  /// There's no recovery email: either twin can set a new password for the
  /// other one (or themselves) while signed in.
  Future<void> resetTwinPassword({required int slot, required String password});

  /// Changes the signed-in user's own password (no reset email needed).
  Future<void> updatePassword(String newPassword);
  Future<Profile> updateProfile({String? displayName, String? username, String? bio, String? avatarUrl, String? themeColor});

  // ---- Space ----
  Future<TwinsSpace?> currentSpace();
  /// Both twins' profiles, re-emitted whenever either of them edits theirs.
  Stream<List<Profile>> watchSpaceMembers(String spaceId);

  // ---- Folders ----
  Future<TwinsFolder?> getFolder(String folderId);
  Stream<List<TwinsFolder>> watchFolders(String spaceId, {String? parentId});

  /// Every folder in the space at any depth, for pickers.
  Stream<List<TwinsFolder>> watchAllFolders(String spaceId);
  Future<TwinsFolder> createFolder({
    required String spaceId,
    String? parentId,
    required String name,
    required int colorValue,
    required String icon,
  });
  Future<TwinsFolder> updateFolder(TwinsFolder folder);
  Future<void> deleteFolder(String folderId);

  // ---- Items ----
  Stream<List<TwinsItem>> watchItems(String spaceId, {String? folderId, ItemType? type});
  /// Every item in the space regardless of which folder (or no folder) it's
  /// in - used for space-wide stats (profile screen) rather than a single
  /// folder's contents.
  Stream<List<TwinsItem>> watchAllItems(String spaceId);
  Stream<List<TwinsItem>> watchRecentItems(String spaceId, {int limit = 10});
  Future<TwinsItem?> getItem(String itemId);
  Future<TwinsItem> createItem(TwinsItem draft);
  Future<TwinsItem> updateItem(TwinsItem item);
  Future<void> setItemFolders(String itemId, List<String> folderIds);
  Future<void> deleteItem(String itemId);
  /// Relevance-ranked search across item text, tag names and folder names.
  /// [type] narrows to a single kind of item; null means "all".
  Future<List<TwinsItem>> searchItems(
    String spaceId,
    String query, {
    ItemType? type,
    int limit = 60,
  });

  // ---- Search history ----
  /// Most recent distinct queries this user ran in the space, newest first.
  Future<List<String>> recentSearches(String spaceId, {int limit = 8});

  /// Records [query] as a recent search (no-op for blank queries).
  Future<void> recordSearch(String spaceId, String query);

  /// Clears this user's recent searches for the space.
  Future<void> clearSearchHistory(String spaceId);

  // ---- Tags ----
  /// The space's curated tag catalog (what the AI picks from, and what the
  /// "Manage tags" screen edits).
  Stream<List<TwinsTag>> watchTags(String spaceId);
  Future<TwinsTag> createTag(String spaceId, String name, int colorValue);
  Future<void> renameTag(String tagId, String name);
  Future<void> deleteTag(String tagId);

  /// Resolves [names] to tag rows in the space's catalog, creating any that
  /// don't exist yet (case-insensitive). Used when saving AI-suggested or
  /// user-typed tags that aren't in the catalog.
  Future<List<TwinsTag>> ensureTags(String spaceId, List<String> names);

  /// Tags currently attached to an item, kept live.
  Stream<List<TwinsTag>> watchItemTags(String itemId);

  /// Replaces the full set of tags attached to [itemId] with [tagNames]
  /// (creating any missing catalog tags first).
  Future<void> setItemTags({
    required String spaceId,
    required String itemId,
    required List<String> tagNames,
  });

  // ---- Comments ----
  Stream<List<TwinsComment>> watchComments(String itemId);
  Future<TwinsComment> addComment({
    required String itemId,
    required String body,
    String? parentId,
    int? mediaTimestampMs,
  });

  // ---- Chats ----
  /// A space's chat threads, most recently active first.
  Stream<List<TwinsChat>> watchChats(String spaceId);
  Future<TwinsChat> createChat({required String spaceId, String? name});
  /// A name typed by someone; the auto-namer leaves it alone from then on.
  Future<TwinsChat> renameChat(String chatId, String name);

  /// A name from the auto-namer, given at [messageCount] messages.
  Future<void> autoNameChat(String chatId, String name, {required int messageCount});
  Future<void> deleteChat(String chatId);

  // ---- Messages ----
  Stream<List<TwinsMessage>> watchMessages(String chatId);
  Future<TwinsMessage> sendMessage({
    required String spaceId,
    required String chatId,
    required String body,
    String? attachedItemId,
    String? attachedEventId,
    String? replyToId,
  });

  /// Most recent messages across every chat in the space - used by the
  /// space-wide activity feed rather than a single thread's view.
  Stream<List<TwinsMessage>> watchRecentMessages(String spaceId, {int limit = 15});

  // ---- Calendar ----
  /// Every plan in the space, cancelled ones included (so a reminder for one
  /// can be dropped), soonest first.
  Stream<List<TwinsEvent>> watchEvents(String spaceId);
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
  });
  Future<TwinsEvent> updateEvent(TwinsEvent event);
  Future<void> cancelEvent(String eventId);

  // ---- Reactions ----
  Stream<List<TwinsReaction>> watchReactions(String spaceId, ReactionTargetType type, String targetId);
  Future<void> toggleReaction({
    required String spaceId,
    required ReactionTargetType targetType,
    required String targetId,
    required String emoji,
  });

  // ---- Settings ----
  Future<TwinsUserSettings> getSettings(String userId);
  Future<TwinsUserSettings> updateSettings(TwinsUserSettings settings);

  /// Wipes one kind of thing from the space for both twins. Can't be undone.
  Future<void> clearSpace(String spaceId, ClearScope what);

  // ---- Export ----
  Future<Map<String, dynamic>> exportSpace(String spaceId);

  // ---- Storage ----
  /// Uploads a local file (image/video/document/audio) into the space's
  /// storage area. [onProgress] receives 0.0-1.0 where supported (Supabase
  /// resumable upload does not report progress today, so it may only ever
  /// emit 0.0 then 1.0 - callers must not assume smooth increments).
  Future<UploadResult> uploadFile({
    required String spaceId,
    required String localPath,
    required String fileName,
    void Function(double progress)? onProgress,
  });

  /// Copies a remote preview image into the space's own storage and returns
  /// a display URL for the copy, or null if it couldn't be fetched. Instagram
  /// and TikTok preview URLs are signed and expire within days, so a saved
  /// link would otherwise lose its thumbnail.
  Future<String?> rehostImage({required String spaceId, required String url});

  /// Uploads image bytes (e.g. an already-cropped avatar) to the user's
  /// avatar storage area and returns a display URL.
  Future<String> uploadAvatar({required String userId, required String localPath});
}
