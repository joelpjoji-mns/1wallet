import 'dart:math' as math;

/// On-device category suggestions learned from the user's own history.
///
/// A multinomial naive Bayes model over the words of past transaction names,
/// built on demand from the local ledger. Nothing leaves the device and no
/// model is downloaded; the result is only a suggestion the user confirms.

typedef CategoryHistoryExample = ({String text, String categoryId});

class LearnedCategorySuggestion {
  const LearnedCategorySuggestion({
    required this.categoryId,
    required this.confidence,
  });

  final String categoryId;

  /// Posterior probability of [categoryId] among the user's categories.
  final double confidence;
}

const _stopWords = {
  'the', 'and', 'for', 'from', 'with', 'via', 'your', 'you', 'our', //
  'upi', 'pos', 'ref', 'txn', 'imps', 'neft', 'rtgs', 'ach', 'nach', //
  'bank', 'card', 'acct', 'account', 'debit', 'debited', 'credit', //
  'credited', 'paid', 'payment', 'purchase', 'spent', 'transfer', //
  'transaction', 'online', 'ltd', 'pvt', 'inc', 'llc', 'com', 'www', //
};

/// Lower-case words of three or more letters, without banking filler words
/// or numbers, so references and amounts never decide a category.
Set<String> categoryLearnerTokens(String text) => {
  for (final match in RegExp(
    r'\p{L}{3,}',
    unicode: true,
  ).allMatches(text.toLowerCase()))
    if (!_stopWords.contains(match.group(0))) match.group(0)!,
};

/// Suggests the category of [text] from [history], or null when the history
/// does not support one clearly: at least [minSupport] past examples of the
/// winning category must share a word with [text] and its posterior must
/// reach [minConfidence].
LearnedCategorySuggestion? suggestCategoryFromHistory({
  required String text,
  required Iterable<CategoryHistoryExample> history,
  int minSupport = 2,
  double minConfidence = 0.6,
}) {
  final tokens = categoryLearnerTokens(text);
  if (tokens.isEmpty) return null;

  final examples = <String, int>{};
  final tokenCounts = <String, Map<String, int>>{};
  final totalTokens = <String, int>{};
  final support = <String, int>{};
  final vocabulary = <String>{};
  for (final example in history) {
    final exampleTokens = categoryLearnerTokens(example.text);
    if (exampleTokens.isEmpty) continue;
    final category = example.categoryId;
    examples[category] = (examples[category] ?? 0) + 1;
    final counts = tokenCounts.putIfAbsent(category, () => {});
    for (final token in exampleTokens) {
      counts[token] = (counts[token] ?? 0) + 1;
    }
    totalTokens[category] = (totalTokens[category] ?? 0) + exampleTokens.length;
    vocabulary.addAll(exampleTokens);
    if (exampleTokens.any(tokens.contains)) {
      support[category] = (support[category] ?? 0) + 1;
    }
  }
  final known = tokens.where(vocabulary.contains).toList();
  if (known.isEmpty) return null;

  final exampleTotal = examples.values.fold<int>(0, (a, b) => a + b);
  final logScores = <String, double>{};
  for (final category in examples.keys) {
    var score = math.log(examples[category]! / exampleTotal);
    final counts = tokenCounts[category]!;
    final denominator = totalTokens[category]! + vocabulary.length;
    for (final token in known) {
      score += math.log(((counts[token] ?? 0) + 1) / denominator);
    }
    logScores[category] = score;
  }
  final best = logScores.entries.reduce((a, b) => b.value > a.value ? b : a);
  var normaliser = 0.0;
  for (final score in logScores.values) {
    normaliser += math.exp(score - best.value);
  }
  final posterior = 1 / normaliser;
  if (posterior < minConfidence || (support[best.key] ?? 0) < minSupport) {
    return null;
  }
  return LearnedCategorySuggestion(categoryId: best.key, confidence: posterior);
}
