# OTF Security Lab application: Veil (draft)

A draft application to the Open Technology Fund (OTF) **Security Lab** for a
free, independent security audit of Veil's encryption. The answers in
"Application answers" are ready to paste once you fill the placeholders in
square brackets. Lines that start with "Note:" are for you; do not paste
them.

Why this matters: a production Veil server refuses to boot until
`VEIL_AUDITED_CRYPTO_ATTESTED=true` is set and `VEIL_AUDIT_REPORT_SHA256`
holds the SHA-256 of a signed external audit report. Until a real audit is
done, every Veil server runs in development (test) mode. A paid audit costs
tens to hundreds of thousands of dollars
([external-audit-firm-shortlist.md](external-audit-firm-shortlist.md)).
OTF's Security Lab pays for audits of open-source projects that matter for
internet freedom.

Checked on 2026-12-03. The OTF sites (www.opentech.fund, docs.opentech.fund)
could not be opened when this draft was written, so the facts below come from
search results that quote those pages. Open the live form and
compare it with this draft before you submit. Sources are listed at the end.

---

## 1. Which OTF program, and what it asks

**Use the Security Lab** (it was called the Red Team Lab). It pays outside
security firms for software audits, help with known security problems, and
architecture and design reviews. It audits projects OTF funds, and also
projects OTF does not fund "but are otherwise relevant to internet freedom",
which is Veil's case. You apply with a short online form at
<https://apply.opentech.fund/security-lab/>.

How it works, as OTF describes it:

- OTF matches the project with one of its partner firms. The form asks for a
  preferred firm, but a match is not guaranteed.
- The firm scopes the work and OTF approves it before it starts.
- No OTF page this check could reach says how big an engagement is or how
  long it takes. A search summary said the form gives an estimate in hours
  and months, but no OTF page confirmed it, so read it on the live form or
  ask OTF. Your technical contact must be available to the firm for the
  whole engagement.
- Findings are published after a responsible disclosure period, so you can
  fix what the audit finds first. Veil plans to publish its report anyway.
- Questions, or the form is closed: OTF's guidebook names
  security_lab@opentech.fund as the Security Lab's contact address.

**The Internet Freedom Fund (IFF) is a different program.** It pays for
project work, not only audits, and starts with a concept note. OTF says it
answers concept notes in about 6 to 8 weeks and reviews them once a month.
Technology projects it funds must agree to a code audit arranged by OTF. Use
it later if you need money for work such as an iPhone build or translations.
Section 3 has material for a concept note.

**What OTF requires, and where Veil stands:**

| Requirement | Veil |
| --- | --- |
| Open source. OTF says all projects it supports are open source. | Yes: AGPL-3.0-only ([LICENSE](../LICENSE)). |
| Relevant to internet freedom. OTF's mission is people facing repressive surveillance, censorship or other digital repression. | The design fits (no phone number, no message text on the server, no backup). The gap: no users in such places today, and the interface is English only. Section 2 says so plainly. |
| Applicant 18 or older. | [Confirm.] |
| OTF cannot support applicants in countries under US trade restrictions or export sanctions (OFAC). | [Country]: check it is not on the OFAC list. |
| A technical contact who can work with the firm. | [Your name], for the whole engagement (length: see the live form). |

**Length limits:** none found in the pages that could be read. Keep each
answer short; the answers below are.

**Review time:** OTF publishes no answer time for the Security Lab that this
check found (the 6 to 8 weeks above is for IFF concept notes).

**OTF's own funding:** OTF's US government funding was withheld in 2025 and
OTF went to court (Open Technology Fund v. Lake, D.D.C. 1:25-cv-00840).
Before you apply, check opentech.fund for any notice that a program is
paused.

---

## 2. Application answers

Note: the headings follow the questions the Security Lab form is reported to
ask. The live form may word or order them differently; match by meaning.

### Project name

Veil

### Your name

[Your name]

Note: use the name you will sign emails with. No OTF page this check could
reach says whether a name other than your legal name is accepted; if you want
to use one, ask security_lab@opentech.fund before you apply.

### Email

[Contact email]

Second email, if the form asks: [Second contact email]

### Are you proposing a security audit for your own project, or another project?

My own project.

### Has the project received OTF support before?

[No. Change this if you or Veil have had OTF support.]

### Project description

Veil is an open-source, end-to-end encrypted messenger. You sign up with a
handle, not a phone number or email. The server stores messages only in
encrypted form and cannot read them, and there is no backup and no account
recovery, so a lost phone means a lost account.

There is an Android app and a web client. Both use the same protocol: X3DH
with signed and one-time prekeys, then a Double Ratchet with AES-256-GCM
(X25519, Ed25519, HKDF-SHA256). Users check who they are talking to by
comparing safety numbers. The Android app also warns about common scam and
impersonation messages. These warnings come from fixed rules that run on
the phone and send nothing to the server.

