import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/features/app_lock/presentation/app_lock_screen.dart';
import 'package:veil_mobile/src/features/auth/presentation/choose_handle_screen.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_message_list.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_room_screen.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_status_banners.dart';
import 'package:veil_mobile/src/features/chat/presentation/message_bubble.dart';
import 'package:veil_mobile/src/features/chat/presentation/reaction_chips_row.dart';
import 'package:veil_mobile/src/features/chat/presentation/typing_indicator.dart';
import 'package:veil_mobile/src/features/contacts/presentation/contacts_screen.dart';
import 'package:veil_mobile/src/features/conversations/presentation/conversation_list_screen.dart';
import 'package:veil_mobile/src/features/conversations/presentation/conversation_row.dart';
import 'package:veil_mobile/src/features/conversations/presentation/start_direct_chat_screen.dart';
import 'package:veil_mobile/src/features/conversations/presentation/start_group_screen.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_screen.dart';
import 'package:veil_mobile/src/features/onboarding/presentation/onboarding_warning_screen.dart';
import 'package:veil_mobile/src/features/onboarding/presentation/privacy_consent_screen.dart';
import 'package:veil_mobile/src/features/onboarding/presentation/splash_screen.dart';
import 'package:veil_mobile/src/features/profile/presentation/profile_screen.dart';
import 'package:veil_mobile/src/features/reactions/presentation/reaction_picker_widget.dart';
import 'package:veil_mobile/src/features/safety/presentation/blocked_accounts_screen.dart';
import 'package:veil_mobile/src/features/secret_link/presentation/one_time_link_screen.dart';
import 'package:veil_mobile/src/features/security/presentation/safety_numbers_screen.dart';
import 'package:veil_mobile/src/features/settings/presentation/settings_screen.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';
import 'package:veil_mobile/src/shared/presentation/veil_ui.dart';

import '../../support/fake_relay.dart';
import 'layout_seed.dart';
import 'layout_world.dart';
import 'phone_layout_probe.dart';
import 'screen_cases_media_receive.dart';
import 'screen_cases_media_send.dart';
import 'screen_cases_trust.dart';
import 'screen_cases_unread.dart';

// Every screen of the app as the phone layout gate opens it: where it lives
// in the route table, the account it needs, and the state it is shown in.
// A screen file under lib/src/features/*/presentation with no case here
// fails the gate (see phone_layout_test.dart).

/// The least share of the screen height the messages of a chat and the
/// rows of the conversation list must get in their everyday state.
const double minPrimaryContentShare = 0.45;

/// What the messages must keep, in logical pixels, when the keyboard or a
/// stack of warnings takes most of the screen: room for one short message.
const double minSqueezedMessagesExtent = 96;

class ScreenCase {
  const ScreenCase(
    this.id, {
    required this.screen,
    required this.file,
    required this.location,
    this.account = LayoutAccount.signedIn,
    this.extra,
    this.attention = const ChatAttention(),
    this.keyboardHeight = 0,
    this.bootstrapping = false,
    this.transferStarted = false,
    this.transferClaimed = false,
    this.withGroup = false,
    this.searchesArchive = false,
    this.textScale = 1,
    this.sizes = phoneSizes,
    this.chatInPane = false,
    this.modalOverChat = false,
    this.lightAtSmall = false,
    this.primaryExtent,
    this.minPrimaryShare,
    this.minPrimaryExtent,
    this.primaryAction,
    this.settle,
    this.beforeSession,
    this.afterSession,
    this.overrides,
  }) : assert((minPrimaryShare == null && minPrimaryExtent == null) || primaryExtent != null);

  /// Names the case in test names, the allow-list and PNG file names.
  final String id;

  /// The screen's widget, which must be on screen once the case is open.
  final Type screen;

  /// The screen's file under lib/src/features/*/presentation.
  final String file;

  /// Where the router opens.
  final String location;
  final Object? extra;
  final LayoutAccount account;
  final ChatAttention attention;

  /// Height of the software keyboard, when the case has it open.
  final double keyboardHeight;

  /// App startup never finishes (the splash screen's own state).
  final bool bootstrapping;

  /// This device already opened a transfer session.
  final bool transferStarted;

  /// This device, with no account, claimed a move and waits for the old
  /// phone to approve it.
  final bool transferClaimed;

  /// The account has a group conversation, the newest of its list.
  final bool withGroup;

  /// A search of Chats finds the seeded messages it matches, as the phone's
  /// own index does (LayoutMemoryCache.searchesArchive).
  final bool searchesArchive;

  /// The system's text size setting; 1 is the default size.
  final double textScale;

  /// The screen sizes the case is rendered at.
  final List<PhoneSize> sizes;

  /// Whether every control of the case must measure 44x44 or more.
  bool get holdsTapTargets => !tapTargetExemptScreens.contains(file);

  /// True for a case that opens the chat of the cases beside the list, in
  /// the second pane of the wide shell, where [screen] is the list.
  final bool chatInPane;

