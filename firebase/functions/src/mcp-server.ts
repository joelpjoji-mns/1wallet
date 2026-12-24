import { McpHttpError, type McpTokenScope, type StoredMcpTokenRecord } from "./mcp-tokens.js";
import {
  type CloudMeta,
  type LedgerSnapshot,
  EXPENSE_TYPES,
  INCOME_TYPES,
  WalletSyncConflictError,
  WalletValidationError,
  accountBalanceMap,
  applyCreateAccount,
  applyCreatePlannedPayment,
  applyCreateTransaction,
  applyDeleteTransaction,
  applyMergeTransactions,
  applyRecordLoanRepayment,
  applyUpdateAccount,
  applyUpdateTransaction,
  computeNetWorth,
  convertMoneyMinor,
  existingLoanEmi,
  formatMoney,
  isHiddenInterest,
  isPastLoan,
  loanRepaidMinor,
  sanitizeAccountView,
  sanitizeTransactionView,
  scheduledTransactions,
} from "./wallet-snapshot.js";

export interface WalletReadResult {
  hasCloudBackup: boolean;
  snapshot: LedgerSnapshot | null;
  meta: CloudMeta;
}

export interface WalletGateway {
  readWallet(uid: string): Promise<WalletReadResult>;
  mutateWallet<T>(
    uid: string,
    mutator: (current: LedgerSnapshot) => { nextSnapshot: LedgerSnapshot; result: T },
  ): Promise<{ result: T; meta: CloudMeta }>;
}

export interface AuthenticatedTokenContext {
  token: StoredMcpTokenRecord;
}

interface McpToolDefinition {
  name: string;
  description: string;
  scope: McpTokenScope;
  inputSchema: Record<string, unknown>;
  annotations: {
    readOnlyHint: boolean;
    destructiveHint: boolean;
    idempotentHint: boolean;
  };
}

const SUPPORTED_PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"] as const;

