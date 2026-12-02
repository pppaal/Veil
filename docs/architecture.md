# Veil architecture overview

## Core stance

Veil is device-centric. Private key material lives on the device. The backend acts as:

- a handle directory
- a public key bundle directory
- an encrypted envelope relay
- an encrypted attachment metadata store
- a device transfer coordinator

The backend must never become a plaintext message processor.

## Monorepo layout

- `apps/mobile`: Flutter application
- `apps/api`: NestJS API and WebSocket gateway
- `packages/shared`: crypto/domain abstractions and safe utility code
- `packages/contracts`: typed API contracts
- `infra/docker`: local infra
- `docs`: design and security documentation

## Mobile architecture

- `CryptoEngine` abstraction with a production adapter (`LibCryptoAdapter`: X25519+AES-256-GCM+Ed25519)
- secure device secret references via `flutter_secure_storage`
- local app lock hooks via `local_auth`
- local cache definitions via Drift/SQLite
- feature-oriented screens: onboarding, chat, contacts, transfer, settings, reactions, and profile
- a build that sends and receives text, photos and files, reactions and the notices around them, and has no screen or route for anything it cannot do end to end (calls, voice messages, a sticker picker, stories, an assistant); a voice message a web client sent is shown as what it is, with a line saying this version cannot open it

### Layers (`apps/mobile/lib/src`)

- `core/`: platform, crypto, network, storage and the shared domain models (`core/domain`: conversations, messages, search). Core imports nothing from `features/` or `app/`, not even as a re-export; `scripts/crypto-architecture-check.mjs` enforces it. The router lives in `app/router`.
- `core/di/core_providers.dart`: providers for storage, crypto (bootstrapped through the adapter registry), realtime, notifications and app lock.
- `features/`: one directory per feature, each with its own data providers (messenger, device transfer, attachments, privacy preferences).
- `app/`: composition: the session controller and its providers (`app/session`), the router (`app/router`) and the theme provider. `app/app_state.dart` is a re-export barrel and declares nothing.
- `AppSessionController.refreshSession` runs inside the API client's token-refresh gate, so concurrent 401s share one attempt. A refresh that gets no answer (network, timeout, 5xx) keeps the refresh token for the next try. One the relay refuses (401: a rotation answer lost on the way, refresh state the relay lost, 31 days unused) is followed by a fresh login with the device auth key over the relay's challenge, as a new device logs in. `device_not_active`, or a challenge that finds no active device for this handle (revoked, account deleted), signs the device out as anywhere else, which ends every retry. A renewed token pair is stored in one queue with the sign-out's delete, so a sign-out that begins meanwhile leaves no token behind.
- `AppSessionController` signs the step-up proofs the relay requires for irreversible requests with the device auth key (`core/security/device_step_up.dart`): account deletion and revoking this device over a fresh challenge, and, through `DeviceTransferController`, the old device's transfer approval over the claimant fingerprint the relay holds. Local state is wiped only once the relay did the deletion or revocation, or says the device is no longer active. On the new device of a transfer the claim, and then the relay's completion, stay in the keystore until the first login succeeds: `/device-transfer/complete` is retried after a network failure or a 5xx, polled while the old device has not approved, and stopped by any other refusal without dropping the keys. Whether the relay committed is the relay's to say, not this device's: the claim records that a `/complete` went out before sending it, and only an answer showing the relay did not commit clears that. A claim the relay committed (its login not finished) or may have committed (an unanswered `/complete`) resumes on the next start, stays completable on the transfer screen however long ago the claim window closed, and is never replaced by a new claim; the relay answers a committed transfer with the same completion at any age, and only its `transfer_session_inactive` ends the claim and shows it as expired. The claim window alone expires only a claim with no `/complete` left unanswered, which the relay cannot have committed. A claim is never sent twice for the same session (the relay would end the session), and a completion asked for while the same claim is still being completed joins that run.

### Messenger

`VeilMessengerController` is a facade of at most 400 lines with the public API the screens use. It delegates to the services under `features/conversations/data/messenger/` (each at most 450 lines), which `MessengerServices` wires together:

