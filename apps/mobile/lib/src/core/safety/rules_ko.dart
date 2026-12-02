// Korean match data for the scam checker. These words are compared with
// message text on the phone and never shown on screen (the app is English
// only; people chat in Korean inside it). Lists start from the public
// warning pages of the police, FSS, FSC and KISA, paraphrased, never copied.
//
// Words in [koShortTokens] match only a whole word of the spaced view, or the
// word with a particle (signals.dart); a word in ASCII letters matches only a
// whole word of the spaced view (the compact view joins English words, so
// "got pizza" would hold otp); every other word matches anywhere in the
// compact view (letters, digits and Hangul only).

/// Short words that sit inside many other words (딸기, 이모티콘, 형광펜,
/// 돈까스, 이어폰), so they match only as a whole word.
const koShortTokens = <String>{
  '엄마', '엄빠', '아빠', '아들', '딸', '언니', '오빠', '누나', '형', '이모', '삼촌', '고모', //
  '돈', '폰', '이체', '여권', '검사', '경찰', '출석', '구속', '연루', '영장', '당장',
};

/// Particles and copulas a short word may carry, by whether the word ends in
/// a consonant.
const koParticlesAfterConsonant = <String>{'이', '은', '을', '아', '이야', '이랑', '이에요', '으로', '과'};
const koParticlesAfterVowel = <String>{'가', '는', '를', '야', '랑', '예요', '로', '와'};
const koParticlesAfterEither = <String>{
  '한테', '한테서', '에게', '에서', '께', '도', '만', '의', '님', '좀', '까지', '부터', '입니다', //
  '이라고', '라고',
};

// Pattern 1: family and new phone.
const koKin = ['엄마', '어머니', '엄빠', '아빠', '아버지', '아들', '딸', '할머니', '할아버지'];
const koSocialKin = ['언니', '오빠', '누나', '형', '이모', '삼촌', '고모'];
const koGreetings = {'안녕'};
const koMeClaim = {'나야', '나예요', '저예요', '나에요', '저에요', '난데', '나얌'};

/// Claims that count only glued to a family word (엄마딸이야).
const koGluedMeClaim = {'딸이야', '아들이야', '딸이에요', '아들이에요', '딸이예요', '아들이예요'};
const koPhoneWords = ['휴대폰', '핸드폰', '핸폰'];
const koPhoneTrouble = ['고장', '망가', '깨졌', '액정', '떨어뜨', '잃어버', '분실', '수리', '침수'];

/// Device words glued to the trouble, matched at the start of a word (so
/// 이어폰고장 is not one).
const koGluedDevice = ['폰고장', '폰액정', '폰분실', '폰수리', '폰침수'];
const koDeviceStory = ['임시폰', '친구폰'];
const koNewAccountClaim = ['새번호', '이번호로', '계정새로', '새계정'];

/// 번호 바꿨 claims a new phone number, but not after 비밀 (비밀번호 바꿨어),
/// 계좌, 카드 or another lock or seat number.
final koNumberChanged = RegExp('(?<!비밀|계좌|카드|현관|도어락|금고|사물함|방|차|좌석)번호바꿨');
const koCallAvoid = ['통화가안돼', '통화는안돼', '통화가못해', '통화는못해', '통화가어려워', '통화는어려워', '전화못받아', '문자로만'];

// Pattern 2: money.
const koMoney = ['송금', '입금', '대신결제', '결제좀', '계좌번호', '이계좌로', '예금주', '돈', '이체'];

/// What may follow 돈 glued in one word (돈좀보내줘, 돈줘, 돈필요해): a money
/// verb or an ask, never 까스, 가스 or 암동.
const koMoneyGlued = ['좀', '쫌', '줘', '보내', '부쳐', '빌려', '꿔', '필요', '급해', '이체', '송금', '입금', '만원', '부탁'];

/// What may stand before 돈 glued in one word (급하게돈, 나돈좀, 급한데돈).
const koMoneyGluedBefore = ['급하게', '급히', '급해', '급한데', '나', '저', '내', '제'];
const koUrgency = ['급해', '급하게', '급한', '당장', '지금당장', '오늘안에', '빨리좀'];
const koSecrecy = ['비밀로', '말하지마', '비밀유지'];

