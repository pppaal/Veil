import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/safety/message_risk.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_composer_bar.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_request_bar.dart';
import 'package:veil_mobile/src/features/chat/presentation/chat_room_screen.dart';
import 'package:veil_mobile/src/features/chat/presentation/message_risk_line.dart';
import 'package:veil_mobile/src/features/chat/presentation/send_button.dart';
import 'package:veil_mobile/src/features/conversations/presentation/conversation_list_screen.dart';
import 'package:veil_mobile/src/features/conversations/presentation/conversation_row.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_old_device_panel.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_screen.dart';
import 'package:veil_mobile/src/features/safety/presentation/how_to_check_sheet.dart';
import 'package:veil_mobile/src/features/safety/presentation/verify_confirm.dart';
import 'package:veil_mobile/src/features/security/presentation/safety_numbers_screen.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';

import 'layout_world.dart';
import 'phone_layout_probe.dart';
import 'screen_cases.dart';
import 'trust_seed.dart';

// The layout cases of message requests and trust banners (trust_seed.dart):
// a stranger's 1:1 request in Chats and open, a group request, a look-alike
// of Sam's verified handle after Accept and before it (over the request
// bar), a new account that says it is family with its How to check, each
// of those two with the keyboard up too, the claim under a "Safety number
// changed" notice with the keyboard, and the nudge to verify in Sam's busy
// chat while his number was never compared; and a stranger's request
// holding a warn line (a money ask) and a strong one (a code ask) under an
// everyday line that has none, and another's holding the warn line of a
// transfer code ask. Then what guards verifying and the account move: the
// claim's "How to check" sheet, the careful Mark as verified dialog on the
// claimant's safety number, the plain one on Sam's, the re-verify dialog of
// a changed number, the line over a composer that refused to send the move
// code, and the old phone's "Is the new phone in your hand" question; these
// are rendered light at 360x640 too. The seeds are English, as every layout
// seed is.

final _en = lookupAppLocalizations(const Locale('en'));