  /// Whether the case has the chat of [attention] on screen, as its own
  /// screen or in the second pane.
  bool get showsChat => screen == ChatRoomScreen || chatInPane;

  /// How many warning actions the case's chat must show, each wholly on
  /// screen: one per warning of [attention] that asks for a decision.
  int get warningActionCount => showsChat && !modalOverChat ? attention.warningActionCount : 0;

  /// The case opens a sheet or dialog over the chat, whose warnings' actions
  /// are then under its scrim, out of reach by design.
  final bool modalOverChat;

  /// Also rendered in the light theme at 360x640: a dialog, sheet or line
  /// that guards a decision, whose words must fit the smallest phone in
  /// both themes.
  final bool lightAtSmall;

  /// Height in logical pixels the screen's primary content has on screen:
  /// the messages of a chat, the rows of the conversation list. Measured
  /// and reported whether or not the case sets a minimum.
  final double Function(WidgetTester tester)? primaryExtent;

  /// The share of the screen height [primaryExtent] must reach, if any.
  final double? minPrimaryShare;

  /// The height in logical pixels [primaryExtent] must reach, if any.
  final double? minPrimaryExtent;

  /// The control the screen is for: its first input, or its primary button.
  /// When the case opens with the keyboard closed, it must lie wholly on
  /// the first screenful, where a tap reaches it, at 390x844 and 412x915;
  /// at 360x640 its top edge must (see [primaryActionProblem]).
  final Finder Function()? primaryAction;

  /// Brings the screen to the state the case is about, after its first
  /// frames.
  final Future<void> Function(WidgetTester tester)? settle;

  /// Changes the relay before the session loads anything from it (seeded
  /// blobs, messages the first list must already hold).
  final void Function(FakeRelay relay)? beforeSession;

  /// Runs once the session is applied and the first relay list is in,
  /// before the router opens: what arrives after the list (new messages,
  /// a held upload).
  final Future<void> Function(LayoutWorld world)? afterSession;

  /// Providers the case swaps in the world's container (a picker, an
  /// opener); never one the world already overrides.
  final List<Override> Function()? overrides;
}

/// The screens whose controls the gate does not hold to 44x44, each with
/// what is smaller there. None is left: every screen is held to it, and a
/// new one is from the start.
const tapTargetExemptScreens = <String>{};

/// The text size of the larger-text cases: the step most people who enlarge
/// their text choose.
const double largerText = 1.3;

const _signedOut = LayoutAccount.signedOut;
const _chat = '/chat/$chatConversationId';

/// Every phone case: the app's core screens, then each feature's cases in
/// a file of its own, so work on one feature never edits another's list.
const List<ScreenCase> screenCases = [
  ..._coreCases,
  ...unreadScreenCases,
  ...mediaReceiveScreenCases,
  ...mediaSendScreenCases,
  ...trustScreenCases,
];

