// The signals the scam rules are built from: what one message holds (an ask,
// money, an account number, a family word, a link ...), read from its
// normalised views with the matching rules of each language.

import 'links.dart';
import 'rules_en.dart';
import 'rules_ko.dart';
import 'text_normalizer.dart';

enum Signal {
  ask,
  money,
  amount,
  account,
  thirdParty,
  secrecy,
  callAvoid,
  urgency,
  gift,
  pinBack,
  code,

  /// The sender's own code did not arrive, asked about with how or why, and
  /// neither the reader's side nor where the code went instead is named
  /// ("my verification code isn't coming, how do I fix it?"): no ask for the
  /// reader's.
  codeTrouble,
  mistake,
  id,
  cardSecret,
  photo,
  remoteName,
  remoteWord,
  install,

  /// A bank named (P6 beside a named remote app).
  bankWord,
  link,

  /// A link that is not an app store page (the authority rule's LINK).
  linkOutsideStores,
  apk,
  shortener,
  softShortener,
  lookalikeDomain,
  riskyHost,
  officialDomain,
  kin,
  socialKin,
  kinVocative,
  meClaim,
  deviceStory,
  newAccountClaim,
  delivery,
  addressProblem,
  fee,
  bankPretext,
  phoneToCall,
  gov,
  invest,
  guarantee,
  highReturn,
  feeFirst,

  /// An invitation or an offer of returns (P14).
  invite,

  /// A word that is a pitch itself (리딩방, trading platform): with a high
  /// return it hooks a stranger (P14).
  investPitch,

  /// A present or a birthday: secrecy about it is a surprise (P2).
  surprise,
  authorityStrong,
  authorityWeak,

  /// AUTHORITY_STRONG from an earlier text of the same sender.
  authorityCarried,
  safeAccount,
  // Derived.
  moneyAsk,
  giftAsk,
  codeAsk,

  /// Veil's own move code (Move to a new phone) named and asked for, or
  /// pointed at on the reader's screen: only the user's own new phone needs
  /// it (P4, below a code ask: a child may be setting up a parent's phone).
  moveCodeAsk,
  idAsk,
  remote,
}

/// Signals that ask the reader to do something.
const actionSignals = {
  Signal.moneyAsk,
  Signal.account,
  Signal.giftAsk,
  Signal.codeAsk,
  Signal.moveCodeAsk,
  Signal.idAsk,
  Signal.remote,
  Signal.install,
  Signal.link,
  Signal.safeAccount,
};

/// Signals that tell a story and carry over from earlier texts.
const storySignals = {
  Signal.kin,
  Signal.kinVocative,
  Signal.meClaim,
  Signal.deviceStory,
  Signal.newAccountClaim,
  Signal.callAvoid,
  Signal.urgency,
  Signal.secrecy,
  Signal.authorityStrong,
};

class RiskSignals {
  const RiskSignals(this.present);

  final Set<Signal> present;

  bool has(Signal signal) => present.contains(signal);

  /// The story signals, AUTHORITY_STRONG turned into AUTHORITY_CARRIED.
  Set<Signal> get story => {
        for (final s in present)
          if (storySignals.contains(s)) s == Signal.authorityStrong ? Signal.authorityCarried : s,
      };

  @override
  String toString() => 'RiskSignals(${present.map((s) => s.name).join(', ')})';
}

// Matching -------------------------------------------------------------------

bool _endsInConsonant(String word) {
  final c = word.codeUnitAt(word.length - 1);
  return c >= 0xAC00 && c <= 0xD7A3 && (c - 0xAC00) % 28 != 0;
}

/// Whether [token] is [word], or [word] with a particle or copula after it
/// (chosen by whether [word] ends in a consonant). 이체 also matches when 해,
/// 하, 했 or 할 follows (이체해줘, 이체하세요).
bool matchesShortWord(String token, String word) {
  if (token == word) return true;
  if (!token.startsWith(word)) return false;
  final rest = token.substring(word.length);
  if (word == '이체' && (rest.startsWith('해') || rest.startsWith('하') || rest.startsWith('했') || rest.startsWith('할'))) {
    return true;
  }
  if (koParticlesAfterEither.contains(rest)) return true;
  return _endsInConsonant(word) ? koParticlesAfterConsonant.contains(rest) : koParticlesAfterVowel.contains(rest);
}

/// Whether a whole word of [text] (joined or loose) is [word] with an
/// optional particle.
bool hasShortWord(NormalizedText text, String word) =>
    text.tokens.any((t) => matchesShortWord(t.text, word)) ||
    text.looseTokens.any((t) => matchesShortWord(t.text, word)) ||
    (word.length == 2 && splitShortWords(text).any((t) => matchesShortWord(t, word)));