export const MCP_TOOLS: McpToolDefinition[] = [
  {
    name: "get_wallet_summary",
    description:
      "Fetch an overview of the user's 1Wallet: net worth (assets & liabilities), display/base currencies, active account counts, open loans total, upcoming planned payments count, and recent income/expense totals.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        days: {
          type: "integer",
          description: "Recent window in days for cash-flow totals (default 30, range 1..365).",
          minimum: 1,
          maximum: 365,
        },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_accounts",
    description:
      "List accounts with current computed balances in minor units and formatted currency strings.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        type: {
          type: "string",
          description: "Filter by account type (bank, cash, credit_card, investment, loan, overdraft, other).",
        },
        includeArchived: { type: "boolean", description: "Include archived accounts (default false)." },
        includeDeleted: { type: "boolean", description: "Include soft-deleted accounts (default false)." },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "get_account_balance",
    description:
      "Fetch balance details, credit limit / loan info, multi-currency breakdown (for cash), and recent transactions for a specific accountId.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        accountId: { type: "string", description: "Exact account ID." },
        recentLimit: { type: "integer", minimum: 0, maximum: 50, description: "Number of recent transactions to include (default 10)." },
      },
      required: ["accountId"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_transactions",
    description:
      "Query and filter transactions in the user's wallet. Amounts are integer minor units (e.g., 1250 = $12.50) alongside formattedAmount strings.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        accountId: { type: "string", description: "Matches either source accountId or counterAccountId." },
        categoryId: { type: "string" },
        type: { type: "string", description: "expense, income, transfer, loan_repayment, card_payment, adjustment, etc." },
        status: { type: "string", description: "cleared, pending, scheduled, paused, void, finished." },
        startDate: { type: "string", description: "Inclusive ISO-8601 date/time filter." },
        endDate: { type: "string", description: "Inclusive ISO-8601 date/time filter." },
        search: { type: "string", description: "Case-insensitive substring match across name, notes, locationLabel, tags." },
        minAmountMinor: { type: "integer" },
        maxAmountMinor: { type: "integer" },
        limit: { type: "integer", minimum: 1, maximum: 200, description: "Page size (default 50, max 200)." },
        offset: { type: "integer", minimum: 0, description: "Pagination offset (default 0)." },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_planned_payments",
    description:
      "List scheduled and paused recurring planned payments (excluding deleted accounts and settled past loans).",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        includePaused: { type: "boolean", description: "Include paused plans (default true)." },
        accountId: { type: "string", description: "Optional filter for plans involving accountId." },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_loans",
    description:
      "List all loan and overdraft accounts with principal, remaining balance, repaid minor, progress %, interest rate, monthly EMI estimate, linked source account, and active/closed state.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        includeClosed: { type: "boolean", description: "Include paid-off or archived loans (default true)." },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_categories",
    description:
      "List the user's complete category hierarchy including root categories, subcategories, and nested sub-subcategories. Each item includes id, name, parentId, kind (expense or income), isArchived, and full slash-delimited hierarchy `path` (e.g. 'Food & Dining / Restaurants / Fast Food') so AI clients can accurately classify transactions before calling create_transaction or update_transaction.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        kind: { type: "string", description: "Optional filter: expense or income." },
        includeArchived: { type: "boolean" },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_exchange_rates",
    description: "List stored custom/synced currency exchange rates in the wallet.",
    scope: "read",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "create_transaction",
    description:
      "[Write] Create a cleared or pending transaction (expense, income, transfer, adjustment, card_payment). Requires a Read & Write token. Workflow: call list_accounts to get valid active accountIds, list_categories to get a matching active categoryId, and optionally list_exchange_rates before cross-currency transfers. All monetary values MUST be integer minor units (e.g. 1250 = $12.50 in USD, 1000 = £10.00 in GBP). categoryId is MANDATORY for expense, income, and adjustment (must match kind: expense vs income) and FORBIDDEN for transfer and card_payment. counterAccountId is MANDATORY for transfer and card_payment (credit_card destination only). For cross-currency transfers (e.g. 10 GBP -> INR account), counterAmountMinor is optional: when omitted, it is auto-computed from stored FX rates and returned along with fxRate and counterFormattedAmount (or fails with missing_fx_rate if no rate exists). Unknown fields are rejected.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        type: {
          type: "string",
          enum: ["expense", "income", "transfer", "adjustment", "card_payment"],
          description: "Transaction type. expense/income/adjustment require categoryId; transfer/card_payment require counterAccountId and forbid categoryId.",
        },
        status: {
          type: "string",
          enum: ["cleared", "pending"],
          description: "Posting status (default 'cleared'). For recurring scheduled/paused plans, use create_planned_payment instead.",
        },
        accountId: {
          type: "string",
          description: "Required. Active, non-archived, non-deleted source account ID from list_accounts.",
        },
        counterAccountId: {
          type: "string",
          description: "Required for transfer and card_payment (forbidden on other types). Must be active, non-archived, different from accountId, and type='credit_card' for card_payment.",
        },
        amountMinor: {
          type: "integer",
          description: "Required. Safe integer in source currency minor units (e.g. 1250 = $12.50). Must be > 0 (or non-zero for adjustment). Floats are rejected.",
        },
        counterAmountMinor: {
          type: "integer",
          description: "Optional, allowed only for transfer and card_payment. Destination amount in counter account currency minor units. Auto-computed from stored FX rates when omitted; supply explicitly if no stored FX rate exists.",
        },
        currency: {
          type: "string",
          description: "Optional 3-letter ISO-4217 currency code (defaults to source account currency). Must match source account currency for non-cash accounts.",
        },
        categoryId: {
          type: "string",
          description: "MANDATORY for expense, income, and adjustment. Must be an active, non-archived category ID from list_categories matching the transaction kind (expense vs income). Forbidden for transfer and card_payment.",
        },
        occurredAt: {
          type: "string",
          description: "Optional ISO-8601 date/time string (e.g. '2026-12-24T12:00:00Z'). Defaults to current server time.",
        },
        name: { type: "string", description: "Optional short title/merchant (max 120 chars)." },
        notes: { type: "string", description: "Optional free-text notes (max 1000 chars)." },
        locationLabel: { type: "string", description: "Optional location label (max 120 chars)." },
        tags: { type: "array", items: { type: "string" }, description: "Optional array of up to 20 unique non-empty tag strings (max 40 chars each)." },
        isReimbursable: { type: "boolean", description: "Optional flag marking transaction as reimbursable (default false)." },
        isTaxDeductible: { type: "boolean", description: "Optional flag marking transaction as tax-deductible (default false)." },
        isExcludedFromReports: { type: "boolean", description: "Optional flag excluding transaction from cash-flow/report totals (default false)." },
      },
      required: ["type", "accountId", "amountMinor"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
  },
  {
    name: "update_transaction",
    description:
      "[Write] Update one or more fields on an existing transaction by id. First call list_transactions to locate the exact transaction id. Only pass the fields you want to change. Enforces active accounts, currency match on non-cash accounts, category kind compatibility (categoryId CANNOT be cleared to null for expense/income/adjustment), and two-legged transfer/card_payment/loan_repayment leg + FX validation. Unknown fields are rejected.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        id: { type: "string", description: "Required. Exact ID of the existing transaction to update." },
        accountId: { type: "string", description: "Optional new active source account ID. Must match transaction currency for non-cash accounts." },
        counterAccountId: { type: "string", description: "Optional new active destination account ID (only valid for transfer, card_payment, or loan_repayment)." },
        amountMinor: { type: "integer", description: "Optional new integer minor units (> 0, or non-zero for adjustment). Recomputes FX counterAmount on two-legged transfers unless counterAmountMinor is also supplied." },
        counterAmountMinor: { type: "integer", description: "Optional destination amountMinor (only valid for transfer, card_payment, or loan_repayment)." },
        categoryId: { type: ["string", "null"], description: "New active category ID matching the transaction kind. Cannot be null/empty for expense, income, or adjustment transactions; forbidden for transfer and card_payment." },
        status: { type: "string", enum: ["cleared", "pending", "scheduled", "paused", "void", "finished"], description: "Optional new transaction status." },
        occurredAt: { type: "string", description: "Optional new ISO-8601 date/time string." },
        name: { type: ["string", "null"], description: "Optional new title/merchant (max 120 chars), or null to clear." },
        notes: { type: ["string", "null"], description: "Optional new notes (max 1000 chars), or null to clear." },
        locationLabel: { type: ["string", "null"], description: "Optional new location label (max 120 chars), or null to clear." },
        tags: { type: "array", items: { type: "string" }, description: "Optional replacement array of up to 20 unique non-empty tag strings (max 40 chars each)." },
      },
      required: ["id"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "delete_transaction",
    description:
      "[Write] Permanently remove a transaction by id. Validates that the transaction exists in the authenticated user's wallet. Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        id: { type: "string" },
      },
      required: ["id"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false },
  },
  {
    name: "merge_transactions",
    description:
      "[Write] Merge 2 or more existing non-transfer transactions from the same active account and currency into a single transaction. Validates ownership, account/currency match, non-zero net amount, category existence/kind compatibility, and replaces the original records. Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        transactionIds: {
          type: "array",
          items: { type: "string" },
          minItems: 2,
          description: "Distinct IDs of the transactions to merge (must share the same account and currency).",
        },
        categoryId: {
          type: ["string", "null"],
          description: "Optional category ID for the merged transaction. Must be non-archived and match the merged income/expense kind.",
        },
        name: { type: ["string", "null"], description: "Optional title for the merged transaction." },
        notes: { type: ["string", "null"], description: "Optional notes for the merged transaction." },
      },
      required: ["transactionIds"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false },
  },
  {
    name: "create_planned_payment",
    description:
      "[Write] Create a recurring planned payment (scheduled or paused). Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        type: { type: "string", enum: ["expense", "income", "transfer", "card_payment"] },
        status: { type: "string", enum: ["scheduled", "paused"] },
        accountId: { type: "string" },
        counterAccountId: { type: "string" },
        amountMinor: { type: "integer" },
        categoryId: { type: "string" },
        occurredAt: { type: "string", description: "Next due ISO-8601 date/time." },
        recurrenceFrequency: { type: "string", enum: ["daily", "weekly", "monthly", "yearly"] },
        recurrenceInterval: { type: "integer", minimum: 1 },
        recurrenceEndDate: { type: "string", description: "Optional ISO-8601 end date." },
        recurrenceLimit: { type: "integer", minimum: 1, description: "Optional max occurrences." },
        name: { type: "string" },
        notes: { type: "string" },
        postMode: { type: "string", enum: ["auto", "manual"] },
      },
      required: ["type", "accountId", "amountMinor", "recurrenceFrequency"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
  },
  {
    name: "record_loan_repayment",
    description:
      "[Write] Record a cleared loan_repayment transaction from sourceAccountId to loanAccountId. Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        loanAccountId: { type: "string" },
        sourceAccountId: { type: "string", description: "Defaults to loan's saved repaymentSourceAccountId if omitted." },
        amountMinor: { type: "integer" },
        counterAmountMinor: { type: "integer" },
        occurredAt: { type: "string" },
        name: { type: "string" },
        notes: { type: "string" },
      },
      required: ["loanAccountId", "amountMinor"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
  },
  {
    name: "create_account",
    description:
      "[Write] Create a new account (bank, cash, credit_card, investment, loan, overdraft, other). Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string" },
        type: { type: "string", enum: ["bank", "cash", "credit_card", "investment", "loan", "overdraft", "other"] },
        currency: { type: "string" },
        openingBalanceMinor: { type: "integer" },
        institution: { type: "string" },
        groupName: { type: "string" },
        creditLimitMinor: { type: "integer" },
        interestRatePercent: { type: "number" },
        repaymentSourceAccountId: { type: "string" },
        includeInTotals: { type: "boolean" },
        includeInReports: { type: "boolean" },
        includeInNetWorth: { type: "boolean" },
        showOnHome: { type: "boolean" },
      },
      required: ["name", "type"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
  },
  {
    name: "update_account",
    description:
      "[Write] Update mutable metadata on an existing account (name, institution, showOnHome, isArchived, visibility flags). Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        id: { type: "string" },
        name: { type: "string" },
        institution: { type: ["string", "null"] },
        showOnHome: { type: "boolean" },
        isArchived: { type: "boolean" },
        includeInTotals: { type: "boolean" },
        includeInReports: { type: "boolean" },
        includeInNetWorth: { type: "boolean" },
      },
      required: ["id"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
  },
];