const List<ScreenCase> _coreCases = [
  // Before there is an account.
  ScreenCase('splash',
      screen: SplashScreen, file: 'splash_screen.dart', location: '/splash', account: _signedOut, bootstrapping: true),
  ScreenCase('privacy-consent',
      screen: PrivacyConsentScreen,
      file: 'privacy_consent_screen.dart',
      location: '/privacy-consent',
      account: _signedOut,
      primaryAction: _primaryButton),
  ScreenCase('onboarding-warning',
      screen: OnboardingWarningScreen,
      file: 'onboarding_warning_screen.dart',
      location: '/onboarding',
      account: _signedOut,
      primaryAction: _primaryButton),
  ScreenCase('choose-handle',
      screen: ChooseHandleScreen,
      file: 'choose_handle_screen.dart',
      location: '/choose-handle',
      account: _signedOut,
      primaryAction: _primaryButton),
  ScreenCase('device-transfer-new-device',
      screen: DeviceTransferScreen,
      file: 'device_transfer_screen.dart',
      location: '/device-transfer',
      account: _signedOut,
      primaryAction: _firstInput),
  // Its second screen: the claim code (a UUID) to type on the old phone.
  ScreenCase('device-transfer-new-device-approve',
      screen: DeviceTransferScreen,
      file: 'device_transfer_screen.dart',
      location: '/device-transfer',
      account: _signedOut,
      transferClaimed: true,
      primaryAction: _primaryButton),
  ScreenCase('app-lock',
      screen: AppLockScreen,
      file: 'app_lock_screen.dart',
      location: '/lock',
      account: LayoutAccount.locked,
      primaryAction: _primaryButton),
  // The PIN setup that Settings opens on a phone with no PIN: its bar has
  // the back button that cancels it.
  ScreenCase('app-lock-setup',
      screen: AppLockScreen,
      file: 'app_lock_screen.dart',
      location: '/lock',
      account: LayoutAccount.choosingPin,
      primaryAction: _primaryButton,
      settle: _expectCancellableSetup),

  // The conversation list, in the main shell with its bottom bar: with
  // conversations, with none, and while searching.
  ScreenCase(
    'conversation-list',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'conversation-list-empty',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    account: LayoutAccount.signedInEmpty,
  ),
  // The first screen of a new account with the search field focused, and
  // on a phone on its side: the empty state is taller than the space under
  // the field and must scroll, not overflow.
  ScreenCase(
    'conversation-list-empty-keyboard',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    account: LayoutAccount.signedInEmpty,
    keyboardHeight: 300,
  ),
  ScreenCase(
    'conversation-list-empty-landscape',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    account: LayoutAccount.signedInEmpty,
    sizes: [PhoneSize(640, 360, topInset: 0, bottomInset: 0)],
  ),
  ScreenCase(
    'conversation-list-search',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    searchesArchive: true,
    primaryExtent: conversationRowsExtent,
    settle: _searchConversations,
  ),

  // A chat: its everyday state, before the first message, with the
  // keyboard open, and with the warnings a chat can carry.
  ScreenCase(
    'chat-room',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'chat-room-empty',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$emptyChatConversationId',
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'chat-room-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'chat-room-warnings',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(identityChanged: true, failedSends: 2),
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),

  // The states the first gate left out: nothing sent yet and the keyboard
  // up, warnings and the keyboard together (the least room a chat ever
  // has), a held account (the longest warning) with and without the
  // keyboard, search open in the bar, a disappearing timer, and the timer's
  // sheet.
  ScreenCase(
    'chat-room-empty-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$emptyChatConversationId',
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'chat-room-warnings-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(identityChanged: true, failedSends: 2),
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'chat-room-account-hold',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(accountHeld: true),
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'chat-room-account-hold-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(accountHeld: true),
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'chat-room-search',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _searchChat,
  ),
  ScreenCase(
    'chat-room-timer',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$timerChatConversationId',
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'chat-room-timer-sheet',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    settle: _openTimerSheet,
  ),

  ScreenCase(
    'chat-room-reaction-sheet',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    settle: _openReactionSheet,
  ),

  // The three screens a user spends the day in, with larger text.
  ScreenCase(
    'chat-room-larger-text',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(identityChanged: true),
    textScale: largerText,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),
  ScreenCase(
    'conversation-list-larger-text',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    textScale: largerText,
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'app-lock-larger-text',
    screen: AppLockScreen,
    file: 'app_lock_screen.dart',
    location: '/lock',
    account: LayoutAccount.locked,
    textScale: largerText,
  ),

  // Reached from a chat.
  ScreenCase('safety-numbers',
      screen: SafetyNumbersScreen,
      file: 'safety_numbers_screen.dart',
      location: '/safety-numbers/$chatConversationId',
      settle: _awaitSafetyNumber),
  ScreenCase('safety-numbers-identity-change',
      screen: SafetyNumbersScreen,
      file: 'safety_numbers_screen.dart',
      location: '/safety-numbers/$chatConversationId',
      attention: ChatAttention(identityChanged: true),
      settle: _awaitSafetyNumber),

  // Starting a conversation.
  ScreenCase('start-direct-chat',
      screen: StartDirectChatScreen,
      file: 'start_direct_chat_screen.dart',
      location: '/start-chat',
      primaryAction: _firstInput),
  ScreenCase('start-group',
      screen: StartGroupScreen,
      file: 'start_group_screen.dart',
      location: '/start-group',
      primaryAction: _primaryButton),
  ScreenCase('one-time-link',
      screen: OneTimeLinkScreen,
      file: 'one_time_link_screen.dart',
      location: '/secret-link',
      primaryAction: _primaryButton),

  // The other tabs.
  ScreenCase('contacts',
      screen: ContactsScreen,
      file: 'contacts_screen.dart',
      location: '/contacts',
      primaryAction: _addContact,
      primaryExtent: contactRowsExtent,
      minPrimaryShare: minPrimaryContentShare),
  ScreenCase('contacts-add-sheet',
      screen: ContactsScreen,
      file: 'contacts_screen.dart',
      location: '/contacts',
      keyboardHeight: 300,
      settle: _openAddContactSheet),
  ScreenCase('contacts-actions-sheet',
      screen: ContactsScreen,
      file: 'contacts_screen.dart',
      location: '/contacts',
      settle: _openContactActionsSheet),

  // Account, device and security.
  ScreenCase('settings',
      screen: SettingsScreen, file: 'settings_screen.dart', location: '/settings', primaryAction: _firstSetting),
  ScreenCase('profile', screen: ProfileScreen, file: 'profile_screen.dart', location: '/profile'),
  ScreenCase('device-transfer-old-device',
      screen: DeviceTransferScreen,
      file: 'device_transfer_screen.dart',
      location: '/device-transfer',
      transferStarted: true,
      primaryAction: _firstInput),
  // The old device before it issued a code: its first step is the button.
  ScreenCase('device-transfer-old-device-start',
      screen: DeviceTransferScreen,
      file: 'device_transfer_screen.dart',
      location: '/device-transfer',
      primaryAction: _primaryButton),

  // States the gate did not open before: a group (its chat, its row in the
  // list, the safety numbers of its members), a message from a legacy frame
  // with its badge, reactions under bubbles, the peer typing, a search that
  // found messages, and the least room a chat ever has with larger text.
  ScreenCase(
    'chat-room-group',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$groupConversationId',
    withGroup: true,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectGroupMessages,
  ),
  ScreenCase(
    'conversation-list-group',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    withGroup: true,
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase('safety-numbers-group',
      screen: SafetyNumbersScreen,
      file: 'safety_numbers_screen.dart',
      location: '/safety-numbers/$groupConversationId',
      withGroup: true,
      settle: _awaitSafetyNumber),
  // The peer's key changed in the group: their 1:1 holds no change, and its
  // safety number says where the change waits instead of "verified".
  ScreenCase('safety-numbers-change-elsewhere',
      screen: SafetyNumbersScreen,
      file: 'safety_numbers_screen.dart',
      location: '/safety-numbers/$chatConversationId',
      withGroup: true,
      attention: ChatAttention(identityChangedInGroup: true),
      settle: _awaitChangeElsewhere),
  // A contact this device has not exchanged a message with (Lena): no
  // identity is pinned, so there is no number yet and the page says how to
  // get one.
  ScreenCase('safety-numbers-unpinned',
      screen: SafetyNumbersScreen,
      file: 'safety_numbers_screen.dart',
      location: '/safety-numbers/$emptyChatConversationId',
      settle: _awaitSafetyNumber),
  ScreenCase(
    'chat-room-legacy-badge',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(legacyMessage: true),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectLegacyBadge,
  ),
  ScreenCase(
    'chat-room-reactions',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _reactToMessages,
  ),
  ScreenCase(
    'chat-room-typing',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(peerTyping: true),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectTypingIndicator,
  ),
  ScreenCase(
    'chat-room-search-hits',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _searchChatForHits,
  ),
  // What the everyday cases keep off their first screen: the top of the
  // chat's history, Thursday evening, with the long message and the long
  // link a person sends now and then. And a chat with a notice from the other
  // side in it: Priya took a screenshot.
  ScreenCase(
    'chat-room-history',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _scrollToHistoryTop,
  ),
  ScreenCase(
    'chat-room-notices',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$noticeChatConversationId',
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectScreenshotNotice,
  ),
  ScreenCase(
    'chat-room-warnings-keyboard-larger-text',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(identityChanged: true, failedSends: 2),
    keyboardHeight: 300,
    textScale: largerText,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
  ),

  // What a chat and the list show while the messenger is still fetching,
  // when the relay failed the request, and when the peer's key changed in a
  // group they share with the user (the 1:1 then says where that waits).
  ScreenCase(
    'chat-room-loading',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$emptyChatConversationId',
    attention: ChatAttention(loading: true),
  ),
  ScreenCase(
    'chat-room-load-failed',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$emptyChatConversationId',
    attention: ChatAttention(relayError: true),
  ),
  ScreenCase(
    'chat-room-error',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    // The chat shows a failure as a toast, and only one that comes while
    // it is open: an error set before it opened would draw nothing.
    attention: ChatAttention(relayErrorWhileOpen: true),
    settle: _awaitToast,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'chat-room-change-elsewhere',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    withGroup: true,
    attention: ChatAttention(identityChangedInGroup: true),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'conversation-list-loading',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    account: LayoutAccount.signedInEmpty,
    attention: ChatAttention(loading: true),
  ),
  ScreenCase(
    'conversation-list-error',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    attention: ChatAttention(relayError: true),
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),

  // Keeping someone out: the chat's menu, muting, reporting the peer, one
  // of their messages or a group member's, blocking, a chat whose peer is
  // blocked, the blocked accounts with and without any, muted chats in the
  // list, and reporting a contact.
  ScreenCase('chat-room-menu',
      screen: ChatRoomScreen, file: 'chat_room_screen.dart', location: _chat, settle: _openChatMenu),
  ScreenCase('chat-room-mute-sheet',
      screen: ChatRoomScreen, file: 'chat_room_screen.dart', location: _chat, settle: _openMuteSheet),
  ScreenCase('chat-room-report-sheet',
      screen: ChatRoomScreen, file: 'chat_room_screen.dart', location: _chat, settle: _openReportSheet),
  ScreenCase('chat-room-message-report-sheet',
      screen: ChatRoomScreen, file: 'chat_room_screen.dart', location: _chat, settle: _openMessageReportSheet),
  ScreenCase('chat-room-group-report-sheet',
      screen: ChatRoomScreen,
      file: 'chat_room_screen.dart',
      location: '/chat/$groupConversationId',
      withGroup: true,
      settle: _openGroupMessageReportSheet),
  ScreenCase('chat-room-block-dialog',
      screen: ChatRoomScreen, file: 'chat_room_screen.dart', location: _chat, settle: _openBlockDialog),
  ScreenCase(
    'chat-room-blocked',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(peerBlocked: true),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectBlockedLine,
  ),
  ScreenCase('blocked-accounts',
      screen: BlockedAccountsScreen,
      file: 'blocked_accounts_screen.dart',
      location: '/blocked-accounts',
      attention: ChatAttention(peerBlocked: true),
      settle: _expectBlockedAccounts),
  ScreenCase('blocked-accounts-empty',
      screen: BlockedAccountsScreen, file: 'blocked_accounts_screen.dart', location: '/blocked-accounts'),
  ScreenCase(
    'conversation-list-muted',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    attention: ChatAttention(muted: true),
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectMutedRows,
  ),
  ScreenCase('contacts-report-sheet',
      screen: ContactsScreen, file: 'contacts_screen.dart', location: '/contacts', settle: _openContactReportSheet),
  // A blocked peer: the report offers no block, and a message's sheet holds
  // Report alone (the server refuses a reaction). A refused report says so
  // in a toast with Retry.
  ScreenCase('chat-room-blocked-report-sheet',
      screen: ChatRoomScreen,
      file: 'chat_room_screen.dart',
      location: _chat,
      attention: ChatAttention(peerBlocked: true),
      settle: _openBlockedReportSheet),
  ScreenCase('chat-room-blocked-menu',
      screen: ChatRoomScreen,
      file: 'chat_room_screen.dart',
      location: _chat,
      attention: ChatAttention(peerBlocked: true),
      settle: _openBlockedChatMenu),
  ScreenCase('chat-room-blocked-message-sheet',
      screen: ChatRoomScreen,
      file: 'chat_room_screen.dart',
      location: _chat,
      attention: ChatAttention(peerBlocked: true),
      settle: _openBlockedMessageSheet),
  ScreenCase('chat-room-report-failed',
      screen: ChatRoomScreen,
      file: 'chat_room_screen.dart',
      location: _chat,
      attention: ChatAttention(reportRefused: true),
      settle: _fileRefusedReport),
];

const _wideSizes = [wideSmall, wideLarge];
const _tablet = [tabletUpright];

/// The cases wider than a phone. From 1120 px the conversations shell shows
/// the list and the open chat side by side; a tablet held upright is too
/// narrow for that and opens the chat on top, like a phone. Held to what a
/// phone's chat is held to: layout errors, the messages keeping their share
/// of the height, every warning's action wholly on screen, and tap targets
/// (1280x800 is also a tablet on its side).
const List<ScreenCase> wideCases = [
  ScreenCase(
    'wide-chat',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    sizes: _wideSizes,
    chatInPane: true,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _openChatPane,
  ),
  ScreenCase(
    'wide-chat-warnings',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    attention: ChatAttention(identityChanged: true, failedSends: 2),
    sizes: _wideSizes,
    chatInPane: true,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _openChatPane,
  ),
  // The pane with a group in it (its title, its members' names on their
  // messages), and the shell before there is any conversation to open.
  ScreenCase(
    'wide-chat-group',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    withGroup: true,
    sizes: _wideSizes,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectGroupPane,
  ),
  ScreenCase(
    'wide-no-conversation',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    account: LayoutAccount.signedInEmpty,
    sizes: _wideSizes,
  ),
  // From 1024 px the three tabs are a rail at the start edge: beside the
  // list on a tablet held upright (one pane, as on a phone), and beside a
  // tab with no second pane.
  ScreenCase(
    'tablet-conversation-list',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    sizes: _tablet,
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase('wide-settings', screen: SettingsScreen, file: 'settings_screen.dart', location: '/settings', sizes: _wideSizes),
  ScreenCase(
    'tablet-chat',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    sizes: _tablet,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
  ScreenCase(
    'tablet-chat-warnings',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: _chat,
    attention: ChatAttention(identityChanged: true, failedSends: 2),
    sizes: _tablet,
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
  ),
];

/// Every case of the gate, phone and wide.
const List<ScreenCase> allCases = [...screenCases, ...wideCases];

// The primary button of a screen: the filled one, the first if a screen has
// more.
Finder _primaryButton() => find.byType(FilledButton);

// The first field of a screen.
Finder _firstInput() => find.byType(TextField);

// What adds a contact, wherever the screen puts it.
Finder _addContact() => find.byIcon(Icons.person_add_alt_1_outlined);

// The first control of the settings screen that changes a setting: the
// theme row (it opens the three themes) or a switch, whichever the screen
// puts first. A row that only leads to another screen (the profile) is not
// it.
Finder _firstSetting() => find.byWidgetPredicate(
    (widget) => widget is Switch || (widget is VeilRow && widget.key == const ValueKey('settings-theme')));

/// Why the first control [finder] finds is not on the first screenful, or
/// null when it is. On the two larger phones all of it must be on screen where a
/// tap reaches it. A 360x640 screen has room for less: there its top edge
/// must be on screen and take a tap, so that the control is at least begun
/// before the fold. A control a lazy list has not built is below the fold.
String? primaryActionProblem(WidgetTester tester, Finder finder, PhoneSize size) {
  final found = finder.evaluate();
  if (found.isEmpty) return 'is not built on the first screenful';
  final box = found.first.renderObject! as RenderBox;
  if (size != phoneSmall) return whyNotWhollyTappable(tester, box);
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final top = rect.topCenter.translate(0, 1);
  if (rect.top < 0 || top.dy >= screenHeight(tester)) return 'starts outside the screen at $rect';
  final hit = tester.hitTestOnBinding(top);
  return hit.path.any((entry) => entry.target == box) ? null : 'takes no tap at its top edge ($top); it is at $rect';
}

/// The height the chat's message area has on screen.
double chatMessagesExtent(WidgetTester tester) {
  final list = find.byType(ChatMessageList);
  if (list.evaluate().isEmpty) return 0;
  return visibleRect(tester, tester.renderObject<RenderBox>(list.first)).height;
}

/// The height conversations can use when the list opens: from the top of
/// the first conversation row to the bottom of the list it scrolls in.
/// What sits above the first row (a header, a search field) is not it,
/// whether it scrolls with the rows or stays put.
double conversationRowsExtent(WidgetTester tester) => _rowsExtent(tester, find.byType(ConversationRow));

/// The same for the contacts: from the top of the first contact's row to
/// the bottom of the list it scrolls in.
double contactRowsExtent(WidgetTester tester) => _rowsExtent(tester, find.byType(ContactRow));

double _rowsExtent(WidgetTester tester, Finder rows) {
  if (rows.evaluate().isEmpty) return 0;
  final firstRow = tester.renderObject<RenderBox>(rows.first);
  final RenderObject? viewport = RenderAbstractViewport.maybeOf(firstRow);
  if (viewport is! RenderBox) return 0;
  final list = visibleRect(tester, viewport);
  final top = firstRow.localToGlobal(Offset.zero).dy.clamp(list.top, list.bottom);
  return list.bottom - top;
}

/// The actions of the warnings a chat shows above its messages.
Finder chatWarningActions() =>
    find.descendant(of: find.byType(ChatStatusBanners), matching: find.byType(TextButton));

// The search as it stands once the archive search has answered: the chats
// whose names match under "Chats", and the message that matches under
// "Messages".
Future<void> _searchConversations(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, conversationSearchQuery);
  // The archive search waits 180 ms for the typing to stop, then answers.
  await tester.pump(const Duration(milliseconds: 250));
  await pumpFrames(tester, frames: 4);
  expect(find.text('Messages'), findsOneWidget, reason: 'the search found no message');
}

Future<void> _searchChat(WidgetTester tester) async {
  await tester.tap(find.widgetWithIcon(IconButton, Icons.search));
  await pumpFrames(tester, frames: 2);
  // Typed where the focus is: opening the search moves it to the bar's field.
  tester.testTextInput.enterText(chatSearchQuery);
  // The search waits 180 ms for the typing to stop.
  await pumpFrames(tester, frames: 4);
}

// The search as it stands once the keyboard is put away: every message
// stays, the newest hit is marked, and the bar under them counts the hits.
Future<void> _searchChatForHits(WidgetTester tester) async {
  await _searchChat(tester);
  expect(find.byType(MessageBubble), findsWidgets, reason: 'the search found no message');
  expect(find.textContaining(' of '), findsOneWidget, reason: 'the search bar does not count the hits');
}

// The chat scrolled up to its oldest message. The list starts at its end
// and learns how long it is as it builds what scrolls in, so it jumps to
// its top until the top stays put.
Future<void> _scrollToHistoryTop(WidgetTester tester) async {
  final list = find.descendant(of: find.byType(ChatMessageList), matching: find.byType(Scrollable)).first;
  final position = tester.state<ScrollableState>(list).position;
  for (var jump = 0; jump < 10 && position.pixels < position.maxScrollExtent - 0.5; jump++) {
    position.jumpTo(position.maxScrollExtent);
    await pumpFrames(tester, frames: 2);
  }
  expect(position.pixels, greaterThanOrEqualTo(position.maxScrollExtent - 0.5), reason: 'the chat did not reach its top');
  expect(find.textContaining('the landlord wants'), findsOneWidget, reason: 'the long message is not built');
  // A link is read out as "Link, " and its domain: the drawn text holds it.
  expect(
    find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText(includeSemanticsLabels: false).contains(longLinkHost)),
    findsOneWidget,
    reason: 'the long link is not built',
  );
}

Future<void> _expectScreenshotNotice(WidgetTester tester) async {
  expect(find.text(screenshotNotice), findsOneWidget, reason: 'the chat does not show its notice');
}

// A message from the other side: the newest of theirs, which is on the
// first screenful. The list is built from its end, so the first one found
// is the newest.
Finder _theirNewestMessage() => find.descendant(
      of: find.byWidgetPredicate((widget) => widget is MessageBubble && !widget.message.isMine).first,
      matching: find.byType(VeilBubble),
    );

Future<void> _expectGroupMessages(WidgetTester tester) async {
  expect(find.byType(MessageBubble), findsNWidgets(groupLineCount), reason: 'the group chat did not open its messages');
}

Future<void> _expectLegacyBadge(WidgetTester tester) async {
  // The line sits under Sam's first message of the morning, above the
  // first screenful.
  await tester.dragUntilVisible(
    find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text(lookupAppLocalizations(const Locale('en')).chatLegacySenderLine),
    ),
    find.byType(ChatMessageList),
    const Offset(0, 200),
  );
  await pumpFrames(tester, frames: 2);
}