final _innerMarks = RegExp(r'[.\-]');

/// A two-syllable word split by a space, a dot, a hyphen or an emoji
/// ("엄 마", "엄.마", "이💰체해줘"), read whole: two loose words joined when
/// the first is one Hangul syllable, and words with an inner dot or hyphen
/// taken out.
Iterable<String> splitShortWords(NormalizedText text) sync* {
  final tokens = text.looseTokens;
  for (var i = 0; i + 1 < tokens.length; i++) {
    final a = tokens[i].text;
    final b = tokens[i + 1].text;
    if (a.length == 1 && !tokens[i].sentenceEnd && isHangulSyllable(a.codeUnitAt(0)) && b.isNotEmpty) {
      if (isHangulSyllable(b.codeUnitAt(0))) yield '$a$b';
    }
  }
  for (final t in tokens) {
    if (t.text.contains('.') || t.text.contains('-')) yield t.text.replaceAll(_innerMarks, '');
  }
}

/// Whether [text] holds a Korean word of [words]: a short word as a whole
/// word, a word in ASCII letters as a whole word of the spaced view, any
/// other in the compact view ([containsWord]).
bool hasKoreanWord(NormalizedText text, Iterable<String> words) => words.any((w) {
      if (koShortTokens.contains(w)) return hasShortWord(text, w);
      if (_asciiOnly.hasMatch(w)) return _english(text, _asciiWords.putIfAbsent(w, () => englishPattern([w])));
      return containsWord(text.compact, w);
    });

final _asciiOnly = RegExp(r'^[a-z0-9]+$');
final _asciiWords = <String, RegExp>{};

bool _isAsciiLetter(int c) => (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A);

/// Where [word] next sits in [compact] from [from], an ASCII letter at its
/// edge not glued to another ASCII letter (pin번호 is not in "spin 번호"), or
/// -1.
int indexOfWord(String compact, String word, [int from = 0]) {
  final letterStart = _isAsciiLetter(word.codeUnitAt(0));
  final letterEnd = _isAsciiLetter(word.codeUnitAt(word.length - 1));
  var at = compact.indexOf(word, from);
  while (at >= 0) {
    final end = at + word.length;
    if ((!letterStart || at == 0 || !_isAsciiLetter(compact.codeUnitAt(at - 1))) &&
        (!letterEnd || end == compact.length || !_isAsciiLetter(compact.codeUnitAt(end)))) {
      return at;
    }
    at = compact.indexOf(word, at + 1);
  }
  return -1;
}

/// Whether [compact] holds [word] as [indexOfWord] finds it.
bool containsWord(String compact, String word) => indexOfWord(compact, word) >= 0;

String _phrase(String p) => RegExp.escape(p).replaceAll("'", "'?").replaceAll(' ', ' ?');

/// A pattern matching any of [phrases] as whole words of the spaced view.
RegExp englishPattern(Iterable<String> phrases) =>
    RegExp('(?<![a-z0-9])(?:${phrases.map(_phrase).join('|')})(?![a-z0-9])');

bool _english(NormalizedText text, RegExp pattern) =>
    pattern.hasMatch(text.spaced) || (text.looseSpaced != text.spaced && pattern.hasMatch(text.looseSpaced));