const List<ScreenCase> trustScreenCases = [
  ScreenCase(
    'conversation-list-request',
    screen: ConversationListScreen,
    file: 'conversation_list_screen.dart',
    location: '/conversations',
    attention: ChatAttention(trust: TrustCase.request),
    primaryExtent: conversationRowsExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectRequestRow,
  ),
  ScreenCase(
    'chat-request',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$strangerConversationId',
    attention: ChatAttention(trust: TrustCase.request),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectDirectRequest,
  ),
  ScreenCase(
    'chat-request-larger-text',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$strangerConversationId',
    attention: ChatAttention(trust: TrustCase.request),
    textScale: largerText,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectDirectRequest,
  ),
  ScreenCase(
    'chat-request-risk-lines',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$riskStrangerConversationId',
    attention: ChatAttention(trust: TrustCase.riskLines),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectRiskLines,
  ),
  ScreenCase(
    'chat-request-transfer-code-line',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$transferStrangerConversationId',
    attention: ChatAttention(trust: TrustCase.transferCodeLine),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectTransferCodeLine,
  ),
  ScreenCase(
    'chat-request-group',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$strangerGroupId',
    attention: ChatAttention(trust: TrustCase.groupRequest),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectGroupRequest,
  ),
  ScreenCase(
    'chat-lookalike',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$lookalikeConversationId',
    attention: ChatAttention(trust: TrustCase.lookalike),
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectLookalike,
  ),
  ScreenCase(
    'chat-lookalike-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$lookalikeConversationId',
    attention: ChatAttention(trust: TrustCase.lookalike),
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectLookalike,
  ),
  ScreenCase(
    'chat-lookalike-request',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$lookalikeConversationId',
    attention: ChatAttention(trust: TrustCase.lookalikeRequest),
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectLookalikeRequest,
  ),
  ScreenCase(
    'chat-claim',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$claimConversationId',
    attention: ChatAttention(trust: TrustCase.claim),
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectClaim,
  ),
  ScreenCase(
    'chat-claim-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$claimConversationId',
    attention: ChatAttention(trust: TrustCase.claim),
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectClaim,
  ),
  ScreenCase(
    'chat-claim-identity-keyboard',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$claimConversationId',
    attention: ChatAttention(trust: TrustCase.claim, identityChanged: true),
    keyboardHeight: 300,
    primaryExtent: chatMessagesExtent,
    minPrimaryExtent: minSqueezedMessagesExtent,
    settle: _expectClaimUnderIdentity,
  ),
  ScreenCase(
    'chat-claim-how-to-check',
    lightAtSmall: true,
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$claimConversationId',
    attention: ChatAttention(trust: TrustCase.claim),
    modalOverChat: true,
    settle: _openHowToCheck,
  ),
  ScreenCase(
    'safety-numbers-verify-careful',
    lightAtSmall: true,
    screen: SafetyNumbersScreen,
    file: 'safety_numbers_screen.dart',
    location: '/safety-numbers/$claimConversationId',
    attention: ChatAttention(trust: TrustCase.claim),
    settle: _openCarefulVerify,
  ),
  // A saved contact gets the plain dialog, whose Mark as verified sits over
  // the page's at 360x640: it waits while the dialog opens (OpeningHold).
  ScreenCase(
    'safety-numbers-verify-plain',
    lightAtSmall: true,
    screen: SafetyNumbersScreen,
    file: 'safety_numbers_screen.dart',
    location: '/safety-numbers/$chatConversationId',
    attention: ChatAttention(trust: TrustCase.nudge),
    settle: _openPlainVerify,
  ),
  ScreenCase(
    'safety-numbers-reverify-dialog',
    lightAtSmall: true,
    screen: SafetyNumbersScreen,
    file: 'safety_numbers_screen.dart',
    location: '/safety-numbers/$chatConversationId',
    attention: ChatAttention(identityChanged: true),
    settle: _openReverify,
  ),
  ScreenCase(
    'chat-move-code-refused',
    lightAtSmall: true,
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$chatConversationId',
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _refuseMoveCode,
  ),
  ScreenCase(
    'device-transfer-old-device-in-hand',
    lightAtSmall: true,
    screen: DeviceTransferScreen,
    file: 'device_transfer_screen.dart',
    location: '/device-transfer',
    transferStarted: true,
    settle: _openInHand,
  ),
  ScreenCase(
    'chat-verify-nudge',
    screen: ChatRoomScreen,
    file: 'chat_room_screen.dart',
    location: '/chat/$chatConversationId',
    attention: ChatAttention(trust: TrustCase.nudge),
    primaryExtent: chatMessagesExtent,
    minPrimaryShare: minPrimaryContentShare,
    settle: _expectNudge,
  ),
];

// The stranger's row is in the list, in time order, with the others.
Future<void> _expectRequestRow(WidgetTester tester) async {
  await pumpFrames(tester, frames: 4);
  expect(find.byType(ConversationRow), findsWidgets);
  expect(find.widgetWithText(ConversationRow, strangerHandle), findsOneWidget, reason: 'the request has no row');
}

Future<void> _expectDirectRequest(WidgetTester tester) async {
  await pumpFrames(tester, frames: 6);
  expect(find.byType(ChatRequestBar), findsOneWidget, reason: 'the request bar is not in the composer\'s place');
  expect(find.byType(ChatComposerBar), findsNothing);
  for (final label in [_en.blockAction, _en.reportAction, _en.chatRequestAccept]) {
    expect(find.descendant(of: find.byType(ChatRequestBar), matching: find.text(label)), findsOneWidget);
  }
}