export const MCP_RESOURCES = [
  {
    uri: "1wallet://summary",
    name: "Wallet summary",
    description: "Net worth, currencies, counts, and recent 30-day cash flow.",
    mimeType: "application/json",
  },
  {
    uri: "1wallet://accounts",
    name: "Accounts",
    description: "Active non-deleted accounts with computed balances.",
    mimeType: "application/json",
  },
  {
    uri: "1wallet://transactions/recent",
    name: "Recent transactions",
    description: "Most recent 50 transactions across all accounts.",
    mimeType: "application/json",
  },
  {
    uri: "1wallet://plans",
    name: "Planned payments",
    description: "Scheduled and paused recurring planned payments.",
    mimeType: "application/json",
  },
  {
    uri: "1wallet://loans",
    name: "Loans",
    description: "Loan and overdraft accounts with repayment progress and EMI schedule.",
    mimeType: "application/json",
  },
  {
    uri: "1wallet://categories",
    name: "Categories",
    description: "Income and expense categories with hierarchy paths.",
    mimeType: "application/json",
  },
] as const;

function noBackupPayload(meta: CloudMeta) {
  return {
    hasCloudBackup: false,
    cloudRevision: meta.cloudRevision,
    message:
      "No synced cloud backup exists for this user yet. Open 1Wallet on your device, sign in with Google, and tap Settings -> Sync now.",
  };
}

