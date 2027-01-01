import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/ledger_models.dart';
import '../utils/number_formatter.dart';

class ParsedTransactionMessage {
  const ParsedTransactionMessage({
    required this.rawText,
    required this.ignored,
    this.hasAmount = false,
    this.hasTriggerWord = false,
    this.amount,
    this.merchant,
    this.transactionType,
    this.last4,
    this.institutionName,
    this.matchedTriggerWord,
    this.matchedIgnoreWord,
    this.transactionDate,
    this.sender,
    this.packageName,
    this.appName,
    this.fromLast4,
    this.toLast4,
    this.fromAccountHint,
    this.toAccountHint,
  });

  final String rawText;
  final bool ignored;
  final bool hasAmount;
  final bool hasTriggerWord;
  final Money? amount;
  final String? merchant;
  final String? transactionType;
  final String? last4;
  final String? institutionName;
  final String? matchedTriggerWord;
  final String? matchedIgnoreWord;
  final DateTime? transactionDate;
  final String? sender;
  final String? packageName;
  final String? appName;
  final String? fromLast4;
  final String? toLast4;
  final String? fromAccountHint;
  final String? toAccountHint;
}

ParsedTransactionMessage parseTransactionMessage(
  String rawText, {
  String fallbackCurrency = kDefaultCurrency,
  List<String> triggerWords = kDefaultSmsTriggerWords,
  List<String> ignoreWords = kDefaultSmsIgnoreWords,
  String? sender,
  String? packageName,
  String? appName,
  DateTime? receivedAt,
}) {
  final rawTrimmed = rawText.trim();
  if (rawTrimmed.isEmpty) {
    return ParsedTransactionMessage(
      rawText: '',
      ignored: true,
      sender: sender,
      packageName: packageName,
      appName: appName,
    );
  }
  // Parse a copy with Unicode spaces (NBSP, narrow NBSP, thin space) turned
  // into plain spaces so "1 234,56" groups read the same as "1 234,56";
  // rawText keeps the message exactly as received.
  final text = normalizeCaptureSpaces(rawTrimmed);

  final normalized = text.toLowerCase();
  final extractedAmount = _extractAmount(
    text,
    fallbackCurrency: fallbackCurrency,
  );
  final amountMinor = extractedAmount?.minor;
  final matchedTrigger = findMatchingTriggerWord(normalized, triggerWords);
  final parsedAmount = extractedAmount == null
      ? null
      : Money(
          amountMinor: extractedAmount.minor,
          currency: extractedAmount.currency,
        );
  final transactionType = _detectTransactionType(text);
  final institutionName = _detectInstitution(
    normalized,
    sender: sender,
    packageName: packageName,
    appName: appName,
  );
  final merchant = _extractMerchant(
    text,
    transactionType: transactionType,
    institutionName: institutionName,
  );
  final last4 = _extractLast4(text);
  final txDate = extractTransactionDateTime(text, fallbackNow: receivedAt);
  final transferCues = _extractTransferClauses(text);

  // 1. Reject anything matching an ignore word (OTP, promo, reminder,
  //    request, failure, ...) even if it also looks transactional.
  final matchedIgnore = findMatchingIgnoreWord(normalized, ignoreWords);
  if (matchedIgnore != null) {
    return ParsedTransactionMessage(
      rawText: rawTrimmed,
      ignored: true,
      hasAmount: amountMinor != null,
      hasTriggerWord: matchedTrigger != null,
      amount: parsedAmount,
      merchant: merchant,
      transactionType: transactionType,
      last4: last4,
      institutionName: institutionName,
      matchedTriggerWord: matchedTrigger,
      matchedIgnoreWord: matchedIgnore,
      transactionDate: txDate,
      sender: sender,
      packageName: packageName,
      appName: appName,
      fromLast4: transferCues?.fromLast4,
      toLast4: transferCues?.toLast4,
      fromAccountHint: transferCues?.fromHint,
      toAccountHint: transferCues?.toHint,
    );
  }

  // 2. A real, completed transaction needs BOTH an amount and a trigger word.
  //    This is the exact rule the native SMS receiver applies, so a
  //    notification is raised if and only if a review candidate is created.
  if (amountMinor == null || matchedTrigger == null) {
    return ParsedTransactionMessage(
      rawText: rawTrimmed,
      ignored: true,
      hasAmount: amountMinor != null,
      hasTriggerWord: matchedTrigger != null,
      amount: parsedAmount,
      merchant: merchant,
      transactionType: transactionType,
      last4: last4,
      institutionName: institutionName,
      matchedTriggerWord: matchedTrigger,
      transactionDate: txDate,
      sender: sender,
      packageName: packageName,
      appName: appName,
      fromLast4: transferCues?.fromLast4,
      toLast4: transferCues?.toLast4,
      fromAccountHint: transferCues?.fromHint,
      toAccountHint: transferCues?.toHint,
    );
  }

  return ParsedTransactionMessage(
    rawText: rawTrimmed,
    ignored: false,
    hasAmount: true,
    hasTriggerWord: true,
    amount: parsedAmount,
    merchant: merchant,
    transactionType: transactionType ?? 'expense',
    last4: last4,
    institutionName: institutionName,
    matchedTriggerWord: matchedTrigger,
    transactionDate: txDate,
    sender: sender,
    packageName: packageName,
    appName: appName,
    fromLast4: transferCues?.fromLast4,
    toLast4: transferCues?.toLast4,
    fromAccountHint: transferCues?.fromHint,
    toAccountHint: transferCues?.toHint,
  );
}

/// Shared accept predicate. Mirrors the native Android pre-filter so the
/// notification and the review queue always agree.
bool smsLooksLikeTransaction(
  String rawText, {
  List<String> triggerWords = kDefaultSmsTriggerWords,
  List<String> ignoreWords = kDefaultSmsIgnoreWords,
}) => !parseTransactionMessage(
  rawText,
  triggerWords: triggerWords,
  ignoreWords: ignoreWords,
).ignored;

String? _findMatchingWord(String normalizedText, List<String> words) {
  for (final raw in words) {
    final word = raw.trim().toLowerCase();
    if (word.isEmpty) continue;
    final pattern = RegExp(
      '(^|[^\\p{L}\\p{N}])${RegExp.escape(word)}(?=[^\\p{L}\\p{N}]|\$)',
      unicode: true,
      caseSensitive: false,
    );
    if (pattern.hasMatch(normalizedText)) {
      return raw;
    }
  }
  return null;
}

final RegExp _unicodeSpaceRegex = RegExp(
  '[\u00A0\u2007\u2008\u2009\u200A\u202F\u205F\u3000]',
);

/// Turns the Unicode spaces banks and apps use inside grouped amounts
/// ("1 234,56", "1 234,56") into plain spaces. Keep identical to
/// `normalizeCaptureSpaces` in CaptureNotificationHelper.kt.
String normalizeCaptureSpaces(String text) =>
    text.replaceAll(_unicodeSpaceRegex, ' ');

final RegExp _referenceIdRegex = RegExp(
  r'(?<![A-Za-z])(?:(?:upi\s*)?(?:ref(?:erence)?|utr|rrn)(?![A-Za-z])\.?\s*(?:no|num|number|id)?\.?|(?:txn|trxn|tran|transaction)\s*(?:id|no|number|ref(?:erence)?(?:\s*no)?)(?![A-Za-z])\.?)\s*[:#\-]?\s*([A-Za-z0-9]*[0-9][A-Za-z0-9]*)',
  caseSensitive: false,
);

/// The bank or UPI reference of a transaction message ("UPI Ref 4123",
/// "UTR: N123456", "Txn ID AB12CD"), upper-cased, or `null`. Two captures
/// with different references are always different transactions.
String? extractTransactionReference(String? text) {
  if (text == null || text.isEmpty) return null;
  for (final match in _referenceIdRegex.allMatches(text)) {
    final value = match.group(1)!;
    if (value.length >= 3) return value.toUpperCase();
  }
  return null;
}

/// Card-use wording that confirms a completed spend without any of the
/// user-editable trigger words ("Thank you for using your HDFC Bank Card",
/// "your card has been used"). Always active so existing saved word lists
/// also accept them. Keep identical to `BUILT_IN_TRIGGER_PHRASES` in
/// CaptureNotificationHelper.kt.
const List<String> kBuiltInCaptureTriggerPhrases = [
  'thank you for using',
  'has been used',
  'was used',
];

/// Wording of promotions, money requests and scheduled-payment reminders
/// that also contain trigger words and an amount. Always active, in addition
/// to the user's ignore words. Keep identical to `BUILT_IN_IGNORE_PHRASES` in
/// CaptureNotificationHelper.kt.
const List<String> kBuiltInCaptureIgnorePhrases = [
  'get cashback',
  'earn cashback',
  'win cashback',
  'assured cashback',
  'cashback of up to',
  'cashback up to',
  'cashback upto',
  'has requested money',
  'has requested',
  'is requesting',
  'requesting money',
  'money request',
  'collect request',
  'is scheduled',
  'scheduled for',
  'will be auto-debited',
  'will be auto debited',
  'upcoming emi',
  'emi due',
];