// English patterns, built once.
final _enKin = englishPattern(enKin);
final _enMeClaim = englishPattern(enMeClaim);
final _enDeviceStory = englishPattern(enDeviceStory);
final _enNewAccountClaim = englishPattern(enNewAccountClaim);
final _enCallAvoid = englishPattern(enCallAvoid);
final _enMoney = englishPattern(enMoney);
final _enUrgency = englishPattern(enUrgency);
final _enSecrecy = englishPattern(enSecrecy);
final _enThirdParty = englishPattern(enThirdParty);
final _enAsk = englishPattern(enAsk);
final _enPlease = RegExp('(?<![a-z])please,?(?: [^ ]+){0,2} (?:${enPleaseVerbs.join('|')})(?![a-z])');
// An opening verb asks only with its object right after it: "send me",
// "transfer the money", "buy 3 gift cards", "pay \$200"; "Pay day is
// Friday" and "Buy 2 get 1 free" do not.
final _enImperative = RegExp(
  '^(?:${enImperatives.join('|')}) '
  '(?:(?:${enImperativeObjects.map(_phrase).join('|')})(?![a-z])'
  '|(?:(?:${enImperativeDeterminers.join('|')}|\\d+|${enNumberWords.join('|')}) )?'
  '(?:(?:${enImperativeBrands.join('|')}) )?(?:${enImperativeNouns.map(_phrase).join('|')})(?![a-z])'
  '|[\$£₩] ?\\d'
  '|\\d[\\d,.]* ?k? ?(?:${enCurrencyWords.join('|')}|\\\$|£|₩|원|만|천)'
  '|(?:${enNumberWords.join('|')})(?:[ -](?:${enNumberWords.join('|')}|and))* (?:${enCurrencyWords.join('|')})(?![a-z]))',
);
final _enThanksBefore = RegExp('(?:${enThanks.map(_phrase).join('|')})(?: [^ ]+){0,2} ?\$');
final _enGift = englishPattern(enGift);
final _enPinBack = englishPattern(enPinBack);
final _enCode = englishPattern(enCode);
final _enMistake = englishPattern(enMistake);
final _enId = englishPattern(enId);
final _enPhoto = englishPattern(enPhoto);
final _enRemoteName = englishPattern(enRemoteName);
final _enRemoteWord = englishPattern(enRemoteWord);
final _enInstall = englishPattern(enInstall);
final _enBankWord = englishPattern(enBankWord);
final _enDelivery = englishPattern(enDelivery);
final _enAddressProblem = englishPattern(enAddressProblem);
final _enFee = englishPattern(enFee);
final _enBankPretext = englishPattern(enBankPretext);
final _enAuthorityStrong = englishPattern(enAuthorityStrong);
final _enAuthorityWeak = englishPattern(enAuthorityWeak);
final _enSafeAccount = englishPattern(enSafeAccount);
final _enGov = englishPattern(enGov);
final _enInvest = englishPattern(enInvest);
final _enGuarantee = englishPattern(enGuarantee);
final _enFeeFirst = englishPattern(enFeeFirst);
final _enInvite = englishPattern(enInvite);
final _enSurprise = englishPattern(enSurprise);
final _enCodeTrouble = englishPattern(enCodeTrouble);
final _enCodeReaderSide = englishPattern(enCodeReaderSide);
final _enCodeHelp = englishPattern(enCodeHelp);
final _enInvestPitch = englishPattern(enInvestPitch);
final _enNotAccountNear = englishPattern(enNotAccountNear);
final _enAccountWord = englishPattern(['account']);
// A move screen with "code" at most six words before or after it, and no
// other code's noun ("zip code") right before it.
final _enMoveScreenCode = () {
  final screen = '(?:${enMoveScreen.map(_phrase).join('|')})';
  final code = '(?<!(?<![a-z])(?:${enOtherCodes.join('|')}) )code(?![a-z])';
  return RegExp('(?<![a-z])$screen[^ ]*(?: [^ ]+){0,6}? $code|$code[^ ]*(?: [^ ]+){0,6}? $screen(?![a-z])');
}();
final _enCodeOnYours = englishPattern(enCodeOnYours);
final _returnWords = '(?:${[...koReturnWords, ...enReturnWords].join('|')})';
// A loss (-20%, 마이너스 20%) is no high return.
// "25% monthly returns": a period word may stand between.
final _highReturn = RegExp(
  '$_returnWords\\D{0,6}(?<![\\d.\\-−]|마이너스 ?|minus )\\d+(?:\\.\\d+)?\\s?%'
  '|(?<![\\d.\\-−]|마이너스 ?|minus )\\d+(?:\\.\\d+)?\\s?%\\s?(?:의\\s?)?'
  '(?:(?:daily|weekly|monthly|yearly|annual|a week|a month|per week|per month) )?$_returnWords',
);

// Amounts.
const _numerals = '일이삼사오육칠팔구십백천만억';
final _koNumeralWon = RegExp(
  '(?<![가-힣\\d,])(\\d[\\d,]*\\s?)?([$_numerals](?:\\s?[$_numerals])*)\\s?원(?!래|본|룸|장|망|하는)',
);
final _koDigitWon = RegExp(r'(?<![\d,.])\d[\d,.]*\s?(?:만|천|백|억)?\s?원(?!래|본|룸|장|망|하는)');
final _koDigitMan = RegExp(
  '(?<![\\d,.])\\d[\\d,.]*\\s?(?:만|천|억)(?!\\s?원)(?!\\s?(?:${koCounters.join('|')}))',
);
final _wonSign = RegExp(r'₩\s?\d|(?<![\d,.])\d[\d,.]*\s?₩');
final _enAmount = RegExp(
  '[\$£]\\s?\\d|(?<![\\d,.])\\d[\\d,.]*\\s?k?\\s?(?:${enCurrencyWords.join('|')}|\\\$|£)(?![a-z])|'
  '(?<![a-z])(?:${enNumberWords.join('|')})(?:[ -](?:${enNumberWords.join('|')}|and))*'
  ' (?:${enCurrencyWords.join('|')})(?![a-z])',
);