/// 모르게 is secrecy (아빠 모르게) unless the speaker is the one who did not
/// know: these words before it (나도 모르게 결제해버렸어 is "without
/// meaning to").
const koSecrecyNotAfter = {'나도', '저도', '너도', '자기도', '본인도', '자신도', '나', '저', '내가', '제가'};

/// Gift words: secrecy between people who know each other about a present
/// is a surprise, not pressure (P2).
const koSurprise = ['선물', '서프라이즈', '깜짝', '생일', '생신'];
const koThirdParty = ['다른사람계좌', '친구계좌', '지인계좌'];

// Ask forms.
/// Endings that make a request, at the end of a word.
const koAskEndings = ['줘', '줘요', '줄래', '주세요', '주실래요', '주십시오', '하세요', '하십시오', '바랍니다', '셔야'];

/// Request forms read on the compact view.
const koAskCompact = ['줄수있어', '해달라', '부탁해', '부탁드려', '부탁드립'];

/// Verbs that ask when they end a sentence (보내, 알려 ...).
const koAskSentenceFinal = ['보내', '알려', '불러', '찍어', '깔아', '설치해'];

/// Money nouns after which a sentence-final 해 asks (송금해).
const koMoneyVerbNouns = ['송금', '이체', '입금', '결제'];

/// Verbs that make 좀 a request (돈 좀 보내).
const koAskAfterJom = [
  '보내', '빌려', '알려', '부쳐', '찍어', '깔아', '설치', '입금', '송금', '이체', '결제', '불러', //
  '구매', '사', '줘', '해',
];

/// A word right after the verb that thanks for it (보내줘 고마워).
const koThanks = ['고마', '감사'];

/// Words that end in a request form and are a greeting.
const koGreetingAsks = ['안녕', '수고'];

// Pattern 3: gift cards.
const koGift = ['상품권', '컬쳐랜드', '해피머니', '기프트카드', '구글플레이카드'];
const koPinBack = ['핀번호', 'pin번호', '뒷면사진', '뒷면번호'];

// Pattern 4: codes.
const koCode = ['인증번호', '인증코드', '보안코드', '문자로온번호', '문자로간번호'];

/// 6자리 or 여섯자리 is a code beside 번호, 숫자, 코드 or 인증 (인증번호 6자리),
/// after what came by text (문자로 온 6자리, 방금 간 6자리, 본인확인용 6자리),
/// or near 문자, 카톡 or 발송 (6자리 불러주세요 문자로 갔어요); never a table
/// for six or a lock (식당 6자리 예약, 도어락 번호 6자리): [koSixDigitsNot]
/// near it rules it out.
final koSixDigits = RegExp(
  '(?:번호|숫자|코드|인증|문자|카톡|발송된|발송|확인용|온|간)(?:6|여섯)자리'
  '|(?<![0-9])(?:6|여섯)자리의?(?:번호|숫자|코드|인증)'
  '|(?:문자|카톡|발송).{0,8}(?<![0-9])(?:6|여섯)자리|(?<![0-9])(?:6|여섯)자리.{0,8}(?:문자|카톡|발송)',
);
const koSixDigitsNot = ['예약', '좌석', '석', '명', '도어락', '현관', '비밀', '비번', '금고', '자물쇠'];

/// A code that did not arrive, asked about with how or why ([koCodeHelp]):
/// the sender's own trouble, not an ask for the reader's code, unless it
/// names the reader's side or where the code went instead
/// ([koCodeReaderSide]: 엄마 폰으로 간 인증번호, 너 번호로 받았어). A code
/// that did not arrive and an 알려줘 alone is the takeover's own wording.
const koCodeTrouble = ['안와', '안오', '안옴', '안들어와', '안들어오', '안떠', '못받'];
const koCodeHelp = ['어떻게', '왜', '뭐가문제', '방법'];
const koCodeReaderSide = [
  '너한테', '니한테', '너폰', '네폰', '니폰', '받은', '온거', '온번호', '간번호', '문자온', '문자로온', '그쪽', //
  '쪽으로', '한테간', '한테갔', '께간', '께갔', '폰으로간', '폰으로갔', '폰으로보냈', '폰으로받', '번호로간',
  '번호로갔', '번호로보냈', '번호로받', '번호로바꿨', '문자오면', '오면알려',
];
const koMistake = ['잘못보냈'];