/// The trigger word (or built-in card-use phrase) in [normalizedText].
/// Kept identical to the Android receivers' `findMatchingTriggerWord`.
String? findMatchingTriggerWord(
  String normalizedText,
  List<String> triggerWords,
) =>
    _findMatchingWord(normalizedText, triggerWords) ??
    _findMatchingWord(normalizedText, kBuiltInCaptureTriggerPhrases);

/// Transaction phrases that contain a promo ignore word ("sale"). They are
/// blanked before ignore matching so a "point of sale" debit is not dropped
/// as a promotion. Keep identical to `IGNORE_WORD_EXCEPTION` in
/// CaptureNotificationHelper.kt; the shared parity corpus checks both.
final _ignoreWordException = RegExp(
  r'(?<![\p{L}\p{N}])point[\s-]+of[\s-]+sale(?![\p{L}\p{N}])',
  unicode: true,
  caseSensitive: false,
);

/// The ignore word in [normalizedText], if any (the user's ignore words first,
/// then [kBuiltInCaptureIgnorePhrases]). Used by the parser and kept
/// identical to the Android receivers' `findMatchingIgnoreWord`.
String? findMatchingIgnoreWord(
  String normalizedText,
  List<String> ignoreWords,
) {
  final text = normalizedText.replaceAll(_ignoreWordException, ' ');
  return _findMatchingWord(text, ignoreWords) ??
      _findMatchingWord(text, kBuiltInCaptureIgnorePhrases);
}

const Map<String, String> _packageToInstitution = {
  'co.uk.getmondo': 'Monzo',
  'com.monzo.android': 'Monzo',
  'com.revolut.revolut': 'Revolut',
  'com.chase.sig.android': 'Chase',
  'com.amex.android.amexmobile': 'Amex',
  'com.capitalone.mobile': 'Capital One',
  'com.paypal.android.p2pmobile': 'PayPal',
  'com.venmo': 'Venmo',
  'com.starlingbank.android': 'Starling',
  'com.transferwise.android': 'Wise',
  'org.westpac.bank': 'Westpac',
  'com.commbank.netbank': 'CommBank',
  'net.bnz.boost': 'BNZ',
  'com.phonepe.app': 'PhonePe',
  'net.one97.paytm': 'Paytm',
  'com.google.android.apps.nbu.paisa.user': 'GPay',
};

/// Generic financial/email aggregator packages whose app name should NOT be
/// treated as the bank institution or account name.
const Set<String> kAggregatorNotificationPackages = {
  'com.google.android.gm',
  'com.microsoft.office.outlook',
  'com.samsung.android.email.provider',
  'com.yahoo.mobile.client.android.mail',
  'com.google.android.apps.walletnfcrel',
};

final Map<String, RegExp> _institutionPatterns = {
  'HDFC': RegExp(r'\b(?:hdfc|hdfcbank|hdfcbk)\b'),
  'ICICI': RegExp(r'\b(?:icici|icicibank|icicib)\b'),
  'SBI': RegExp(r'\b(?:sbi|sbiinb|sbiupi|state bank)\b'),
  'Axis': RegExp(r'\b(?:axis|axisbank|axisbk)\b'),
  'Kotak': RegExp(r'\b(?:kotak|kotakb)\b'),
  'Yes Bank': RegExp(r'\b(?:yes bank|yesbank|yesbnk)\b'),
  'IndusInd': RegExp(r'\b(?:indusind)\b'),
  'Chase': RegExp(r'\b(?:chase)\b'),
  'Citi': RegExp(r'\b(?:citi|citibank|citibk)\b'),
  'Capital One': RegExp(r'\b(?:capital one|capitalone)\b'),
  'Wells Fargo': RegExp(r'\b(?:wells fargo)\b'),
  'BoA': RegExp(r'\b(?:bank of america|bofa)\b'),
  'Amex': RegExp(r'\b(?:amex|american express)\b'),
  'Discover': RegExp(r'\b(?:discover)\b'),
  'Revolut': RegExp(r'\b(?:revolut)\b'),
  'Monzo': RegExp(r'\b(?:monzo|getmondo)\b'),
  'Starling': RegExp(r'\b(?:starling|starling bank)\b'),
  'Wise': RegExp(r'\b(?:wise|transferwise)\b'),
  'Barclays': RegExp(r'\b(?:barclays)\b'),
  'HSBC': RegExp(r'\b(?:hsbc)\b'),
  'Lloyds': RegExp(r'\b(?:lloyds|lloyds bank)\b'),
  'Halifax': RegExp(r'\b(?:halifax)\b'),
  'NatWest': RegExp(r'\b(?:natwest)\b'),
  'Santander': RegExp(r'\b(?:santander)\b'),
  'Nationwide': RegExp(r'\b(?:nationwide)\b'),
  'Standard Chartered': RegExp(r'\b(?:standard chartered|stanchart)\b'),
  'CommBank': RegExp(r'\b(?:commbank|commonwealth bank)\b'),
  'Westpac': RegExp(r'\b(?:westpac)\b'),
  'BNZ': RegExp(r'\b(?:bnz)\b'),
  'PayPal': RegExp(r'\b(?:paypal)\b'),
  'Venmo': RegExp(r'\b(?:venmo)\b'),
  'Paytm': RegExp(r'\b(?:paytm|paytm bank)\b'),
  'PhonePe': RegExp(r'\b(?:phonepe)\b'),
  'GPay': RegExp(r'\b(?:gpay|google pay)\b'),
};

final RegExp _smsDltPrefixRegex = RegExp(r'^[A-Za-z]{2}-');

String? _detectInstitution(
  String normalized, {
  String? sender,
  String? packageName,
  String? appName,
}) {
  if (packageName != null && packageName.trim().isNotEmpty) {
    final pkgInst = _packageToInstitution[packageName.trim().toLowerCase()];
    if (pkgInst != null) return pkgInst;
  }
  for (final entry in _institutionPatterns.entries) {
    if (entry.value.hasMatch(normalized)) {
      return entry.key;
    }
  }
  final isAggregator =
      packageName != null &&
      kAggregatorNotificationPackages.contains(
        packageName.trim().toLowerCase(),
      );
  if (!isAggregator) {
    for (final rawHint in [sender, appName]) {
      if (rawHint == null || rawHint.trim().isEmpty) continue;
      final hintNorm = rawHint
          .trim()
          .replaceFirst(_smsDltPrefixRegex, '')
          .toLowerCase();
      for (final entry in _institutionPatterns.entries) {
        if (entry.value.hasMatch(hintNorm)) {
          return entry.key;
        }
      }
    }
  }
  return null;
}

/// Generic financial/descriptive words excluded from distinctive account-name
/// token matching so generic messages like "on your card today" never match an
/// account named "Oyster Card" or "Savings Account".
const Set<String> kAccountNameStopWords = {
  'card',
  'cards',
  'bank',
  'banks',
  'account',
  'accounts',
  'acct',
  'ac',
  'savings',
  'saving',
  'checking',
  'current',
  'credit',
  'debit',
  'wallet',
  'wallets',
  'cash',
  'money',
  'pay',
  'payment',
  'payments',
  'fund',
  'funds',
  'loan',
  'loans',
  'overdraft',
  'investment',
  'investments',
  'my',
  'the',
  'and',
  'for',
  'main',
  'primary',
  'personal',
  'joint',
  'business',
  'online',
  'digital',
  'prepaid',
  'virtual',
  'everyday',
  'spending',
  'bills',
  'usd',
  'gbp',
  'inr',
  'eur',
  'aed',
  'aud',
  'cad',
  'sgd',
  'jpy',
  'chf',
  'cny',
};

final RegExp _accountTokenSplitRegex = RegExp(r'[^a-z0-9]+');

/// Tokenizes [text] into lowercase alphanumeric words (>1 char), excluding
/// generic financial stop-words in [kAccountNameStopWords].
Set<String> tokenizeDistinctiveAccountWords(String text) {
  return text
      .toLowerCase()
      .split(_accountTokenSplitRegex)
      .where((t) => t.length > 1 && !kAccountNameStopWords.contains(t))
      .toSet();
}

/// Checks whether [phrase] appears in [haystack] on word boundaries.
bool containsWholePhrase(String haystack, String phrase) {
  final clean = phrase.trim().toLowerCase();
  if (clean.isEmpty) return false;
  return RegExp(
    '(^|[^a-z0-9])${RegExp.escape(clean)}(?=[^a-z0-9]|\$)',
    caseSensitive: false,
  ).hasMatch(haystack);
}

