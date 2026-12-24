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
  applyCreateTransactionsBulk,
  applyDeleteTransaction,
  applyMergeTransactions,
  applyRecordLoanRepayment,
  applyRecordPlannedPaymentOccurrence,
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
      "[Write] Create a cleared or pending transaction (expense, income, transfer, adjustment, card_payment). Requires a Read & Write token. Workflow: call list_accounts (or match_account for last 4 digits) to get valid active accountIds, list_categories to get a matching active categoryId, and optionally check_transaction_exists or pass idempotencyKey/externalRef to prevent duplicates. All monetary values MUST be integer minor units (e.g. 1250 = $12.50 in USD, 1000 = £10.00 in GBP). categoryId is MANDATORY for expense and income (must match kind), OPTIONAL for adjustment, and FORBIDDEN for transfer and card_payment. counterAccountId is MANDATORY for transfer and card_payment (credit_card destination only). If idempotencyKey/externalRef matches an existing transaction, returns the existing record with duplicate=true and writes no new record. Unknown fields are rejected.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        type: {
          type: "string",
          enum: ["expense", "income", "transfer", "adjustment", "card_payment"],
          description: "Transaction type. expense/income require categoryId; adjustment allows optional categoryId; transfer/card_payment require counterAccountId and forbid categoryId.",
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
          description: "MANDATORY for expense and income. Optional for adjustment. Must be an active, non-archived category ID from list_categories matching the transaction kind (expense vs income). Forbidden for transfer and card_payment.",
        },
        occurredAt: {
          type: "string",
          description: "Optional ISO-8601 date/time string (e.g. '2026-12-24T12:00:00Z'). Defaults to current server time.",
        },
        idempotencyKey: {
          type: "string",
          description: "Optional idempotency key (max 128 chars, stored as externalRef). Calling create_transaction again with the same key returns the existing transaction with duplicate=true and creates no duplicate.",
        },
        externalRef: {
          type: "string",
          description: "Alias for idempotencyKey (max 128 chars) for SMS/email/bank event deduplication.",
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
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "create_transactions",
    description:
      "[Write] Bulk-create up to 100 transactions in a single write with per-item idempotencyKey/externalRef deduplication (ideal for statement backfills and SMS/email sweep runs). Requires a Read & Write token. By default skips invalid items and reports per-item status ('created', 'duplicate', or 'error'); pass atomic=true to fail the whole batch on the first error.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        items: {
          type: "array",
          minItems: 1,
          maxItems: 100,
          description: "Array of create_transaction payloads (1 to 100 items). Each item may include idempotencyKey/externalRef.",
          items: { type: "object" },
        },
        atomic: {
          type: "boolean",
          description: "If true, reject the entire batch on the first validation error (default false).",
        },
      },
      required: ["items"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "check_transaction_exists",
    description:
      "Check whether a transaction already exists for an accountId and exact integer amountMinor within a date window (either occurredAt ± windowHours or explicit startDate/endDate). Matches both source accountId and transfer counterAccountId legs.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        accountId: { type: "string", description: "Account ID to check (matches source or counterAccountId)." },
        amountMinor: { type: "integer", description: "Positive integer minor units to match against transaction magnitude." },
        occurredAt: { type: "string", description: "Center ISO-8601 timestamp for window matching (used with windowHours)." },
        windowHours: { type: "integer", minimum: 1, maximum: 720, description: "Symmetric window around occurredAt in hours (default 24)." },
        startDate: { type: "string", description: "Explicit inclusive start ISO-8601 date/time." },
        endDate: { type: "string", description: "Explicit inclusive end ISO-8601 date/time." },
        type: { type: "string", description: "Optional transaction type filter." },
      },
      required: ["accountId", "amountMinor"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "match_account",
    description:
      "Match an account by its last 4 digits/suffix (e.g. from an SMS or bank email alert) without ever decrypting or exposing sensitive encryptedDetails. Checks non-encrypted accountLast4, cardLast4, name, and institution fields.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        last4: { type: "string", description: "2 to 8 character account/card suffix (e.g. '4321' or 'XX4321')." },
        type: { type: "string", description: "Optional account type filter (bank, credit_card, loan, etc.)." },
        institution: { type: "string", description: "Optional institution substring hint (e.g. 'HDFC', 'ICICI')." },
        includeArchived: { type: "boolean", description: "Include archived accounts (default false)." },
      },
      required: ["last4"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "list_capture_candidates",
    description:
      "List open captured SMS / notification review items synced in the wallet snapshot so AI clients can inspect pending alerts and match them against accounts and transactions.",
    scope: "read",
    inputSchema: {
      type: "object",
      properties: {
        status: { type: "string", description: "Filter by candidate status (default 'pending'; use 'all' to return all statuses)." },
        limit: { type: "integer", minimum: 1, maximum: 200, description: "Max items to return (default 50, max 200)." },
      },
      additionalProperties: false,
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true },
  },
  {
    name: "record_planned_payment_occurrence",
    description:
      "[Write] Mark a recurring planned payment as paid for a cycle by creating a cleared transaction linked via originalTransactionId and advancing the plan's next due date (or finishing it if past recurrenceEndDate/recurrenceLimit). Deduplicated via idempotencyKey/externalRef (defaults to plan:<planId>:<YYYY-MM-DD>). Requires a Read & Write token.",
    scope: "write",
    inputSchema: {
      type: "object",
      properties: {
        planId: { type: "string", description: "Required. ID of an existing scheduled or paused planned payment from list_planned_payments." },
        occurredAt: { type: "string", description: "Optional ISO-8601 date/time for this paid occurrence (defaults to plan's current due date)." },
        amountMinor: { type: "integer", description: "Optional override integer minor units if this cycle differed from the scheduled amount." },
        counterAmountMinor: { type: "integer", description: "Optional override destination minor units for transfer/card_payment plans." },
        idempotencyKey: { type: "string", description: "Optional idempotency key (defaults to plan:<planId>:<YYYY-MM-DD>)." },
        externalRef: { type: "string", description: "Alias for idempotencyKey." },
        name: { type: ["string", "null"], description: "Optional title override." },
        notes: { type: ["string", "null"], description: "Optional notes override." },
        advanceSchedule: { type: "boolean", description: "Advance the plan's next due date by 1 cycle (default true)." },
      },
      required: ["planId"],
      additionalProperties: false,
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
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

export function buildTransactionExistsCheck(
  read: WalletReadResult,
  args: Record<string, unknown>,
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const accountId = typeof args.accountId === "string" ? args.accountId.trim() : "";
  const amountMinor =
    typeof args.amountMinor === "number" && Number.isSafeInteger(args.amountMinor)
      ? Math.abs(args.amountMinor)
      : NaN;
  if (!accountId) {
    throw new WalletValidationError("invalid_account", "accountId is required.");
  }
  if (!Number.isSafeInteger(amountMinor) || amountMinor <= 0) {
    throw new WalletValidationError(
      "invalid_amount",
      "amountMinor must be a positive safe integer.",
    );
  }
  const typeFilter = typeof args.type === "string" ? args.type.trim() : null;
  let startMs = typeof args.startDate === "string" ? Date.parse(args.startDate) : NaN;
  let endMs = typeof args.endDate === "string" ? Date.parse(args.endDate) : NaN;
  if (!Number.isFinite(startMs) && !Number.isFinite(endMs) && typeof args.occurredAt === "string") {
    const center = Date.parse(args.occurredAt);
    if (Number.isFinite(center)) {
      const hours =
        typeof args.windowHours === "number"
          ? Math.min(720, Math.max(1, Math.trunc(args.windowHours)))
          : 24;
      startMs = center - hours * 3_600_000;
      endMs = center + hours * 3_600_000;
    }
  }

  const matches = snapshot.transactions
    .filter((tx) => {
      if (tx.status === "scheduled" || tx.status === "paused" || tx.status === "void") {
        return false;
      }
      if (typeFilter && tx.type !== typeFilter) return false;
      const onSource = tx.accountId === accountId;
      const onCounter = tx.counterAccountId === accountId;
      if (!onSource && !onCounter) return false;
      const sourceMatch = onSource && Math.abs(tx.amount.amountMinor) === amountMinor;
      const counterMatch =
        onCounter &&
        tx.counterAmount != null &&
        Math.abs(tx.counterAmount.amountMinor) === amountMinor;
      if (!sourceMatch && !counterMatch) return false;
      const ts = Date.parse(tx.occurredAt);
      if (Number.isFinite(startMs) && ts < startMs) return false;
      if (Number.isFinite(endMs) && ts > endMs) return false;
      return true;
    })
    .sort((a, b) => b.occurredAt.localeCompare(a.occurredAt))
    .map((tx) => sanitizeTransactionView(snapshot, tx));

  return {
    hasCloudBackup: true,
    exists: matches.length > 0,
    count: matches.length,
    matches,
  };
}

export function buildMatchAccount(
  read: WalletReadResult,
  args: Record<string, unknown>,
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const snapshot = read.snapshot;
  const rawLast4 = typeof args.last4 === "string" ? args.last4.trim() : "";
  const digits = rawLast4.replace(/[^0-9A-Za-z]/g, "").toUpperCase();
  const suffix = digits.length > 4 ? digits.slice(-4) : digits;
  if (suffix.length < 2 || suffix.length > 8) {
    throw new WalletValidationError(
      "invalid_last4",
      "last4 must contain 2 to 8 alphanumeric characters/digits.",
    );
  }
  const typeFilter = typeof args.type === "string" ? args.type.trim() : null;
  const instHint =
    typeof args.institution === "string" && args.institution.trim()
      ? args.institution.trim().toLowerCase()
      : null;
  const includeArchived = Boolean(args.includeArchived);

  const matches: Array<Record<string, unknown>> = [];
  for (const acc of snapshot.accounts) {
    if (acc.isDeleted) continue;
    if (!includeArchived && acc.isArchived) continue;
    if (typeFilter && acc.type !== typeFilter) continue;

    const cardLast4 = (acc.cardLast4 ?? "").replace(/[^0-9A-Za-z]/g, "").toUpperCase();
    const accountLast4 = (acc.accountLast4 ?? "").replace(/[^0-9A-Za-z]/g, "").toUpperCase();
    const nameUpper = acc.name.replace(/[^0-9A-Za-z]/g, "").toUpperCase();
    const instLower = (acc.institution ?? "").toLowerCase();

    let matchField: string | null = null;
    let confidence = 0;
    if (cardLast4 && (cardLast4 === suffix || cardLast4.endsWith(suffix))) {
      matchField = "cardLast4";
      confidence = 1.0;
    } else if (accountLast4 && (accountLast4 === suffix || accountLast4.endsWith(suffix))) {
      matchField = "accountLast4";
      confidence = 1.0;
    } else if (nameUpper.includes(suffix)) {
      matchField = "name";
      confidence = 0.7;
    }
    if (!matchField) continue;
    if (instHint && instLower.includes(instHint)) {
      confidence = Math.min(1.0, confidence + 0.1);
    }

    matches.push({
      id: acc.id,
      name: acc.name,
      type: acc.type,
      currency: acc.currency,
      institution: acc.institution ?? null,
      cardLast4: acc.cardLast4 ?? null,
      accountLast4: acc.accountLast4 ?? null,
      isArchived: acc.isArchived,
      matchField,
      confidence,
    });
  }

  matches.sort((a, b) => Number(b.confidence) - Number(a.confidence));
  return {
    hasCloudBackup: true,
    query: suffix,
    matched: matches.length > 0,
    count: matches.length,
    matches,
  };
}

export function buildCaptureCandidatesList(
  read: WalletReadResult,
  args: Record<string, unknown> = {},
) {
  if (!read.hasCloudBackup || !read.snapshot) return noBackupPayload(read.meta);
  const statusFilter =
    typeof args.status === "string" && args.status.trim()
      ? args.status.trim().toLowerCase()
      : "pending";
  const limit = Math.min(
    200,
    Math.max(1, typeof args.limit === "number" ? Math.trunc(args.limit) : 50),
  );

  const candidates = read.snapshot.captureCandidates
    .filter((c) => {
      if (statusFilter === "all") return true;
      const st = String(c.status ?? "pending").toLowerCase();
      return st === statusFilter;
    })
    .slice(0, limit)
    .map((c) => ({
      id: c.id ?? null,
      status: c.status ?? "pending",
      source: c.source ?? null,
      title: c.title ?? c.merchant ?? c.sender ?? null,
      merchant: c.merchant ?? null,
      amountMinor: typeof c.amountMinor === "number" ? c.amountMinor : null,
      currency: c.currency ?? null,
      type: c.type ?? null,
      accountId: c.accountId ?? null,
      accountHint: c.accountHint ?? c.last4 ?? null,
      occurredAt: c.occurredAt ?? c.receivedAt ?? null,
      rawPreview:
        typeof c.rawText === "string"
          ? c.rawText.slice(0, 240)
          : typeof c.body === "string"
            ? c.body.slice(0, 240)
            : null,
    }));

  return {
    hasCloudBackup: true,
    statusFilter,
    count: candidates.length,
    captureCandidates: candidates,
  };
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
          case "check_transaction_exists":
            return buildTransactionExistsCheck(read, args);
          case "match_account":
            return buildMatchAccount(read, args);
          case "list_capture_candidates":
            return buildCaptureCandidatesList(read, args);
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
          const { nextSnapshot, created, duplicate } = applyCreateTransaction(
            snapshot,
            args,
          );
          return {
            nextSnapshot,
            result: {
              ok: true,
              duplicate,
              transaction: sanitizeTransactionView(nextSnapshot, created),
            },
          };
        }
        case "create_transactions": {
          const { nextSnapshot, results, createdCount, duplicateCount, errorCount } =
            applyCreateTransactionsBulk(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              createdCount,
              duplicateCount,
              errorCount,
              results: results.map((item) => ({
                index: item.index,
                status: item.status,
                ...(item.transaction
                  ? { transaction: sanitizeTransactionView(nextSnapshot, item.transaction) }
                  : {}),
                ...(item.error ? { error: item.error, message: item.message } : {}),
              })),
            },
          };
        }
        case "record_planned_payment_occurrence": {
          const { nextSnapshot, occurrence, plan, duplicate } =
            applyRecordPlannedPaymentOccurrence(snapshot, args);
          return {
            nextSnapshot,
            result: {
              ok: true,
              duplicate,
              occurrence: sanitizeTransactionView(nextSnapshot, occurrence),
              plan: sanitizeTransactionView(nextSnapshot, plan),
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
  if (method === "GET" && cleanPath === "/v1/transactions/exists") {
    return runTool("check_transaction_exists", {
      accountId: typeof req.query.accountId === "string" ? req.query.accountId : undefined,
      amountMinor: req.query.amountMinor ? Number(req.query.amountMinor) : undefined,
      occurredAt: typeof req.query.occurredAt === "string" ? req.query.occurredAt : undefined,
      windowHours: req.query.windowHours ? Number(req.query.windowHours) : undefined,
      startDate: typeof req.query.startDate === "string" ? req.query.startDate : undefined,
      endDate: typeof req.query.endDate === "string" ? req.query.endDate : undefined,
      type: typeof req.query.type === "string" ? req.query.type : undefined,
    });
  }
  if (method === "POST" && cleanPath === "/v1/transactions/bulk") {
    return runTool("create_transactions", isPlainObjectRecord(req.body), 200);
  }
  if (method === "GET" && cleanPath === "/v1/accounts/match") {
    return runTool("match_account", {
      last4: typeof req.query.last4 === "string" ? req.query.last4 : undefined,
      type: typeof req.query.type === "string" ? req.query.type : undefined,
      institution:
        typeof req.query.institution === "string" ? req.query.institution : undefined,
      includeArchived: req.query.includeArchived === "true",
    });
  }
  if (method === "GET" && cleanPath === "/v1/capture-candidates") {
    return runTool("list_capture_candidates", {
      status: typeof req.query.status === "string" ? req.query.status : undefined,
      limit: req.query.limit ? Number(req.query.limit) : undefined,
    });
  }
  const planRecordMatch = /^\/v1\/plans\/([^/]+)\/record$/.exec(cleanPath);
  if (planRecordMatch && method === "POST") {
    const planId = decodeURIComponent(planRecordMatch[1]);
    return runTool(
      "record_planned_payment_occurrence",
      { ...isPlainObjectRecord(req.body), planId },
      201,
    );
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