/// Veil's own move code named (이동 코드, 옮기기 코드), read on the compact
/// view. 연결 코드 is left out: 코드 is also a power cord. 옮기는 코드 and
/// 옮길 코드 alone are a programmer's ask (파일 옮기는 코드 좀 짜줘): they
/// count only after a move screen ([koMoveScreen]).
const koMoveCode = ['이동코드', '옮기기코드'];

/// Moving to a new phone (새 폰으로 옮기기, 기기 이동, the English screen
/// name): with 코드 at most [koMoveCodeGap] letters after it, the move code
/// is meant.
const koMoveScreen = [
  '새폰으로옮기', '새폰으로이동', '새기기로옮기', '새기기로이동', '새휴대폰으로옮기', '새핸드폰으로옮기', '새휴대폰으로이동', //
  '새핸드폰으로이동', '기기이동', '폰옮기기', '계정옮기', 'movetoanewphone', 'movefromanotherphone',
];
const koMoveCodeGap = 12;

/// Another code right before 코드 (와이파이 코드, 쿠폰 코드): not the move
/// code, even after a move screen.
const koOtherCodes = ['와이파이', 'wifi', '우편', '쿠폰', '할인', '초대', '현관', '도어', '프로모', '추천', '소스', '선물', '바'];

/// What a programmer does to code (코드 리뷰, 코드 짜줘): after 코드, no move
/// code is meant.
const koCodeWork = ['리뷰', '짜', '작성', '수정', '고쳐', '커밋', '돌려', '실행', '빌드', '테스트', '정리'];

/// Words that point at a code the reader can see (뜨는 코드, 코드 뭐야):
/// with the move code named they ask for it.
const koCodeOnYours = ['뜨는코드', '나온코드', '나오는코드', '보이는코드', '코드뭐', '코드몇'];

// Pattern 5: ID and card details.
const koId = [
  '신분증', '주민등록증', '운전면허증', '여권', '주민번호', '주민등록번호', '카드번호', '공동인증서', //
  '보안카드',
];
const koCardSecretNear = ['카드', '계좌', '통장', '은행', '공동인증서', '보안카드'];
const koCardSecretWord = ['비밀번호', 'cvc', 'cvv', '유효기간'];
const koPhoto = ['사진', '찍어'];

// Pattern 6: remote-control apps. 금감원 앱 and 검찰 앱 are left out of the
// pattern list: "금감원 앱 깔면 사기 문자 신고된대" is normal talk, and an
// agency app pushed with a link is the authority rule's.
const koRemoteName = ['팀뷰어', '애니데스크', '리모트뷰', '퀵서포트', '러스트데스크', '에어드로이드'];
const koRemoteWord = ['원격제어', '원격조종', '원격지원', '원격접속', '보안앱'];
const koInstall = ['설치', '깔아', '깔면', '깔고', '다운받', '다운로드'];

/// A bank named beside a named remote app (팀뷰어 깔면 은행 앱 봐 줄게) lifts
/// P6 above mild even from a saved account; beside 보안앱 it is the bank's
/// own security module.
const koBankWord = ['은행', '뱅킹', '계좌', '통장'];

// Pattern 8: delivery.
const koDelivery = ['택배', '배송', '운송장', '반송', '보관중', '재배송', '통관'];
const koAddressProblem = [
  '주소불일치', '주소오류', '주소확인', '주소지불일치', '주소지오류', '주소지확인', '주소지불명', '주소불명', //
  '주소수정',
];
const koFee = ['미납', '통관수수료'];

/// Customs duty is a fee only in a message that asks (관세 내세요), not in
/// shopping talk (관세 포함이래).
const koFeeWithAsk = ['관세'];

// Pattern 9: bank, card and loan.
const koBankPretext = [
  '카드발급', '카드배송', '카드승인', '본인이아니', '고객센터로연락', '해외결제', '결제승인', '이상거래', //
  '계좌정지', '대출', '저금리', '대환', '한도조회',
];

// Pattern 10: prosecutors, police, FSS.
const koAuthorityStrong = ['경찰청', '사이버수사대', '금융감독원', '금감원'];