final Map<String, RegExp> _currencyPatterns = {
  'INR': RegExp(r'\bINR\b|\bRs\.?\b|₹', caseSensitive: false),
  'AUD': RegExp(r'\bAUD\b|A\$', caseSensitive: false),
  'CAD': RegExp(r'\bCAD\b|C\$', caseSensitive: false),
  'SGD': RegExp(r'\bSGD\b|S\$', caseSensitive: false),
  'NZD': RegExp(r'\bNZD\b', caseSensitive: false),
  'HKD': RegExp(r'\bHKD\b', caseSensitive: false),
  'USD': RegExp(r'\bUSD\b|\$', caseSensitive: false),
  'GBP': RegExp(r'\bGBP\b|£', caseSensitive: false),
  'EUR': RegExp(r'\bEUR\b|€', caseSensitive: false),
  'AED': RegExp(r'\bAED\b', caseSensitive: false),
  'SAR': RegExp(r'\bSAR\b', caseSensitive: false),
  'QAR': RegExp(r'\bQAR\b', caseSensitive: false),
  'KWD': RegExp(r'\bKWD\b', caseSensitive: false),
  'BHD': RegExp(r'\bBHD\b', caseSensitive: false),
  'OMR': RegExp(r'\bOMR\b', caseSensitive: false),
  'TND': RegExp(r'\bTND\b', caseSensitive: false),
  'IQD': RegExp(r'\bIQD\b', caseSensitive: false),
  'JOD': RegExp(r'\bJOD\b', caseSensitive: false),
  'LYD': RegExp(r'\bLYD\b', caseSensitive: false),
  'KRW': RegExp(r'\bKRW\b|₩', caseSensitive: false),
  'VND': RegExp(
    r'\bVND\b|₫|(?<=[0-9] ?)đ(?![A-Za-z\u00C0-\u1EF9])|đ(?= ?[0-9])',
    caseSensitive: false,
  ),
  'CLP': RegExp(r'\bCLP\b', caseSensitive: false),
  'ISK': RegExp(r'\bISK\b', caseSensitive: false),
  // Upper-case only so the English word "try" is never read as Turkish lira.
  'TRY': RegExp(r'\bTRY\b|₺'),
  'SEK': RegExp(r'\bSEK\b', caseSensitive: false),
  'NOK': RegExp(r'\bNOK\b', caseSensitive: false),
  'DKK': RegExp(r'\bDKK\b', caseSensitive: false),
  'PLN': RegExp(r'\bPLN\b|zł', caseSensitive: false),
  'CNY': RegExp(r'\bCNY\b', caseSensitive: false),
  'JPY': RegExp(r'\bJPY\b|¥', caseSensitive: false),
  'CHF': RegExp(r'\bCHF\b|₣', caseSensitive: false),
  'MYR': RegExp(r'\bMYR\b|\bRM(?=\s?[0-9])'),
  'IDR': RegExp(r'\bIDR\b|\bRp\.?(?=\s?[0-9])'),
  'PHP': RegExp(r'\bPHP\b|₱'),
  'THB': RegExp(r'\bTHB\b|฿'),
  'NGN': RegExp(r'\bNGN\b|₦'),
  'KES': RegExp(r'\bKES\b|\bK[Ss]h\.?(?=\s?[0-9])'),
  'BDT': RegExp(r'\bBDT\b|৳'),
  'PKR': RegExp(r'\bPKR\b'),
  'LKR': RegExp(r'\bLKR\b'),
  'NPR': RegExp(r'\bNPR\b'),
  'ZAR': RegExp(r'\bZAR\b|' + _randAmountPattern),
};

// South African rand written as a bare "R" prefix ("R450.00"). Only accepted
// with exactly two decimals so references such as "R12345" are never amounts.
const String _randAmountPattern =
    r'(?<![A-Za-z0-9])R\s?([0-9]{1,3}(?:[ ,][0-9]{3})*\.[0-9]{2})(?![0-9])';

String? _detectCurrency(String text) {
  for (final entry in _currencyPatterns.entries) {
    if (entry.value.hasMatch(text)) {
      return entry.key;
    }
  }
  return null;
}

int _minorDigits(String currency) => switch (currency.toUpperCase()) {
  'JPY' ||
  'KRW' ||
  'VND' ||
  'CLP' ||
  'ISK' ||
  'PYG' ||
  'UGX' ||
  'RWF' ||
  'XAF' ||
  'XOF' ||
  'XPF' ||
  'DJF' ||
  'GNF' ||
  'KMF' ||
  'BIF' ||
  'VUV' => 0,
  'BHD' || 'KWD' || 'OMR' || 'TND' || 'IQD' || 'JOD' || 'LYD' => 3,
  _ => 2,
};

// Currency markers that may precede an amount ("RM 45.00", "Rp1.500.000").
// Keep identical to CaptureNotificationHelper.kt; the shared corpus
// test/fixtures/capture_parity_corpus.json is asserted on both sides.
const String _amountCurrencyPrefix =
    r'INR|\bRs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$|CNY|JPY|¥|CHF|₣|KWD|BHD|OMR|TND|IQD|JOD|LYD|KRW|VND|CLP|ISK|SAR|QAR|TRY|SEK|NOK|DKK|PLN|HKD|NZD|₩|₺|zł|₱|฿|₦|৳|₫|đ|\b(?:MYR|RM|IDR|Rp\.?|ZAR|PHP|THB|NGN|KES|KSh\.?|BDT|PKR|LKR|NPR|kr\.?)';
// Currency markers that may follow an amount ("45,00 zł", "250 kr").
const String _amountCurrencySuffix =
    r'INR|\bRs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$|CNY|JPY|¥|CHF|₣|KWD|BHD|OMR|TND|IQD|JOD|LYD|KRW|VND|CLP|ISK|SAR|QAR|TRY|SEK|NOK|DKK|PLN|HKD|NZD|₩|₺|zł|₱|฿|₦|৳|₫|đ(?![A-Za-z\u00C0-\u1EF9])|(?:MYR|RM|IDR|Rp|ZAR|PHP|THB|NGN|KES|KSh|BDT|PKR|LKR|NPR|kr)\b';
const String _amountNumber =
    r'([0-9]{1,3}(?:\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+(?:[.,][0-9]+)*)';

final List<RegExp> _amountPatterns = [
  // 1. Explicit amount markers with currency codes
  RegExp(
    '(?:Amt|Amount|Sum|Value|$_amountCurrencyPrefix)[:\\s]*$_amountNumber',
    caseSensitive: false,
  ),
  // 2. Numeric values followed by currency
  RegExp('$_amountNumber\\s*(?:$_amountCurrencySuffix)', caseSensitive: false),
  // 3. Action keywords followed by amount. The gap is bounded and may not run
  //    through an account/card reference or a masked number, so "debited from
  //    A/c XX1234" never turns the last 4 digits into the amount.
  RegExp(
    '(?:debited|credited|spent|paid|received|withdrawn|purchase(?:d)?|sent|charge of|Refund of|fee of|deducted|remitted|txn of|transfer of)(?:(?!\\b(?:a/c|ac|acct|account|card|ending)\\b)\\D){1,24}?(?<![xX*•.…])$_amountNumber',
    caseSensitive: false,
  ),
  // 4. South African rand with a bare "R" prefix.
  RegExp(_randAmountPattern),
];
final RegExp _europeanDecimalCommaRegex = RegExp(r',[0-9]{1,3}$');
// Balance, available-limit and credit-limit clauses ("Avl. Bal. INR 12,345",
// "Avl Lmt: Rs 45,000", "Bal-Rs.200") are removed before the amount is read.
// Every keyword sits on word boundaries so names such as "IQBAL" keep their
// amount. Keep identical to BALANCE_AND_LIMIT_CLAUSE_REGEX in
// CaptureNotificationHelper.kt.
final RegExp _balanceAndLimitClauseRegex = RegExp(
  '(?<![A-Za-z0-9])(?:(?:avl|avail(?:able)?|new|curr(?:ent)?|closing|total|ledger|a/c)\\.?\\s*bal(?:ance)?|bal(?:ance)?|(?:avl|avail(?:able)?)\\.?\\s*(?:cr(?:edit)?\\.?\\s*)?(?:lmt|limit)|(?:credit|cr)\\.?\\s*(?:lmt|limit)|limit\\s+left|lmt)(?![A-Za-z0-9])\\.?\\s*(?:is|:|-|=|of)?\\s*[:\\-]?\\s*(?:$_amountCurrencyPrefix)?\\s*[0-9]+(?:[.,][0-9]+|\\s[0-9]{3})*',
  caseSensitive: false,
);

/// Largest accepted amount in major units. High-denomination currencies
/// ("Rp 15.000.000", "₫ 2.500.000") get more room; anything at or above the
/// limit (phone or reference numbers) is not an amount. Every limit stays far
/// inside the 2^53 safe-integer range in minor units. Keep identical to
/// `maxCaptureMajor` in CaptureNotificationTracker.kt.
int _maxCaptureMajor(String currency) => switch (currency.toUpperCase()) {
  'IDR' ||
  'VND' ||
  'KRW' ||
  'IRR' ||
  'LAK' ||
  'UZS' ||
  'PYG' ||
  'GNF' ||
  'LBP' ||
  'COP' ||
  'UGX' ||
  'MGA' ||
  'KHR' ||
  'MMK' ||
  'TZS' ||
  'SLL' ||
  'CLP' ||
  'HUF' ||
  'ISK' => 1000000000000,
  _ => 1000000000,
};

final RegExp _groupingSpaceRegex = RegExp(r'\s');