export function buildWalletSummary(
  read: WalletReadResult,
  days = 30,
  now: Date = new Date(),
) {
  if (!read.hasCloudBackup || !read.snapshot) {
    return noBackupPayload(read.meta);
  }
  const snapshot = read.snapshot;
  const clampedDays = Math.min(365, Math.max(1, Math.trunc(days)));
  const cutoffMs = now.getTime() - clampedDays * 86_400_000;
  const balances = accountBalanceMap(snapshot);
  const nw = computeNetWorth(snapshot);
  const displayCurrency = snapshot.preferences.displayCurrency;
  const accountsById = new Map(snapshot.accounts.map((a) => [a.id, a]));
  let incomeMinor = 0;
  let expenseMinor = 0;
  for (const tx of snapshot.transactions) {
    if (
      tx.status === "scheduled" ||
      tx.status === "paused" ||
      tx.status === "void" ||
      tx.status === "finished" ||
      tx.isExcludedFromReports ||
      isHiddenInterest(snapshot, tx)
    ) {
      continue;
    }
    const account = accountsById.get(tx.accountId);
    if (account && (account.isDeleted || !account.includeInReports)) {
      continue;
    }
    const ts = Date.parse(tx.occurredAt);
    if (!Number.isFinite(ts) || ts < cutoffMs) continue;
    const converted = convertMoneyMinor(snapshot, tx.amount, displayCurrency)
      .amountMinor;
    if (INCOME_TYPES.has(tx.type)) {
      incomeMinor += converted;
    } else if (EXPENSE_TYPES.has(tx.type)) {
      expenseMinor += Math.abs(converted);
    }
  }

  const activeAccounts = snapshot.accounts.filter((a) => !a.isDeleted && !a.isArchived);
  const loans = snapshot.accounts.filter(
    (a) => !a.isDeleted && (a.type === "loan" || a.type === "overdraft"),
  );
  const openLoans = loans.filter((l) => !isPastLoan(snapshot, l, balances));
  const plans = scheduledTransactions(snapshot);

  return {
    hasCloudBackup: true,
    cloudRevision: read.meta.cloudRevision,
    lastUpdatedAt:
      read.meta.updatedAtToken != null
        ? new Date(Math.floor(read.meta.updatedAtToken / 1000)).toISOString()
        : null,
    displayCurrency,
    baseCurrency: snapshot.preferences.baseCurrency,
    netWorth: {
      totalMinor: nw.total.amountMinor,
      totalFormatted: formatMoney(nw.total),
      assetsMinor: nw.assets.amountMinor,
      assetsFormatted: formatMoney(nw.assets),
      liabilitiesMinor: nw.liabilities.amountMinor,
      liabilitiesFormatted: formatMoney(nw.liabilities),
    },
    counts: {
      activeAccounts: activeAccounts.length,
      openLoans: openLoans.length,
      closedLoans: loans.length - openLoans.length,
      activePlannedPayments: plans.filter((p) => p.status === "scheduled").length,
      pausedPlannedPayments: plans.filter((p) => p.status === "paused").length,
      totalTransactions: snapshot.transactions.length,
    },
    recentFlow: {
      days: clampedDays,
      incomeMinor,
      incomeFormatted: formatMoney({ amountMinor: incomeMinor, currency: displayCurrency }),
      expenseMinor,
      expenseFormatted: formatMoney({
        amountMinor: expenseMinor,
        currency: displayCurrency,
      }),
    },
  };
}

export function buildAccountsList(
  read: WalletReadResult,
  args: { type?: unknown; includeArchived?: unknown; includeDeleted?: unknown } = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const balances = accountBalanceMap(snapshot);
  const includeArchived = Boolean(args.includeArchived);
  const includeDeleted = Boolean(args.includeDeleted);
  const typeFilter = typeof args.type === "string" ? args.type.trim() : null;

  const accounts = snapshot.accounts
    .filter((a) => {
      if (!includeDeleted && a.isDeleted) return false;
      if (!includeArchived && a.isArchived) return false;
      if (typeFilter && a.type !== typeFilter) return false;
      return true;
    })
    .sort((a, b) => a.sortOrder - b.sortOrder)
    .map((a) => sanitizeAccountView(snapshot, a, balances));

  return { hasCloudBackup: true, count: accounts.length, accounts };
}

export function buildSingleAccount(
  read: WalletReadResult,
  args: { accountId: string; recentLimit?: number },
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const account = snapshot.accounts.find((a) => a.id === args.accountId);
  if (!account) {
    throw new WalletValidationError(
      "account_not_found",
      `Account "${args.accountId}" not found.`,
    );
  }
  const balances = accountBalanceMap(snapshot);
  const limit = Math.min(50, Math.max(0, Math.trunc(args.recentLimit ?? 10)));
  const recent = snapshot.transactions
    .filter(
      (tx) => tx.accountId === account.id || tx.counterAccountId === account.id,
    )
    .sort((a, b) => b.occurredAt.localeCompare(a.occurredAt))
    .slice(0, limit)
    .map((tx) => sanitizeTransactionView(snapshot, tx));

  return {
    hasCloudBackup: true,
    account: sanitizeAccountView(snapshot, account, balances),
    recentTransactions: recent,
  };
}