// The request frame with the message body's lines: one warn, one strong,
// each under its own bubble, and none under the everyday line.
Future<void> _expectRiskLines(WidgetTester tester) async {
  await pumpFrames(tester, frames: 10);
  expect(find.byType(ChatRequestBar), findsOneWidget, reason: 'the request bar is not in the composer\'s place');
  final lines = find.byType(MessageRiskLine);
  expect(lines, findsNWidgets(2), reason: 'a warn and a strong line, nothing under the everyday line');
  final levels = tester.widgetList<MessageRiskLine>(lines).map((line) => line.risk);
  expect(levels, unorderedEquals(const [
    MessageRisk(level: RiskLevel.warn, reason: RiskReason.asksForMoney),
    MessageRisk(level: RiskLevel.strong, reason: RiskReason.asksForCode),
  ]));
  expect(find.text(_en.riskLineMoney), findsOneWidget);
  expect(find.text(_en.riskLineCode), findsOneWidget);
}

// The request frame with one warn line, the transfer code's, under the ask
// and none under the everyday line.
Future<void> _expectTransferCodeLine(WidgetTester tester) async {
  await pumpFrames(tester, frames: 10);
  expect(find.byType(ChatRequestBar), findsOneWidget, reason: 'the request bar is not in the composer\'s place');
  final line = find.byType(MessageRiskLine);
  expect(line, findsOneWidget, reason: 'one warn line, nothing under the everyday line');
  expect(tester.widget<MessageRiskLine>(line).risk,
      const MessageRisk(level: RiskLevel.warn, reason: RiskReason.asksForTransferCode));
  expect(find.text(_en.riskLineTransferCode), findsOneWidget);
}

Future<void> _expectGroupRequest(WidgetTester tester) async {
  await pumpFrames(tester, frames: 6);
  expect(find.byType(ChatRequestBar), findsOneWidget, reason: 'the request bar is not in the composer\'s place');
  for (final label in [_en.chatRequestLeave, _en.chatRequestAccept]) {
    expect(find.descendant(of: find.byType(ChatRequestBar), matching: find.text(label)), findsOneWidget);
  }
}

Future<void> _expectLookalike(WidgetTester tester) async {
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.chatLookalikeTitle('Sam Rivera')), findsOneWidget, reason: 'the look-alike warning is not up');
  expect(find.byType(ChatComposerBar), findsOneWidget, reason: 'the chat was accepted');
}

// Before Accept: the warning, and under it the request bar, whose Accept is
// as plain as Block and Report.
Future<void> _expectLookalikeRequest(WidgetTester tester) async {
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.chatLookalikeTitle('Sam Rivera')), findsOneWidget, reason: 'the look-alike warning is not up');
  expect(find.byType(ChatRequestBar), findsOneWidget, reason: 'the request bar is not in the composer\'s place');
  expect(tester.widget(find.byKey(const ValueKey('request-accept'))), isA<TextButton>(),
      reason: 'Accept is filled under the warning');
}

Future<void> _expectClaim(WidgetTester tester) async {
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.chatClaimTitle), findsOneWidget, reason: 'the claim banner is not up');
  expect(chatWarningActions(), findsOneWidget, reason: 'the claim banner has no Verify');
}

// Under the identity notice, whose Review is the chat's one action, the
// claim keeps its title and loses its Verify.
Future<void> _expectClaimUnderIdentity(WidgetTester tester) async {
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.chatClaimTitle), findsOneWidget, reason: 'the claim banner is not up');
  expect(find.text(_en.chatIdentityChangedTitle), findsOneWidget, reason: 'the identity notice is not up');
  expect(find.widgetWithText(TextButton, _en.chatIdentityChangedReview), findsOneWidget);
  expect(find.widgetWithText(TextButton, _en.chatVerifyAction), findsNothing, reason: 'two banner actions');
}

Future<void> _expectNudge(WidgetTester tester) async {
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.chatVerifyNudge('Sam Rivera')), findsOneWidget, reason: 'the nudge is not up');
}

// The claim banner's action opens the sheet, not the safety number page.
Future<void> _openHowToCheck(WidgetTester tester) async {
  await _expectClaim(tester);
  await tester.tap(find.widgetWithText(TextButton, _en.chatHowToCheckAction));
  await pumpFrames(tester, frames: 6);
  expect(find.byType(HowToCheckSheet), findsOneWidget, reason: 'How to check did not open its sheet');
}