The encryption has not been audited. The server is built so that it cannot
run in production mode until an external audit report is attested, so today
it runs only in development (test) mode, for testers the maintainer invites.

Code: <https://github.com/pppaal/Veil>

### Why is this project important for internet freedom?

Most widely used messengers tie an account to a phone number. Where SIM
cards must be registered with an ID, that number links the account to a
legal identity for anyone who can compel the messenger and the phone
company. Veil needs no phone number or email.

Veil is also built so that a seized or compelled server gives up as little
as possible:

- Message text, reactions and photos are stored only as ciphertext, and are
  deleted after 30 days at most by default, delivered or not.
- Display names, profile text and the names users give their contacts are
  not stored on the server at all.
- There is no backup, so there is no copy of anyone's messages in a cloud
  account to demand.
- There is no account recovery and no password reset, so nobody can take
  over an account through a recovery flow or a support desk.
- Moving an account to a new phone needs the old phone, and the old phone
  signs the approval.
- The list of everything the server stores is generated from the database
  schema on every change
  ([server-data-inventory.md](server-data-inventory.md)).

People at risk are also targeted by impersonation: an account that claims
to be a family member on a new phone, or a handle one letter off a contact's.
The Android app holds chats from unknown accounts as message requests (no
read receipts, typing indicators or automatic downloads until accepted) and
warns about look-alike handles and common scam messages, without sending
anything to the server.

None of this can be offered to people at risk until someone independent has
checked the encryption. That check is what we are asking for. The code is
AGPL-licensed, so anyone who runs a changed Veil server as a service must
offer its users the changed source.

What Veil does not do yet, so nobody is misled:

- The server still sees who talks to whom and when (sealed sender is not
  implemented), and group and channel names, their descriptions and device
  labels are stored readable.
- The interface is English only. The scam rules read English and Korean
  messages.
- There is no iPhone build yet, and the Android test build has no push
  notifications.
- Veil has no users in repressive places today. [If you know people or
  groups who need this, say who they are and where, in general terms and
  only with their consent.]

### What should the audit focus on?

In priority order, with the code for each.

1. **Protocol v2 on both clients** against the normative spec
   [crypto-envelope-spec.md](crypto-envelope-spec.md): mobile (Dart,
   `apps/mobile/lib/src/core/crypto/`) and web (WebCrypto,
   `apps/web-demo/src/crypto/`). Both must match the known-answer vectors in
   `packages/shared/test-vectors/crypto-kat.json`, which an independent
   node:crypto implementation (`scripts/crypto-test-vectors.mjs`) also
   reproduces.
2. **The identity-trust layer**: trust-on-first-use key pins, handling of a
   changed identity key, and safety numbers
   (`apps/mobile/lib/src/features/conversations/data/messenger/`,
   `apps/web-demo/src/crypto/pins.js`,
   `apps/web-demo/src/domain/peer-bindings.js`).
3. **Sender Keys for groups on mobile**
   ([group-sender-keys-design.md](group-sender-keys-design.md)).
4. **The key directory and group key relay on the server**
   (`apps/api/src/modules/prekeys`, `apps/api/src/modules/groups`).
5. **Sign-in, device-signed approvals and account moves**
   (`apps/api/src/modules/auth`, `apps/api/src/modules/device-transfer`).
6. **Message routing on the server** (`apps/api/src/modules/messages`).

If the engagement cannot cover all six, we suggest starting with items 1 and
2 and letting the firm tell us what else fits.

Not in scope for this request: app store packaging, TLS between the apps and
the server, the call-signalling relay on the server (neither app places
calls), and the sealed-sender design, which is being revised and is not
implemented. The request for quotes we send to paid audit firms adds a
spec-only review of that sealed-sender revision as a seventh item; this
request leaves it out.

The documents and code paths handed to the firm are listed in
`scripts/audit-scope.mjs`. That list also carries background documents
outside the six items, such as the sealed-sender design and a superseded
envelope spec that was never implemented. `pnpm audit:handoff` builds a
bundle that copies those documents and lists the code paths, which the firm
reviews in a clone of the repository at the audit commit.
[external-security-review-packet.md](external-security-review-packet.md)
lists the questions the review should answer.

### Links to documentation and code

- Code: <https://github.com/pppaal/Veil> (audit commit: [commit SHA], tag:
  [tag])
- Review packet:
  [external-security-review-packet.md](external-security-review-packet.md)
- Protocol spec: [crypto-envelope-spec.md](crypto-envelope-spec.md)
- Where each cryptographic operation happens:
  [security/crypto-surfaces.md](security/crypto-surfaces.md)
