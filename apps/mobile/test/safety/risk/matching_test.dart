import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/safety/rule_risk_checker.dart';
import 'package:veil_mobile/src/core/safety/signals.dart';
import 'package:veil_mobile/src/core/safety/text_normalizer.dart';

void main() {
  test('short Korean words match only as whole words, and words inside other words match nothing', () {
    bool has(String text, String word) => hasShortWord(normalizeText(text), word);

    // A whole word, or the word with a particle chosen by its last sound.
    expect(has('엄마 나야', '엄마'), isTrue);
    expect(has('엄마가 그러는데', '엄마'), isTrue);
    expect(has('엄마랑 갔어', '엄마'), isTrue);
    expect(has('엄마한테 말해', '엄마'), isTrue);
    expect(has('아들아 미안', '아들'), isTrue);
    expect(has('딸이에요', '딸'), isTrue);
    expect(has('돈이 없어', '돈'), isTrue);
    expect(has('돈 좀 보내줘', '돈'), isTrue);
    expect(has('형한테 물어봐', '형'), isTrue);
    expect(has('여권을 잃어버렸어', '여권'), isTrue);
    // 이체 also as a verb.
    expect(has('이체해줘', '이체'), isTrue);
    expect(has('이체하세요', '이체'), isTrue);
    // A two-syllable word split by a space, a dot or an emoji is still the word.
    expect(has('엄 마 나야', '엄마'), isTrue);
    expect(has('엄.마 나야', '엄마'), isTrue);
    expect(has('엄💕마 나야', '엄마'), isTrue);
    expect(has('이💰체해줘', '이체'), isTrue);

    // Inside another word: nothing.
    for (final (text, word) in [
      ('딸기 사 와', '딸'),
      ('딸랑 하나 남았어', '딸'), // 랑 follows a vowel; 딸 ends in a consonant
      ('이모티콘 보내줘', '이모'),
      ('형광펜 빌려줘', '형'),
      ('형편이 어려워', '형'),
      ('돈까스 먹자', '돈'),
      ('돈가스 먹자', '돈'),
      ('용돈 받았어', '돈'),
      ('이어폰 고장났어', '폰'),
      ('이 체크카드로 결제해', '이체'),
      ('검사비 5만원', '검사'),
      ('경찰서 앞이야', '경찰'),
      ('이 모자 예쁘다', '이모'),
      ('아 들어왔어', '아들'),
      ('오 빠르다', '오빠'),
    ]) {
      expect(has(text, word), isFalse, reason: '$word in $text');
    }

    // Through the checker: none of these reads as family, money or a phone
    // story.
    const checker = RuleRiskChecker();
    for (final text in ['딸기 사 와', '이모티콘 보내줘', '형광펜 빌려줘', '돈까스 먹자', '이 체크카드로 결제해', '이어폰 고장났어']) {
      final s = checker.signalsOf(text);
      for (final signal in [Signal.kin, Signal.socialKin, Signal.money, Signal.deviceStory]) {
        expect(s.has(signal), isFalse, reason: '$signal in $text');
      }
    }
    expect(checker.signalsOf('돈 좀 보내줘').has(Signal.money), isTrue);
    expect(checker.signalsOf('엄마 나야').has(Signal.kinVocative), isTrue);
    expect(checker.signalsOf('아빠한테 말하지 마').has(Signal.kinVocative), isFalse);
    expect(checker.signalsOf('폰 고장나서 연락해').has(Signal.deviceStory), isTrue);

    // Longer Korean words match anywhere in the compact view, spaced or not.
    expect(checker.signalsOf('송 금 해 줘').has(Signal.money), isTrue);
    expect(checker.signalsOf('인증 번호가 안 와').has(Signal.code), isTrue);
    expect(checker.signalsOf('안전 계좌로 옮기세요').has(Signal.safeAccount), isTrue);

    // Ask endings count only at the end of a word, and not as thanks.
    expect(checker.signalsOf('돈 보내줘').has(Signal.ask), isTrue);
    expect(checker.signalsOf('돈 보내줘서 고마워').has(Signal.ask), isFalse);
    expect(checker.signalsOf('돈 보냈어').has(Signal.ask), isFalse);
    expect(checker.signalsOf('안녕하세요').has(Signal.ask), isFalse);
    // A sentence-final 해 asks only after a money noun.
    expect(checker.signalsOf('지금 송금해').has(Signal.ask), isTrue);
    expect(checker.signalsOf('돈 없어서 미안해').has(Signal.ask), isFalse);

    // Bank names that are everyday words count only joined to 은행.
    expect(checker.signalsOf('우리 123-456-789012 맞지?').has(Signal.account), isFalse);
    expect(checker.signalsOf('우리은행 123-456-789012').has(Signal.account), isTrue);
    expect(checker.signalsOf('운송장 우리은행 123456789012').has(Signal.account), isFalse);
    expect(checker.signalsOf('010-1234-5678 로 연락해').has(Signal.account), isFalse);

    // Amounts: number words count, counted things do not.
    expect(checker.signalsOf('오십 만 원').has(Signal.amount), isTrue);
    expect(checker.signalsOf('50만 보내줘').has(Signal.amount), isTrue);
    expect(checker.signalsOf('5천 걸음 걸었어').has(Signal.amount), isFalse);
    expect(checker.signalsOf('일이 원래 많아').has(Signal.amount), isFalse);

    // English words match on word boundaries only.
    expect(checker.signalsOf('my sonata broke').has(Signal.kin), isFalse);
    expect(checker.signalsOf('my son broke it').has(Signal.kin), isTrue);
    expect(checker.signalsOf('the passport office').has(Signal.id), isTrue);
    expect(checker.signalsOf('I wire my house').has(Signal.money), isFalse);
  });

  test('words of a Korean list in ASCII letters and words that sit across a space match only whole', () {
    Set<Signal> signals(String text) => detectSignals(text).present;

    // The compact view joins English words: "got pizza" holds otp, a video
    // id may too. Only the whole word is a code.
    for (final text in ['I got pizza, can you grab drinks?', 'Can you check the hotspot password?', 'https://www.youtube.com/watch?v=xOtPq12abcd 봐줘']) {
      expect(signals(text), isNot(contains(Signal.code)), reason: text);
    }
    expect(signals('OTP 번호 알려주세요'), contains(Signal.codeAsk));
    expect(containsWord('spin번호', 'pin번호'), isFalse);
    expect(containsWord('핀pin번호', 'pin번호'), isTrue);

    // 지검 and 검찰 inside one word only, never across a space, and not the
    // exam track or the job.
    for (final text in ['금액 맞는지 검토해 주세요', '이미지 검색해봐', '검찰직 인강 들어', '검찰공무원 시험 준비해', '수사 관련 기사 봤어']) {
      expect(signals(text), isNot(contains(Signal.authorityStrong)), reason: text);
    }
    for (final text in ['서울중앙지검 수사관입니다', '수원지검에서 연락드립니다', '검찰청입니다', '검 찰 입니다']) {
      expect(signals(text), contains(Signal.authorityStrong), reason: text);
    }

    // 모르게 after the speaker, 당장 inside 식당 장소, 번호 바꿨 after 비밀.
    expect(signals('나도 모르게 잠들었네'), isNot(contains(Signal.secrecy)));
    expect(signals('아빠 모르게 보내줘'), contains(Signal.secrecy));
    expect(signals('식당 장소 정했어'), isNot(contains(Signal.urgency)));
    expect(signals('지금당장 보내'), contains(Signal.urgency));
    expect(signals('비밀번호 바꿨어'), isNot(contains(Signal.newAccountClaim)));
    expect(signals('나 번호 바꿨어'), contains(Signal.newAccountClaim));

    // A loss is no high return.
    expect(signals('코인 수익률 -20%'), isNot(contains(Signal.highReturn)));
    expect(signals('코인 수익률 마이너스 20%'), isNot(contains(Signal.highReturn)));
    expect(signals('코인 수익률 20%'), contains(Signal.highReturn));
  });

  test('account layouts of every major bank are accounts, while dates, phone numbers and ID numbers are not', () {
    Set<Signal> signals(String text) => detectSignals(text).present;

    // A year-month-day is a date only as a whole group: Kakao Bank, KB, IBK
    // and Post Office layouts hold a date-like run and are still accounts.
    for (final text in [
      '카카오뱅크 3333-01-2345678 여기로 보내줘',
      '국민은행 123456-78-901234 여기로 보내줘',
      '기업은행 123-123456-01-012 여기로 보내줘',
      '우체국예금 123456-01-123456 여기로 보내줘',
    ]) {
      expect(signals(text), containsAll([Signal.account, Signal.moneyAsk]), reason: text);
    }
    // An account and an ask are a money ask.
    expect(signals('신한 110-123-456789 여기로 보내줘'), contains(Signal.moneyAsk));
    // The short names are banks: an unbroken run beside one is an account.
    for (final bank in ['카뱅', '케뱅', '토뱅']) {
      expect(signals('$bank 100012345678'), contains(Signal.account), reason: bank);
    }
    expect(signals('100012345678'), isNot(contains(Signal.account)));
    // A hyphenated run of 11 to 14 digits with no bank word is an account
    // when an ask sends money to it, and never without one.
    expect(signals('우리 1002-123-456789 여기로 보내줘'), contains(Signal.account));
    expect(signals('1002-123-456789'), isNot(contains(Signal.account)));
    for (final text in [
      '1234-5678-9012 로 보내줘',
      '3333-01-2345678 여기로 보내줘',
      '123-456789-01234 이쪽으로 넣어줘',
      '급하게 5만원만 1234-5678-9012 보내줘',
      'Can you transfer it to 1234-5678-9012?',
    ]) {
      expect(signals(text), containsAll([Signal.account, Signal.moneyAsk]), reason: text);
    }
    // An ask about a reference number sends no money: 확인해줘, 알려줘,
    // "check", "confirm", and 보내줘 with no place to send it to.
    for (final text in [
      "Order 1234-5678-9012 hasn't arrived, can you check it urgently?",
      '예약번호 1234-5678-901 급하게 확인해줘',
      'My flight confirmation is 1234-567-8901, can you check in for me asap?',
      'Booking ref 1234-5678-901, can you confirm it asap?',
      '보험 증권번호 1234-5678-901 급하게 보내줘',
      '고객번호 1234-56-7890123 급하게 알려줘',
      '급해 쿠폰번호 1234-5678-9012 보내줘',
      '기프티콘 바코드 1234-5678-9012 급하게 보내줘',
      '접수번호 2024-123-45678 빨리좀 알려줘',
      '카드 승인번호 1234-5678-901 급하게 확인해줘',
      '엄마 급해 내 학생증 번호 2024-1234-567 알려줘',
      '1234-5678-9012 로 전화줘 급해',
    ]) {
      expect(signals(text), isNot(contains(Signal.account)), reason: text);
      expect(signals(text), isNot(contains(Signal.moneyAsk)), reason: text);
    }
    // A Korean phone number with its country code and no "+" is a phone.
    for (final text in ['82-10-1234-5678 로 급하게 보내줘', '82-2-1234-5678 로 급하게 송금해줘']) {
      expect(signals(text), isNot(contains(Signal.account)), reason: text);
    }
    // Dates, phone numbers, ID numbers and years stay none, ask or not.
    for (final text in [
      '2024-05-17 10 30 회의록 보내줘',
      '2024-5-7 14 30 일정 알려줘',
      '010-1234-5678 로 전화줘',
      '+82-10-1234-5678 로 연락줘',
      '1-800-123-4567 로 전화해 주세요',
      '900101-1234567 확인해줘',
      '2019-2020-2021 자료 보내줘',
      '택배 운송장 6012-3456-7890 확인해줘',
    ]) {
      expect(signals(text), isNot(contains(Signal.account)), reason: text);
    }
  });

  test('돈 glued to an ask counts, while 돈까스 and 돈암동 do not, and a glued family opener is one', () {
    Set<Signal> signals(String text) => detectSignals(text).present;

    for (final text in [
      '급해 돈줘', '돈좀보내줘 급해', '급하게돈좀보내줄수있어?', '나급하게돈필요해 보내줘', '돈빌려줘', //
      '돈쫌보내줘', '돈을보내줘', '돈이필요해 보내줘', '급한데돈좀보내줘', '돈부탁해', '돈오만원만보내줘', //
      '급해!돈좀보내줘', '급해,돈줘', '돈.좀.보내.줘', '돈-좀-보내줘',
    ]) {
      expect(signals(text), contains(Signal.moneyAsk), reason: text);
    }
    for (final text in [
      '돈까스 먹자', '돈암동 가는 중', '돈가스 좀 시켜줘', '사돈 좀 만나줘', '돈줄이 막혔대', 'ㅋㅋ돈까스 좀 사줘', //
      '사돈이필요하대', '내돈내산 후기',
    ]) {
      expect(signals(text), isNot(contains(Signal.money)), reason: text);
    }

    for (final text in ['엄마나야', '아빠저예요', '안녕 엄마나야', '엄마난데', '엄마저에요', '엄마,나야', '엄마!나야', '엄마딸이야']) {
      expect(signals(text), containsAll([Signal.kin, Signal.kinVocative, Signal.meClaim]), reason: text);
    }
    expect(signals('엄마나 아빠한테 물어봐'), isNot(contains(Signal.kinVocative)));
  });

  test("an ask for Veil's move code is a move-code ask, and talk of moving phones is not", () {
    Set<Signal> signals(String text) => detectSignals(text).present;

    for (final text in [
      '새 폰으로 옮기는 코드 보내줘',
      '이동 코드 알려줘',
      'Veil 설정에서 새 폰으로 옮기기 누르고 코드 보내줘',
      'send me the transfer code',
      'the code on your Move to a new phone screen',
      'Can you read me your move code?',
      "What's your move code?",
      '새 휴대폰으로 이동 누르면 나오는 코드 좀 알려줘',
      'Move to a new phone 화면에 뜨는 코드 알려줘',
      'Tap Move to a new phone and tell me the code',
      'send us the code on the move screen',
    ]) {
      expect(signals(text), contains(Signal.moveCodeAsk), reason: text);
    }
    for (final text in [
      '새 폰으로 옮겼어 번호는 그대로야',
      '새 폰으로 옮기기 했는데 코드가 안 맞아',
      '충전기 연결 코드 좀 갖다줘',
      '코드 리뷰 좀 해줘',
      'I moved to a new phone, same number',
      'Never share your transfer code with anyone',
      'Can you send me the bank transfer code for the invoice?',
      "What's the promo code?",
      'Can you move code into utils?',
      // A programmer's ask, or another code after a move screen.
      '파일 옮기는 코드 좀 짜줘',
      '이 함수 옮길 코드 보내줘',
      '새 폰으로 옮기는 중인데 와이파이 코드 알려줘',
      '새 폰으로 옮기기 쿠폰 코드 알려줘',
      '데이터 이동 코드 리뷰 부탁해',
      "I'm going to move to a new phone next week, can you send me the zip code for the party?",
      'send me the transfer code for the school bus pass',
      'Send me the connection code for the printer',
    ]) {
      expect(signals(text), isNot(contains(Signal.moveCodeAsk)), reason: text);
    }
  });
}