export function buildTransactionsList(
  read: WalletReadResult,
  args: Record<string, unknown> = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const accountId = typeof args.accountId === "string" ? args.accountId : null;
  const categoryId = typeof args.categoryId === "string" ? args.categoryId : null;
  const type = typeof args.type === "string" ? args.type : null;
  const status = typeof args.status === "string" ? args.status : null;
  const startMs =
    typeof args.startDate === "string" ? Date.parse(args.startDate) : NaN;
  const endMs = typeof args.endDate === "string" ? Date.parse(args.endDate) : NaN;
  const search =
    typeof args.search === "string" && args.search.trim()
      ? args.search.trim().toLowerCase()
      : null;
  const minMinor =
    typeof args.minAmountMinor === "number" ? args.minAmountMinor : null;
  const maxMinor =
    typeof args.maxAmountMinor === "number" ? args.maxAmountMinor : null;
  const limit = Math.min(
    200,
    Math.max(1, typeof args.limit === "number" ? Math.trunc(args.limit) : 50),
  );
  const offset = Math.max(
    0,
    typeof args.offset === "number" ? Math.trunc(args.offset) : 0,
  );

  const filtered = snapshot.transactions
    .filter((tx) => {
      if (accountId && tx.accountId !== accountId && tx.counterAccountId !== accountId) {
        return false;
      }
      if (categoryId && tx.categoryId !== categoryId) return false;
      if (type && tx.type !== type) return false;
      if (status && tx.status !== status) return false;
      const ts = Date.parse(tx.occurredAt);
      if (Number.isFinite(startMs) && ts < startMs) return false;
      if (Number.isFinite(endMs) && ts > endMs) return false;
      const absMinor = Math.abs(tx.amount.amountMinor);
      if (minMinor != null && absMinor < minMinor) return false;
      if (maxMinor != null && absMinor > maxMinor) return false;
      if (search) {
        const haystack = [
          tx.name ?? "",
          tx.notes ?? "",
          tx.locationLabel ?? "",
          ...tx.tags,
        ]
          .join(" ")
          .toLowerCase();
        if (!haystack.includes(search)) return false;
      }
      return true;
    })
    .sort((a, b) => b.occurredAt.localeCompare(a.occurredAt));

  const page = filtered
    .slice(offset, offset + limit)
    .map((tx) => sanitizeTransactionView(snapshot, tx));
  return {
    hasCloudBackup: true,
    totalMatches: filtered.length,
    offset,
    limit,
    transactions: page,
  };
}

export function buildPlannedPaymentsList(
  read: WalletReadResult,
  args: { includePaused?: unknown; accountId?: unknown } = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const includePaused = args.includePaused !== false;
  const accountId = typeof args.accountId === "string" ? args.accountId : null;
  const items = scheduledTransactions(snapshot)
    .filter((tx) => {
      if (!includePaused && tx.status === "paused") return false;
      if (accountId && tx.accountId !== accountId && tx.counterAccountId !== accountId) {
        return false;
      }
      return true;
    })
    .map((tx) => sanitizeTransactionView(snapshot, tx));

  return { hasCloudBackup: true, count: items.length, plannedPayments: items };
}

export function buildLoansList(
  read: WalletReadResult,
  args: { includeClosed?: unknown } = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const balances = accountBalanceMap(snapshot);
  const includeClosed = args.includeClosed !== false;
  const loans = snapshot.accounts
    .filter((a) => !a.isDeleted && (a.type === "loan" || a.type === "overdraft"))
    .filter((loan) => includeClosed || !isPastLoan(snapshot, loan, balances))
    .map((loan) => {
      const bal = balances.get(loan.id)?.amountMinor ?? loan.openingBalance.amountMinor;
      const remainingMinor = bal < 0 ? -bal : 0;
      const repaidMinor = loanRepaidMinor(snapshot, loan);
      const total = repaidMinor + remainingMinor;
      const progressPercent = total > 0 ? Math.round((repaidMinor / total) * 1000) / 10 : 0;
      const emi = existingLoanEmi(snapshot, loan.id, true);
      const past = isPastLoan(snapshot, loan, balances);
      return {
        id: loan.id,
        name: loan.name,
        type: loan.type,
        currency: loan.currency,
        status: past ? "closed" : "active",
        isArchived: loan.isArchived,
        showOnHome: loan.showOnHome,
        principalMinor:
          loan.loanDetails?.principal?.amountMinor ??
          Math.abs(loan.openingBalance.amountMinor),
        remainingMinor,
        remainingFormatted: formatMoney({
          amountMinor: remainingMinor,
          currency: loan.currency,
        }),
        repaidMinor,
        repaidFormatted: formatMoney({
          amountMinor: repaidMinor,
          currency: loan.currency,
        }),
        progressPercent,
        interestRatePercent: loan.loanDetails?.interestRatePercent ?? null,
        repaymentSourceAccountId:
          loan.loanDetails?.repaymentSourceAccountId ?? emi?.accountId ?? null,
        emi: emi
          ? {
              planId: emi.id,
              status: emi.status,
              amountMinor: emi.amount.amountMinor,
              currency: emi.amount.currency,
              formattedAmount: formatMoney(emi.amount),
              frequency: emi.recurrenceFrequency ?? "monthly",
              interval: emi.recurrenceInterval,
              nextDueAt: emi.occurredAt,
            }
          : null,
      };
    });

  return { hasCloudBackup: true, count: loans.length, loans };
}

export function buildCategoriesList(
  read: WalletReadResult,
  args: { kind?: unknown; includeArchived?: unknown } = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const byId = new Map(snapshot.categories.map((c) => [c.id, c]));
  const kind = typeof args.kind === "string" ? args.kind : null;
  const includeArchived = Boolean(args.includeArchived);
  const pathOf = (id: string | null | undefined): string => {
    const parts: string[] = [];
    let cur = id ? byId.get(id) : undefined;
    const seen = new Set<string>();
    while (cur && !seen.has(cur.id)) {
      seen.add(cur.id);
      parts.unshift(cur.name);
      cur = cur.parentId ? byId.get(cur.parentId) : undefined;
    }
    return parts.join(" / ");
  };

  const categories = snapshot.categories
    .filter((c) => {
      if (!includeArchived && c.isArchived) return false;
      if (kind && c.kind !== kind) return false;
      return true;
    })
    .sort((a, b) => a.sortOrder - b.sortOrder)
    .map((c) => ({
      id: c.id,
      name: c.name,
      path: pathOf(c.id),
      kind: c.kind,
      parentId: c.parentId ?? null,
      isArchived: c.isArchived,
    }));

  return { hasCloudBackup: true, count: categories.length, categories };
}