// A reaction on two of the messages on screen, given the way a user gives
// one: a long press, then the emoji.
Future<void> _reactToMessages(WidgetTester tester) async {
  for (final (bubble, emoji) in [(0, '\u{1F44D}'), (1, '\u{2764}\u{FE0F}')]) {
    // The card, not its row: a short message does not reach the middle.
    // The list is built from its end, so the first cards are the newest.
    await tester.longPress(find.byType(VeilBubble).at(bubble));
    await pumpFrames(tester, frames: 4);
    await tester.tap(find.descendant(of: find.byType(ReactionPickerWidget), matching: find.text(emoji)));
    await pumpFrames(tester, frames: 6);
  }
  expect(find.byType(ReactionChipsRow), findsNWidgets(2), reason: 'the reactions did not show under their messages');
}

// In a 1:1 the indicator is its bubble of dots, with no words beside it.
Future<void> _expectTypingIndicator(WidgetTester tester) async {
  final indicator = find.byType(TypingIndicator);
  expect(indicator, findsOneWidget, reason: 'the typing indicator is not on screen');
  expect(tester.getSize(indicator).height, greaterThan(0), reason: 'the typing indicator is not on screen');
}

// The two-pane shell with the chat of the cases in its second pane.
Future<void> _openChatPane(WidgetTester tester) async {
  bool open() => tester
      .widgetList<ChatRoomScreen>(find.byType(ChatRoomScreen))
      .any((chat) => chat.conversationId == chatConversationId);
  await pumpFrames(tester, frames: 4);
  if (!open()) {
    await tester.tap(find.text(peerNames[peerHandle]!).first);
    await pumpFrames(tester, frames: 6);
  }
  expect(open(), isTrue, reason: 'the second pane did not open the chat');
}