- `MessengerStateStore` holds conversations, loaded messages and paging, and asks for one listener notification per microtask however many changes a step makes.
- `MessengerPersistence` writes that state to the encrypted cache through one serialized queue: changes only mark what changed, and a flush 100 ms after the last change (at most 1 s), on app pause or on dispose writes the rows that differ from what it last wrote. Outbox records are queued at once, without waiting for a flush, and land behind any write already in the queue. Only rows that reached a database count as written: a failed write, or one that found no database (an iOS launch before first unlock), leaves its conversations to the next flush, which writes them whole. A wipe (sign-out, device wipe, revocation) drops everything the writer still holds, and it writes nothing more until the next identity starts it over (a sign-out does not); `CacheHandle` makes the wipe wait for any write already under way. Relay results that arrive after the identity they were fetched for signed out or changed (a conversation list or history page still on its way) are dropped: `MessengerSessionContext.generation` changes with the identity, so they reach neither the next identity's state nor its cache. Local notices are written at once, not on the debounced flush, because the event behind one is not raised again after a restart. So are the session and bundle a 1:1 conversation records, outbound or inbound (lost, the next send would ask the directory again and claim another of the peer's one-time prekeys), and an acknowledged send: its relayed copy is written before its outbox record is deleted, so a crash in between leaves the message in one table or the other. The cache is read back at start in one joined query.
- `ConversationCryptoRouter` and `PeerSessionResolver` route every encrypt and decrypt (Sender Keys groups through the group engine, everything else pairwise under the identity pins); `IdentityChangeService` handles approving and declining identity changes. A 1:1 not bound to its peer yet whose listed handle no honest server issues, is the user's own handle on another account, or is one the device bound to another account, is held (`ConversationPeerBindings.holdFor`, docs/crypto-envelope-spec.md "Identity trust"): nothing opens, is pinned or is sealed until the user acknowledges the account.
- `OutboxService`, `AttachmentTransferService`, `ConversationSyncService`, `RealtimeEventRouter` (typed dispatch over `RealtimeEvent.tryParse`), `ReceiptService`, `ReactionService` and `MessageSearchService` each own one concern. The typed dispatch drops an event that lacks a field the API always sends (`typing.stop` without `userId` and `handle`, `conversation.sync` with an unknown `reason`, `presence.update` without `updatedAt`, `group.epoch.bumped` without `reason` and `userId`); only receipts accept a missing `userId`. This is a deliberate tightening over the untyped handlers it replaced and matches what `apps/api` emits.
- `MessageContentService` holds every message's plaintext: each inbound frame is decrypted once, and its opened content is stored before the engine commits the ratchet step that spends the key (a `BeforeCommit` hook threaded through the router, the pairwise cipher and the Sender Keys engine). A decrypt whose content or state could not be stored commits nothing and is retried on the next read. Opened content is bound to the conversation and sender device it was opened under (or written by, for this device's own text); a message the relay later lists under another sender or conversation reads as failed, and nothing is decrypted again or replaced. Content stored before cache schema 11 has no sender recorded and is bound by its conversation only, so inside one 1:1 a relay can still relabel such an older message of the user's as the peer's. Merges keep the sender and conversation a message id was first seen with, a history page keeps only frames sealed for that conversation, and an ack must echo the message just sent. A pairwise frame under this device's own id is never opened. A frame refused only because it is more than 200 keys ahead waits (non-final) and is retried after each history page; a refresh pages up to 2000 messages back.
- `ConversationSyncService` pages a refresh back to the history the device already holds: the newest message a history page brought in, or one the cache held opened at start. A frame that only arrived live, or as the ack of the device's own send, never ends the paging, so a live frame or a reply that beats the resync does not leave the backlog behind it unfetched and unreadable. With nothing held (a first contact, or a chat whose rows all expired) it pages back as far as one refresh may (2000 messages). The cache does not record how a row arrived, so two cases still end the paging early after a restart: a reply acked just before the app stopped, ahead of that resync, and a live frame that opened (within 200 keys) and was cached before the resync finished. The backlog behind such a row then comes with loading older history; a gap before it that its stored skipped keys open shows only there. It also announces every member the relay's list adds to or removes from a group (`group.member_added`, `group.member_removed` notices), against the member set this device last showed, which is kept in the keystore beside the 1:1 peer bindings; a group's first listing only records it. Each change is numbered by the device, never by the relay's epoch, so a member the relay removes and adds back without moving the epoch is announced each time; the number is kept with the member set, so a change found again after a crash is not announced twice. The notice names it `n<number>`, apart from the epoch-keyed ids of earlier builds. An unreadable member record is replaced at the next listing, which then only records the groups.
- `RealtimeEventRouter` reconnects by itself after the relay closes the socket (it does so when the access token expires, and socket.io does not reconnect after a server disconnect): it asks the shared token-refresh gate for a fresh token and reconnects with backoff from 1 s to 60 s. A refresh that fails while the session is still signed in is tried again on the same backoff; the tries end when the session signs out.
- `OutboxService` keeps retrying, with backoff up to 30 s, a send that got no response at all (offline, timed out, or a blob upload that stalled or lost its connection) or a gateway's answer for a relay that is down (502, 503, 504, 520-524, 530: Caddy during a restart, Cloudflare while the tunnel or the home server is down). The five-attempt budget counts every other failed attempt: an answer from the relay, a failure on the phone itself, and any answer from the storage to a blob upload, a gateway's included (`PendingMessageRecord.answeredFailures`, schema 14); the backoff grows with every attempt (`retryCount`). A failed message is only sent again on a person's action (a tap on retry, or its chat sent again once an identity change or a held account is answered), and that starts both counts again from zero. Disappearing-message expiries are stamped, and checked, on the relay's clock as the `Date` header reports it, corrected by at most an hour (`ServerClock.boundedNow`); the chat, the conversation list and the expiry labels read the same clock (`VeilMessengerController.expiryNow`), never the device clock.
- `ReadStateService` keeps one read mark per chat and works each unread count out from it and the loaded messages; it moves the mark while a chat is on screen and sends the read receipt, none from a held chat or a blocked 1:1 (`apps/mobile/README.md`, "Unread counts"). `AttachmentMediaService` fetches, checks and decrypts received photos and files: blobs stay sealed on disk under random names (`MediaBlobStore`, indexed in the encrypted database), and decrypted photo bytes stay in memory and go on lock. To open or save a file, or to save a photo, it is decrypted into a short-lived plaintext copy under `veil_open/`, deleted as [attachment-flow.md](attachment-flow.md) describes (an Android copy opened in another app outlives the lock). The outbox drains each conversation on its own, so an upload in one chat holds back only that chat's later messages; within a chat, messages go in the order they were queued, and each queued record carries a queue number (`PendingMessageRecord.queueOrder`, schema 13) so that order survives a restart (DateTime columns keep whole seconds, so two messages queued in the same second would otherwise tie).
- `PresenceTypingService` is a notifier of its own with a clear timer per conversation, so typing in one chat does not rebuild another.
- `DisappearingMessagesService` arms one one-shot timer for the next expiry; nothing ticks while nothing is due. That timer runs on the monotonic clock, which stops while the device sleeps, so the messenger also reconciles expiry when the app resumes.