int? _parseNormalizedMinorUnits(String raw, String currency) {
  var value = raw.replaceAll(_groupingSpaceRegex, '');
  final digits = _minorDigits(currency);
  final hasDot = value.contains('.');
  final hasComma = value.contains(',');
  if (hasDot && hasComma) {
    if (value.lastIndexOf(',') > value.lastIndexOf('.')) {
      value = value.replaceAll('.', '').replaceAll(',', '.');
    } else {
      value = value.replaceAll(',', '');
    }
  } else if (hasComma) {
    if (digits > 0 && _europeanDecimalCommaRegex.hasMatch(value)) {
      final parts = value.split(',');
      if (parts.length == 2 && parts[1].length <= digits) {
        value = '${parts[0]}.${parts[1]}';
      } else {
        value = value.replaceAll(',', '');
      }
    } else {
      value = value.replaceAll(',', '');
    }
  } else if (hasDot) {
    final parts = value.split('.');
    if (parts.length > 2) {
      // "1.500.000" groups thousands with dots in every currency.
      if (!parts.skip(1).every((p) => p.length == 3)) return null;
      value = value.replaceAll('.', '');
    } else if (parts[1].length == 3 && digits != 3) {
      // A lone dot before exactly three digits can only be a thousands
      // separator ("Rp 125.000", "EUR 1.234") unless the currency itself has
      // three decimals ("KWD 1.234").
      value = value.replaceAll('.', '');
    }
  }
  final parsedMinor = parseDecimalMinorUnits(value, digits);
  if (parsedMinor == null || parsedMinor <= 0) return null;
  final effectiveMax =
      _maxCaptureMajor(currency) * math.pow(10, digits).toInt();
  if (parsedMinor >= effectiveMax) return null;
  return parsedMinor;
}

/// Finds the transaction amount, ignoring balance/limit clauses. The currency
/// comes from the marker next to the matched amount, then the rest of the
/// message, then [fallbackCurrency]; [forcedCurrency] skips detection.
({int minor, String currency})? _extractAmount(
  String rawText, {
  required String fallbackCurrency,
  String? forcedCurrency,
}) {
  final text = normalizeCaptureSpaces(rawText);
  final sanitized = text.replaceAll(_balanceAndLimitClauseRegex, ' ');
  final messageCurrency =
      forcedCurrency ??
      _detectCurrency(sanitized) ??
      _detectCurrency(text) ??
      fallbackCurrency;
  for (final pattern in _amountPatterns) {
    final match = pattern.firstMatch(sanitized);
    if (match == null) continue;
    final currency =
        forcedCurrency ??
        _currencyNextToAmount(match.group(0)!, messageCurrency);
    final minor = _parseNormalizedMinorUnits(match.group(1)!, currency);
    if (minor != null) return (minor: minor, currency: currency);
  }
  return null;
}

// Bare symbols shared by several currencies, with the currency
// [_detectCurrency] picks for them when no code is present.
const Map<String, ({String defaultCode, Set<String> family})>
_sharedCurrencySymbols = {
  r'$': (
    defaultCode: 'USD',
    family: {'USD', 'AUD', 'CAD', 'SGD', 'NZD', 'HKD'},
  ),
  '¥': (defaultCode: 'JPY', family: {'JPY', 'CNY'}),
};

String _currencyNextToAmount(String matched, String messageCurrency) {
  final local = _detectCurrency(matched);
  if (local == null) return messageCurrency;
  for (final entry in _sharedCurrencySymbols.entries) {
    final symbol = entry.value;
    // "CNY ¥100.50": the bare ¥ next to the amount defers to the explicit
    // code elsewhere in the message.
    if (local == symbol.defaultCode &&
        matched.contains(entry.key) &&
        !matched.toUpperCase().contains(local) &&
        symbol.family.contains(messageCurrency)) {
      return messageCurrency;
    }
  }
  return local;
}

final RegExp _emojiStripRegex = RegExp(
  r'[\u{1F300}-\u{1F5FF}\u{1F900}-\u{1F9FF}\u{1F600}-\u{1F64F}\u{1F680}-\u{1F6FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{FE0F}]',
  unicode: true,
);
final RegExp _whitespaceRegex = RegExp(r'\s+');
const String _merchantChars = r"A-Za-z0-9 &._'\/+-";
// Words that end a merchant name. Each sits on a word boundary so names such
// as "ONLINE STORE" or "HASSAN" are not cut at "on"/"has".
const String _merchantStops =
    r"(?:(?:from|on|using|via|ref|bal|avl|available|was|has|is|you(?:'ve|\s+have)\s+spent|your\s+new\s+balance|with(?:\s+your)?\s+(?:card|debit\s+card|credit\s+card|a/c|acct|account))(?![A-Za-z])|effectu|₹|\$|€|£|Rs(?![A-Za-z]))";
// A currency amount right after "at/to/for" ("for Rs 500.00 at AMAZON") is
// the amount, not the merchant.
const String _amountStart =
    r'(?:Rs\.?|INR|USD|EUR|GBP|AED|SGD|AUD|CAD|Rp\.?|IDR|VND|₹|\$|€|£|¥|₫)\s*\d';
final List<RegExp> _merchantPatterns = [
  // 0. Explicit Refunds
  RegExp(
    '\\brefund of\\s+.*?\\bfrom\\s+([$_merchantChars]+?)(?=\\s+(?:has|is|was|on|via|ref)|[:;\\(\\[\\r\\n]|[\\.,]\\s|[\\.,]?\$)',
    caseSensitive: false,
  ),
  // 1. Generic postpositions with semicolons (very strong separator in Indian bank SMS)
  RegExp(
    '[;]\\s*([$_merchantChars]+)\\s+(?:credited|debited)\\b',
    caseSensitive: false,
  ),
  // 2. UPI / VPA markers (very common in India)
  RegExp(r'\b(?:vpa|upi|info)[:\s-]+([A-Za-z0-9&@._-]+)', caseSensitive: false),
  // 3. "paid <merchant>" or "transfer to <merchant>" or "spent at <merchant>"
  RegExp(
    '\\b(?:paid to|paid at|paid|transfer to|spent at)\\s+(?!$_amountStart)([$_merchantChars]+?)(?=\\s+$_merchantStops|[:;\\(\\[\\r\\n]|[\\.,]\\s|[\\.,]?\$)',
    caseSensitive: false,
  ),
  // 4. Indian explicit "debited from ... to <merchant>"
  RegExp(
    '\\bfrom\\s+(?:[A-Za-z0-9]+\\s+)*(?:a\\/c|card|acct).*?\\bto\\s+([A-Za-z0-9 &@._\'\\/+-]+?)(?=\\s+(?:on|using|via|ref)|[:;\\(\\[\\r\\n]|[\\.,]\\s|[\\.,]?\$)',
    caseSensitive: false,
  ),
  // 4b. P2P incoming: "<Name> sent you £25.00" / "Monzo: Alice paid you"
  RegExp(
    '(?:^|:\\s+)([$_merchantChars]+?)\\s+(?:sent you|paid you|transferred you)\\b',
    caseSensitive: false,
  ),
  // 5. "at <merchant>" or "to <merchant>" (avoiding common false positives)
  RegExp(
    '\\b(?:at|to|towards|favouring|for)\\s+(?!your\\s+(?:card|account|a\\/c|bank)\\b|card\\b|a\\/c\\b|acct\\b|account\\b|using\\b|the\\s+rate\\b|more\\s+(?:details|info|information)\\b|$_amountStart)([$_merchantChars]+?)(?=\\s+$_merchantStops|[:;\\(\\[\\r\\n]|[\\.,]\\s|[\\.,]?\$)',
    caseSensitive: false,
  ),
  // 6. "credited by <merchant>" or "from <merchant>"
  RegExp(
    '\\b(?:by|from)\\s+(?!your\\s+(?:card|account|a\\/c|bank|savings|checking)\\b|a\\/c\\b|acct\\b|account\\b|card\\b|bank\\b)([$_merchantChars]+?)(?=\\s+(?:on|using|via|ref|bal|avl|available|has|is|to\\b)|[:;\\(\\[\\r\\n]|[\\.,]\\s|[\\.,]?\$)',
    caseSensitive: false,
  ),
  // 7. Generic postpositions with dashes
  RegExp(
    '[-]\\s*([$_merchantChars]+)\\s+(?:credited|debited)\\b',
    caseSensitive: false,
  ),
];
final RegExp _smsBlockDigitsRegex = RegExp(r'^\d{8,12}$');
final RegExp _smsBlockTextRegex = RegExp(
  r'block\s+.*\bto\b',
  caseSensitive: false,
);
final RegExp _numericRefRegex = RegExp(r'^[\d.\-]+$');
final RegExp _asteriskHashRegex = RegExp(r'[*#]');
const Set<String> _merchantNoiseWords = {
  'bal',
  'available',
  'balance',
  'account',
  'card',
  'bank',
  'your',
  'to',
  'at',
  'from',
  'for',
  'by',
  'in',
  'on',
  'via',
  'a/c',
  'acct',
  'debited',
  'credited',
  'sent',
  'received',
  'transferred',
  'transaction',
  'txn',
  'notification',
  'alert',
  'statement notice',
  'help',
  'support',
  'assistance',
  'queries',
  'details',
  'info',
  'information',
  'fraud',
  'security',
  'dispute',
  'auto renew',
  'auto-renew',
  'renew',
  'unknown',
  'upi',
  'user',
  'ref',
  'ref no',
  'reference',
  'vpa',
  'imps',
  'neft',
  'rtgs',
  'customer',
  'dear customer',
  'dear user',
};

const Set<String> _nonMerchantPhrases = {
  'think about',
  'more details',
  'more info',
  'more information',
  'full details',
  'your card',
  'your account',
  'your a/c',
  'your bank',
  'my account',
  'this transaction',
  'this payment',
  'customer care',
  'auto renew',
  'auto-renew',
  'stop this',
  'report fraud',
  'block card',
  'view statement',
  'check balance',
  'learn more',
  'opt out',
};