// The group is the newest conversation, so the wide shell opens it.
Future<void> _expectGroupPane(WidgetTester tester) async {
  await pumpFrames(tester, frames: 4);
  expect(
    tester.widgetList<ChatRoomScreen>(find.byType(ChatRoomScreen)).map((chat) => chat.conversationId),
    [groupConversationId],
    reason: 'the second pane did not open the group',
  );
  await _expectGroupMessages(tester);
}

Future<void> _expectCancellableSetup(WidgetTester tester) async {
  expect(find.byType(TextField), findsNWidgets(2), reason: 'the PIN setup is not on screen');
  expect(find.byKey(AppLockScreen.cancelKey), findsOneWidget, reason: 'the setup has no way back');
}

Future<void> _openTimerSheet(WidgetTester tester) => _openFromChatMenu(tester, 'timer', BottomSheet);

// The chat's menu, open: the timer, muting, reporting and blocking. With
// the peer blocked there is no timer, since nothing can be sent there.
Future<void> _openChatMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('chat-menu')));
  await pumpFrames(tester, frames: 3);
  final blocked = find.byKey(const ValueKey('chat-menu-unblock')).evaluate().isNotEmpty;
  expect(find.byType(PopupMenuItem<String>), findsNWidgets(blocked ? 3 : 4), reason: 'the chat menu did not open');
}

