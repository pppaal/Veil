# External crypto audit: candidate firms

A production Veil server refuses to boot until an external security audit is
done and attested (`VEIL_AUDITED_CRYPTO_ATTESTED=true` with
`VEIL_AUDIT_REPORT_SHA256` set to the SHA-256 of the signed report). This is
the list of firms and programs the owner can contact for that audit.

> Prices are rough guesses from 2026-04, not quotes. Each firm prices only
> after an NDA and a look at the scope. The scope a firm proposes may be wider
> than ours. Before you send an RFP, build the handoff bundle with
> `pnpm audit:handoff`: it copies every document listed in
> `scripts/audit-scope.mjs`, including
> `docs/external-security-review-packet.md` and
> `docs/crypto-envelope-spec.md` (protocol v2, normative), and lists the
> code paths, which the firm reviews in a clone at the pinned commit.
>
> Contact addresses are left out on purpose: use the contact or RFP form on
> each firm's site, so a changed address cannot send the request astray.

## Tier 1: large firms

### Trail of Bits

- Site: trailofbits.com
- Notes: strong in Rust and C; builds its own analysis tools. Has written
  about its audit work for OTF
  ([blog post, 2024-01-15](https://blog.trailofbits.com/2024/01/15/internet-freedom-with-the-open-technology-fund/)).
- Rough cost: $80K-$200K (4-8 weeks)
- Contact: the RFP form on its site
- Our view: a top firm may not take a single-developer beta. Ask first
  whether a small, scoped engagement is possible (protocol v2 only, or one
  client only).

### NCC Group

- Site: nccgroup.com
- Notes: has a cryptography services team and offices in several countries.
  Published a review of WhatsApp's end-to-end encrypted backups
  ([public report, 2021](https://www.nccgroup.com/research/public-report-whatsapp-end-to-end-encrypted-backups-security-assessment/)).
- Rough cost: $60K-$150K (3-6 weeks)
- Contact: the contact form on its site
- Our view: its messenger work is the closest to ours.

### Cure53

- Site: cure53.de
- Notes: based in Berlin. Has audited Mullvad's apps and API
  ([report, 2020](https://cure53.de/pentest-report_mullvad_2020_v2.pdf)) and
  many open-source projects, some of them paid for by OTF.
- Rough cost: €40K-€90K (2-4 weeks)
- Contact: the contact form on its site
- Our view: **first choice for a paid audit**: good value, used to
  open-source projects.

## Tier 2: smaller firms

### Atredis Partners

- Site: atredis.com
- Notes: reviews mobile apps and back ends together; penetration testing and
  cryptography in one engagement.
- Rough cost: $40K-$80K (2-4 weeks)
- Contact: the contact form on its site

### Kudelski Security

- Site: kudelskisecurity.com
- Notes: part of the Swiss Kudelski Group. Reviews cryptographic libraries;
  expensive, but can also cover post-quantum migration.
- Rough cost: $100K-$250K
- Contact: the contact form on its site

### Quarkslab

- Site: quarkslab.com
- Notes: based in France; strong in mobile and embedded work.
- Rough cost: €50K-€120K
- Contact: the contact form on its site

### 7ASecurity

- Site: 7asecurity.com
- Notes: one of the firms OTF's Security Lab works with today. Publishes the
  reports of the audits OTF pays for, for example Ouinet
  ([report post, 2026](https://7asecurity.com/blog/2026/05/ouinet-audit-7asecurity/)),
  as a penetration test plus a source-code review.
- Rough cost: no estimate; ask for a quote.
- Contact: the contact form on its site
- Our view: if OTF accepts Veil, it may be the firm OTF matches. For a paid
  audit, it is used to open-source internet freedom projects.

## Tier 3: Korea (only for a launch in Korea)

The app is English only, so this tier matters only if the owner decides to
launch in Korea.

### KISA certification (ISMS / ISMS-P)

- A compliance track run by the Korea Internet & Security Agency, not a
  cryptographic review. Whether a service must be certified depends on its
  size; check before a Korean launch.
- Rough cost: certification fees plus consulting, ₩20M-₩60M
- Contact: the certification pages on kisa.or.kr

### NSHC / SK shieldus

- Korean penetration-testing firms: back end and mobile, reports in Korean.
- Rough cost: ₩50M-₩150M (4-8 weeks)
- Contact: the RFP form on each firm's site

## Tier 4: funding programs and referrals

### Open Technology Fund (OTF) Security Lab

- Site: opentech.fund/labs/security-lab (formerly the Red Team Lab)
- What it does: pays partner firms for security audits of open-source
  projects that matter for internet freedom, including projects OTF does not
  otherwise fund. OTF matches the project with a firm; you can name a
  preference, but a match is not guaranteed. How long an engagement takes is
  not on any OTF page we could reach; read it on the live form. Findings are
  published after a responsible disclosure period.
- Cost: $0 to the project if accepted.
- Apply: the Security Lab form at apply.opentech.fund/security-lab. OTF
  publishes no answer time for it. (The Internet Freedom Fund is a separate
  program that pays for project work; it answers concept notes in about 6-8
  weeks.)
- Our view: Veil's design (no phone number, no message text on the server,
  no backup, no recovery) fits OTF's mission; its weak points are no users in
  repressive places yet and an English-only interface. **Apply.** The draft
  is [otf-application-template.md](otf-application-template.md).

### Mozilla Open Source Support (MOSS)

- Site: mozilla.org/moss
- Status: on indefinite hiatus since Mozilla's 2020 restructuring and not
  accepting applications ([MOSS page](https://www.mozilla.org/moss)). Mozilla
  points to the Mozilla Technology Fund instead. Not a path for now.

### EFF (Electronic Frontier Foundation) referral

- Does not audit, but may suggest audit firms. Slow; low priority.
- Contact: the contact page on eff.org

## Recommended order

1. **Apply to the OTF Security Lab** (week 0). If accepted, a partner firm
   audits Veil at no cost. Filling in the draft takes a day or two.
2. **While OTF reviews**, ask Cure53 for a quote in parallel. If OTF says no,
   go ahead with Cure53 directly. Tell each side about the other, so the
   same work is not paid for twice.
3. **Tier 2 as backup**: if Cure53 cannot start within 4-6 weeks, ask
   Atredis or NCC Group.
4. **Tier 3** only if the owner decides to launch in Korea. KISA
   certification is compliance, separate from the technical review.

## RFP essentials

- One line: "Private-beta end-to-end encrypted messenger. Protocol v2 (X3DH
  and Double Ratchet over X25519, AES-256-GCM and Ed25519) implemented on
  mobile and web; new mobile groups use Sender Keys. None of it is externally
  audited yet, and a production server refuses to boot until an audit is
  attested."
- Scope, in priority order: the list in
  [audit-rfp-email-en.md](audit-rfp-email-en.md) (protocol v2 on both
  clients, the identity-trust layer, Sender Keys, the key directory and group
  key relay, sign-in and device transfer, message routing, and the
  sealed-sender spec revision). It follows `scripts/audit-scope.mjs`.
- Wanted timeline: 4-6 weeks of wall-clock time.
- Deliverables: an HTML or PDF report, findings as JSON compatible with our
  `external-review-findings-template.json`, and a 30-minute walkthrough.
- NDA: needed. Review both sides' standard NDA and sign.

## Owner to-do

- [ ] Week 1: submit the OTF Security Lab application
      ([otf-application-template.md](otf-application-template.md))
- [ ] Week 1: send the RFP email to Cure53
      ([audit-rfp-email-en.md](audit-rfp-email-en.md))
- [ ] Week 2: no answer? Send it to NCC Group and Atredis as well
- [ ] Week 4: review NDAs and compare quotes from the firms that answered
- [ ] Week 6: pick one firm, sign, hold the kickoff meeting
- [ ] Weeks 10-14: audit
- [ ] Weeks 14-16: receive the report, fix findings, retest
- [ ] Weeks 16-18: final sign-off. Only then, with a signed report in hand,
      set `VEIL_AUDITED_CRYPTO_ATTESTED=true` and `VEIL_AUDIT_REPORT_SHA256`
      to the report's SHA-256