const Set<String> _nonMerchantInfinitiveStarters = {
  'think',
  'view',
  'check',
  'know',
  'manage',
  'block',
  'report',
  'cancel',
  'stop',
  'verify',
  'confirm',
  'update',
  'activate',
  'disable',
  'enable',
  'download',
  'protect',
  'secure',
  'approve',
  'decline',
  'learn',
  'see',
  'get',
  'make',
  'keep',
  'track',
  'claim',
  'redeem',
  'avoid',
  'change',
  'reset',
  'login',
  'unsubscribe',
};

bool _isNonMerchantPhrase(String candidate) {
  final lower = candidate.trim().toLowerCase();
  if (lower.isEmpty) return true;
  if (_merchantNoiseWords.contains(lower) ||
      _nonMerchantPhrases.contains(lower)) {
    return true;
  }
  final words = lower
      .split(_whitespaceRegex)
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return true;
  // "UPI user", "Ref No": every word is noise.
  if (words.every(_merchantNoiseWords.contains)) return true;
  if (words.length >= 2 &&
      _nonMerchantInfinitiveStarters.contains(words.first) &&
      candidate.trim() == candidate.trim().toLowerCase()) {
    // Lowercase verb phrases like "think about", "block your card", "view details"
    return true;
  }
  if (words.length >= 2 &&
      (words.first == 'your' ||
          words.first == 'this' ||
          words.first == 'my' ||
          words.first == 'the') &&
      _merchantNoiseWords.contains(words[1])) {
    return true;
  }
  return false;
}

/// Checks whether a raw merchant string is noise, a preposition,
/// or a sender ID / phone number (e.g. "to", "at", "919951860002 AXISBK").
bool isNoiseOrSenderMerchant(String? name) {
  if (name == null) return true;
  final trimmed = name.trim();
  if (trimmed.isEmpty) return true;
  if (_isNonMerchantPhrase(trimmed)) return true;
  // If it starts with 7+ digits (e.g. phone number like "919951860002 AXISBK" or "+91995...")
  if (RegExp(r'^\+?\d{7,}').hasMatch(trimmed)) return true;
  return false;
}

/// Returns a clean merchant name if valid, or attempts to re-parse from [rawText],
/// or returns null if no valid merchant can be determined.
String? resolveCleanMerchant(String? candidateMerchant, {String? rawText}) {
  if (!isNoiseOrSenderMerchant(candidateMerchant)) {
    return candidateMerchant!.trim();
  }
  if (rawText != null && rawText.trim().isNotEmpty) {
    final parsed = parseTransactionMessage(rawText);
    if (!isNoiseOrSenderMerchant(parsed.merchant)) {
      return parsed.merchant!.trim();
    }
  }
  return null;
}

String? _extractMerchant(
  String text, {
  String? transactionType,
  String? institutionName,
}) {
  // Strip emojis and normalize whitespace
  final cleanText = text
      .replaceAll(_emojiStripRegex, '')
      .replaceAll(_whitespaceRegex, ' ')
      .trim();

  for (var i = 0; i < _merchantPatterns.length; i++) {
    final pattern = _merchantPatterns[i];
    for (final match in pattern.allMatches(cleanText)) {
      var candidate = match.group(1)?.trim();
      if (candidate == null || candidate.isEmpty) continue;

      // Strip trailing punctuation left over by permissive classes
      candidate = candidate
          .replaceAll(RegExp(r'^[-:.,\s]+|[-:.,\s]+$'), '')
          .trim();
      if (candidate.isEmpty) continue;

      // Ignore candidates that are just phone numbers following "SMS BLOCK"
      if (_smsBlockDigitsRegex.hasMatch(candidate) &&
          _smsBlockTextRegex.hasMatch(cleanText)) {
        continue;
      }

      // Filter out candidates that start with 7+ digits (phone number / SMS sender)
      if (RegExp(r'^\+?\d{7,}').hasMatch(candidate)) {
        continue;
      }

      // Filter out purely numeric reference numbers (unless it's a VPA with @)
      if (_numericRefRegex.hasMatch(candidate) && !candidate.contains('@')) {
        continue;
      }

      // Clean up asterisks, hashes, and leading/trailing noise
      candidate = candidate.replaceAll(_asteriskHashRegex, '').trim();
      if (candidate.isEmpty) continue;

      if (_isNonMerchantPhrase(candidate)) {
        continue;
      }

      // Pattern index 7 is `by|from`: for expenses, avoid capturing source
      // bank/institution (e.g. "Spent £10 from Monzo") as the merchant.
      if (i == 7 && transactionType != 'income') {
        final candLower = candidate.toLowerCase();
        if (institutionName != null &&
            candLower == institutionName.toLowerCase()) {
          continue;
        }
        if (_institutionPatterns.values.any((rx) => rx.hasMatch(candLower))) {
          continue;
        }
      }

      return candidate;
    }
  }

  // Fallback for notifications/SMS shaped as "<BrandTitle>: <Body>" when body
  // didn't have an explicit `at`/`to` merchant (e.g. "LebaraMobile: MyLebara - Auto Renew...").
  final colonIdx = cleanText.indexOf(':');
  if (colonIdx > 1 && colonIdx <= 40) {
    final prefix = cleanText.substring(0, colonIdx).trim();
    if (!RegExp(r'\d').hasMatch(prefix) &&
        !_isNonMerchantPhrase(prefix) &&
        !_institutionPatterns.values.any(
          (rx) => rx.hasMatch(prefix.toLowerCase()),
        )) {
      return prefix;
    }
  }
  return null;
}

// Keep identical to EXPLICIT_CREDIT_REGEX / EXPLICIT_DEBIT_REGEX and
// detectDirection in CaptureNotificationTracker.kt. A bare "dr" is not a debit
// cue: it also appears in names ("Dr. Mehta", "DR REDDYS").
final RegExp _explicitCreditRegex = RegExp(
  r'\b(?:refund(?:ed)?|reversal|reversed|cashback|salary|credited|credit\s+of|received|deposited|inward\s+clearing|added\s+to|sent\s+you|paid\s+you|transferred\s+you|transferred\s+to\s+your\s+(?:a/c|ac|acct|account|bank\s+account|wallet))\b',
  caseSensitive: false,
);
// "Thank you for using your HDFC Bank Card" and "your card has been used"
// confirm a card spend without any other debit word.
final RegExp _explicitDebitRegex = RegExp(
  r'\b(?:debited|spent|paid|withdrawn|cash\s+withdrawal|charged|charge\s+of|deducted|remitted|remittance|direct\s+debit|standing\s+order|payment\s+of|paiement|transfer\s+to|sent|purchase(?:d)?|fee|thank\s+you\s+for\s+using\s+your\s+(?:[A-Za-z]+\s+){0,4}?card|has\s+been\s+used|was\s+used)\b',
  caseSensitive: false,
);

/// Money direction of a capture message: `credit`, `debit` or `unknown`.
/// Refund/reversal and person-to-person "sent you" cues always win; otherwise
/// the earliest cue decides, so "credited ... fee waived" stays a credit.
String detectCaptureDirection(String text) {
  final credit = _explicitCreditRegex.firstMatch(text);
  final debit = _explicitDebitRegex.firstMatch(text);
  if (credit != null && debit == null) return 'credit';
  if (debit != null && credit == null) return 'debit';
  if (credit != null && debit != null) {
    final creditText = credit.group(0)!.toLowerCase();
    if (creditText.contains('refund') ||
        creditText.contains('revers') ||
        creditText.contains('you')) {
      return 'credit';
    }
    return credit.start <= debit.start ? 'credit' : 'debit';
  }
  return 'unknown';
}

String? _detectTransactionType(String text) =>
    switch (detectCaptureDirection(text)) {
      'credit' => 'income',
      'debit' => 'expense',
      _ => null,
    };

// Keywords sit on letter boundaries so "ac" inside "Transaction" or
// "Contactless" never reads the amount as the card digits, and a card/account
// keyword never reaches across a currency marker to the amount. Keep
// identical to LAST4_PATTERNS in CaptureNotificationHelper.kt.
const String _last4Gap =
    r'(?:(?!(?<![A-Za-z])(?:Rs|INR|USD|EUR|GBP|AED|SGD|AUD|CAD|Rp|IDR)(?![A-Za-z])|[₹$€£¥₫])[^\d])*';