Future<void> _openBlockedChatMenu(WidgetTester tester) async {
  await _openChatMenu(tester);
  expect(find.byKey(const ValueKey('chat-menu-unblock')), findsOneWidget, reason: 'the peer is not blocked');
  expect(find.byKey(const ValueKey('chat-menu-timer')), findsNothing, reason: 'a blocked chat offered a timer');
}

Future<void> _openFromChatMenu(WidgetTester tester, String entry, Type opens) async {
  await _openChatMenu(tester);
  await tester.tap(find.byKey(ValueKey('chat-menu-$entry')));
  await pumpFrames(tester, frames: 4);
  expect(find.byType(opens), findsOneWidget, reason: 'the chat menu\'s $entry did not open');
}

Future<void> _openMuteSheet(WidgetTester tester) => _openFromChatMenu(tester, 'mute', BottomSheet);

Future<void> _openReportSheet(WidgetTester tester) => _openFromChatMenu(tester, 'report', BottomSheet);

Future<void> _openBlockDialog(WidgetTester tester) => _openFromChatMenu(tester, 'block', AlertDialog);

// A message from the other side, long pressed, then Report under the
// reactions: the report names that message.
Future<void> _reportMessage(WidgetTester tester, Finder message) async {
  await tester.longPress(message);
  await pumpFrames(tester, frames: 4);
  await tester.tap(find.byKey(const ValueKey('message-report')));
  await pumpFrames(tester, frames: 4);
  expect(find.byKey(const ValueKey('report-reason-spam')), findsOneWidget, reason: 'the report sheet did not open');
}