export async function executeToolCall(
  gateway: WalletGateway,
  auth: AuthenticatedTokenContext,
  toolName: string,
  rawArgs: unknown,
): Promise<{ isError?: boolean; payload: Record<string, unknown> }> {
  const tool = MCP_TOOLS.find((item) => item.name === toolName);
  if (!tool) {
    throw new McpHttpError(404, "unknown_tool", `Unknown MCP tool "${toolName}".`);
  }
  if (tool.scope === "write" && auth.token.scope !== "write") {
    return {
      isError: true,
      payload: {
        error: "insufficient_scope",
        message:
          'This token has "read" access only. Create a Read & Write token in 1Wallet Settings -> MCP server to run mutating tools.',
        tool: toolName,
        tokenScope: auth.token.scope,
      },
    };
  }

  const args =
    rawArgs && typeof rawArgs === "object" && !Array.isArray(rawArgs)
      ? (rawArgs as Record<string, unknown>)
      : {};

  // Reject unknown/misspelled fields when schema sets additionalProperties: false.
  if (tool.inputSchema.additionalProperties === false) {
    const allowedProps = new Set(
      Object.keys(
        (tool.inputSchema.properties as Record<string, unknown> | undefined) ?? {},
      ),
    );
    const unknownKeys = Object.keys(args).filter((k) => !allowedProps.has(k));
    if (unknownKeys.length > 0) {
      return {
        isError: true,
        payload: {
          error: "unknown_fields",
          message: `Unknown field(s) for "${toolName}": ${unknownKeys.join(", ")}.`,
          unknownFields: unknownKeys,
        },
      };
    }
  }

  try {
    if (tool.scope === "read") {
      const read = await gateway.readWallet(auth.token.uid);
      const payload = (() => {
        switch (toolName) {
          case "get_wallet_summary":
            return buildWalletSummary(
              read,
              typeof args.days === "number" ? args.days : 30,
            );
          case "list_accounts":
            return buildAccountsList(read, args);
          case "get_account_balance":
            return buildSingleAccount(read, {
              accountId: String(args.accountId ?? ""),
              recentLimit:
                typeof args.recentLimit === "number" ? args.recentLimit : 10,
            });
          case "list_transactions":
            return buildTransactionsList(read, args);
          case "list_planned_payments":
            return buildPlannedPaymentsList(read, args);
          case "list_loans":
            return buildLoansList(read, args);
          case "list_categories":
            return buildCategoriesList(read, args);
          case "list_exchange_rates":
            if (!read.hasCloudBackup || !read.snapshot) {
              return noBackupPayload(read.meta);
            }
            return {
              hasCloudBackup: true,
              count: read.snapshot.exchangeRates.length,
              exchangeRates: read.snapshot.exchangeRates,
            };
          default:
            throw new McpHttpError(404, "unknown_tool", `Unknown tool "${toolName}".`);
        }
      })();
      return { payload };
    }

    // Mutating tools — execute inside optimistic cloudRevision transaction.
    const writeResult = await gateway.mutateWallet<Record<string, unknown>>(
      auth.token.uid,
      (snapshot) => {
      switch (toolName) {
        case "create_transaction": {
          const { nextSnapshot, created } = applyCreateTransaction(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              transaction: sanitizeTransactionView(nextSnapshot, created),
            },
          };
        }
        case "update_transaction": {
          const { nextSnapshot, updated } = applyUpdateTransaction(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              transaction: sanitizeTransactionView(nextSnapshot, updated),
            },
          };
        }
        case "delete_transaction": {
          const { nextSnapshot, deleted } = applyDeleteTransaction(
            snapshot,
            args.id,
          );
          return {
            nextSnapshot,
            result: {
              ok: true,
              deletedId: deleted.id,
              deletedName: deleted.name ?? null,
            },
          };
        }
        case "merge_transactions": {
          const { nextSnapshot, merged, mergedIds } = applyMergeTransactions(
            snapshot,
            args,
          );
          return {
            nextSnapshot,
            result: {
              ok: true,
              mergedIds,
              transaction: sanitizeTransactionView(nextSnapshot, merged),
            },
          };
        }
        case "create_planned_payment": {
          const { nextSnapshot, created } = applyCreatePlannedPayment(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              plannedPayment: sanitizeTransactionView(nextSnapshot, created),
            },
          };
        }
        case "record_loan_repayment": {
          const { nextSnapshot, repayment } = applyRecordLoanRepayment(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              repayment: sanitizeTransactionView(nextSnapshot, repayment),
            },
          };
        }
        case "create_account": {
          const { nextSnapshot, created } = applyCreateAccount(snapshot, args);
          const balances = accountBalanceMap(nextSnapshot);
          return {
            nextSnapshot,
            result: {
              ok: true,
              account: sanitizeAccountView(nextSnapshot, created, balances),
            },
          };
        }
        case "update_account": {
          const { nextSnapshot, updated } = applyUpdateAccount(snapshot, args);
          const balances = accountBalanceMap(nextSnapshot);
          return {
            nextSnapshot,
            result: {
              ok: true,
              account: sanitizeAccountView(nextSnapshot, updated, balances),
            },
          };
        }
        default:
          throw new McpHttpError(404, "unknown_tool", `Unknown tool "${toolName}".`);
      }
    });

    return {
      payload: {
        ...writeResult.result,
        cloudRevision: writeResult.meta.cloudRevision,
      },
    };
  } catch (error) {
    if (error instanceof WalletValidationError) {
      return {
        isError: true,
        payload: { error: error.code, message: error.message },
      };
    }
    if (error instanceof WalletSyncConflictError) {
      return {
        isError: true,
        payload: {
          error: "sync_conflict",
          message:
            "Wallet was updated simultaneously from another device. Please retry the operation.",
        },
      };
    }
    throw error;
  }
}