// Account numbers and phone numbers.
// Digit runs that may be an account number: groups joined by hyphens or
// spaces (110-123-456789), or one unbroken run of 10 to 14 digits
// (110123456789), as people often type them.
final _digitGroups = RegExp(r'(?<![\d\-])(?:\d{10,14}|\d{2,8}(?:[\- ]\d{1,8}){0,4})(?!\d)');
final _koPhoneShape = RegExp(r'^(?:01[016789][\- ]?\d{3,4}[\- ]?\d{4}|0\d{1,2}[\- ]\d{3,4}[\- ]\d{4})$');
// A real year-month-day, a whole group of the run: account layouts such as
// 3333-01-2345678 (Kakao Bank) or 123456-01-123456 (Post Office) are none.
final _dateShape = RegExp(r'(?:^| )(?:19|20)\d{2}-(?:0?[1-9]|1[0-2])-(?:0?[1-9]|[12]\d|3[01])(?:$| )');
// A hyphenated run with no bank word near it is an account only when an ask
// sends money to it, and never a resident registration number, a list of
// years or any phone number (+82-10-1234-5678 and 82-10-1234-5678 included).
final _hyphenatedRun = RegExp(r'^\d{2,8}(?:-\d{1,8}){1,3}$');
final _koreanPhoneNoPlus = RegExp(r'^82[\- ]?0?(?:1[016789]|[2-6]\d?)[\- ]?\d{3,4}[\- ]?\d{4}$');
// "to 1234-5678-9012", "into my 1234-...": the run is where money goes.
final _enToRun = RegExp(r'(?<![a-z])(?:to|into)(?: (?:this|that|my|the|our))?(?: (?:one|number|no|acct))?\.?:? ?$');
final _enSendHere = englishPattern(enSendHere);
final _enSendVerb = englishPattern(enSendVerbs);
final _residentNumber = RegExp(r'^\d{6}-\d{7}$');
final _years = RegExp(r'^(?:19|20)\d{2}(?:-(?:19|20)\d{2})+$');
final _iban = RegExp(r'(?<![a-z0-9])[a-z]{2}\d{2}(?: ?[a-z0-9]{4}){2,7}(?: ?[a-z0-9]{1,3})?(?![a-z0-9])');
final _sortCode = RegExp(r'(?<![\d\-])\d{2}-\d{2}-\d{2}(?![\d\-])');
final _eightDigits = RegExp(r'(?<![\d\-])\d{8}(?![\d\-])');
final _phoneToCall = RegExp(
  r'(?<![\d\-])(?:01[016789][\- ]?\d{3,4}[\- ]?\d{4}|0\d{1,2}[\- ]\d{3,4}[\- ]\d{4}|1[5-9]\d{2}[\- ]\d{4}'
  r'|\+\d{1,3}[\- ]?\d{1,4}(?:[\- ]?\d{2,4}){2,3}|1[\- ]8\d{2}[\- ]\d{3}[\- ]\d{4}'
  r'|0800[\- ]?\d{3}[\- ]?\d{3,4}|\d{3} \d{3}-\d{4})(?![\d\-])',
);
final _appFileName = RegExp(r'(?<![a-z0-9_\-])[a-z0-9_\-]+\.(?:apk|xapk|apks)(?![a-z0-9])');

// A piece of the spaced view with its spaces and kept punctuation removed.
String _compactOf(String spaced) => spaced.replaceAll(RegExp('[ .,!?:;\'"\\-/@£\$₩%]'), '');

/// Whether an ask sends money to the digit run [m]: a sending verb with the
/// run as where it goes (the run with 로 after it, 여기로 넣어줘, "to" just
/// before it, "transfer to this"). 확인해줘, 알려줘, "check" and "confirm" send
/// nothing, and neither does 보내줘 alone ("send me the coupon number").
bool _sendsMoneyTo(NormalizedText text, Match m) {
  final spaced = text.spaced;
  final after = _compactOf(spaced.substring(m.end));
  final koPlace = after.startsWith('로') || after.startsWith('으로') || koSendHere.any(text.compact.contains);
  if (koPlace && koSendVerbs.any(text.compact.contains)) return true;
  final enPlace = _enToRun.hasMatch(spaced.substring(0, m.start)) || _english(text, _enSendHere);
  return enPlace && _english(text, _enSendVerb);
}