Future<void> _openMessageReportSheet(WidgetTester tester) => _reportMessage(tester, _theirNewestMessage());

// A group member's message: the report names its writer, and offers no
// block, which would not keep them out of the group.
Future<void> _openGroupMessageReportSheet(WidgetTester tester) async {
  await _expectGroupMessages(tester);
  await _reportMessage(tester, _theirNewestMessage());
  expect(find.byKey(const ValueKey('report-also-block')), findsNothing, reason: 'a group report offered a block');
}

Future<void> _expectBlockedLine(WidgetTester tester) async {
  final en = lookupAppLocalizations(const Locale('en'));
  // Named as the bar names Sam.
  expect(
    find.text(en.blockedComposerLine(peerNames[peerHandle]!)),
    findsOneWidget,
    reason: 'the blocked chat shows its composer',
  );
}

Future<void> _expectBlockedAccounts(WidgetTester tester) async {
  await pumpFrames(tester, frames: 3);
  expect(find.byType(BlockedAccountRow), findsNWidgets(2), reason: 'the blocked accounts did not load');
}

Future<void> _expectMutedRows(WidgetTester tester) async {
  expect(find.byIcon(Icons.notifications_off_outlined), findsNWidgets(2), reason: 'the muted chats show no glyph');
}

Future<void> _openContactReportSheet(WidgetTester tester) async {
  await _openContactActionsSheet(tester);
  await tester.tap(find.byKey(const ValueKey('contact-report')));
  await pumpFrames(tester, frames: 6);
  expect(find.byKey(const ValueKey('report-reason-spam')), findsOneWidget, reason: 'the report sheet did not open');
}