final List<RegExp> _last4Patterns = [
  // 1. Explicit keywords followed by digits (most reliable)
  RegExp(
    '(?<![A-Za-z])(?:card|acct|account|a/c|ac|ending|ending in|ending with)(?![A-Za-z])$_last4Gap(\\d{3,6})\\b',
    caseSensitive: false,
  ),
  // 2. "a/c no" / "account no" / "card no" variants
  RegExp(
    r'(?<![A-Za-z])(?:a\/c\s*no|ac\s*no|account\s*no|card\s*no)[.\s]*[xX*]*(\d{3,6})\b',
    caseSensitive: false,
  ),
  // 3. "card no ending" / "card number ending" patterns
  RegExp(
    '(?<![A-Za-z])(?:card|account|a/c)\\s*(?:no|number|num)?\\s*(?:ending|end)\\s*(?:in|with)?\\s*$_last4Gap(\\d{3,6})\\b',
    caseSensitive: false,
  ),
  // 4. Masking with X/x/*/• followed by digits: XX1234, xxxx1234, **1234, ••1234
  RegExp(r'[xX*•]{2,12}(\d{3,6})\b', caseSensitive: false),
  // 5. Dots masking: ...1234, ..1234, …1234
  RegExp(r'[.…]{2,6}(\d{3,6})\b', caseSensitive: false),
  // 6. "4567 debited/credited" pattern (not the tail of "5.500 debited")
  RegExp(r'(?<![.,])\b(\d{3,4})\s*(?:debited|credited)', caseSensitive: false),
  // 7. "from a/c 1234" / "to a/c 1234" / "in a/c 1234"
  RegExp(
    '\\b(?:from|to|in|on|for)\\s+(?:a/c|ac|acct|account)(?![A-Za-z])\\s*$_last4Gap(\\d{3,6})\\b',
    caseSensitive: false,
  ),
  // 8. "your 1234 account" or "ur 1234 card"
  RegExp(
    r'\b(?:your|ur)\s+[^\d]*(\d{3,4})\s+(?:account|card|a\/c)',
    caseSensitive: false,
  ),
];

String? _extractLast4(String text) {
  for (final pattern in _last4Patterns) {
    final match = pattern.firstMatch(text);
    if (match != null) {
      final digits = match.group(1)!;
      // Return last 4 digits if we got more (e.g. from a 5-6 digit match)
      if (digits.length > 4) {
        return digits.substring(digits.length - 4);
      }
      return digits;
    }
  }
  return null;
}

final RegExp _maskedFragmentPattern = RegExp(r'[xX*•.…]{1,12}(\d{3,6})\b');
final RegExp _keywordFragmentPattern = RegExp(
  r'(?<![A-Za-z])(?:card|acct|account|a\/c|ac|ending)(?![A-Za-z])\s*(?:in|with|no|number|num)?[^\d]{0,6}(\d{3,6})\b',
  caseSensitive: false,
);
final RegExp _bareFragmentPattern = RegExp(r'(?<!\d)(\d{3,4})(?!\d)');
final RegExp _amountStripForFragmentsRegex = RegExp(
  r'(?:INR|Rs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$|JPY|¥|CHF|₣|CNY)\s*[0-9]+(?:[.,\s][0-9]+)*|[0-9]+(?:[.,][0-9]+)?\s*(?:INR|Rs\.?|₹|USD|\$|GBP|£|AED|EUR|€)',
  caseSensitive: false,
);
final RegExp _dateOrTimeStripRegex = RegExp(
  r'\b(?:\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}|\d{4}[-/.]\d{1,2}[-/.]\d{1,2}|\d{1,2}:\d{2}(?::\d{2})?)\b',
);
final RegExp _yearTokenRegex = RegExp(r'^(?:19\d{2}|20\d{2})$');

/// Extracts all candidate digit sequences (3–6 digits) from the raw SMS,
/// stripping masking characters (X, x, *, •, .) beforehand. This provides a
/// fallback pool of numbers for the account matcher to try when _extractLast4
/// only returns one result or none.
List<String> extractAllNumberFragments(String text) {
  final results = <String>{};

  // 1. Find masked sequences and extract their trailing digits
  //    e.g. "XX1234", "****5678", "...9012", "XXXX3456"
  for (final match in _maskedFragmentPattern.allMatches(text)) {
    final digits = match.group(1)!;
    results.add(digits);
    if (digits.length > 4) {
      results.add(digits.substring(digits.length - 4));
    }
    if (digits.length > 3) {
      results.add(digits.substring(digits.length - 3));
    }
  }

  // 2. Find digits preceded by account/card keywords
  for (final match in _keywordFragmentPattern.allMatches(text)) {
    final digits = match.group(1)!;
    results.add(digits);
    if (digits.length > 4) {
      results.add(digits.substring(digits.length - 4));
    }
    if (digits.length > 3) {
      results.add(digits.substring(digits.length - 3));
    }
  }

  // 3. Find standalone 3-4 digit sequences after stripping currency amounts,
  //    dates, times, and 4-digit calendar years so "£1000" or "2026" is never
  //    confused with an account last-4.
  final bareText = text
      .replaceAll(_amountStripForFragmentsRegex, ' ')
      .replaceAll(_dateOrTimeStripRegex, ' ');
  for (final match in _bareFragmentPattern.allMatches(bareText)) {
    final digits = match.group(1)!;
    if (_yearTokenRegex.hasMatch(digits)) continue;
    results.add(digits);
  }

  return results.toList();
}

final RegExp _fromToClauseRegex = RegExp(
  r'\bfrom\s+(.+?)\s+\bto\s+(.+?)(?=\s+(?:on|at|for|via|ref|with|bal|avl|available|₹|\$|€|£|INR|Rs)|[:;\r\n]|[\.,]\s|[\.,]?$)',
  caseSensitive: false,
);
final RegExp _toFromClauseRegex = RegExp(
  r'\bto\s+(.+?)\s+\bfrom\s+(.+?)(?=\s+(?:on|at|for|via|ref|with|bal|avl|available|₹|\$|€|£|INR|Rs)|[:;\r\n]|[\.,]\s|[\.,]?$)',
  caseSensitive: false,
);

({String fromHint, String toHint, String? fromLast4, String? toLast4})?
_extractTransferClauses(String text) {
  final clean = text
      .replaceAll(_emojiStripRegex, '')
      .replaceAll(_whitespaceRegex, ' ')
      .trim();

  var match = _fromToClauseRegex.firstMatch(clean);
  String? fromHint;
  String? toHint;
  if (match != null) {
    fromHint = match.group(1)?.trim();
    toHint = match.group(2)?.trim();
  } else {
    match = _toFromClauseRegex.firstMatch(clean);
    if (match != null) {
      toHint = match.group(1)?.trim();
      fromHint = match.group(2)?.trim();
    }
  }
  if (fromHint == null ||
      toHint == null ||
      fromHint.isEmpty ||
      toHint.isEmpty) {
    return null;
  }
  return (
    fromHint: fromHint,
    toHint: toHint,
    fromLast4: _extractLast4(fromHint),
    toLast4: _extractLast4(toHint),
  );
}

bool digitsSuffixMatch(String? candidate, String query) {
  if (candidate == null) return false;
  final cleanCandidate = candidate.replaceAll(RegExp(r'\D'), '');
  final cleanQuery = query.replaceAll(RegExp(r'\D'), '');
  if (cleanCandidate.isEmpty || cleanQuery.isEmpty) return false;
  return cleanCandidate.endsWith(cleanQuery) ||
      cleanQuery.endsWith(cleanCandidate);
}

@immutable
class BillStatementNotice {
  const BillStatementNotice({
    required this.rawText,
    this.amount,
    this.minAmountDue,
    this.dueDate,
    this.dueDay,
    this.statementDate,
    this.statementDay,
    this.last4,
    this.institution,
  });

  final String rawText;
  final Money? amount;
  final Money? minAmountDue;
  final DateTime? dueDate;
  final int? dueDay;
  final DateTime? statementDate;
  final int? statementDay;
  final String? last4;
  final String? institution;
}

// Keep these three lists identical to BILL_STATEMENT_PHRASES,
// BILL_STATEMENT_MARKERS and BILL_STATEMENT_CONTEXT in
// CaptureNotificationHelper.kt: live capture and the inbox rescan must agree on
// which messages are bills. The `billRows` of
// test/fixtures/capture_parity_corpus.json assert both sides.
const List<String> _billStatementPhrases = [
  'bill generated',
  'statement generated',
  'bill is generated',
  'statement is generated',
  'bill has been generated',
  'statement has been generated',
  'bill has generated',
  'statement has generated',
  'statement ready',
  'bill ready',
  'bill is ready',
  'statement is ready',
  'total amount due',
  'minimum amount due',
  'total due',
  'total amt due',
  'min amount due',
  'payment due date',
  'min due',
  'payment due',
  'bill due',
  'amount due',
  'e-statement',
  'e-bill',
  'statement balance',
];
const List<String> _billStatementMarkers = [
  'statement',
  'estatement',
  'ebill',
  'credit card bill',
];
const List<String> _billStatementContext = ['due', 'ready', 'generated'];

final RegExp _whitespaceRunRegex = RegExp(r'\s+');

/// The bill phrase or statement marker that makes [text] a card bill or
/// statement notice, or null. Whole words only, so "residue" is not "due".
String? findBillStatementMatch(String text) {
  final lower = text.toLowerCase().replaceAll(_whitespaceRunRegex, ' ');
  final phrase = _findMatchingWord(lower, _billStatementPhrases);
  if (phrase != null) return phrase;
  final marker = _findMatchingWord(lower, _billStatementMarkers);
  if (marker != null &&
      _findMatchingWord(lower, _billStatementContext) != null) {
    return marker;
  }
  return null;
}

bool isBillStatementMessage(String text) =>
    findBillStatementMatch(text) != null;

const Map<String, int> _statementMonthMap = {
  'jan': 1,
  'january': 1,
  'feb': 2,
  'february': 2,
  'mar': 3,
  'march': 3,
  'apr': 4,
  'april': 4,
  'may': 5,
  'jun': 6,
  'june': 6,
  'jul': 7,
  'july': 7,
  'aug': 8,
  'august': 8,
  'sep': 9,
  'september': 9,
  'sept': 9,
  'oct': 10,
  'october': 10,
  'nov': 11,
  'november': 11,
  'dec': 12,
  'december': 12,
};