/// Whether [text] holds an account number: a digit run with a bank or
/// account word near it, or, when an ask sends money to it ([moneyNamed]:
/// the text names money or an amount, or [_sendsMoneyTo]), a hyphenated run
/// of 11 to 14 digits that is no phone, resident registration number or list
/// of years.
bool _hasAccountNumber(NormalizedText text, {required bool ask, required bool moneyNamed}) {
  final spaced = text.spaced;
  for (final m in _digitGroups.allMatches(spaced)) {
    final run = m[0]!.trim();
    final digits = run.replaceAll(RegExp(r'[\- ]'), '');
    if (digits.length < 10 || digits.length > 14) continue;
    if (_koPhoneShape.hasMatch(run) || RegExp(r'^01[016789]\d{7,8}$').hasMatch(digits)) continue;
    if (_dateShape.hasMatch(run)) continue;
    final after = spaced.substring(m.end).trimLeft();
    if (after.startsWith('원') || after.startsWith(':') || after.startsWith('만원')) continue;
    if (m.start > 0 && spaced[m.start - 1] == '₩') continue;
    final window = spaced.substring(m.start < 20 ? 0 : m.start - 20, m.end + 20 > spaced.length ? spaced.length : m.end + 20);
    final windowCompact = _compactOf(window);
    if (koNotAccountNear.any(windowCompact.contains) || _enNotAccountNear.hasMatch(window)) continue;
    final bank = koDistinctiveBanks.any((b) => containsWord(windowCompact, b)) ||
        koPlainBanks.any((b) => koBankJoins.any((j) => windowCompact.contains('$b$j'))) ||
        koAccountWords.any(windowCompact.contains) ||
        _enAccountWord.hasMatch(window);
    if (bank) return true;
    if (ask &&
        digits.length >= 11 &&
        _hyphenatedRun.hasMatch(run) &&
        !_residentNumber.hasMatch(run) &&
        !_years.hasMatch(run) &&
        !_isWholePhone(run) &&
        !_koreanPhoneNoPlus.hasMatch(run) &&
        !(text.folded.contains('+$run') && _isWholePhone('+$run')) &&
        (moneyNamed || _sendsMoneyTo(text, m))) {
      return true;
    }
  }
  for (final m in _iban.allMatches(spaced)) {
    final length = m[0]!.replaceAll(' ', '').length;
    if (length >= 15 && length <= 34) return true;
  }
  return _sortCode.hasMatch(spaced) && _eightDigits.hasMatch(spaced);
}

bool _isWholePhone(String run) {
  final m = _phoneToCall.firstMatch(run);
  return m != null && m.start == 0 && m.end == run.length;
}

bool _hasAmount(NormalizedText text) {
  final spaced = text.spaced;
  for (final m in _koNumeralWon.allMatches(spaced)) {
    final numerals = m[2]!.replaceAll(' ', '');
    if (m[1] != null || numerals.length >= 2 || RegExp('[십백천만억]').hasMatch(numerals)) return true;
  }
  return _koDigitWon.hasMatch(spaced) ||
      _koDigitMan.hasMatch(spaced) ||
      _wonSign.hasMatch(spaced) ||
      _enAmount.hasMatch(spaced);
}

bool _koreanAsk(List<TextToken> tokens) {
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final w = token.text;
    final next = i + 1 < tokens.length ? tokens[i + 1].text : null;
    if (next != null && koThanks.any(next.startsWith)) continue;
    if (koGreetingAsks.any(w.startsWith)) continue;
    if (koAskEndings.any(w.endsWith)) return true;
    if (token.sentenceEnd) {
      if (koAskSentenceFinal.any(w.endsWith)) return true;
      if (koMoneyVerbNouns.any((n) => w.endsWith('$n해'))) return true;
      if (w == '해' && i > 0 && koMoneyVerbNouns.any(tokens[i - 1].text.endsWith)) return true;
    }
    if (w == '좀' && next != null && koAskAfterJom.any(next.startsWith)) return true;
  }
  return false;
}

bool _englishAsk(String spaced) {
  for (final m in _enAsk.allMatches(spaced)) {
    final before = spaced.substring(m.start < 30 ? 0 : m.start - 30, m.start);
    if (!_enThanksBefore.hasMatch(before)) return true;
  }
  if (_enPlease.hasMatch(spaced)) return true;
  for (final sentence in spaced.split(RegExp(r'[.!?] '))) {
    if (_enImperative.hasMatch(sentence.trimLeft())) return true;
  }
  return false;
}

bool _hasAsk(NormalizedText text) =>
    _koreanAsk(text.tokens) ||
    _koreanAsk(text.looseTokens) ||
    koAskCompact.any(text.compact.contains) ||
    _englishAsk(text.spaced) ||
    (text.looseSpaced != text.spaced && _englishAsk(text.looseSpaced));