Future<void> _openBlockedReportSheet(WidgetTester tester) async {
  await _openReportSheet(tester);
  expect(find.byKey(const ValueKey('report-also-block')), findsNothing, reason: 'the report offered to block them again');
}

Future<void> _openBlockedMessageSheet(WidgetTester tester) async {
  await tester.longPress(_theirNewestMessage());
  await pumpFrames(tester, frames: 4);
  expect(find.byKey(const ValueKey('message-report')), findsOneWidget, reason: 'the message sheet did not open');
  expect(find.byType(ReactionPickerWidget), findsNothing, reason: 'a blocked peer\'s message offered reactions');
}

Future<void> _fileRefusedReport(WidgetTester tester) async {
  await _openReportSheet(tester);
  // A reason closes the sheet and asks in a dialog, "Also block" ticked.
  await tester.tap(find.byKey(const ValueKey('report-reason-spam')));
  await pumpFrames(tester, frames: 4);
  await tester.tap(find.byKey(const ValueKey('report-also-block')));
  await pumpFrames(tester, frames: 2);
  await tester.tap(find.byKey(const ValueKey('report-confirm')));
  await pumpFrames(tester, frames: 6);
  expect(find.byType(SnackBarAction), findsOneWidget, reason: 'the refused report showed no Retry');
}

Future<void> _openReactionSheet(WidgetTester tester) async {
  await tester.longPress(find.byType(MessageBubble).first);
  await pumpFrames(tester, frames: 4);
  expect(find.byType(ReactionPickerWidget), findsOneWidget, reason: 'the reaction sheet did not open');
}

Future<void> _openAddContactSheet(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.person_add_alt_1_outlined));
  await pumpFrames(tester, frames: 4);
  expect(find.byType(BottomSheet), findsOneWidget, reason: 'the add-contact sheet did not open');
}

Future<void> _awaitToast(WidgetTester tester) async {
  await pumpFrames(tester, frames: 6);
  expect(find.byType(SnackBar), findsOneWidget, reason: 'the failure toast did not show');
}

Future<void> _openContactActionsSheet(WidgetTester tester) async {
  await tester.tap(find.byType(ContactRow).first);
  await pumpFrames(tester, frames: 4);
  expect(find.byType(BottomSheet), findsOneWidget, reason: 'the contact sheet did not open');
}

// The safety number is derived on a background isolate, which only real
// time moves forward.
Future<void> _awaitSafetyNumber(WidgetTester tester) async {
  final loading = find.byKey(SafetyNumbersScreen.loadingKey);
  for (var i = 0; i < 250 && loading.evaluate().isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  expect(loading, findsNothing, reason: 'the safety number never loaded');
  expect(find.byKey(SafetyNumbersScreen.errorKey), findsNothing, reason: 'the safety number failed to load');
  await pumpFrames(tester, frames: 3);
}

Future<void> _awaitChangeElsewhere(WidgetTester tester) async {
  await _awaitSafetyNumber(tester);
  // The page opens on the notice; a verified contact's page has none.
  expect(find.byKey(SafetyNumbersScreen.changeElsewhereKey), findsOneWidget, reason: 'the page does not say a change waits elsewhere');
}