- Threat model: [threat-model.md](threat-model.md)
- What the server keeps and for how long:
  [metadata-retention.md](metadata-retention.md)
- Why there is no recovery: [no-recovery.md](no-recovery.md)

Note: in the form, use full GitHub links
(`https://github.com/pppaal/Veil/blob/[commit SHA]/docs/...`), not the
relative links above.

### Preferred vendor

No preference. [Or name one firm from
[external-audit-firm-shortlist.md](external-audit-firm-shortlist.md) and say
why.]

### Do you have an ideal timeline?

We can start as soon as a firm is matched. The code for the audit will be
frozen at one commit ([commit SHA]) when we submit, and the technical contact
can give the firm [hours per week] hours a week during the engagement. We
will fix findings during the disclosure period and ask the firm to check the
fixes.

[If you have a deadline, say it and why.]

### Technical contact

[Contact email]

Note: if the form asks you to confirm that you can coordinate with the firm,
answer yes only if you can.

---

## 3. Background for longer questions

Use these if the form, OTF staff or a later IFF concept note ask for more.

### What is done

- The Android app and the web client both implement protocol v2. A test in
  `apps/mobile/test/interop/` has the two clients exchange real messages in
  both directions. Both clients pad every message to a size bucket before
  encrypting it.
- New groups on Android use Sender Keys: a member removed from a group
  cannot read later messages. Groups made by older versions keep one shared
  key. The web client does not take part in groups under protocol v2.
- Safety numbers, and a confirm dialog before an account is marked
  verified. For a new or changed account it warns that a code someone sends
  cannot prove who they are.