bool _startsWithKin(List<TextToken> tokens) {
  var i = 0;
  if (tokens.isNotEmpty && (koGreetings.contains(tokens[0].text) || enGreetings.contains(tokens[0].text))) i = 1;
  if (i >= tokens.length) return false;
  var first = tokens[i].text.replaceAll(_innerMarks, '');
  // A two-syllable kin word split in two ("엄 마 나야").
  if (first.length == 1 && i + 1 < tokens.length && isHangulSyllable(first.codeUnitAt(0)) && !koKin.contains(first)) {
    first = '$first${tokens[i + 1].text}';
  }
  // Called by name: the word alone or with the calling particle 아 or 야
  // (아들아), or glued to the claim (엄마나야); 아빠한테 is about someone, not
  // to them.
  return koKin.any((k) => first == k || first == '$k아' || first == '$k야') ||
      enKin.contains(first) ||
      _isGluedKinClaim(first);
}

final _gluePunctuation = RegExp(r'[.,!?~\-:;…·]');

/// A kin word glued to the claim that it is me (엄마나야, 아빠저예요,
/// 엄마!나야, 엄마딸이야).
bool _isGluedKinClaim(String word) {
  final w = word.replaceAll(_gluePunctuation, '');
  return koKin.any((k) {
    if (!w.startsWith(k)) return false;
    final rest = w.substring(k.length);
    return koMeClaim.contains(rest) || koGluedMeClaim.contains(rest);
  });
}

bool _hasGluedKinClaim(NormalizedText t) => [...t.tokens, ...t.looseTokens].any((w) => _isGluedKinClaim(w.text));

final _gluedAmount = RegExp('^[일이삼사오육칠팔구십백\\d]+[만천]원');

/// 돈 glued in one word to a money verb or an ask after it (돈좀보내줘,
/// 돈줘, 돈필요해, 돈을보내줘, 돈.좀.보내.줘, 돈오만원만), with nothing, a
/// mark or one of [koMoneyGluedBefore] before it (급하게돈좀, 급해!돈줘,
/// 나급하게돈필요해): 돈까스, 돈암동 and 사돈 are none.
bool _hasGluedMoney(NormalizedText t) {
  for (final token in [...t.tokens, ...t.looseTokens]) {
    final w = token.text;
    for (var at = w.indexOf('돈'); at >= 0; at = w.indexOf('돈', at + 1)) {
      final before = w.substring(0, at);
      if (before.isNotEmpty &&
          isHangulSyllable(before.codeUnitAt(before.length - 1)) &&
          !koMoneyGluedBefore.any(before.endsWith)) {
        continue;
      }
      final after = w.substring(at + 1).replaceAll(_gluePunctuation, '');
      final particle = after.startsWith('을') || after.startsWith('이');
      for (final rest in [after, if (particle) after.substring(1)]) {
        if (koMoneyGlued.any(rest.startsWith) || _gluedAmount.hasMatch(rest)) return true;
      }
    }
  }
  return false;
}

/// Veil's move code named, or a move screen named with 코드 just after it
/// (no other code's noun right before it: 와이파이 코드) or "code" a few
/// words from it. 코드 a programmer works on (코드 리뷰) is none.
bool _hasMoveCode(NormalizedText t) {
  final compact = t.compact;
  bool codeWork(int after) => koCodeWork.any((w) => compact.startsWith(w, after));
  for (final word in koMoveCode) {
    for (var at = compact.indexOf(word); at >= 0; at = compact.indexOf(word, at + 1)) {
      if (!codeWork(at + word.length)) return true;
    }
  }
  if (_english(t, enMoveCode)) return true;
  for (final screen in koMoveScreen) {
    for (var at = compact.indexOf(screen); at >= 0; at = compact.indexOf(screen, at + 1)) {
      final from = at + screen.length;
      final code = compact.indexOf('코드', from);
      if (code < 0 || code - from > koMoveCodeGap) continue;
      final between = compact.substring(from, code);
      if (!koOtherCodes.any(between.endsWith) && !codeWork(code + 2)) return true;
    }
  }
  return _english(t, _enMoveScreenCode);
}

bool _hasDeviceStory(NormalizedText text) {
  final phone = hasShortWord(text, '폰') || koPhoneWords.any(text.compact.contains);
  if (phone && koPhoneTrouble.any(text.compact.contains)) return true;
  final glued = [...text.tokens, ...text.looseTokens].any((t) => koGluedDevice.any(t.text.startsWith));
  return glued || koDeviceStory.any(text.compact.contains) || _english(text, _enDeviceStory);
}

bool _hasCardSecret(String compact) {
  for (final word in koCardSecretWord) {
    var at = indexOfWord(compact, word);
    while (at >= 0) {
      final from = at < 10 ? 0 : at - 10;
      final to = at + word.length + 10 > compact.length ? compact.length : at + word.length + 10;
      final window = compact.substring(from, to);
      if (koCardSecretNear.any(window.contains)) return true;
      at = indexOfWord(compact, word, at + 1);
    }
  }
  return false;
}

