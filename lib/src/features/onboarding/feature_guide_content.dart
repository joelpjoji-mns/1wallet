import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Groups guides into a natural beginner learning journey.
enum FeatureGuideGroup {
  startHere(
    'Start here',
    'Learn how 1Wallet is laid out and log your first entry.',
  ),
  everyday(
    'Accounts & everyday money',
    'Keep balances clear, browse your calendar, and customize Home.',
  ),
  planning(
    'Planning & debt',
    'Schedule recurring bills, track loans, and model faster payoff.',
  ),
  automation(
    'Automation & smart capture',
    'Let 1Wallet organize records and read bank alerts privately.',
  ),
  privacy(
    'Privacy & setup',
    'Lock your wallet, choose your look, and keep safe backups.',
  );

  const FeatureGuideGroup(this.title, this.subtitle);

  final String title;
  final String subtitle;
}

/// Visual layout scene rendered inside the animated phone walkthrough stage.
enum FeatureGuideScene {
  homeOverview,
  bottomNavSpotlight,
  drawerMenu,
  addRecordTypes,
  addRecordForm,
  addRecordSaved,
  accountsOverview,
  accountSettings,
  secureCredentials,
  suffixMatching,
  plannedList,
  plannedForm,
  plannedPosted,
  calendarMonth,
  calendarDaySheet,
  loansList,
  loanForm,
  loanForecastChart,
  reviewParseFlow,
  reviewApprove,
  reviewAlerts,
  capturePermissions,
  workflowOverview,
  workflowBuilder,
  workflowPreview,
  widgetsCustomize,
  privacyLockBackup,
  appearanceCurrency,
}

/// Describes a single interactive cursor target, its live UI reaction, and
/// the plain-English tooltip bubble that pops up right after clicking it.
@immutable
class FeatureGuideCursorCue {
  const FeatureGuideCursorCue({
    required this.x,
    required this.y,
    required this.label,
    required this.detail,
    this.opensDrawer = false,
    this.selectsAccountId,
    this.switchToTab,
    this.opensAddRecord = false,
    this.highlightsScrollHint = false,
  });

  /// Normalized target coordinates (0..1) inside the real phone preview.
  final double x;
  final double y;

  /// Short bold headline shown inside the floating explanation bubble.
  final String label;

  /// Plain-English explanation of what this element is or what just happened.
  final String detail;

  /// Optional live state reactions inside the isolated sample preview.
  final bool opensDrawer;
  final String? selectsAccountId;
  final int? switchToTab;
  final bool opensAddRecord;
  final bool highlightsScrollHint;
}

@immutable
class FeatureGuideStepData {
  const FeatureGuideStepData({
    required this.title,
    required this.scene,
    required this.screenTitle,
    required this.whereToGo,
    required this.explanation,
    required this.whatToDo,
    required this.calloutLabel,
    this.cues = const [],
    this.tip,
    this.openRoute,
    this.openLabel = 'Open this screen',
    this.durationSeconds = 8,
    this.highlightTab,
    this.highlightMenu = false,
    this.highlightFab = false,
  });

  final String title;
  final FeatureGuideScene scene;
  final String screenTitle;
  final String whereToGo;
  final String explanation;
  final List<String> whatToDo;
  final String calloutLabel;
  final List<FeatureGuideCursorCue> cues;
  final String? tip;
  final String? openRoute;
  final String openLabel;
  final int durationSeconds;
  final int? highlightTab;
  final bool highlightMenu;
  final bool highlightFab;