DateTime? _parseStatementDateComponent(
  String dayStr,
  String monthStr,
  String? yearStr, {
  DateTime? fallbackNow,
}) {
  final day = int.tryParse(dayStr);
  if (day == null || day < 1 || day > 31) return null;

  int? month = int.tryParse(monthStr);
  month ??= _statementMonthMap[monthStr.toLowerCase().trim()];
  if (month == null || month < 1 || month > 12) return null;

  int year;
  if (yearStr != null && yearStr.isNotEmpty) {
    var y = int.tryParse(yearStr);
    if (y == null) return null;
    if (y < 100) {
      y += 2000;
    }
    year = y;
  } else {
    final now = fallbackNow ?? DateTime.now();
    year = now.year;
    if (month < now.month - 6) {
      year += 1;
    }
  }

  final maxDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day.clamp(1, maxDay));
}

DateTime? _buildDateTime({
  required String dayStr,
  required String monthStr,
  required String yearStr,
  required String hourStr,
  required String minuteStr,
  String? secondStr,
  String? amPm,
  DateTime? fallbackNow,
  bool dayMonthOrderKnown = false,
}) {
  var day = int.tryParse(dayStr);
  if (day == null) return null;

  final numericMonth = int.tryParse(monthStr);
  int? month = numericMonth;
  month ??= _statementMonthMap[monthStr.toLowerCase().trim()];
  if (month == null) return null;

  // Handle DD vs MM if both numbers
  if (day > 12 && month <= 12) {
    // day and month are as expected (DD-MM)
  } else if (month > 12 && day <= 12) {
    // MM-DD format
    final temp = day;
    day = month;
    month = temp;
  }
  if (day < 1 || day > 31 || month < 1 || month > 12) return null;

  var year = int.tryParse(yearStr);
  if (year == null) return null;
  if (year < 100) {
    year += 2000;
  }
  if (year < 2000 || year > 2100) return null;

  var hour = int.tryParse(hourStr);
  final minute = int.tryParse(minuteStr);
  final second = secondStr != null ? (int.tryParse(secondStr) ?? 0) : 0;
  if (hour == null || minute == null) return null;
  if (minute < 0 || minute > 59 || second < 0 || second > 59) return null;

  if (amPm != null) {
    final lowerAmPm = amPm.toLowerCase();
    if (lowerAmPm == 'pm' && hour < 12) hour += 12;
    if (lowerAmPm == 'am' && hour == 12) hour = 0;
  }
  if (hour < 0 || hour > 23) return null;

  final resolvedYear = year;
  final resolvedHour = hour;
  DateTime build(int d, int m) {
    final maxDay = DateTime(resolvedYear, m + 1, 0).day;
    return DateTime(
      resolvedYear,
      m,
      d.clamp(1, maxDay),
      resolvedHour,
      minute,
      second,
    );
  }

  // A transaction alert never describes the future: drop any reading more
  // than a day after the message arrived. "03/11/26" is read as 3 Nov (DD/MM)
  // unless that is in the future or the US reading (11 Mar) is clearly
  // closer to when the message arrived.
  final reference = fallbackNow ?? DateTime.now();
  final latest = reference.add(const Duration(days: 1));
  final primary = build(day, month);
  final readings = [
    primary,
    if (!dayMonthOrderKnown &&
        numericMonth != null &&
        day <= 12 &&
        month <= 12 &&
        day != month)
      build(month, day),
  ].where((dt) => !dt.isAfter(latest)).toList();
  if (readings.isEmpty) return null;
  if (readings.length == 1) return readings.single;
  final primaryGap = reference.difference(readings[0]).abs();
  final alternativeGap = reference.difference(readings[1]).abs();
  return alternativeGap < primaryGap ? readings[1] : readings[0];
}

/// Parses an explicit transaction date and time from raw message text if present.
/// Supports common bank SMS timestamp formats (e.g., "03-11-26, 23:22:06",
/// "03/11/2026 at 11:22 PM", "at 23:22:06 on 03-11-26", "on 03-Nov-26").
DateTime? extractTransactionDateTime(String text, {DateTime? fallbackNow}) {
  // 1. Date followed by Time: e.g. "03-11-26, 23:22:06", "03/11/2026 23:22", "03-Nov-26 at 11:22 PM"
  final dateThenTimePattern = RegExp(
    r'(?:on\s+)?(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})[-/. ](\d{2,4})[,\s]+(?:at\s+)?(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(am|pm))?',
    caseSensitive: false,
  );
  var match = dateThenTimePattern.firstMatch(text);
  if (match != null) {
    final dt = _buildDateTime(
      dayStr: match.group(1)!,
      monthStr: match.group(2)!,
      yearStr: match.group(3)!,
      hourStr: match.group(4)!,
      minuteStr: match.group(5)!,
      secondStr: match.group(6),
      amPm: match.group(7),
      fallbackNow: fallbackNow,
    );
    if (dt != null) return dt;
  }

  // 2. ISO Date followed by Time: e.g. "2026-11-03 23:22:06", "2026/11/03, 11:22 PM"
  final isoDateThenTimePattern = RegExp(
    r'(\d{4})[-/. ](\d{1,2})[-/. ](\d{1,2})[,\s]+(?:at\s+)?(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(am|pm))?',
    caseSensitive: false,
  );
  match = isoDateThenTimePattern.firstMatch(text);
  if (match != null) {
    final dt = _buildDateTime(
      dayStr: match.group(3)!,
      monthStr: match.group(2)!,
      yearStr: match.group(1)!,
      hourStr: match.group(4)!,
      minuteStr: match.group(5)!,
      secondStr: match.group(6),
      amPm: match.group(7),
      fallbackNow: fallbackNow,
      dayMonthOrderKnown: true,
    );
    if (dt != null) return dt;
  }

  // 3. Time followed by ISO Date: e.g. "at 10:15 on 2026-08-20"
  final timeThenIsoDatePattern = RegExp(
    r'(?:at\s+)?(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(am|pm))?[,\s]+(?:on\s+)?(\d{4})[-/. ](\d{1,2})[-/. ](\d{1,2})',
    caseSensitive: false,
  );
  match = timeThenIsoDatePattern.firstMatch(text);
  if (match != null) {
    final dt = _buildDateTime(
      dayStr: match.group(7)!,
      monthStr: match.group(6)!,
      yearStr: match.group(5)!,
      hourStr: match.group(1)!,
      minuteStr: match.group(2)!,
      secondStr: match.group(3),
      amPm: match.group(4),
      fallbackNow: fallbackNow,
      dayMonthOrderKnown: true,
    );
    if (dt != null) return dt;
  }

  // 4. Time followed by Date: e.g. "at 23:22:06 on 03-11-26", "11:22 PM on 03-Nov-2026"
  final timeThenDatePattern = RegExp(
    r'(?:at\s+)?(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(am|pm))?[,\s]+(?:on\s+)?(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})[-/. ](\d{2,4})',
    caseSensitive: false,
  );
  match = timeThenDatePattern.firstMatch(text);
  if (match != null) {
    final dt = _buildDateTime(
      dayStr: match.group(5)!,
      monthStr: match.group(6)!,
      yearStr: match.group(7)!,
      hourStr: match.group(1)!,
      minuteStr: match.group(2)!,
      secondStr: match.group(3),
      amPm: match.group(4),
      fallbackNow: fallbackNow,
    );
    if (dt != null) return dt;
  }

  // 5. Date only with explicit "on": e.g. "on 03-11-26", "on 03-Nov-2026", "on 2026-08-20"
  final dateOnlyPattern = RegExp(
    r'\bon\s+(?:(\d{4})[-/. ](\d{1,2})[-/. ](\d{1,2})|(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})[-/. ](\d{2,4}))\b',
    caseSensitive: false,
  );
  match = dateOnlyPattern.firstMatch(text);
  if (match != null) {
    final now = fallbackNow ?? DateTime.now();
    final isIso = match.group(1) != null;
    final dt = _buildDateTime(
      dayStr: isIso ? match.group(3)! : match.group(4)!,
      monthStr: isIso ? match.group(2)! : match.group(5)!,
      yearStr: isIso ? match.group(1)! : match.group(6)!,
      hourStr: '${now.hour}',
      minuteStr: '${now.minute}',
      secondStr: '${now.second}',
      fallbackNow: fallbackNow,
      dayMonthOrderKnown: isIso,
    );
    if (dt != null) return dt;
  }

  return null;
}