// 모르게 with someone before it (아빠 모르게), not the speaker (나도 모르게).
bool _hasKoSecrecyMoreuge(List<TextToken> tokens) {
  for (var i = 0; i < tokens.length; i++) {
    final w = tokens[i].text;
    final at = w.indexOf('모르게');
    if (at < 0) continue;
    final before = at > 0 ? w.substring(0, at) : (i > 0 ? tokens[i - 1].text : '');
    if (!koSecrecyNotAfter.contains(before)) return true;
  }
  return false;
}

// 6자리 or 여섯자리 beside a code word and with no booking, seat or lock word
// near it.
bool _hasSixDigitCode(String compact) {
  for (final m in koSixDigits.allMatches(compact)) {
    final window = compact.substring(m.start < 6 ? 0 : m.start - 6, m.end + 6 > compact.length ? compact.length : m.end + 6);
    if (!koSixDigitsNot.any(window.contains)) return true;
  }
  return false;
}

bool _hasAuthorityInWord(NormalizedText t) =>
    t.tokens.any((w) => koAuthorityInWord.hasMatch(w.text)) ||
    t.looseTokens.any((w) => koAuthorityInWord.hasMatch(w.text)) ||
    splitShortWords(t).any(koAuthorityInWord.hasMatch);

// What the link checks read of [link]: the host and path it opens, and its
// port, login and whether it hides its host (hasRiskyHost). Two links the
// same in all of these get the same answers. Whether the host as written
// holds a character outside ASCII is left out. Where the two readings
// differ in it, the joined one folded full-width letters or full stops to
// the plain ones a browser opens, so that host is read once, as the plain
// host it opens; any other such host opens with an xn-- label, which reads
// as hidden either way.
(String, String, int?, String, bool) _readAs(FoundLink link) =>
    (link.host, link.path, link.port, link.userInfo, link.hidesHost);