  /// Splits [whereToGo] into discrete breadcrumb chips for effortless scanning.
  List<String> get whereSteps => [
    for (final part in whereToGo.split('›'))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

@immutable
class FeatureGuideEntry {
  const FeatureGuideEntry({
    required this.id,
    required this.title,
    required this.summary,
    required this.whereLabel,
    required this.group,
    required this.icon,
    required this.steps,
    this.androidOnly = false,
    this.keywords = const [],
  });

  final String id;
  final String title;
  final String summary;
  final String whereLabel;
  final FeatureGuideGroup group;
  final IconData icon;
  final List<FeatureGuideStepData> steps;
  final bool androidOnly;
  final List<String> keywords;

  int get totalSeconds =>
      steps.fold<int>(0, (sum, step) => sum + step.durationSeconds);

  bool matchesQuery(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return [
      title,
      summary,
      whereLabel,
      group.title,
      ...keywords,
      for (final step in steps) ...[
        step.title,
        step.explanation,
        step.whereToGo,
      ],
    ].join(' ').toLowerCase().contains(normalized);
  }
}

/// Complete beginner-friendly interactive walkthrough catalog.
///
/// Every screen title, drawer section, tab, and button name matches the exact
/// wording a user sees inside 1Wallet.
const List<FeatureGuideEntry> featureGuideCatalog = [
  FeatureGuideEntry(
    id: 'getting-started',
    title: 'Welcome & where everything is',
    summary: 'Learn the 4 tabs, the + button, and the side menu.',
    whereLabel: 'Bottom bar & ☰ menu',
    group: FeatureGuideGroup.startHere,
    icon: Icons.explore_outlined,
    keywords: ['basics', 'navigation', 'home', 'tabs', 'menu', 'new', 'start'],
    steps: [
      FeatureGuideStepData(
        title: 'Your Home screen is your summary',
        scene: FeatureGuideScene.homeOverview,
        screenTitle: '1Wallet',
        whereToGo: 'Bottom bar › Home',
        explanation: 'The Home tab (titled 1Wallet) shows your Balance card with Income and Expense, plus your colored All accounts tiles. Everything updates the instant you add or edit a record.',
        whatToDo: [
          'Check the Balance card for your total, Income, and Expense.',
          'Tap any tile under All accounts to filter the dashboard.',
          'Tap Manage on All accounts to jump to your full Accounts list.',
        ],
        calloutLabel: 'Tap any account tile to filter',
        tip: 'Your data stays on your device first — 1Wallet works completely offline.',
        openRoute: '/',
        openLabel: 'Go to Home',
        highlightTab: 0,
      ),
      FeatureGuideStepData(
        title: 'Switch screens with the bottom bar',
        scene: FeatureGuideScene.bottomNavSpotlight,
        screenTitle: '1Wallet',
        whereToGo: 'Bottom bar › Home · History · Calendar · Accounts',
        explanation: 'The four main tabs stay one tap away at the bottom, and the round + button in the corner lets you add a new record or account from anywhere.',
        whatToDo: [
          'Home — Balance card, All accounts grid, and dashboard cards.',
          'History — searchable list of every past transaction.',
          'Calendar — monthly Net, daily totals, and scheduled bills.',
          'Accounts — every bank, cash, wallet, card, and loan account.',
        ],
        calloutLabel: 'Tap + to add a record',
        tip: 'On the Accounts tab, the + button switches to "Add account" automatically.',
        openRoute: '/',
        openLabel: 'Try the tabs',
        highlightTab: 1,
        highlightFab: true,
      ),
      FeatureGuideStepData(
        title: 'Find extra tools in the side menu',
        scene: FeatureGuideScene.drawerMenu,
        screenTitle: 'Side menu',
        whereToGo: 'Top-left ☰ › Quick Access / Tools',
        explanation: 'Tap the ☰ button in the top-left corner (or swipe in from the left edge) to open Quick Access (Review, Planned payments, Loans, Loan forecast) and Tools (Auto Capture, Automations, Currencies, Sync, Data backup).',
        whatToDo: [
          'Under Quick Access, open Review, Planned payments, or Loans.',
          'Under Tools, open Auto Capture, Automations, or Data backup.',
          'Tap Settings at the bottom for lock, theme, widgets, and guides.',
        ],
        calloutLabel: 'Tap ☰ for Quick Access & Tools',
        tip: 'Your profile and the Privacy eye toggle live at the top of this menu.',
        openRoute: '/',
        openLabel: 'Open Home menu',
        highlightMenu: true,
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'add-record',
    title: 'Log your first expense, income or transfer',
    summary: 'Record money in, money out, or moves between accounts.',
    whereLabel: '+ button (bottom-right)',
    group: FeatureGuideGroup.startHere,
    icon: Icons.add_circle_outline_rounded,
    keywords: ['expense', 'income', 'transfer', 'add', 'transaction', 'record'],
    steps: [
      FeatureGuideStepData(
        title: 'Pick Expense, Income, or Transfer',
        scene: FeatureGuideScene.addRecordTypes,
        screenTitle: 'Add record',
        whereToGo: 'Tap the round + button',
        explanation: 'Every entry starts by picking what happened: Expense takes money out, Income adds money in, and Transfer moves money between two of your own accounts.',
        whatToDo: [
          'Choose Expense when you buy something or pay a bill.',
          'Choose Income for salary, refunds, or gifts received.',
          'Choose Transfer when moving cash to bank or paying a card.',
        ],
        calloutLabel: 'Choose the right type',
        tip: 'Transfers never inflate your spending totals or income charts.',
        openRoute: '/add',
        openLabel: 'Open Add record',
        highlightFab: true,
      ),
      FeatureGuideStepData(
        title: 'Use Keypad & Details, then tap Save',
        scene: FeatureGuideScene.addRecordForm,
        screenTitle: 'Add record',
        whereToGo: 'Add record › Keypad / Details',
        explanation: 'Use the Keypad tab to punch in the amount and pick the account and category. Switch to Details for merchant name, date, tags, notes, or a receipt photo.',
        whatToDo: [
          'Type the amount on Keypad (for example ₹450 for coffee).',
          'Pick the account and category right above the keypad.',
          'Tap Scan receipt in the top-right to auto-fill from a photo.',
        ],
        calloutLabel: '✓ Save is in the top-right',
        tip: 'Nothing is saved to your wallet until you tap the ✓ Save button.',
        openRoute: '/add?type=expense',
        openLabel: 'Try Add expense',
      ),
      FeatureGuideStepData(
        title: 'Save and find it in History',
        scene: FeatureGuideScene.addRecordSaved,
        screenTitle: 'History',
        whereToGo: 'Bottom bar › History',
        explanation: 'After saving, your account balance updates immediately and the entry appears in History. You can search, filter, edit, or delete it at any time.',
        whatToDo: [
          'Tap Save (✓) to finish recording the transaction.',
          'Open History to search by merchant, category, or tag.',
          'Tap any record later to edit details or attach a receipt.',
        ],
        calloutLabel: 'Updates balances right away',
        openRoute: '/?tab=1',
        openLabel: 'Open History',
        highlightTab: 1,
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'account-details',
    title: 'Accounts, cards & smart matching',
    summary: 'Organize balances, reorder cards, and store last-4 digits.',
    whereLabel: 'Bottom bar › Accounts',
    group: FeatureGuideGroup.everyday,
    icon: Icons.account_balance_wallet_outlined,
    keywords: [
      'account',
      'bank',
      'cash',
      'card',
      'credentials',
      'matching',
      'last 4',
      'reorder',
    ],
    steps: [
      FeatureGuideStepData(
        title: 'See every account and currency total',
        scene: FeatureGuideScene.accountsOverview,
        screenTitle: 'Accounts',
        whereToGo: 'Bottom bar › Accounts',
        explanation: 'The Accounts screen lists every bank, cash wallet, card, savings, and loan account. The summary box at the top totals your money per currency.',
        whatToDo: [
          'Use Search accounts... to quickly find an account.',
          'Drag the = handle on the right to reorder your accounts.',
          'Tap the Cards or Loans icons in the top-right pill.',
        ],
        calloutLabel: 'Drag = to reorder accounts',
        tip: 'Tap the + button at the bottom-right to create a new account.',
        openRoute: '/?tab=3',
        openLabel: 'Open Accounts',
        highlightTab: 3,
      ),
      FeatureGuideStepData(
        title: 'Check balance, currency & visibility',
        scene: FeatureGuideScene.accountSettings,
        screenTitle: 'Edit account',
        whereToGo: 'Accounts › Tap any account',
        explanation: 'Each account has its own currency, opening balance, color, and visibility rules. You can hide an account from Home totals or archive old ones without losing history.',
        whatToDo: [
          'Set the opening balance to match what your bank actually shows.',
          'Adjust Balance and reporting to control Home totals.',
          'Open Secure Details inside the account to add matching digits.',
        ],
        calloutLabel: 'Settings for one account',
        openRoute: '/accounts',
        openLabel: 'Browse accounts',
      ),
      FeatureGuideStepData(
        title: 'Store details encrypted on your device',
        scene: FeatureGuideScene.secureCredentials,
        screenTitle: 'Secure Details',
        whereToGo: 'Accounts › Tap account › Secure Details',
        explanation: 'You can save your bank account or card number inside Secure Details. Values are encrypted with AES-256 on your device so only you can view them.',
        whatToDo: [
          'Only enter your own real details if you want them stored.',
          'Leave this empty if you prefer not to save account numbers.',
          'Save automatically records the final 4 digits for message matching.',
        ],
        calloutLabel: 'AES-256 encrypted locally',
        tip: 'Never paste example numbers into a real account.',
        openRoute: '/accounts',
        openLabel: 'Pick an account',
      ),
      FeatureGuideStepData(
        title: 'Why the last 4 digits matter',
        scene: FeatureGuideScene.suffixMatching,
        screenTitle: 'Secure Details',
        whereToGo: 'Account › Secure Details › Last 4',
        explanation: 'When a bank SMS or notification arrives mentioning "XX4821", 1Wallet compares those 4 digits to your accounts and suggests the exact right match.',
        whatToDo: [
          'Add the last 4 digits for each bank or card account you use.',
          'When two accounts have different suffixes, alerts match accurately.',
          'If no suffix matches, you can always pick the account in Review & Inbox.',
        ],
        calloutLabel: 'Matches XX4821 automatically',
        openRoute: '/accounts',
        openLabel: 'Open Accounts',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'calendar-days',
    title: 'Calendar & daily cash flow',
    summary: 'See past spending, upcoming bills, and projected balances.',
    whereLabel: 'Bottom bar › Calendar',
    group: FeatureGuideGroup.everyday,
    icon: Icons.calendar_month_outlined,
    keywords: ['calendar', 'day', 'forecast', 'projected', 'balance', 'month'],
    steps: [
      FeatureGuideStepData(
        title: 'See your whole month at a glance',
        scene: FeatureGuideScene.calendarMonth,
        screenTitle: 'Calendar',
        whereToGo: 'Bottom bar › Calendar',
        explanation: 'Calendar plots every posted transaction and every upcoming planned payment onto the month grid. The Net combines actual balances with what is still due.',
        whatToDo: [
          'Use the month arrows to preview upcoming months and bills.',
          'Spot days with colored markers — those have activity.',
          'Tap any date cell to open that day’s full breakdown.',
        ],
        calloutLabel: 'Tap any date for details',
        openRoute: '/?tab=2',
        openLabel: 'Open Calendar',
        highlightTab: 2,
      ),
      FeatureGuideStepData(
        title: 'Inspect what happened — or will happen',
        scene: FeatureGuideScene.calendarDaySheet,
        screenTitle: 'Calendar',
        whereToGo: 'Calendar › Tap a date',
        explanation: 'The day sheet separates posted transactions from scheduled plans and calculates your End-of-day balance.',
        whatToDo: [
          'Tap a posted transaction to view or edit it.',
          'Tap a planned item to mark it paid, skip it, or edit the schedule.',
          'Empty days are completely normal and show your carried balance.',
        ],
        calloutLabel: 'End-of-day balance forecast',
        openRoute: '/?tab=2',
        openLabel: 'Open Calendar',
        highlightTab: 2,
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'home-widgets',
    title: 'Customize your Home dashboard',
    summary: 'Choose which cards appear and put your favorites on top.',
    whereLabel: 'Settings › Dashboard widgets',
    group: FeatureGuideGroup.everyday,
    icon: Icons.widgets_outlined,
    keywords: ['home', 'widgets', 'dashboard', 'gallery', 'cards', 'layout'],
    steps: [
      FeatureGuideStepData(
        title: 'Show only the cards you care about',
        scene: FeatureGuideScene.widgetsCustomize,
        screenTitle: 'Widgets Gallery',
        whereToGo: 'Settings › Dashboard widgets › Widgets Gallery',
        explanation: 'Open Dashboard widgets in Settings to reach Widgets Gallery. Turn cards on or off — such as Balance, All accounts, Upcoming due, Top categories, Savings rate, or Cash runway.',
        whatToDo: [
          'Toggle off any card you don’t need to keep Home uncluttered.',
          'Drag cards into the order you want to see them.',
          'Changing widgets never deletes or alters your transactions.',
        ],
        calloutLabel: 'Reorder or toggle Home cards',
        tip: 'You can reset or rearrange your layout whenever your needs change.',
        openRoute: '/widgets',
        openLabel: 'Open Widgets Gallery',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'planned-payments',
    title: 'Plans & recurring payments',
    summary: 'Schedule rent, salaries, EMIs, and monthly subscriptions.',
    whereLabel: 'Quick Access › Planned payments',
    group: FeatureGuideGroup.planning,
    icon: Icons.event_repeat_rounded,
    keywords: ['plans', 'recurring', 'bills', 'rent', 'subscription', 'emi'],
    steps: [
      FeatureGuideStepData(
        title: 'Know what’s coming before it hits',
        scene: FeatureGuideScene.plannedList,
        screenTitle: 'Planned payments',
        whereToGo: 'Side menu › Quick Access › Planned payments',
        explanation: 'A plan represents a future or repeating income, expense, or transfer — like rent on the 1st or broadband on the 12th. Plans forecast balances without pretending you already paid.',
        whatToDo: [
          'Review overdue and upcoming items grouped by due date.',
          'Choose Auto-post for fixed bills or Manual to confirm first.',
          'Tap any plan to view its full payment history.',
        ],
        calloutLabel: 'Forecasts without double-counting',
        tip: 'Plans show up on your Calendar and Home upcoming card automatically.',
        openRoute: '/recurring',
        openLabel: 'Open Planned payments',
      ),
      FeatureGuideStepData(
        title: 'Create a repeating schedule',
        scene: FeatureGuideScene.plannedForm,
        screenTitle: 'New recurring',
        whereToGo: 'Planned payments › +',
        explanation: 'Under Recurring rule, pick the Type, amount, account, next due date, and how often it repeats (weekly, monthly, yearly, or custom). You can also set an end date or payment count.',
        whatToDo: [
          'Set the amount and choose the paying account.',
          'Select how often it repeats (for example every month on the 1st).',
          'Pick Manual approval if the amount varies each month.',
        ],
        calloutLabel: 'Set due date & repeat rule',
        openRoute: '/recurring/new',
        openLabel: 'Open New recurring',
      ),
      FeatureGuideStepData(
        title: 'Posted payments stay safe in history',
        scene: FeatureGuideScene.plannedPosted,
        screenTitle: 'Planned payments',
        whereToGo: 'Planned payments › Tap a plan',
        explanation: 'When a planned bill is actually paid, it converts into a real transaction in History. If you cancel or delete the schedule later, past payments stay untouched.',
        whatToDo: [
          'Post a manual bill when you pay it.',
          'Adjust the real amount if this month’s bill was slightly different.',
          'Skip a single occurrence without deleting the whole plan.',
        ],
        calloutLabel: 'Planned → Real payment',
        openRoute: '/recurring',
        openLabel: 'View plans',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'loans',
    title: 'Loans & repayments',
    summary: 'Track what you owe, link your EMI schedule, and watch payoff.',
    whereLabel: 'Quick Access › Loans',
    group: FeatureGuideGroup.planning,
    icon: Icons.account_balance_outlined,
    keywords: ['loan', 'debt', 'emi', 'repayment', 'overdraft', 'interest'],
    steps: [
      FeatureGuideStepData(
        title: 'Track remaining balance & progress',
        scene: FeatureGuideScene.loansList,
        screenTitle: 'Loan control center',
        whereToGo: 'Side menu › Quick Access › Loans',
        explanation: 'Loan control center keeps every loan’s principal, remaining balance, interest rate, next scheduled EMI, and repayments together in one place.',
        whatToDo: [
          'Check active loans, overdrafts, and monthly EMI totals.',
          'Tap any loan to see its repayment history and progress bar.',
          'Open Past loans once a debt is completely paid off.',
        ],
        calloutLabel: 'Balance + next scheduled EMI',
        openRoute: '/loans',
        openLabel: 'Open Loans',
      ),
      FeatureGuideStepData(
        title: 'Set loan terms & link an EMI plan',
        scene: FeatureGuideScene.loanForm,
        screenTitle: 'New loan',
        whereToGo: 'Loans › +',
        explanation: 'Enter how much you borrowed, what is left today, your interest rate, and the account that pays the EMI. Turning on Repayment schedule links it to Planned payments and Calendar.',
        whatToDo: [
          'Enter the current remaining balance accurately.',
          'Add your interest rate to unlock payoff projections.',
          'Optionally schedule the monthly EMI automatically.',
        ],
        calloutLabel: 'Links to Calendar & Plans',
        openRoute: '/loans/new',
        openLabel: 'Try New loan',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'loan-forecast',
    title: 'Loan forecast & extra repayments',
    summary: 'Simulate paying extra each month to save interest.',
    whereLabel: 'Quick Access › Loan forecast',
    group: FeatureGuideGroup.planning,
    icon: Icons.auto_graph_rounded,
    keywords: [
      'forecast',
      'payoff',
      'interest',
      'extra',
      'snowball',
      'avalanche',
    ],
    steps: [
      FeatureGuideStepData(
        title: 'Test "what if I paid a little extra?"',
        scene: FeatureGuideScene.loanForecastChart,
        screenTitle: 'Loan forecast',
        whereToGo: 'Side menu › Quick Access › Loan forecast',
        explanation: 'Loan forecast simulates paying extra toward your loans while protecting an emergency cash buffer. Compare your current payoff date with a faster plan and see interest saved.',
        whatToDo: [
          'Set the minimum emergency cash you always want to keep.',
          'Try adding an extra monthly amount to see the curve drop faster.',
          'Read the estimated months saved and interest reduced.',
        ],
        calloutLabel: 'Estimates interest saved',
        tip: 'This is a planning estimate only — it never creates or moves real money.',
        openRoute: '/loans/forecast',
        openLabel: 'Open Loan forecast',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'workflows',
    title: 'Workflows & automations',
    summary: 'Automatically tag, categorize, rename, or flag new records.',
    whereLabel: 'Tools › Automations',
    group: FeatureGuideGroup.automation,
    icon: Icons.auto_awesome_outlined,
    keywords: ['workflow', 'automation', 'rule', 'tag', 'category', 'auto'],
    steps: [
      FeatureGuideStepData(
        title: 'Put routine edits on autopilot',
        scene: FeatureGuideScene.workflowOverview,
        screenTitle: 'Workflows',
        whereToGo: 'Side menu › Tools › Automations',
        explanation: 'Workflows are simple "When a record matches → Then change it" rules. Use Reorder to set run order, flip any switch on or off, or start from Organize, Spot patterns, and Tax & reports templates.',
        whatToDo: [
          'Tap a template under Organize, Spot patterns, or Tax & reports.',
          'Flip any rule’s switch on or off whenever you like.',
          'Tap Reorder to drag rules into the order they should run.',
        ],
        calloutLabel: 'Runs on every new record',
        tip: 'By default, rules only touch new records — past history only changes if you tap "Run all now".',
        openRoute: '/workflows',
        openLabel: 'Open Workflows',
      ),
      FeatureGuideStepData(
        title: 'Build a rule in plain English',
        scene: FeatureGuideScene.workflowBuilder,
        screenTitle: 'New automation',
        whereToGo: 'Workflows › + or Template',
        explanation: 'Fill in "When a record" (keywords like "Uber", exclusions, account, amount range, or weekdays), then pick "Then" actions (add/remove tags, set category, rename, or append a note).',
        whatToDo: [
          'Enter one or more comma-separated keywords.',
          'Optionally narrow it with "Only if" accounts, categories, or amounts.',
          'Pick "Then" actions like setting Food & Dining or adding #travel.',
        ],
        calloutLabel: 'When match → Then action',
        openRoute: '/workflows/new?template=tag',
        openLabel: 'Try a template',
      ),
      FeatureGuideStepData(
        title: 'Preview before applying',
        scene: FeatureGuideScene.workflowPreview,
        screenTitle: 'Workflows',
        whereToGo: 'Automation editor › Live preview',
        explanation: 'The editor shows exactly which existing records would change before you save. Leave past records alone, or turn on updating existing records right away.',
        whatToDo: [
          'Check the live match count so no unwanted records change.',
          'Turn on "Stop other automations" when a rule is the final word.',
          'Tap Save to activate the rule for all new records.',
        ],
        calloutLabel: 'Check matches before saving',
        openRoute: '/workflows',
        openLabel: 'Go to Workflows',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'review-inbox',
    title: 'Review & Inbox',
    summary: 'Approve detected bank messages and see bill reminders.',
    whereLabel: 'Quick Access › Review',
    group: FeatureGuideGroup.automation,
    icon: Icons.fact_check_outlined,
    keywords: ['review', 'inbox', 'sms', 'alert', 'approve', 'dismiss'],
    steps: [
      FeatureGuideStepData(
        title: 'From bank message to clean record',
        scene: FeatureGuideScene.reviewParseFlow,
        screenTitle: 'Review & Inbox',
        whereToGo: 'Side menu › Quick Access › Review',
        explanation: 'When 1Wallet reads a bank alert, it extracts the amount, merchant, and account ending digits privately on your device — then holds it in Review & Inbox for you to confirm.',
        whatToDo: [
          'Inspect the parsed amount and merchant name.',
          'Verify the matched account (using the last 4 digits).',
          'Pick or confirm a category before approving.',
        ],
        calloutLabel: 'Nothing posts without you',
        openRoute: '/review',
        openLabel: 'Open Review & Inbox',
      ),
      FeatureGuideStepData(
        title: 'Approve or Dismiss safely',
        scene: FeatureGuideScene.reviewApprove,
        screenTitle: 'Review & Inbox',
        whereToGo: 'Review & Inbox › Tap any item',
        explanation: 'Approving adds a real transaction to your ledger and updates the account balance. Dismissing clears the suggestion without touching any money.',
        whatToDo: [
          'Tap Approve when the details look right.',
          'Tap Dismiss for duplicates or messages you don’t want tracked.',
          'Edit the account or category if the suggestion wasn’t quite right.',
        ],
        calloutLabel: 'Approve = add · Dismiss = skip',
        openRoute: '/review',
        openLabel: 'Open Review & Inbox',
      ),
      FeatureGuideStepData(
        title: 'Bill reminders live here too',
        scene: FeatureGuideScene.reviewAlerts,
        screenTitle: 'Review & Inbox',
        whereToGo: 'Review & Inbox › Alerts',
        explanation: 'Card due dates, overdue plans, and new statements appear in the same inbox so you don’t miss a payment. Reading a reminder never creates a transaction.',
        whatToDo: [
          'Check the badge count in the side menu for unread alerts.',
          'Tap a reminder to jump directly to the card or plan.',
          'Mark alerts as read once you’ve taken care of them.',
        ],
        calloutLabel: 'Alerts + pending captures',
        openRoute: '/review',
        openLabel: 'Check alerts',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'notification-capture',
    title: 'Notification & SMS capture',
    summary: 'Automatically spot bank alerts on Android with full privacy.',
    whereLabel: 'Tools › Auto Capture',
    group: FeatureGuideGroup.automation,
    icon: Icons.notifications_active_outlined,
    androidOnly: true,
    keywords: ['notification', 'sms', 'auto capture', 'android', 'bank', 'otp'],
    steps: [
      FeatureGuideStepData(
        title: 'Grant only the access you want',
        scene: FeatureGuideScene.capturePermissions,
        screenTitle: 'Auto Capture',
        whereToGo: 'Side menu › Tools › Auto Capture',
        explanation: 'On Android, Auto Capture offers SMS Auto-Capture and Notification Auto-Capture. Everything is parsed locally on your phone, and OTPs or promos are ignored automatically.',
        whatToDo: [
          'Turn on Notification Capture, SMS Auto-Capture, or both.',
          'Choose the exact banking apps you want 1Wallet to listen to.',
          'Save each account’s last 4 digits so matches land on the right card.',
        ],
        calloutLabel: '100% on-device · OTPs ignored',
        tip: 'Captured messages always wait in Review & Inbox before posting.',
        openRoute: '/notification-capture',
        openLabel: 'Open Notification Capture',
      ),
      FeatureGuideStepData(
        title: 'Review captured items before posting',
        scene: FeatureGuideScene.reviewParseFlow,
        screenTitle: 'Review & Inbox',
        whereToGo: 'Side menu › Quick Access › Review',
        explanation: 'Every detected alert arrives in Review & Inbox where you can confirm the merchant, category, and matched account in one tap.',
        whatToDo: [
          'Open Review whenever the badge count appears.',
          'Double-check the suggested account suffix.',
          'Approve real transactions or Dismiss anything you want to ignore.',
        ],
        calloutLabel: 'You always have final say',
        openRoute: '/review',
        openLabel: 'Open Review & Inbox',
      ),
    ],
  ),
  FeatureGuideEntry(
    id: 'personalization',
    title: 'Privacy, appearance & backup',
    summary: 'Set Biometric lock, theme, currency, and Data backup.',
    whereLabel: 'Side menu › Settings',
    group: FeatureGuideGroup.privacy,
    icon: Icons.shield_outlined,
    keywords: [
      'privacy',
      'lock',
      'biometric',
      'theme',
      'amoled',
      'backup',
      'currency',
    ],
    steps: [
      FeatureGuideStepData(
        title: 'Protect your wallet & keep backups',
        scene: FeatureGuideScene.privacyLockBackup,
        screenTitle: 'Settings',
        whereToGo: 'Settings › Biometric lock / Data backup',
        explanation: 'Turn on Biometric lock so balances stay private, and export password-protected AES-256 files from Data backup so you can safely restore on a new phone anytime.',
        whatToDo: [
          'Enable Biometric lock if others share your device.',
          'Use the Privacy eye toggle in the menu to hide numbers in public.',
          'Export a Data backup and keep the password somewhere safe.',
        ],
        calloutLabel: 'Biometric lock & Data backup',
        tip: 'If you forget a backup password, nobody — not even 1Wallet — can decrypt the file.',
        openRoute: '/data-backup',
        openLabel: 'Open Data backup',
      ),
      FeatureGuideStepData(
        title: 'Choose currency, theme & glass effect',
        scene: FeatureGuideScene.appearanceCurrency,
        screenTitle: 'Settings',
        whereToGo: 'Settings › Theme / Glass effect',
        explanation: 'Switch between Light, Dark, and pure-black AMOLED themes, adjust Glass effect, pick your display currency, and revisit Feature guides & workflows anytime.',
        whatToDo: [
          'Pick Light, Dark, or AMOLED mode to match your preference.',
          'Set your main display currency for converted totals.',
          'Revisit Feature guides & workflows in Settings anytime.',
        ],
        calloutLabel: 'AMOLED, Light & Glass effect',
        openRoute: '/settings',
        openLabel: 'Open Settings',
      ),
    ],
  ),
];

/// Returns all guides available for the current platform.
List<FeatureGuideEntry> get availableFeatureGuideCatalog => [
  for (final guide in featureGuideCatalog)
    if (!guide.androidOnly ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android))
      guide,
];

/// Looks up a guide by ID (even platform-specific ones, so direct deep links
/// like `/guides/notification-capture` always render a clear walkthrough).
FeatureGuideEntry? featureGuideEntryById(String id) {
  for (final guide in featureGuideCatalog) {
    if (guide.id == id) return guide;
  }
  return null;
}

/// Suggests the next logical guide in the beginner journey.
FeatureGuideEntry? nextFeatureGuideAfter(String id) {
  final list = availableFeatureGuideCatalog;
  final index = list.indexWhere((g) => g.id == id);
  if (index < 0 || index + 1 >= list.length) return null;
  return list[index + 1];
}

String formatGuideDuration(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  final rem = seconds % 60;
  return rem == 0 ? '${minutes}m' : '${minutes}m ${rem}s';
}