final List<RegExp> _dueDatePatterns = [
  // 1. Due date: 15-Nov-2026 / 15/11/2026 / 15-11-26
  RegExp(
    r'(?:due\s*(?:date|on|by)?|payment\s*due(?:\s*date)?|pay\s*by)[:\s]+(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})[-/. ](\d{2,4})',
    caseSensitive: false,
  ),
  // 2. Due on Nov 18, 2026 / Dec 2
  RegExp(
    r'(?:due\s*(?:date|on|by)?|payment\s*due(?:\s*date)?|pay\s*by)[:\s]+([A-Za-z]{3,9})\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{2,4}))?',
    caseSensitive: false,
  ),
  // 3. Due 15th Nov / 22 Nov 2026
  RegExp(
    r'(?:due\s*(?:date|on|by)?|payment\s*due(?:\s*date)?|pay\s*by)[:\s]+(\d{1,2})(?:st|nd|rd|th)?\s+([A-Za-z]{3,9})(?:,?\s*(\d{2,4}))?',
    caseSensitive: false,
  ),
  // 4. Due on 15th / due by 20th
  RegExp(
    r'(?:due\s*(?:on|by)|payment\s*due)[:\s]+(\d{1,2})(?:st|nd|rd|th)?\b',
    caseSensitive: false,
  ),
];

final List<RegExp> _statementDatePatterns = [
  RegExp(
    r'(?:statement\s*(?:generated\s*on|date|as\s*on|dated|of)|e-?statement\s*(?:dated|of|for)|bill\s*(?:generated\s*on|date))[:\s]+(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})(?:[-/. ](\d{2,4}))?',
    caseSensitive: false,
  ),
  RegExp(
    r'(?:statement\s*(?:generated\s*on|date|as\s*on|dated|of)|e-?statement\s*(?:dated|of|for)|bill\s*(?:generated\s*on|date))[:\s]+([A-Za-z]{3,9})\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{2,4}))?',
    caseSensitive: false,
  ),
];

final List<RegExp> _statementAmountPatterns = [
  RegExp(
    r'(?:total\s+amount\s+due|total\s+amt\s+due|total\s+due|amount\s+due|new\s+balance|bill\s+amount|payment\s+of)[:\s]*(?:INR|Rs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$)?[:\s]*([0-9]+(?:[.,\s][0-9]+)*)',
    caseSensitive: false,
  ),
  RegExp(
    r'(?:INR|Rs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$)\s*([0-9]+(?:[.,\s][0-9]+)*)\s*(?:is\s+due|due)',
    caseSensitive: false,
  ),
];

final RegExp _minAmountPattern = RegExp(
  r'(?:min(?:imum)?\s*(?:amount|amt)?\s*due|min\s*due)[:\s]*(?:INR|Rs\.?|₹|USD|\$|GBP|£|AED|EUR|€|AUD|A\$|CAD|C\$|SGD|S\$)?[:\s]*([0-9]+(?:[.,\s][0-9]+)*)',
  caseSensitive: false,
);

BillStatementNotice? parseBillStatementNotice(
  String rawText, {
  String fallbackCurrency = kDefaultCurrency,
  DateTime? receivedAt,
}) {
  final text = normalizeCaptureSpaces(rawText.trim());
  if (text.isEmpty) return null;

  final currency = _detectCurrency(text) ?? fallbackCurrency;

  // 1. Extract total amount due
  int? amountMinor;
  for (final pattern in _statementAmountPatterns) {
    final match = pattern.firstMatch(text);
    if (match != null) {
      final parsedMinor = _parseNormalizedMinorUnits(match.group(1)!, currency);
      if (parsedMinor != null) {
        amountMinor = parsedMinor;
        break;
      }
    }
  }
  // Fallback to general amount extractor
  amountMinor ??= _extractAmount(
    text,
    fallbackCurrency: currency,
    forcedCurrency: currency,
  )?.minor;

  final totalAmount = amountMinor != null
      ? Money(amountMinor: amountMinor, currency: currency)
      : null;

  // 2. Extract minimum amount due
  Money? minAmountDue;
  final minMatch = _minAmountPattern.firstMatch(text);
  if (minMatch != null) {
    final minMinor = _parseNormalizedMinorUnits(minMatch.group(1)!, currency);
    if (minMinor != null) {
      minAmountDue = Money(amountMinor: minMinor, currency: currency);
    }
  }

  // 3. Extract Due Date / Due Day
  DateTime? dueDate;
  int? dueDay;
  final refNow = receivedAt ?? DateTime.now();

  for (int i = 0; i < _dueDatePatterns.length; i++) {
    final pattern = _dueDatePatterns[i];
    final match = pattern.firstMatch(text);
    if (match == null) continue;

    if (i == 0) {
      // day, month, year
      dueDate = _parseStatementDateComponent(
        match.group(1)!,
        match.group(2)!,
        match.group(3),
        fallbackNow: refNow,
      );
      if (dueDate != null) {
        dueDay = dueDate.day;
        break;
      }
    } else if (i == 1) {
      // month, day, year
      dueDate = _parseStatementDateComponent(
        match.group(2)!,
        match.group(1)!,
        match.group(3),
        fallbackNow: refNow,
      );
      if (dueDate != null) {
        dueDay = dueDate.day;
        break;
      }
    } else if (i == 2) {
      // day, month, year
      dueDate = _parseStatementDateComponent(
        match.group(1)!,
        match.group(2)!,
        match.group(3),
        fallbackNow: refNow,
      );
      if (dueDate != null) {
        dueDay = dueDate.day;
        break;
      }
    } else if (i == 3) {
      // day only
      final d = int.tryParse(match.group(1)!);
      if (d != null && d >= 1 && d <= 31) {
        dueDay = d;
        break;
      }
    }
  }

  // 4. Extract Statement Date / Statement Day
  DateTime? statementDate;
  int? statementDay;

  for (int i = 0; i < _statementDatePatterns.length; i++) {
    final pattern = _statementDatePatterns[i];
    final match = pattern.firstMatch(text);
    if (match == null) continue;

    if (i == 0) {
      statementDate = _parseStatementDateComponent(
        match.group(1)!,
        match.group(2)!,
        match.group(3),
        fallbackNow: refNow,
      );
      if (statementDate != null) {
        statementDay = statementDate.day;
        break;
      }
    } else if (i == 1) {
      statementDate = _parseStatementDateComponent(
        match.group(2)!,
        match.group(1)!,
        match.group(3),
        fallbackNow: refNow,
      );
      if (statementDate != null) {
        statementDay = statementDate.day;
        break;
      }
    }
  }

  // Fallback statement date/day from receivedAt
  if (statementDate == null && receivedAt != null) {
    statementDate = receivedAt;
    statementDay = receivedAt.day;
  }

  // 5. Last 4 & Institution
  final last4 = _extractLast4(text);
  final institution = _detectInstitution(text.toLowerCase());

  return BillStatementNotice(
    rawText: text,
    amount: totalAmount,
    minAmountDue: minAmountDue,
    dueDate: dueDate,
    dueDay: dueDay,
    statementDate: statementDate,
    statementDay: statementDay,
    last4: last4,
    institution: institution,
  );
}

Account? matchAccountForStatement(
  LedgerState state,
  BillStatementNotice notice,
) {
  final activeAccounts = state.accounts
      .where((a) => !a.isArchived && !a.isDeleted)
      .toList();
  if (activeAccounts.isEmpty) return null;

  final rawLower = notice.rawText.toLowerCase();
  final allFragments = extractAllNumberFragments(notice.rawText);

  Account? bestMatch;
  int highestScore = -1;

  for (final account in activeAccounts) {
    int score = 0;
    final isCard = account.type == 'card' || account.type == 'credit_card';
    if (isCard) {
      score += 25; // Priority for cards on statement matching
    }

    // 1. Last 4 match
    if (notice.last4 != null) {
      if (digitsSuffixMatch(account.cardLast4, notice.last4!) ||
          digitsSuffixMatch(account.accountLast4, notice.last4!)) {
        score += 100;
      }
      if (account.encryptedDetails != null) {
        final accNum = account.encryptedDetails!['accountNumber'];
        if (accNum != null && !accNum.startsWith('v2:')) {
          final cleanAccNum = accNum.replaceAll(RegExp(r'\D'), '');
          if (cleanAccNum.isNotEmpty && cleanAccNum.endsWith(notice.last4!)) {
            score += 150;
          }
        }
      }
    }

    // 2. Fragment match if not already matched
    if (score < 100) {
      for (final fragment in allFragments) {
        if (digitsSuffixMatch(account.cardLast4, fragment) ||
            digitsSuffixMatch(account.accountLast4, fragment)) {
          score += 80;
          break;
        }
      }
    }

    // 3. Institution match
    if (notice.institution != null && account.institution != null) {
      final instLower = account.institution!.toLowerCase();
      final noticeInstLower = notice.institution!.toLowerCase();
      if (instLower.contains(noticeInstLower) ||
          noticeInstLower.contains(instLower)) {
        score += 50;
      }
    } else if (account.institution != null &&
        containsWholePhrase(rawLower, account.institution!)) {
      score += 35;
    }

    // 4. Distinctive account name match (ignore generic words like "card")
    final distinctiveTokens = tokenizeDistinctiveAccountWords(account.name);
    if (distinctiveTokens.isNotEmpty &&
        containsWholePhrase(rawLower, account.name)) {
      score += 50;
    } else if (distinctiveTokens.isNotEmpty) {
      final rawTokens = tokenizeDistinctiveAccountWords(notice.rawText);
      final matched = distinctiveTokens.where(rawTokens.contains).length;
      if (matched > 0) {
        score += (40 * matched / distinctiveTokens.length).round();
      }
    }

    if (score > highestScore) {
      highestScore = score;
      bestMatch = account;
    }
  }

  // Minimum threshold: 50 points
  if (highestScore >= 50) {
    return bestMatch;
  }
  return null;
}