export async function readMcpResource(
  gateway: WalletGateway,
  auth: AuthenticatedTokenContext,
  uri: string,
): Promise<{ uri: string; mimeType: string; text: string }> {
  const read = await gateway.readWallet(auth.token.uid);
  let data: unknown;
  switch (uri) {
    case "1wallet://summary":
      data = buildWalletSummary(read);
      break;
    case "1wallet://accounts":
      data = buildAccountsList(read);
      break;
    case "1wallet://transactions/recent":
      data = buildTransactionsList(read, { limit: 50, offset: 0 });
      break;
    case "1wallet://plans":
      data = buildPlannedPaymentsList(read);
      break;
    case "1wallet://loans":
      data = buildLoansList(read);
      break;
    case "1wallet://categories":
      data = buildCategoriesList(read);
      break;
    default:
      throw new McpHttpError(404, "resource_not_found", `Unknown resource "${uri}".`);
  }
  return {
    uri,
    mimeType: "application/json",
    text: JSON.stringify(data, null, 2),
  };
}

interface JsonRpcRequest {
  jsonrpc?: unknown;
  id?: unknown;
  method?: unknown;
  params?: unknown;
}

function jsonRpcResult(id: unknown, result: unknown) {
  return { jsonrpc: "2.0", id: id ?? null, result };
}

function jsonRpcError(id: unknown, code: number, message: string, data?: unknown) {
  return {
    jsonrpc: "2.0",
    id: id ?? null,
    error: { code, message, ...(data !== undefined ? { data } : {}) },
  };
}

export async function handleJsonRpcMessage(
  message: unknown,
  gateway: WalletGateway,
  auth: AuthenticatedTokenContext,
): Promise<Record<string, unknown> | null> {
  if (!message || typeof message !== "object" || Array.isArray(message)) {
    return jsonRpcError(null, -32600, "Invalid JSON-RPC Request object.");
  }
  const req = message as JsonRpcRequest;
  const id = req.id;
  const hasId = id !== undefined;
  if (req.jsonrpc !== "2.0" || typeof req.method !== "string") {
    return hasId ? jsonRpcError(id, -32600, "Invalid JSON-RPC 2.0 request.") : null;
  }

  const method = req.method;
  const params =
    req.params && typeof req.params === "object" && !Array.isArray(req.params)
      ? (req.params as Record<string, unknown>)
      : {};

  // Notifications have no `id` and expect no JSON-RPC response payload.
  if (method.startsWith("notifications/") || !hasId) {
    return null;
  }

  switch (method) {
    case "initialize": {
      const requestedVersion =
        typeof params.protocolVersion === "string" ? params.protocolVersion : "";
      const protocolVersion = SUPPORTED_PROTOCOL_VERSIONS.includes(
        requestedVersion as (typeof SUPPORTED_PROTOCOL_VERSIONS)[number],
      )
        ? requestedVersion
        : SUPPORTED_PROTOCOL_VERSIONS[0];
      return jsonRpcResult(id, {
        protocolVersion,
        capabilities: {
          tools: { listChanged: false },
          resources: { subscribe: false, listChanged: false },
        },
        serverInfo: {
          name: "1wallet-mcp",
          version: "1.1.0",
        },
        instructions:
          `Connected to 1Wallet MCP server (${auth.token.scope === "write" ? "Read & Write" : "Read-only"} access` +
          `${auth.token.expiresAtMs != null ? `, expires ${new Date(auth.token.expiresAtMs).toISOString()}` : ""}). ` +
          "All monetary amounts use integer minor units (e.g., 1250 = $12.50 in USD) alongside formatted strings. " +
          "All mutations strictly validate account status, currency codes, FX availability, and category kind compatibility.",
      });
    }

    case "ping":
      return jsonRpcResult(id, {});

    case "tools/list":
      return jsonRpcResult(id, {
        tools: MCP_TOOLS.map((t) => ({
          name: t.name,
          description: t.description,
          inputSchema: t.inputSchema,
          annotations: t.annotations,
        })),
      });

    case "tools/call": {
      const name = typeof params.name === "string" ? params.name : "";
      if (!name) {
        return jsonRpcError(id, -32602, "tools/call requires params.name.");
      }
      try {
        const res = await executeToolCall(gateway, auth, name, params.arguments);
        return jsonRpcResult(id, {
          content: [{ type: "text", text: JSON.stringify(res.payload, null, 2) }],
          structuredContent: res.payload,
          ...(res.isError ? { isError: true } : {}),
        });
      } catch (error) {
        if (error instanceof McpHttpError && error.code === "unknown_tool") {
          return jsonRpcError(id, -32602, error.message);
        }
        throw error;
      }
    }

    case "resources/list":
      return jsonRpcResult(id, { resources: MCP_RESOURCES });

    case "resources/read": {
      const uri = typeof params.uri === "string" ? params.uri : "";
      if (!uri) {
        return jsonRpcError(id, -32602, "resources/read requires params.uri.");
      }
      try {
        const content = await readMcpResource(gateway, auth, uri);
        return jsonRpcResult(id, { contents: [content] });
      } catch (error) {
        if (error instanceof McpHttpError && error.code === "resource_not_found") {
          return jsonRpcError(id, -32002, error.message, { uri });
        }
        throw error;
      }
    }

    default:
      return jsonRpcError(id, -32601, `Method not found: ${method}`);
  }
}