- Message requests, scam and look-alike warnings: fixed rules on the phone
  that send nothing ([apps/mobile/README.md](../apps/mobile/README.md#message-requests-and-scam-warnings),
  limits in [threat-model.md](threat-model.md)).
- Approving an account move, deleting the account, and removing this phone
  or the account's last device each need a signature by the device's own
  key.
- The phone's local message store is an encrypted database with a key held
  in the phone's secure storage
  ([mobile-device-security.md](mobile-device-security.md)).
- CI on every push: `scripts/policy-check.mjs` fails a change that adds a
  recovery flow, an admin message viewer or message text in push payloads;
  `scripts/schema-privacy-check.mjs` fails a database field without a
  privacy note; `scripts/claims-check.mjs` fails a public privacy claim
  without a test or check behind it.
- Android test builds come from GitHub Actions and can be signed with the
  maintainer's beta key ([android-beta-today.md](android-beta-today.md)).
  There are guides for running a test server on a rented server
  ([vps-beta.md](vps-beta.md)) and for putting the app on Google Play
  ([play-store-release.md](play-store-release.md)). Every such server runs
  in development (test) mode until the audit.

### What is not done

- **No external audit** of the encryption. This application asks for one.
- **No iPhone build yet.** The Flutter project has an iOS target, but there
  is no iPhone app to install.
- No push notifications in the Android test build.
- Sealed sender: the current design does not hide the sender from the
  server and is being revised
  ([sealed-sender-design.md](sealed-sender-design.md)).
- Group and channel names, descriptions and device labels are still stored
  readable on the server.
- The interface is English only.

### Who it is for

People who need to message without handing over a phone number or email;
people targeted by impersonation scams ("it's me, new phone"); and small
groups who want to run their own server. The server is open source and runs
with Docker Compose on a PC or a small VPS; each app build points at one
server.

Today Veil is a private test with [number] testers the maintainer invited.
It has no public users.

Note: the Google Play guide ends with a public release after a closed test.
If Veil is already public on Google Play when you submit, change this
paragraph, the first risk below and the sentence about invited testers at
the end of the project description in section 2 to say so.

[Add who you actually know needs this, and where. Do not name people or
organizations without their consent.]

### Similar projects

Signal is the closest in protocol and uses a phone number to register.
Session and Briar also need no phone number; Session runs on a network of
community nodes and Briar sends messages directly between phones. Veil uses
one relay server that keeps only ciphertext, and adds message requests and
on-phone scam and impersonation warnings.

Note: check this paragraph against those projects' own pages before you
send it.

### Risks

- **People trusting unaudited encryption.** Today Veil reaches only testers
  the maintainer invites. The guides and the app's Security screen say the
  encryption is not audited, the store listing must not say it is, and a
  production server refuses to boot without an attested audit report.
- **The audit finds serious problems.** That is the point of asking. Fixing
  them takes the maintainer's time: [hours per week available].
- **Metadata.** The server sees who is in which conversation, who sent each
  message, when it arrived and when it was read. A compelled operator can
  hand over what it still holds; how long each kind is kept is in
  [metadata-retention.md](metadata-retention.md).
- **Lost phone, lost account.** This is by design and is said before an
  account is made.
- **The scam rules can be dodged** (text in a photo, new spellings, a slow
  con). A message with no warning can still be a scam.
- **One maintainer.** [Say how many people work on Veil and what happens if
  you stop.]
- **Misuse.** Users can block and report; reports carry no message text.
  The operator runbook is [ops/abuse-triage.md](ops/abuse-triage.md).

### Team and funding

- [Your name]: [one-line background]. [Hours per week on Veil.]
- Other contributors: [names with consent, or "none"].
- Funding received so far: [none, or list it].
- Location: [Country].

### Timeline

- [Date]: submit this application; freeze the audit commit ([commit SHA])
  and tag it ([tag]).
- In parallel: ask firms for quotes for a paid audit
  ([audit-rfp-email-en.md](audit-rfp-email-en.md)).
- If OTF accepts: OTF matches a firm, the firm scopes the work, OTF
  approves it, and the audit runs. [Time to the final report, from the live
  form or from OTF.]
- After the report: fix findings, have the firm check the fixes, publish the
  report after the disclosure period.
- Only after that: set the production attestation, so Veil servers can run
  in production mode.

---

## 4. How to submit

1. **Read the current pages.** Open <https://www.opentech.fund/labs/security-lab/>
   and check that the Security Lab is open and the eligibility rules have not
   changed. Check for any notice that OTF has paused applications. If the
   form is closed or a rule is unclear, write to the Security Lab's contact
   address, security_lab@opentech.fund, before you do anything else.
2. **Freeze the audit commit.** Pick a commit with a green CI run on `main`,
   tag it, and put its SHA and tag in every [commit SHA] and [tag] above.
3. **Build the bundle.** Run `pnpm audit:handoff` at that commit. It writes
   `artifacts/veil-audit-handoff-<sha>.tar.gz` with the docs, the review
   manifest and the findings template. Keep it ready for the firm; the form
   only needs links.
4. **Fill every placeholder** in sections 2 and 3 ([Your name], [Contact
   email], [Country], [hours per week], [number], [Date], and the rest), and
   check none is left before you paste. Do the two checks in the section 1
   table (age and country). Remove every "Note:" line.
5. **Apply** at <https://apply.opentech.fund/security-lab/>. Answer "my own
   project". Paste each answer into the matching box.
6. **Prepare for the engagement.** The technical contact must be able to
   answer the firm's questions for the whole engagement; read on the live
   form how long OTF expects it to take. Have the repository public (or give
   the firm access) at the tagged commit.
7. **What happens next.** OTF reviews the request. If it accepts, OTF
   matches a partner firm, the firm scopes the work, OTF approves it, and the
   audit runs. Record each finding in
   [external-review-remediation-tracker.md](external-review-remediation-tracker.md),
   fix it, and attach the retest. The report is published after the
   disclosure period.
8. **Keep the paid path going.** Send the RFP in
   [audit-rfp-email-en.md](audit-rfp-email-en.md) to firms on the
   [shortlist](external-audit-firm-shortlist.md) at the same time. Tell each
   firm that you have applied to OTF, and tell OTF if a paid audit starts,
   so the same work is not paid for twice.
9. **Only after a real audit** with fixed findings: set
   `VEIL_AUDITED_CRYPTO_ATTESTED=true` and `VEIL_AUDIT_REPORT_SHA256` to the
   SHA-256 of the signed report. Never set them for any other reason.

---

## Sources

Checked 2026-12-03 through search results; the pages themselves could not be
opened when this draft was written.

- Security Lab page: <https://www.opentech.fund/labs/security-lab/>
- Security Lab application form: <https://apply.opentech.fund/security-lab/>
- Applicant guidebook, Security Lab (eligibility, publication after
  disclosure, the security_lab@opentech.fund contact):
  <https://docs.opentech.fund/otf-application-guidebook/our-labs/security-lab>
- Security Lab request for proposals (firms scope the work, OTF approves):
  <https://www.opentech.fund/news/request-for-proposals-security-lab/>
- Internet Freedom Fund (concept notes, 6 to 8 weeks):
  <https://www.opentech.fund/funds/internet-freedom-fund/>
- Concept note guide:
  <https://docs.opentech.fund/otf-application-guidebook/appendix-i-concept-note-guide>
- Eligibility (18 or older, OFAC exception):
  <https://www.opentech.fund/funds/free-and-open-source-software-sustainability-fund/>
- "All OTF supported projects are open sourced", OFAC exception:
  <https://www.opentech.fund/news/questions-answers-from-the-icfp-informational-sessions/>
- OTF funding case: <https://clearinghouse.net/case/46258/>