// The safety number is derived on a background isolate, which only real
// time moves forward.
Future<void> _awaitNumber(WidgetTester tester) async {
  final loading = find.byKey(SafetyNumbersScreen.loadingKey);
  for (var i = 0; i < 250 && loading.evaluate().isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  expect(loading, findsNothing, reason: 'the safety number never loaded');
  await pumpFrames(tester, frames: 3);
}

// The claimant is new and their chat holds a claim: the dialog says a sent
// code proves nothing and waits for its box.
Future<void> _openCarefulVerify(WidgetTester tester) async {
  await _awaitNumber(tester);
  final mark = find.text(_en.safetyNumbersMarkVerified);
  await tester.dragUntilVisible(mark, find.byType(Scrollable).last, const Offset(0, -200));
  await tester.tap(mark);
  await pumpFrames(tester, frames: 6);
  expect(find.byType(SafetyVerifyConfirmDialog), findsOneWidget, reason: 'Mark as verified did not ask');
  expect(find.text(_en.safetyVerifyCareful), findsOneWidget, reason: 'the dialog is not the careful one');
}

// Sam is saved and known: no box, and Mark as verified is on once the
// dialog has opened and its hold is over.
Future<void> _openPlainVerify(WidgetTester tester) async {
  await _awaitNumber(tester);
  final mark = find.text(_en.safetyNumbersMarkVerified);
  await tester.dragUntilVisible(mark, find.byType(Scrollable).last, const Offset(0, -200));
  await tester.tap(mark);
  // Past the hold, and the colour the button fades to once it is on.
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.safetyVerifyConfirmBody('Sam Rivera')), findsOneWidget, reason: 'the dialog is not the plain one');
  expect(find.byKey(SafetyVerifyConfirmDialog.affirmKey), findsNothing);
  final confirm = tester.widget<TextButton>(find.byKey(SafetyVerifyConfirmDialog.confirmKey));
  expect(confirm.onPressed, isNotNull, reason: 'Mark as verified is still held');
}

Future<void> _openReverify(WidgetTester tester) async {
  await _awaitNumber(tester);
  final reverify = find.text(_en.safetyNumbersReVerify);
  await tester.dragUntilVisible(reverify, find.byType(Scrollable).last, const Offset(0, -200));
  await tester.tap(reverify);
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.safetyNumbersReverifyDialogTitle), findsOneWidget, reason: 'the re-verify dialog did not open');
}

// A pasted move code, as "Copy code" copies it: refused, with its line.
Future<void> _refuseMoveCode(WidgetTester tester) async {
  await pumpFrames(tester, frames: 6);
  final field = find.descendant(of: find.byType(ChatComposerBar), matching: find.byType(TextField));
  await tester.enterText(
      field, 'VEIL_TRANSFER::8b6f0c1e-2d3a-4f5b-9c7d-1e2f3a4b5c6d::c47d2e19-8a3b-4f60-b915-2e7a0d6c3f84');
  await pumpFrames(tester, frames: 2);
  await tester.tap(find.byType(SendButton));
  await pumpFrames(tester, frames: 4);
  expect(find.text(_en.chatTransferCodeRefused), findsOneWidget, reason: 'the move code was not refused');
}

// What Approve asks first, over the screen with the code and its line.
Future<void> _openInHand(WidgetTester tester) async {
  await pumpFrames(tester, frames: 4);
  expect(find.text(_en.deviceTransferOldNeverShare), findsOneWidget, reason: 'the code has no line about sharing it');
  unawaited(confirmTransferApproval(tester.element(find.byType(DeviceTransferScreen)), fingerprint: ''));
  await pumpFrames(tester, frames: 8);
  expect(find.text(_en.deviceTransferInHandTitle), findsOneWidget, reason: 'Approve did not ask about the phone');
}