export interface RestRouteRequest {
  method: string;
  path: string;
  query: Record<string, unknown>;
  body: unknown;
}

export async function handleRestApiRequest(
  req: RestRouteRequest,
  gateway: WalletGateway,
  auth: AuthenticatedTokenContext,
): Promise<{ status: number; body: Record<string, unknown> }> {
  const cleanPath = req.path.replace(/\/+$/, "") || "/";
  const method = req.method.toUpperCase();

  if (method === "GET" && cleanPath === "/v1/health") {
    return {
      status: 200,
      body: {
        ok: true,
        uid: auth.token.uid,
        token: {
          id: auth.token.id,
          name: auth.token.name,
          scope: auth.token.scope,
          expiresAt:
            auth.token.expiresAtMs != null
              ? new Date(auth.token.expiresAtMs).toISOString()
              : null,
        },
        serverTime: new Date().toISOString(),
      },
    };
  }

  const runTool = async (
    name: string,
    args: Record<string, unknown>,
    successStatus = 200,
  ): Promise<{ status: number; body: Record<string, unknown> }> => {
    const res = await executeToolCall(gateway, auth, name, args);
    if (res.isError) {
      const errCode = res.payload.error;
      const status =
        errCode === "insufficient_scope"
          ? 403
          : errCode === "sync_conflict"
            ? 409
            : String(errCode).endsWith("_not_found")
              ? 404
              : 400;
      return { status, body: res.payload };
    }
    return { status: successStatus, body: res.payload };
  };

  if (method === "GET" && cleanPath === "/v1/summary") {
    const days = req.query.days ? Number(req.query.days) : 30;
    return runTool("get_wallet_summary", { days });
  }
  if (method === "GET" && cleanPath === "/v1/accounts") {
    return runTool("list_accounts", {
      type: typeof req.query.type === "string" ? req.query.type : undefined,
      includeArchived: req.query.includeArchived === "true",
      includeDeleted: req.query.includeDeleted === "true",
    });
  }
  if (method === "POST" && cleanPath === "/v1/accounts") {
    return runTool(
      "create_account",
      isPlainObjectRecord(req.body),
      201,
    );
  }
  const accountMatch = /^\/v1\/accounts\/([^/]+)$/.exec(cleanPath);
  if (accountMatch) {
    const accountId = decodeURIComponent(accountMatch[1]);
    if (method === "GET") {
      return runTool("get_account_balance", { accountId });
    }
    if (method === "PATCH") {
      return runTool("update_account", {
        ...isPlainObjectRecord(req.body),
        id: accountId,
      });
    }
  }

  if (method === "GET" && cleanPath === "/v1/transactions") {
    return runTool("list_transactions", {
      accountId: typeof req.query.accountId === "string" ? req.query.accountId : undefined,
      categoryId:
        typeof req.query.categoryId === "string" ? req.query.categoryId : undefined,
      type: typeof req.query.type === "string" ? req.query.type : undefined,
      status: typeof req.query.status === "string" ? req.query.status : undefined,
      startDate: typeof req.query.startDate === "string" ? req.query.startDate : undefined,
      endDate: typeof req.query.endDate === "string" ? req.query.endDate : undefined,
      search: typeof req.query.search === "string" ? req.query.search : undefined,
      limit: req.query.limit ? Number(req.query.limit) : undefined,
      offset: req.query.offset ? Number(req.query.offset) : undefined,
    });
  }
  if (method === "POST" && cleanPath === "/v1/transactions") {
    return runTool("create_transaction", isPlainObjectRecord(req.body), 201);
  }
  if (method === "POST" && cleanPath === "/v1/transactions/merge") {
    return runTool("merge_transactions", isPlainObjectRecord(req.body), 200);
  }
  const txMatch = /^\/v1\/transactions\/([^/]+)$/.exec(cleanPath);
  if (txMatch) {
    const id = decodeURIComponent(txMatch[1]);
    if (method === "PATCH") {
      return runTool("update_transaction", { ...isPlainObjectRecord(req.body), id });
    }
    if (method === "DELETE") {
      return runTool("delete_transaction", { id });
    }
  }

  if (method === "GET" && cleanPath === "/v1/plans") {
    return runTool("list_planned_payments", {
      includePaused: req.query.includePaused !== "false",
      accountId: typeof req.query.accountId === "string" ? req.query.accountId : undefined,
    });
  }
  if (method === "POST" && cleanPath === "/v1/plans") {
    return runTool("create_planned_payment", isPlainObjectRecord(req.body), 201);
  }

  if (method === "GET" && cleanPath === "/v1/loans") {
    return runTool("list_loans", {
      includeClosed: req.query.includeClosed !== "false",
    });
  }
  const loanRepayMatch = /^\/v1\/loans\/([^/]+)\/repayments$/.exec(cleanPath);
  if (loanRepayMatch && method === "POST") {
    const loanAccountId = decodeURIComponent(loanRepayMatch[1]);
    return runTool(
      "record_loan_repayment",
      { ...isPlainObjectRecord(req.body), loanAccountId },
      201,
    );
  }

  if (method === "GET" && cleanPath === "/v1/categories") {
    return runTool("list_categories", {
      kind: typeof req.query.kind === "string" ? req.query.kind : undefined,
      includeArchived: req.query.includeArchived === "true",
    });
  }

  return {
    status: 404,
    body: { error: "not_found", message: `Unknown API route: ${method} ${cleanPath}` },
  };
}

function isPlainObjectRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {};
}