## API architecture

- NestJS modules by domain: `AuthModule`, `UsersModule`, `DevicesModule`, `ConversationsModule`, `MessagesModule`, `AttachmentsModule`, `RealtimeModule`, `DeviceTransferModule`, `GroupsModule`, `ContactsModule`, `ProfileModule`, `CallsModule`, `StoriesModule`, `ChannelsModule`, `SafetyModule`
- Prisma schema for all core entities
- challenge/verify device auth instead of password auth
- rate limiting (global 60/min + per-route tightening on auth, message send, attachment tickets, abuse reports), DTO validation, structured logging with PII redaction, request-ID propagation
- WebSocket gateway for delivery/read/presence/sync events
- periodic cron (10 min) that hard-deletes globally expired messages so idle conversations don't retain past-TTL rows

## Data boundary

The server handles:

- ciphertext-like blobs
- nonces
- opaque attachment metadata
- receipts
- timestamps
- public key bundles

The server must not handle:

- plaintext message bodies
- attachment plaintext
- device private keys
- admin decryption utilities

## Conversation types

- `direct`: one-to-one with strict recipient validation
- `group`: multi-member with server fan-out, optional `recipientUserId`
- `channel`: broadcast (planned)

## Privacy-aligned message features

- **Disappearing messages**: per-conversation default TTL (seconds) stored on `Conversation.disappearingTimerSeconds`. Client stamps `expiresAt` on each outgoing message; server enforces as an upper bound and lazily prunes on read. A global cron sweeps idle conversations every 10 minutes. `conversation.timer.changed` fans out to every member so multi-device stays in sync.
- **View-once messages**: `Message.viewOnce` flag. When any non-sender member marks read, server hard-deletes the row and broadcasts `message.consumed` so every member drops the ciphertext from local cache.
- **User blocks**: bidirectional check on `createDirect` (returns `NotFound`, which tells the blocked user nothing), on the handle lookups `GET /users/:handle`, `GET /keys/:handle` and the legacy prekey claim (answered exactly like an unknown handle, with no prekey claimed), and on `sendMessage` (returns `peer_unreachable`, which does reveal the block inside an existing direct conversation). Block state applies to direct conversations; groups expect block-by-removal.
- **Conversation mutes**: `ConversationMute` row suppresses push wake while leaving realtime + persistence untouched, so other devices stay in sync. Optional `mutedUntil` auto-unmutes.
- **Abuse reports**: reporter files to `AbuseReport` table with a tight throttle (6/min) so the moderation queue can't be weaponized as a DoS against a target.

## No backup

The app has no backup and no recovery path: message history lives only on the device that received it, and a lost device is unrecoverable by design (see `docs/no-recovery.md`). `scripts/crypto-architecture-check.mjs` fails if a `core/backup` module appears.

## Crypto seam

The production system uses `LibCryptoAdapter` (X25519+AES-256-GCM). The important design constraint is the boundary:

- `CryptoEngine` owns message encryption/decryption
- attachment key wrapping is abstracted
- contracts preserve envelope semantics (`veil-envelope-v1`)
- the adapter can be upgraded without redesigning routes, storage, or UI flows
- external cryptographic audit is required before production claim