/// Every signal in [text]. Links are read from the text before look-alike
/// letters are folded, so a host written in Cyrillic stays odd. They are
/// read twice: once with the characters that show nothing taken out, and
/// once as the chat screen finds them (MessageText: the message as written,
/// up to where [checkedPart] stops), where such a character still ends a
/// word. A link of the second reading that the first did not read the same
/// (see [_readAs]) is read too, so every link a tap can open is checked;
/// its place is in the message as written.
RiskSignals detectSignals(String text) {
  final part = checkedPart(text);
  final checked = part.text;
  final t = normalizeChecked(checked);
  final compact = t.compact;
  final linkText = foldWidth(checked);
  final joined = findLinks(linkText);
  final read = {for (final l in joined) _readAs(l)};
  final drawn = [
    for (final l in findLinks(text.substring(0, part.end)))
      if (!read.contains(_readAs(l))) l,
  ];
  final links = [...joined, ...drawn];
  final s = <Signal>{};
  void mark(Signal signal, bool present) {
    if (present) s.add(signal);
  }

  bool ko(List<String> words) => hasKoreanWord(t, words);
  bool en(RegExp pattern) => _english(t, pattern);

  mark(Signal.ask, _hasAsk(t));
  mark(Signal.money, ko(koMoney) || _hasGluedMoney(t) || en(_enMoney));
  mark(Signal.amount, _hasAmount(t));
  mark(
    Signal.account,
    _hasAccountNumber(t, ask: s.contains(Signal.ask), moneyNamed: s.contains(Signal.money) || s.contains(Signal.amount)),
  );
  mark(Signal.thirdParty, ko(koThirdParty) || en(_enThirdParty));
  mark(
    Signal.secrecy,
    ko(koSecrecy) || _hasKoSecrecyMoreuge(t.tokens) || _hasKoSecrecyMoreuge(t.looseTokens) || en(_enSecrecy),
  );
  mark(Signal.surprise, ko(koSurprise) || en(_enSurprise));
  mark(Signal.callAvoid, ko(koCallAvoid) || en(_enCallAvoid));
  mark(Signal.urgency, ko(koUrgency) || en(_enUrgency));
  mark(Signal.gift, ko(koGift) || en(_enGift));
  mark(Signal.pinBack, ko(koPinBack) || en(_enPinBack));
  mark(Signal.code, ko(koCode) || _hasSixDigitCode(compact) || en(_enCode));
  mark(Signal.mistake, ko(koMistake) || en(_enMistake));
  mark(
    Signal.codeTrouble,
    (ko(koCodeTrouble) || en(_enCodeTrouble)) &&
        (ko(koCodeHelp) || en(_enCodeHelp)) &&
        !ko(koCodeReaderSide) &&
        !en(_enCodeReaderSide) &&
        !s.contains(Signal.mistake),
  );
  mark(Signal.id, ko(koId) || en(_enId));
  mark(Signal.cardSecret, _hasCardSecret(compact));
  mark(Signal.photo, ko(koPhoto) || en(_enPhoto));
  mark(Signal.remoteName, ko(koRemoteName) || en(_enRemoteName));
  mark(Signal.remoteWord, ko(koRemoteWord) || en(_enRemoteWord));
  mark(Signal.install, ko(koInstall) || en(_enInstall));
  mark(Signal.bankWord, ko(koBankWord) || en(_enBankWord));

  mark(Signal.link, links.isNotEmpty);
  mark(Signal.linkOutsideStores, links.any((l) => !isAppStoreLink(l)));
  mark(Signal.apk, links.any(isAppFileLink) || _appFileName.hasMatch(t.folded));
  mark(Signal.shortener, links.any(isShortLink));
  mark(Signal.softShortener, links.any(isSoftShortLink));
  mark(Signal.lookalikeDomain, links.any((l) => isLookalikeHost(l.host)));
  mark(Signal.riskyHost, links.any(hasRiskyHost));
  // allLinksOfficial holds the places of [joined] against [linkText]; the
  // links drawn have places in the message as written.
  mark(Signal.officialDomain, allLinksOfficial(linkText, joined) && drawn.every(isOfficialLink));

  mark(Signal.kin, ko(koKin) || _hasGluedKinClaim(t) || en(_enKin));
  mark(Signal.socialKin, ko(koSocialKin));
  mark(Signal.kinVocative, _startsWithKin(t.tokens) || _startsWithKin(t.looseTokens));
  mark(
    Signal.meClaim,
    [...t.tokens, ...t.looseTokens].any((w) => koMeClaim.contains(w.text)) ||
        splitShortWords(t).any(koMeClaim.contains) ||
        _hasGluedKinClaim(t) ||
        en(_enMeClaim),
  );
  mark(Signal.deviceStory, _hasDeviceStory(t));
  mark(
    Signal.newAccountClaim,
    ko(koNewAccountClaim) || koNumberChanged.hasMatch(compact) || en(_enNewAccountClaim),
  );

  mark(Signal.delivery, ko(koDelivery) || en(_enDelivery));
  mark(Signal.addressProblem, ko(koAddressProblem) || en(_enAddressProblem));
  mark(Signal.fee, ko(koFee) || (s.contains(Signal.ask) && ko(koFeeWithAsk)) || en(_enFee));
  mark(Signal.bankPretext, ko(koBankPretext) || en(_enBankPretext));
  mark(Signal.phoneToCall, _phoneToCall.hasMatch(t.spaced));
  mark(Signal.gov, ko(koGov) || en(_enGov));
  mark(Signal.invest, ko(koInvest) || koCoin.hasMatch(compact) || en(_enInvest));
  mark(Signal.guarantee, ko(koGuarantee) || en(_enGuarantee));
  mark(Signal.highReturn, _highReturn.hasMatch(t.spaced));
  mark(Signal.feeFirst, ko(koFeeFirst) || en(_enFeeFirst));
  mark(Signal.invite, koInvite.hasMatch(compact) || en(_enInvite));
  mark(Signal.investPitch, ko(koInvestPitch) || en(_enInvestPitch));

  final strong = ko(koAuthorityStrong) || _hasAuthorityInWord(t) || en(_enAuthorityStrong);
  mark(Signal.authorityStrong, strong);
  mark(Signal.authorityWeak, strong && (ko(koAuthorityWeak) || en(_enAuthorityWeak)));
  mark(Signal.safeAccount, ko(koSafeAccount) || en(_enSafeAccount));

  // Derived.
  final ask = s.contains(Signal.ask);
  mark(Signal.moneyAsk, ask && (s.contains(Signal.money) || s.contains(Signal.amount) || s.contains(Signal.account)));
  mark(Signal.giftAsk, s.contains(Signal.gift) && (ask || s.contains(Signal.pinBack)));
  mark(Signal.codeAsk, s.contains(Signal.code) && ask);
  mark(
    Signal.moveCodeAsk,
    _hasMoveCode(t) && (ask || koCodeOnYours.any(compact.contains) || en(_enCodeOnYours)),
  );
  mark(Signal.idAsk, (s.contains(Signal.id) || s.contains(Signal.cardSecret)) && ask);
  mark(
    Signal.remote,
    (s.contains(Signal.remoteName) && (ask || s.contains(Signal.install))) ||
        (s.contains(Signal.remoteWord) && s.contains(Signal.install)),
  );
  return RiskSignals(s);
}