/// Matched inside one word, never across a space ("맞는지 검토" and "이미지
/// 검색" hold no 지검): 지검 ends the word or takes a particle
/// (서울중앙지검에서); 검찰직 and 검찰공무원 are an exam track and a job.
final koAuthorityInWord = RegExp(
  '검찰(?!직|공무원)|수사관(?!련)|지검(?:\$|에서|에|의|은|이|을|으로|이고|입니다|이에요|이야|과|도|만|장)',
);
const koAuthorityWeak = [
  '검사', '경찰', '출석', '구속', '연루', '영장', '사건번호', '명의도용', '대포통장', '약식조사', //
  '계좌동결', '자산보호',
];
const koSafeAccount = ['안전계좌', '국가안전계좌', '보호계좌'];

// Pattern 11: government.
const koGov = [
  '지원금', '생계비', '환급', '건강보험공단', '국민건강보험', '국세청', '과태료', '범칙금', '교통위반', //
  '체납', '정부24', '국민연금',
];

// Pattern 12: investment. 선물 alone is a present, so futures need 거래 or
// 옵션; 코인노래방 and the like are no coin talk.
const koInvest = ['리딩방', '종목추천', '고수익', '비트코인', '테더', '거래소', '선물거래', '선물옵션', '차익거래'];

/// An invitation or an offer of returns (들어오세요, 입장 가능, 참여하시면,
/// 안내합니다, 수익 드립니다), read on the compact view: with one, talk of
/// returns is a pitch; without, it is news or bragging. A present (사
/// 드릴게), money that did not come in (출금이 안 들어와) and one's own news
/// are none.
final koInvite = RegExp(
  '(?<!안|못)(?:들어오(?:세요|시|십|면됩|면돼)|들어와(?![서야도]))|입장(?:하|가능)|참여(?:하시|하세요|하면|가능)'
  '|가입하(?:세요|시|면)|안내(?:합니|해드|드립|드려)|문의(?:주|바랍|하세요|해주)|초대(?:합니|해드|드립|드려|링크|코드)'
  '|드립니다|해드립',
);

/// Words that are a pitch themselves: with a high return they hook a
/// stranger (P14).
const koInvestPitch = ['리딩방', '종목추천', '고수익'];
final koCoin = RegExp(r'코인(?!노래|빨래|세탁|락커|로커)');
const koGuarantee = ['원금보장', '수익보장'];
const koReturnWords = ['수익률', '수익'];
const koFeeFirst = ['출금수수료', '출금하려면수수료', '세금먼저', '보증금'];

// Account numbers.
/// Bank names that are no everyday word, counted alone.
const koDistinctiveBanks = [
  '신한', '농협', '카카오뱅크', '토스뱅크', '케이뱅크', '카뱅', '케뱅', '토뱅', 'sc제일', 'im뱅크', 'kb', 'ibk', 'nh', //
];

/// Bank names that are everyday words (우리, 하나, 국민), counted only when
/// joined to 은행, 뱅크, 금고 or 예금.
const koPlainBanks = ['우리', '하나', '국민', '기업', '부산', '대구', '광주', '경남', '전북', '제주', '새마을', '수협', '씨티', '우체국'];
const koBankJoins = ['은행', '뱅크', '금고', '예금'];
const koAccountWords = ['예금주', '계좌'];

/// A digit run near these is a parcel or order number, never an account.
const koNotAccountNear = ['운송장', '송장', '택배', '주문번호'];

/// Where money goes (여기로 보내줘), read on the compact view: with one of
/// [koSendVerbs], a digit run with no bank word near it is the account.
const koSendHere = ['여기로', '이쪽으로', '이리로', '요기로', '이계좌로', '이번호로'];

/// Verbs that send money somewhere.
const koSendVerbs = ['보내', '넣어', '부쳐', '쏴', '입금', '이체', '송금'];

/// Counter words after 만 or 천 that make a number no amount (5천 걸음).
const koCounters = [
  '개월', '시간', '마리', '걸음', '명', '개', '번', '살', '년', '분', '층', '호', '점', '등', '위', //
  '장', '권', '대', '병', '잔', '회', 'km', 'kg',
];
