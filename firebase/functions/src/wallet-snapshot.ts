import { randomUUID } from "node:crypto";
import { gunzipSync, gzipSync } from "node:zlib";

export const CHUNK_SIZE = 900 * 1024;
export const FIRESTORE_BATCH_WRITE_LIMIT = 500;
export const FIRESTORE_COMMIT_BYTE_LIMIT = 9 * 1024 * 1024;
export const MAX_CLOUD_REVISION = 2147483647;
export const MCP_DEVICE_ID = "1wallet-mcp-server";

export type Extra = Record<string, unknown>;

export interface Money {
  amountMinor: number;
  currency: string;
}

export interface AccountLoanDetails extends Extra {
  loanKind?: string | null;
  principal?: Money | null;
  repaymentAmount?: Money | null;
  interestRatePercent?: number | null;
  repaymentCount?: number | null;
  repaymentStartsOn?: string | null;
  repaymentSourceAccountId?: string | null;
  recurrenceFrequency?: string;
  recurrenceInterval?: number;
  recurrenceDaysOfWeek?: number[] | null;
  recurrenceDaysOfMonth?: number[] | null;
  recurrenceEndDate?: string | null;
  recurrenceLimit?: number | null;
  hideInterestInLedger?: boolean;
}

export interface Account extends Extra {
  id: string;
  name: string;
  type: string;
  currency: string;
  openingBalance: Money;
  openingBalances?: Money[];
  color?: number | null;
  institution?: string | null;
  groupName?: string | null;
  cardLast4?: string | null;
  accountLast4?: string | null;
  loanDetails?: AccountLoanDetails | null;
  encryptedDetails?: Record<string, string> | null;
  includeInTotals: boolean;
  includeInReports: boolean;
  includeInNetWorth: boolean;
  showOnHome: boolean;
  isArchived: boolean;
  isDeleted: boolean;
  sortOrder: number;
  creditLimit?: Money | null;
  statementDay?: number | null;
  dueDay?: number | null;
  notifyDaysBeforeDue?: number | null;
  lastPaidBillMonth?: string | null;
}

export interface Category extends Extra {
  id: string;
  name: string;
  kind: string;
  color?: number | null;
  parentId?: string | null;
  isArchived: boolean;
  sortOrder: number;
}

export interface TransactionRecord extends Extra {
  id: string;
  type: string;
  status: string;
  source: string;
  accountId: string;
  counterAccountId?: string | null;
  amount: Money;
  baseAmount: Money;
  counterAmount?: Money | null;
  originalAmount?: Money | null;
  fxRate?: number | null;
  originalFxRate?: number | null;
  categoryId?: string | null;
  occurredAt: string;
  locationLabel?: string | null;
  paymentMethod?: string | null;
  name?: string | null;
  notes?: string | null;
  importBatchId?: string | null;
  recurrenceFrequency?: string | null;
  recurrenceInterval: number;
  recurrenceDaysOfWeek?: number[] | null;
  recurrenceDaysOfMonth?: number[] | null;
  recurrenceEndDate?: string | null;
  recurrenceLimit?: number | null;
  attachments: Extra[];
  tags: string[];
  isReimbursable: boolean;
  isTaxDeductible: boolean;
  isExcludedFromReports: boolean;
  sourceConfidence?: number | null;
  externalRef?: string | null;
  originalTransactionId?: string | null;
  postMode?: string | null;
}

export interface ExchangeRateRecord extends Extra {
  id?: string;
  base?: string;
  quote?: string;
  baseCurrency?: string;
  quoteCurrency?: string;
  fromCurrency?: string;
  toCurrency?: string;
  rate?: number;
  asOfDate?: string;
  updatedAt?: string | null;
  asOf?: string;
  provider?: string | null;
  source?: string | null;
}

export interface LedgerPreferences extends Extra {
  baseCurrency: string;
  displayCurrency: string;
  enabledCurrencies: string[];
  locale: string;
  startDayOfMonth: number;
  homeWidgetOrder: string[];
  homeWidgetHidden: string[];
  homeWidgetSizes: Record<string, string>;
  homeWidgetFilters: Record<string, string>;
  loanPriorityIds?: string[];
  hideSkippedInHistory: boolean;
}

export interface LedgerSnapshot {
  syncSettings: Extra | null;
  preferences: LedgerPreferences;
  accounts: Account[];
  categories: Category[];
  transactions: TransactionRecord[];
  captureCandidates: Extra[];
  importBatches: Extra[];
  exchangeRates: ExchangeRateRecord[];
}

export interface CloudMeta {
  updatedAtToken: number | null;
  lastWriterDeviceId: string | null;
  cloudRevision: number | null;
  chunkCount: number;
}

export class WalletValidationError extends Error {
  constructor(
    public readonly code: string,
    message: string,
  ) {
    super(message);
    this.name = "WalletValidationError";
  }
}

export class WalletSyncConflictError extends Error {
  constructor(message = "Wallet changed concurrently on another client.") {
    super(message);
    this.name = "WalletSyncConflictError";
  }
}

export function minorUnitsForCurrency(currency: string): number {
  switch (currency.toUpperCase()) {
    case "JPY":
    case "KRW":
    case "VND":
    case "CLP":
    case "ISK":
    case "UGX":
      return 0;
    case "BHD":
    case "IQD":
    case "JOD":
    case "KWD":
    case "LYD":
    case "OMR":
    case "TND":
      return 3;
    default:
      return 2;
  }
}

export function formatMoney(money: Money): string {
  const code = money.currency.toUpperCase();
  const decimals = minorUnitsForCurrency(code);
  const divisor = 10 ** decimals;
  const value = money.amountMinor / divisor;
  try {
    return new Intl.NumberFormat("en-US", {
      style: "currency",
      currency: code,
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    }).format(value);
  } catch {
    const sign = money.amountMinor < 0 ? "-" : "";
    return `${sign}${code} ${(Math.abs(money.amountMinor) / divisor).toFixed(decimals)}`;
  }
}

export function timestampToMicros(
  ts: { seconds: number; nanoseconds: number } | null | undefined,
): number | null {
  if (!ts || typeof ts.seconds !== "number" || typeof ts.nanoseconds !== "number") {
    return null;
  }
  return ts.seconds * 1_000_000 + Math.floor(ts.nanoseconds / 1000);
}

export function hasWriteConflict(
  cloud: Pick<CloudMeta, "updatedAtToken" | "cloudRevision">,
  expected: Pick<CloudMeta, "updatedAtToken" | "cloudRevision">,
): boolean {
  if (cloud.cloudRevision != null && expected.cloudRevision != null) {
    if (cloud.cloudRevision !== expected.cloudRevision) return true;
    if (cloud.updatedAtToken != null && expected.updatedAtToken != null) {
      return cloud.updatedAtToken !== expected.updatedAtToken;
    }
    return false;
  }
  if (cloud.updatedAtToken == null) return false;
  if (expected.updatedAtToken == null) return true;
  return cloud.updatedAtToken > expected.updatedAtToken;
}

export function isVersionStable(
  before: Pick<CloudMeta, "cloudRevision" | "updatedAtToken">,
  after: Pick<CloudMeta, "cloudRevision" | "updatedAtToken">,
): boolean {
  if (before.cloudRevision != null && after.cloudRevision != null) {
    if (before.cloudRevision !== after.cloudRevision) return false;
    if (before.updatedAtToken != null && after.updatedAtToken != null) {
      return before.updatedAtToken === after.updatedAtToken;
    }
    return true;
  }
  return before.updatedAtToken === after.updatedAtToken;
}

export function nextCloudRevision(liveRevision: number | null): number {
  if (liveRevision != null && liveRevision >= MAX_CLOUD_REVISION) {
    throw new WalletValidationError(
      "cloud_revision_overflow",
      "Wallet cloud revision limit reached.",
    );
  }
  return (liveRevision ?? 0) + 1;
}

export function splitIntoChunks(compressed: Uint8Array): Uint8Array[] {
  const chunks: Uint8Array[] = [];
  for (let i = 0; i < compressed.length; i += CHUNK_SIZE) {
    chunks.push(compressed.subarray(i, Math.min(i + CHUNK_SIZE, compressed.length)));
  }
  if (chunks.length === 0) chunks.push(new Uint8Array());
  return chunks;
}

export function assertFitsInOneCommit(args: {
  newChunkCount: number;
  staleChunkCount: number;
  totalBytes: number;
}): void {
  const totalWrites = args.newChunkCount + args.staleChunkCount + 1;
  if (totalWrites > FIRESTORE_BATCH_WRITE_LIMIT) {
    throw new WalletValidationError(
      "snapshot_too_large",
      `Snapshot needs ${totalWrites} writes, exceeding Firestore's ${FIRESTORE_BATCH_WRITE_LIMIT} limit.`,
    );
  }
  if (args.totalBytes > FIRESTORE_COMMIT_BYTE_LIMIT) {
    throw new WalletValidationError(
      "snapshot_too_large",
      `Snapshot compressed size exceeds Firestore commit limit.`,
    );
  }
}

export function buildSanitizedUserDocument(args: {
  liveData: Record<string, unknown> | undefined;
  updatedAt: unknown;
  deviceId: string;
  cloudRevision: number;
}): Record<string, unknown> {
  const live = args.liveData ?? {};
  const nextDoc: Record<string, unknown> = {
    email: typeof live.email === "string" || live.email === null ? live.email : null,
    displayName:
      typeof live.displayName === "string" || live.displayName === null
        ? live.displayName
        : null,
    authProvider: typeof live.authProvider === "string" ? live.authProvider : "google",
    updatedAt: args.updatedAt,
    lastWriterDeviceId: args.deviceId,
    cloudRevision: args.cloudRevision,
  };
  if (live.createdAt !== undefined) {
    nextDoc.createdAt = live.createdAt;
  }
  if (
    typeof live.ledgerVersion === "number" &&
    Number.isInteger(live.ledgerVersion) &&
    live.ledgerVersion >= 1 &&
    live.ledgerVersion <= 1000
  ) {
    nextDoc.ledgerVersion = live.ledgerVersion;
  }
  return nextDoc;
}

export function encodeChunkedSnapshot(snapshot: LedgerSnapshot): Uint8Array[] {
  const encoded = encodeSnapshot(snapshot);
  const jsonBytes = Buffer.from(JSON.stringify(encoded), "utf8");
  const compressed = gzipSync(jsonBytes);
  return splitIntoChunks(compressed);
}

export function decodeChunkedSnapshot(chunks: Uint8Array[]): LedgerSnapshot {
  const merged = Buffer.concat(chunks.map((c) => Buffer.from(c)));
  const jsonBytes = gunzipSync(merged);
  const parsed: unknown = JSON.parse(jsonBytes.toString("utf8"));
  return decodeSnapshot(parsed);
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function str(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}

function nullableStr(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function num(value: unknown, fallback = 0): number {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string") {
    const parsed = Number(value);
    if (Number.isFinite(parsed)) return parsed;
  }
  return fallback;
}

function int(value: unknown, fallback = 0): number {
  return Math.trunc(num(value, fallback));
}

function nullableNum(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function bool(value: unknown, fallback = false): boolean {
  return typeof value === "boolean" ? value : fallback;
}

function strList(value: unknown, fallback: string[] = []): string[] {
  return Array.isArray(value)
    ? value.filter((item): item is string => typeof item === "string")
    : fallback;
}

function isoDate(value: unknown, fallback?: string): string {
  if (typeof value === "string") {
    const parsed = Date.parse(value);
    if (!Number.isNaN(parsed)) return new Date(parsed).toISOString();
  }
  if (typeof value === "number" && Number.isFinite(value)) {
    return new Date(value).toISOString();
  }
  if (value && typeof value === "object") {
    const maybeTs = value as { toDate?: () => Date; toMillis?: () => number };
    if (typeof maybeTs.toDate === "function") {
      return maybeTs.toDate().toISOString();
    }
    if (typeof maybeTs.toMillis === "function") {
      return new Date(maybeTs.toMillis()).toISOString();
    }
  }
  return fallback ?? new Date(0).toISOString();
}

function extraKeys(obj: Record<string, unknown>, known: readonly string[]): Extra {
  const knownSet = new Set(known);
  const out: Extra = {};
  for (const [k, v] of Object.entries(obj)) {
    if (!knownSet.has(k)) out[k] = v;
  }
  return out;
}

function moneyFromJson(json: unknown, fallbackCurrency = "USD"): Money {
  if (!isPlainObject(json)) {
    return { amountMinor: 0, currency: fallbackCurrency };
  }
  return {
    amountMinor: int(json.amountMinor, 0),
    currency: str(json.currency, fallbackCurrency).toUpperCase(),
  };
}

function loanDetailsFromJson(json: unknown): AccountLoanDetails | null {
  if (!isPlainObject(json)) return null;
  const known = [
    "loanKind",
    "principal",
    "repaymentAmount",
    "interestRatePercent",
    "repaymentCount",
    "repaymentStartsOn",
    "repaymentSourceAccountId",
    "recurrenceFrequency",
    "recurrenceInterval",
    "recurrenceDaysOfWeek",
    "recurrenceDaysOfMonth",
    "recurrenceEndDate",
    "recurrenceLimit",
    "hideInterestInLedger",
  ];
  return {
    ...extraKeys(json, known),
    loanKind: nullableStr(json.loanKind),
    principal: json.principal != null ? moneyFromJson(json.principal) : null,
    repaymentAmount:
      json.repaymentAmount != null ? moneyFromJson(json.repaymentAmount) : null,
    interestRatePercent: nullableNum(json.interestRatePercent),
    repaymentCount:
      json.repaymentCount != null ? int(json.repaymentCount, 0) : null,
    repaymentStartsOn:
      json.repaymentStartsOn != null ? isoDate(json.repaymentStartsOn) : null,
    repaymentSourceAccountId: nullableStr(json.repaymentSourceAccountId),
    recurrenceFrequency: str(json.recurrenceFrequency, "monthly"),
    recurrenceInterval: int(json.recurrenceInterval, 1),
    recurrenceDaysOfWeek: Array.isArray(json.recurrenceDaysOfWeek)
      ? json.recurrenceDaysOfWeek.filter((v): v is number => typeof v === "number")
      : null,
    recurrenceDaysOfMonth: Array.isArray(json.recurrenceDaysOfMonth)
      ? json.recurrenceDaysOfMonth.filter((v): v is number => typeof v === "number")
      : null,
    recurrenceEndDate:
      json.recurrenceEndDate != null ? isoDate(json.recurrenceEndDate) : null,
    recurrenceLimit:
      json.recurrenceLimit != null ? int(json.recurrenceLimit, 0) : null,
    hideInterestInLedger: bool(json.hideInterestInLedger, false),
  };
}

export function accountFromJson(json: unknown): Account {
  const value = isPlainObject(json) ? json : {};
  const currency = str(value.currency, "USD").toUpperCase();
  const known = [
    "id",
    "name",
    "type",
    "currency",
    "openingBalance",
    "openingBalances",
    "color",
    "institution",
    "groupName",
    "cardLast4",
    "accountLast4",
    "loanDetails",
    "encryptedDetails",
    "includeInTotals",
    "includeInReports",
    "includeInNetWorth",
    "showOnHome",
    "isArchived",
    "isDeleted",
    "sortOrder",
    "creditLimit",
    "statementDay",
    "dueDay",
    "notifyDaysBeforeDue",
    "lastPaidBillMonth",
  ];
  let encryptedDetails: Record<string, string> | null = null;
  if (isPlainObject(value.encryptedDetails)) {
    encryptedDetails = {};
    for (const [k, v] of Object.entries(value.encryptedDetails)) {
      if (typeof v === "string") encryptedDetails[k] = v;
    }
  }
  return {
    ...extraKeys(value, known),
    id: str(value.id),
    name: str(value.name),
    type: str(value.type, "bank"),
    currency,
    openingBalance: moneyFromJson(value.openingBalance, currency),
    openingBalances: Array.isArray(value.openingBalances)
      ? value.openingBalances.map((m) => moneyFromJson(m, currency))
      : undefined,
    color: nullableNum(value.color),
    institution: nullableStr(value.institution),
    groupName: nullableStr(value.groupName),
    cardLast4: nullableStr(value.cardLast4),
    accountLast4: nullableStr(value.accountLast4),
    loanDetails: loanDetailsFromJson(value.loanDetails),
    encryptedDetails,
    includeInTotals: bool(value.includeInTotals, true),
    includeInReports: bool(value.includeInReports, true),
    includeInNetWorth: bool(value.includeInNetWorth, true),
    showOnHome: bool(value.showOnHome, true),
    isArchived: bool(value.isArchived, false),
    isDeleted: bool(value.isDeleted, false),
    sortOrder: int(value.sortOrder, 0),
    creditLimit:
      value.creditLimit != null ? moneyFromJson(value.creditLimit, currency) : null,
    statementDay: value.statementDay != null ? int(value.statementDay) : null,
    dueDay: value.dueDay != null ? int(value.dueDay) : null,
    notifyDaysBeforeDue:
      value.notifyDaysBeforeDue != null ? int(value.notifyDaysBeforeDue) : null,
    lastPaidBillMonth: nullableStr(value.lastPaidBillMonth),
  };
}

export function categoryFromJson(json: unknown): Category {
  const value = isPlainObject(json) ? json : {};
  const known = ["id", "name", "kind", "color", "parentId", "isArchived", "sortOrder"];
  return {
    ...extraKeys(value, known),
    id: str(value.id),
    name: str(value.name),
    kind: str(value.kind, "expense"),
    color: nullableNum(value.color),
    parentId: nullableStr(value.parentId),
    isArchived: bool(value.isArchived, false),
    sortOrder: int(value.sortOrder, 0),
  };
}

export function transactionFromJson(json: unknown): TransactionRecord {
  const value = isPlainObject(json) ? json : {};
  const known = [
    "id",
    "type",
    "status",
    "source",
    "accountId",
    "counterAccountId",
    "amount",
    "baseAmount",
    "counterAmount",
    "originalAmount",
    "fxRate",
    "originalFxRate",
    "categoryId",
    "occurredAt",
    "locationLabel",
    "paymentMethod",
    "name",
    "notes",
    "importBatchId",
    "recurrenceFrequency",
    "recurrenceInterval",
    "recurrenceDaysOfWeek",
    "recurrenceDaysOfMonth",
    "recurrenceEndDate",
    "recurrenceLimit",
    "attachments",
    "tags",
    "isReimbursable",
    "isTaxDeductible",
    "isExcludedFromReports",
    "sourceConfidence",
    "externalRef",
    "originalTransactionId",
    "postMode",
  ];
  const amount = moneyFromJson(value.amount);
  const baseAmount =
    value.baseAmount != null ? moneyFromJson(value.baseAmount, amount.currency) : amount;
  return {
    ...extraKeys(value, known),
    id: str(value.id),
    type: str(value.type, "expense"),
    status: str(value.status, "cleared"),
    source: str(value.source, "manual"),
    accountId: str(value.accountId),
    counterAccountId: nullableStr(value.counterAccountId),
    amount,
    baseAmount,
    counterAmount:
      value.counterAmount != null
        ? moneyFromJson(value.counterAmount, amount.currency)
        : null,
    originalAmount:
      value.originalAmount != null
        ? moneyFromJson(value.originalAmount, amount.currency)
        : null,
    fxRate: nullableNum(value.fxRate),
    originalFxRate: nullableNum(value.originalFxRate),
    categoryId: nullableStr(value.categoryId),
    occurredAt: isoDate(value.occurredAt),
    locationLabel: nullableStr(value.locationLabel),
    paymentMethod: nullableStr(value.paymentMethod),
    name: nullableStr(value.name),
    notes: nullableStr(value.notes),
    importBatchId: nullableStr(value.importBatchId),
    recurrenceFrequency: nullableStr(value.recurrenceFrequency),
    recurrenceInterval: Math.max(1, int(value.recurrenceInterval, 1)),
    recurrenceDaysOfWeek: Array.isArray(value.recurrenceDaysOfWeek)
      ? value.recurrenceDaysOfWeek.filter((v): v is number => typeof v === "number")
      : null,
    recurrenceDaysOfMonth: Array.isArray(value.recurrenceDaysOfMonth)
      ? value.recurrenceDaysOfMonth.filter((v): v is number => typeof v === "number")
      : null,
    recurrenceEndDate:
      value.recurrenceEndDate != null ? isoDate(value.recurrenceEndDate) : null,
    recurrenceLimit:
      value.recurrenceLimit != null ? int(value.recurrenceLimit, 0) : null,
    attachments: Array.isArray(value.attachments)
      ? (value.attachments.filter(isPlainObject) as Extra[])
      : [],
    tags: strList(value.tags),
    isReimbursable: bool(value.isReimbursable, false),
    isTaxDeductible: bool(value.isTaxDeductible, false),
    isExcludedFromReports: bool(value.isExcludedFromReports, false),
    sourceConfidence: nullableNum(value.sourceConfidence),
    externalRef: nullableStr(value.externalRef),
    originalTransactionId: nullableStr(value.originalTransactionId),
    postMode: nullableStr(value.postMode),
  };
}

export function preferencesFromJson(json: unknown): LedgerPreferences {
  const value = isPlainObject(json) ? json : {};
  const known = [
    "baseCurrency",
    "displayCurrency",
    "enabledCurrencies",
    "locale",
    "startDayOfMonth",
    "homeWidgetOrder",
    "homeWidgetHidden",
    "homeWidgetSizes",
    "homeWidgetFilters",
    "loanPriorityIds",
    "hideSkippedInHistory",
  ];
  const stringMap = (raw: unknown): Record<string, string> => {
    if (!isPlainObject(raw)) return {};
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(raw)) {
      if (typeof v === "string") out[k] = v;
    }
    return out;
  };
  return {
    ...extraKeys(value, known),
    baseCurrency: str(value.baseCurrency, "USD").toUpperCase(),
    displayCurrency: str(value.displayCurrency, "USD").toUpperCase(),
    enabledCurrencies: strList(value.enabledCurrencies, ["USD"]).map((c) =>
      c.toUpperCase(),
    ),
    locale: str(value.locale, "en_US"),
    startDayOfMonth: int(value.startDayOfMonth, 1),
    homeWidgetOrder: strList(value.homeWidgetOrder),
    homeWidgetHidden: strList(value.homeWidgetHidden),
    homeWidgetSizes: stringMap(value.homeWidgetSizes),
    homeWidgetFilters: stringMap(value.homeWidgetFilters),
    loanPriorityIds: Array.isArray(value.loanPriorityIds)
      ? strList(value.loanPriorityIds)
      : undefined,
    hideSkippedInHistory: bool(value.hideSkippedInHistory, false),
  };
}

export function decodeSnapshot(json: unknown): LedgerSnapshot {
  const value = isPlainObject(json) ? json : {};
  return {
    syncSettings: isPlainObject(value.syncSettings) ? (value.syncSettings as Extra) : null,
    preferences: preferencesFromJson(value.preferences),
    accounts: Array.isArray(value.accounts) ? value.accounts.map(accountFromJson) : [],
    categories: Array.isArray(value.categories)
      ? value.categories.map(categoryFromJson)
      : [],
    transactions: Array.isArray(value.transactions)
      ? value.transactions.map(transactionFromJson)
      : [],
    captureCandidates: Array.isArray(value.captureCandidates)
      ? (value.captureCandidates as Extra[])
      : [],
    importBatches: Array.isArray(value.importBatches)
      ? (value.importBatches as Extra[])
      : [],
    exchangeRates: Array.isArray(value.exchangeRates)
      ? (value.exchangeRates as ExchangeRateRecord[])
      : [],
  };
}

export function encodeSnapshot(snapshot: LedgerSnapshot): Record<string, unknown> {
  return {
    syncSettings: snapshot.syncSettings,
    preferences: snapshot.preferences,
    accounts: snapshot.accounts,
    categories: snapshot.categories,
    transactions: snapshot.transactions,
    captureCandidates: snapshot.captureCandidates,
    importBatches: snapshot.importBatches,
    exchangeRates: snapshot.exchangeRates,
  };
}

// ---------------------------------------------------------------------------
// Analytical & balance selectors (matches lib/src/ledger/ledger_selectors.dart)
// ---------------------------------------------------------------------------

export const INCOME_TYPES = new Set([
  "income",
  "refund",
  "interest_in",
  "cashback",
  "borrowed",
  "investment_sell",
]);
export const EXPENSE_TYPES = new Set([
  "expense",
  "fee",
  "interest_out",
  "lent",
  "investment_buy",
  "loan_repayment",
]);
export const TRANSFER_TYPES = new Set(["transfer"]);
export const CARD_PAYMENT_TYPE = "card_payment";
const INACTIVE_TX_STATUSES = new Set(["scheduled", "paused", "void", "finished"]);

export function debitsSourceAccount(type: string): boolean {
  return (
    EXPENSE_TYPES.has(type) ||
    TRANSFER_TYPES.has(type) ||
    type === CARD_PAYMENT_TYPE
  );
}

export function isHiddenInterest(
  snapshot: LedgerSnapshot,
  tx: TransactionRecord,
): boolean {
  if (tx.type !== "interest_in" && tx.type !== "interest_out") return false;
  const account = snapshot.accounts.find((a) => a.id === tx.accountId);
  if (account && account.type === "loan") {
    return account.loanDetails?.hideInterestInLedger ?? true;
  }
  return false;
}

export function sourceDelta(tx: TransactionRecord): number {
  if (INCOME_TYPES.has(tx.type)) return tx.amount.amountMinor;
  if (debitsSourceAccount(tx.type)) return -Math.abs(tx.amount.amountMinor);
  if (tx.type === "adjustment") return tx.amount.amountMinor;
  return 0;
}

export function counterDelta(tx: TransactionRecord): number {
  if (
    TRANSFER_TYPES.has(tx.type) ||
    tx.type === CARD_PAYMENT_TYPE ||
    tx.type === "loan_repayment"
  ) {
    const counterAmt = tx.counterAmount ?? tx.amount;
    if (counterAmt.amountMinor === 0 && tx.amount.amountMinor !== 0) {
      if (
        (tx.counterAmount?.currency ?? "").toUpperCase() ===
        tx.amount.currency.toUpperCase()
      ) {
        return Math.abs(tx.amount.amountMinor);
      }
    }
    return Math.abs(counterAmt.amountMinor);
  }
  return 0;
}

function exchangeRateTimestampMs(rate: ExchangeRateRecord): number {
  const raw = rate.updatedAt ?? rate.asOfDate ?? rate.asOf;
  if (typeof raw === "string") {
    const parsed = Date.parse(raw);
    if (Number.isFinite(parsed)) return parsed;
  }
  return 0;
}

function exchangeRateBaseCurrency(rate: ExchangeRateRecord): string {
  return String(rate.base ?? rate.baseCurrency ?? rate.fromCurrency ?? "").toUpperCase();
}

function exchangeRateQuoteCurrency(rate: ExchangeRateRecord): string {
  return String(rate.quote ?? rate.quoteCurrency ?? rate.toCurrency ?? "").toUpperCase();
}

export function latestExchangeRate(
  snapshot: LedgerSnapshot,
  base: string,
  quote: string,
): ExchangeRateRecord | null {
  const wantedBase = base.toUpperCase();
  const wantedQuote = quote.toUpperCase();
  const matches = snapshot.exchangeRates.filter((r) => {
    const rb = exchangeRateBaseCurrency(r);
    const rq = exchangeRateQuoteCurrency(r);
    return (
      rb === wantedBase &&
      rq === wantedQuote &&
      typeof r.rate === "number" &&
      Number.isFinite(r.rate) &&
      r.rate > 0
    );
  });
  if (matches.length === 0) return null;
  matches.sort((a, b) => exchangeRateTimestampMs(b) - exchangeRateTimestampMs(a));
  return matches[0];
}

function rateFromMoneyPair(
  left: Money,
  right: Money,
  from: string,
  to: string,
): number | null {
  const leftCurrency = left.currency.toUpperCase();
  const rightCurrency = right.currency.toUpperCase();
  if (left.amountMinor === 0 || right.amountMinor === 0) return null;
  const leftValue = Math.abs(left.amountMinor) / 10 ** minorUnitsForCurrency(leftCurrency);
  const rightValue =
    Math.abs(right.amountMinor) / 10 ** minorUnitsForCurrency(rightCurrency);
  if (leftValue <= 0 || rightValue <= 0) return null;
  if (leftCurrency === from && rightCurrency === to) {
    return rightValue / leftValue;
  }
  if (leftCurrency === to && rightCurrency === from) {
    return leftValue / rightValue;
  }
  return null;
}

function inferredRateBetween(
  snapshot: LedgerSnapshot,
  from: string,
  to: string,
): number | null {
  const activePosted = snapshot.transactions
    .filter((tx) => !INACTIVE_TX_STATUSES.has(tx.status))
    .sort((a, b) => b.occurredAt.localeCompare(a.occurredAt));

  for (const tx of activePosted) {
    const rate =
      rateFromMoneyPair(tx.amount, tx.baseAmount, from, to) ??
      (tx.originalAmount
        ? rateFromMoneyPair(tx.originalAmount, tx.amount, from, to)
        : null) ??
      (tx.originalAmount
        ? rateFromMoneyPair(tx.originalAmount, tx.baseAmount, from, to)
        : null) ??
      (tx.counterAmount
        ? rateFromMoneyPair(tx.amount, tx.counterAmount, from, to)
        : null);
    if (rate != null && rate > 0 && Number.isFinite(rate)) {
      return rate;
    }
  }
  return null;
}

function directOrInverseRate(
  snapshot: LedgerSnapshot,
  source: string,
  target: string,
): number | null {
  const direct = latestExchangeRate(snapshot, source, target);
  const inverse = latestExchangeRate(snapshot, target, source);
  if (
    direct != null &&
    inverse != null &&
    typeof direct.rate === "number" &&
    typeof inverse.rate === "number" &&
    inverse.rate > 0
  ) {
    const directMs = exchangeRateTimestampMs(direct);
    const inverseMs = exchangeRateTimestampMs(inverse);
    const useInverse =
      inverseMs > directMs ||
      (directMs <= inverseMs && inverse.provider == null && direct.provider != null);
    return useInverse ? 1 / inverse.rate : direct.rate;
  }
  if (direct != null && typeof direct.rate === "number" && direct.rate > 0) {
    return direct.rate;
  }
  if (inverse != null && typeof inverse.rate === "number" && inverse.rate > 0) {
    return 1 / inverse.rate;
  }
  return null;
}

export function rateBetween(
  snapshot: LedgerSnapshot,
  fromCurrency: string,
  toCurrency: string,
  visited: Set<string> = new Set(),
): number | null {
  const source = fromCurrency.toUpperCase();
  const target = toCurrency.toUpperCase();
  if (source === target) return 1;

  const visitKey = `${source}|${target}`;
  if (visited.has(visitKey)) return null;
  const nextVisited = new Set(visited);
  nextVisited.add(visitKey);

  const direct = directOrInverseRate(snapshot, source, target);
  if (direct != null && direct > 0 && Number.isFinite(direct)) {
    return direct;
  }

  const base = snapshot.preferences.baseCurrency.toUpperCase();
  if (source !== base && target !== base) {
    const r1 = rateBetween(snapshot, source, base, nextVisited);
    const r2 = rateBetween(snapshot, base, target, nextVisited);
    if (r1 != null && r2 != null && r1 > 0 && r2 > 0) {
      return r1 * r2;
    }
  }

  return inferredRateBetween(snapshot, source, target);
}

export function convertMoneyMinor(
  snapshot: LedgerSnapshot,
  money: Money,
  targetCurrency: string,
): Money {
  const source = money.currency.toUpperCase();
  const target = targetCurrency.toUpperCase();
  if (source === target) return { amountMinor: money.amountMinor, currency: target };
  const rate = rateBetween(snapshot, source, target);
  if (rate == null || rate <= 0 || !Number.isFinite(rate)) {
    return { amountMinor: money.amountMinor, currency: source };
  }
  const sourceValue = money.amountMinor / 10 ** minorUnitsForCurrency(source);
  const convertedMinor = Math.round(sourceValue * rate * 10 ** minorUnitsForCurrency(target));
  return {
    amountMinor: convertedMinor,
    currency: target,
  };
}

function cashSourceTransactionMoney(
  tx: TransactionRecord,
  heldCurrencies: Set<string>,
): Money {
  const originalCurrency = tx.originalAmount?.currency.toUpperCase();
  const amountCurrency = tx.amount.currency.toUpperCase();
  const hasDistinctOriginal =
    originalCurrency != null && originalCurrency !== amountCurrency;
  if (!hasDistinctOriginal || !tx.originalAmount) {
    return tx.amount;
  }
  if (heldCurrencies.has(originalCurrency) || tx.amount.amountMinor === 0) {
    return tx.originalAmount;
  }
  return tx.amount;
}

function cashHeldCurrenciesForAccount(
  snapshot: LedgerSnapshot,
  account: Account,
): Set<string> {
  const held = new Set<string>([account.currency.toUpperCase()]);
  const seeds =
    account.openingBalances && account.openingBalances.length > 0
      ? account.openingBalances
      : account.openingBalance.amountMinor !== 0
        ? [account.openingBalance]
        : [];
  for (const seed of seeds) {
    held.add((seed.currency || account.currency).toUpperCase());
  }
  for (const tx of snapshot.transactions) {
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    if (TRANSFER_TYPES.has(tx.type) && tx.counterAccountId === account.id) {
      const dst = tx.counterAmount ?? tx.amount;
      held.add(dst.currency.toUpperCase());
    }
  }
  return held;
}

export function cashCurrencyBalancesForAccount(
  snapshot: LedgerSnapshot,
  account: Account,
): Money[] {
  if (account.type !== "cash") return [];
  const heldCurrencies = cashHeldCurrenciesForAccount(snapshot, account);
  const totals = new Map<string, number>();
  const addMoney = (money: Money | null | undefined, direction: number) => {
    if (!money || money.amountMinor === 0) return;
    const code = money.currency.toUpperCase();
    totals.set(code, (totals.get(code) ?? 0) + money.amountMinor * direction);
  };

  const baseCurrency = account.currency.toUpperCase();
  const seeds =
    account.openingBalances && account.openingBalances.length > 0
      ? account.openingBalances
      : account.openingBalance.amountMinor !== 0
        ? [account.openingBalance]
        : [];
  for (const seed of seeds) {
    const code = (seed.currency || baseCurrency).toUpperCase();
    if (!totals.has(code)) totals.set(code, 0);
    addMoney(seed, 1);
  }
  if (!totals.has(baseCurrency)) totals.set(baseCurrency, 0);

  for (const tx of snapshot.transactions) {
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    if (tx.accountId === account.id) {
      let direction = 0;
      if (INCOME_TYPES.has(tx.type) || tx.type === "adjustment") {
        direction = 1;
      } else if (debitsSourceAccount(tx.type)) {
        direction = -1;
      }
      if (direction !== 0) {
        addMoney(cashSourceTransactionMoney(tx, heldCurrencies), direction);
      }
    }
    if (TRANSFER_TYPES.has(tx.type) && tx.counterAccountId === account.id) {
      addMoney(tx.counterAmount ?? tx.amount, 1);
    }
  }

  return Array.from(totals.entries()).map(([currency, amountMinor]) => ({
    currency,
    amountMinor,
  }));
}

export function accountBalanceMap(snapshot: LedgerSnapshot): Map<string, Money> {
  const balances = new Map<string, Money>();
  for (const acc of snapshot.accounts) {
    balances.set(acc.id, {
      amountMinor: acc.openingBalance.amountMinor,
      currency: acc.currency.toUpperCase(),
    });
  }

  for (const tx of snapshot.transactions) {
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    const src = balances.get(tx.accountId);
    if (src) {
      balances.set(tx.accountId, {
        amountMinor: src.amountMinor + sourceDelta(tx),
        currency: src.currency,
      });
    }
    if (tx.counterAccountId) {
      const dst = balances.get(tx.counterAccountId);
      if (dst) {
        balances.set(tx.counterAccountId, {
          amountMinor: dst.amountMinor + counterDelta(tx),
          currency: dst.currency,
        });
      }
    }
  }

  for (const acc of snapshot.accounts) {
    if (acc.type === "cash") {
      const breakdown = cashCurrencyBalancesForAccount(snapshot, acc);
      let convertedTotal = 0;
      for (const b of breakdown) {
        convertedTotal += convertMoneyMinor(snapshot, b, acc.currency).amountMinor;
      }
      balances.set(acc.id, {
        amountMinor: convertedTotal,
        currency: acc.currency.toUpperCase(),
      });
    }
  }

  return balances;
}

export function isPastLoan(
  snapshot: LedgerSnapshot,
  loan: Account,
  balances?: Map<string, Money>,
): boolean {
  if (loan.isArchived) return true;
  const bal = (balances ?? accountBalanceMap(snapshot)).get(loan.id)?.amountMinor ?? 0;
  if (bal >= 0) {
    const principalMinor = Math.abs(
      loan.loanDetails?.principal?.amountMinor ?? loan.openingBalance.amountMinor,
    );
    if (principalMinor > 0) return true;
  }
  return false;
}

export function loanRepaidMinor(snapshot: LedgerSnapshot, loan: Account): number {
  let total = 0;
  for (const tx of snapshot.transactions) {
    if (tx.counterAccountId !== loan.id) continue;
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    if (tx.type !== "loan_repayment" && !TRANSFER_TYPES.has(tx.type)) continue;
    total += counterDelta(tx);
  }
  return total;
}

export function existingLoanEmi(
  snapshot: LedgerSnapshot,
  loanId: string,
  includeHidden = false,
): TransactionRecord | null {
  for (const tx of snapshot.transactions) {
    if (tx.type !== "loan_repayment" || tx.counterAccountId !== loanId) continue;
    if (tx.status === "scheduled" || (includeHidden && tx.status === "paused")) {
      return tx;
    }
  }
  return null;
}

export function scheduledTransactions(snapshot: LedgerSnapshot): TransactionRecord[] {
  const byId = new Map(snapshot.accounts.map((a) => [a.id, a]));
  const balances = accountBalanceMap(snapshot);
  const items: TransactionRecord[] = [];
  for (const tx of snapshot.transactions) {
    if (tx.status !== "scheduled" && tx.status !== "paused") continue;
    if (byId.get(tx.accountId)?.isDeleted) continue;
    const counter = tx.counterAccountId ? byId.get(tx.counterAccountId) : undefined;
    if (counter?.isDeleted) continue;
    if (tx.type === "loan_repayment" && counter && isPastLoan(snapshot, counter, balances)) {
      continue;
    }
    items.push(tx);
  }
  items.sort((a, b) => a.occurredAt.localeCompare(b.occurredAt));
  return items;
}

export function computeNetWorth(snapshot: LedgerSnapshot): {
  total: Money;
  assets: Money;
  liabilities: Money;
} {
  const balances = accountBalanceMap(snapshot);
  const displayCurrency = snapshot.preferences.displayCurrency;
  let assets = 0;
  let liabilities = 0;
  for (const acc of snapshot.accounts) {
    if (acc.isArchived || acc.isDeleted || !acc.includeInNetWorth) continue;
    const raw = balances.get(acc.id) ?? acc.openingBalance;
    const converted = convertMoneyMinor(snapshot, raw, displayCurrency).amountMinor;
    if (converted < 0) liabilities += converted;
    else assets += converted;
  }
  return {
    total: { amountMinor: assets + liabilities, currency: displayCurrency },
    assets: { amountMinor: assets, currency: displayCurrency },
    liabilities: { amountMinor: liabilities, currency: displayCurrency },
  };
}

export function sanitizeAccountView(
  snapshot: LedgerSnapshot,
  account: Account,
  balances: Map<string, Money>,
) {
  const balance = balances.get(account.id) ?? account.openingBalance;
  return {
    id: account.id,
    name: account.name,
    type: account.type,
    currency: account.currency,
    balanceMinor: balance.amountMinor,
    balanceFormatted: formatMoney(balance),
    openingBalanceMinor: account.openingBalance.amountMinor,
    creditLimitMinor: account.creditLimit?.amountMinor ?? null,
    institution: account.institution ?? null,
    groupName: account.groupName ?? null,
    cardLast4: account.cardLast4 ?? null,
    accountLast4: account.accountLast4 ?? null,
    includeInTotals: account.includeInTotals,
    includeInReports: account.includeInReports,
    includeInNetWorth: account.includeInNetWorth,
    showOnHome: account.showOnHome,
    isArchived: account.isArchived,
    isDeleted: account.isDeleted,
    hasEncryptedDetails: account.encryptedDetails != null,
    ...(account.type === "cash"
      ? {
          currencyBalances: cashCurrencyBalancesForAccount(snapshot, account).map((b) => ({
            ...b,
            formatted: formatMoney(b),
          })),
        }
      : {}),
    ...(account.loanDetails
      ? {
          loanDetails: {
            loanKind: account.loanDetails.loanKind ?? "borrowed",
            principalMinor: account.loanDetails.principal?.amountMinor ?? null,
            repaymentAmountMinor: account.loanDetails.repaymentAmount?.amountMinor ?? null,
            interestRatePercent: account.loanDetails.interestRatePercent ?? null,
            repaymentSourceAccountId:
              account.loanDetails.repaymentSourceAccountId ?? null,
            recurrenceFrequency: account.loanDetails.recurrenceFrequency ?? "monthly",
          },
        }
      : {}),
  };
}

export function sanitizeTransactionView(
  snapshot: LedgerSnapshot,
  tx: TransactionRecord,
) {
  const accountsById = new Map(snapshot.accounts.map((a) => [a.id, a]));
  const categoriesById = new Map(snapshot.categories.map((c) => [c.id, c]));
  const sourceAccount = accountsById.get(tx.accountId);
  const counterAccount = tx.counterAccountId
    ? accountsById.get(tx.counterAccountId)
    : undefined;
  const category = tx.categoryId ? categoriesById.get(tx.categoryId) : undefined;
  return {
    id: tx.id,
    type: tx.type,
    status: tx.status,
    source: tx.source,
    accountId: tx.accountId,
    accountName: sourceAccount?.name ?? null,
    counterAccountId: tx.counterAccountId ?? null,
    counterAccountName: counterAccount?.name ?? null,
    categoryId: tx.categoryId ?? null,
    categoryName: category?.name ?? null,
    amountMinor: tx.amount.amountMinor,
    currency: tx.amount.currency,
    formattedAmount: formatMoney(tx.amount),
    counterAmountMinor: tx.counterAmount?.amountMinor ?? null,
    counterCurrency: tx.counterAmount?.currency ?? null,
    occurredAt: tx.occurredAt,
    name: tx.name ?? null,
    notes: tx.notes ?? null,
    locationLabel: tx.locationLabel ?? null,
    tags: tx.tags,
    recurrenceFrequency: tx.recurrenceFrequency ?? null,
    recurrenceInterval: tx.recurrenceInterval,
    isExcludedFromReports: tx.isExcludedFromReports,
  };
}

// ---------------------------------------------------------------------------
// Validated mutations (used by write-scoped MCP tools & REST endpoints)
// ---------------------------------------------------------------------------

function assertPositiveInt(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value <= 0) {
    throw new WalletValidationError(
      "invalid_amount",
      `${field} must be a positive integer in minor units (e.g. cents: 1250 = $12.50).`,
    );
  }
  return value;
}

function assertIsoDate(value: unknown, fallback?: string): string {
  if (value === undefined || value === null || value === "") {
    return fallback ?? new Date().toISOString();
  }
  if (typeof value !== "string" || Number.isNaN(Date.parse(value))) {
    throw new WalletValidationError(
      "invalid_date",
      "occurredAt must be a valid ISO-8601 timestamp string.",
    );
  }
  return new Date(Date.parse(value)).toISOString();
}

export function applyCreateTransaction(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): { nextSnapshot: LedgerSnapshot; created: TransactionRecord } {
  const type = typeof input.type === "string" ? input.type : "";
  if (
    !["expense", "income", "transfer", "adjustment", "card_payment"].includes(type)
  ) {
    throw new WalletValidationError(
      "invalid_type",
      'type must be one of "expense", "income", "transfer", "adjustment", "card_payment".',
    );
  }
  const status = typeof input.status === "string" ? input.status : "cleared";
  if (!["cleared", "pending"].includes(status)) {
    throw new WalletValidationError(
      "invalid_status",
      'status must be "cleared" or "pending". Use create_planned_payment for recurring plans.',
    );
  }
  const accountId = typeof input.accountId === "string" ? input.accountId : "";
  const account = snapshot.accounts.find((a) => a.id === accountId && !a.isDeleted);
  if (!account) {
    throw new WalletValidationError("account_not_found", `Active account "${accountId}" not found.`);
  }

  let amountMinor: number;
  if (type === "adjustment") {
    if (
      typeof input.amountMinor !== "number" ||
      !Number.isInteger(input.amountMinor) ||
      input.amountMinor === 0
    ) {
      throw new WalletValidationError(
        "invalid_amount",
        "amountMinor must be a non-zero integer in minor units.",
      );
    }
    amountMinor = input.amountMinor;
  } else {
    amountMinor = assertPositiveInt(input.amountMinor, "amountMinor");
  }

  const currency = (
    typeof input.currency === "string" && input.currency.trim()
      ? input.currency.trim()
      : account.currency
  ).toUpperCase();

  let counterAccountId: string | null = null;
  let counterAmount: Money | null = null;
  if (type === "transfer" || type === "card_payment") {
    const rawCounterId =
      typeof input.counterAccountId === "string" ? input.counterAccountId : "";
    const counter = snapshot.accounts.find(
      (a) => a.id === rawCounterId && !a.isDeleted,
    );
    if (!counter) {
      throw new WalletValidationError(
        "counter_account_not_found",
        `Active counterAccountId "${rawCounterId}" is required for ${type}.`,
      );
    }
    if (counter.id === account.id) {
      throw new WalletValidationError(
        "same_account_transfer",
        "Source and destination accounts must be different.",
      );
    }
    counterAccountId = counter.id;
    const explicitCounterMinor =
      input.counterAmountMinor !== undefined
        ? assertPositiveInt(input.counterAmountMinor, "counterAmountMinor")
        : convertMoneyMinor(snapshot, { amountMinor, currency }, counter.currency)
            .amountMinor;
    counterAmount = { amountMinor: explicitCounterMinor, currency: counter.currency };
  }

  let categoryId: string | null = null;
  if (typeof input.categoryId === "string" && input.categoryId.trim()) {
    const cat = snapshot.categories.find((c) => c.id === input.categoryId);
    if (!cat) {
      throw new WalletValidationError(
        "category_not_found",
        `Category "${input.categoryId}" not found.`,
      );
    }
    categoryId = cat.id;
  }

  const amount: Money = { amountMinor, currency };
  const baseAmount = convertMoneyMinor(
    snapshot,
    amount,
    snapshot.preferences.baseCurrency,
  );
  const created: TransactionRecord = {
    id: `tx_mcp_${randomUUID()}`,
    type,
    status,
    source: "mcp",
    accountId: account.id,
    counterAccountId,
    amount,
    baseAmount,
    counterAmount,
    originalAmount: null,
    fxRate: null,
    originalFxRate: null,
    categoryId,
    occurredAt: assertIsoDate(input.occurredAt, now.toISOString()),
    locationLabel:
      typeof input.locationLabel === "string" ? input.locationLabel.trim() || null : null,
    paymentMethod: null,
    name: typeof input.name === "string" ? input.name.trim() || null : null,
    notes: typeof input.notes === "string" ? input.notes.trim() || null : null,
    importBatchId: null,
    recurrenceFrequency: null,
    recurrenceInterval: 1,
    recurrenceDaysOfWeek: null,
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: null,
    recurrenceLimit: null,
    attachments: [],
    tags: Array.isArray(input.tags)
      ? input.tags.filter((t): t is string => typeof t === "string" && t.trim().length > 0)
      : [],
    isReimbursable: Boolean(input.isReimbursable),
    isTaxDeductible: Boolean(input.isTaxDeductible),
    isExcludedFromReports: Boolean(input.isExcludedFromReports),
    sourceConfidence: null,
    externalRef: null,
    originalTransactionId: null,
    postMode: null,
  };

  return {
    created,
    nextSnapshot: {
      ...snapshot,
      transactions: [...snapshot.transactions, created],
    },
  };
}

export function applyUpdateTransaction(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
): { nextSnapshot: LedgerSnapshot; updated: TransactionRecord } {
  const id = typeof input.id === "string" ? input.id : "";
  const index = snapshot.transactions.findIndex((t) => t.id === id);
  if (index === -1) {
    throw new WalletValidationError("transaction_not_found", `Transaction "${id}" not found.`);
  }
  const existing = snapshot.transactions[index];

  const accountId =
    typeof input.accountId === "string" ? input.accountId : existing.accountId;
  const account = snapshot.accounts.find((a) => a.id === accountId && !a.isDeleted);
  if (!account) {
    throw new WalletValidationError(
      "account_not_found",
      `Active account "${accountId}" not found.`,
    );
  }

  let amount = existing.amount;
  if (input.amountMinor !== undefined) {
    const minor =
      existing.type === "adjustment"
        ? typeof input.amountMinor === "number" &&
          Number.isInteger(input.amountMinor) &&
          input.amountMinor !== 0
          ? input.amountMinor
          : (() => {
              throw new WalletValidationError(
                "invalid_amount",
                "amountMinor must be a non-zero integer.",
              );
            })()
        : assertPositiveInt(input.amountMinor, "amountMinor");
    amount = { amountMinor: minor, currency: existing.amount.currency };
  }

  let categoryId = existing.categoryId ?? null;
  if (input.categoryId !== undefined) {
    if (input.categoryId === null || input.categoryId === "") {
      categoryId = null;
    } else if (typeof input.categoryId === "string") {
      const cat = snapshot.categories.find((c) => c.id === input.categoryId);
      if (!cat) {
        throw new WalletValidationError(
          "category_not_found",
          `Category "${input.categoryId}" not found.`,
        );
      }
      categoryId = cat.id;
    }
  }

  const nextStatus =
    typeof input.status === "string" ? input.status : existing.status;
  if (
    !["cleared", "pending", "scheduled", "paused", "void", "finished"].includes(nextStatus)
  ) {
    throw new WalletValidationError("invalid_status", `Invalid status "${nextStatus}".`);
  }

  const baseAmount = convertMoneyMinor(
    snapshot,
    amount,
    snapshot.preferences.baseCurrency,
  );
  const updated: TransactionRecord = {
    ...existing,
    accountId: account.id,
    amount,
    baseAmount,
    categoryId,
    status: nextStatus,
    occurredAt:
      input.occurredAt !== undefined
        ? assertIsoDate(input.occurredAt)
        : existing.occurredAt,
    name:
      input.name !== undefined
        ? typeof input.name === "string"
          ? input.name.trim() || null
          : null
        : existing.name ?? null,
    notes:
      input.notes !== undefined
        ? typeof input.notes === "string"
          ? input.notes.trim() || null
          : null
        : existing.notes ?? null,
    tags: Array.isArray(input.tags)
      ? input.tags.filter((t): t is string => typeof t === "string")
      : existing.tags,
  };

  const transactions = [...snapshot.transactions];
  transactions[index] = updated;
  return {
    updated,
    nextSnapshot: { ...snapshot, transactions },
  };
}

export function applyDeleteTransaction(
  snapshot: LedgerSnapshot,
  id: string,
): { nextSnapshot: LedgerSnapshot; deleted: TransactionRecord } {
  const index = snapshot.transactions.findIndex((t) => t.id === id);
  if (index === -1) {
    throw new WalletValidationError("transaction_not_found", `Transaction "${id}" not found.`);
  }
  const deleted = snapshot.transactions[index];
  return {
    deleted,
    nextSnapshot: {
      ...snapshot,
      transactions: snapshot.transactions.filter((t) => t.id !== id),
    },
  };
}

export function applyCreatePlannedPayment(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): { nextSnapshot: LedgerSnapshot; created: TransactionRecord } {
  const frequency =
    typeof input.recurrenceFrequency === "string"
      ? input.recurrenceFrequency
      : "monthly";
  if (!["daily", "weekly", "monthly", "yearly"].includes(frequency)) {
    throw new WalletValidationError(
      "invalid_frequency",
      'recurrenceFrequency must be "daily", "weekly", "monthly", or "yearly".',
    );
  }
  const interval =
    input.recurrenceInterval !== undefined
      ? assertPositiveInt(input.recurrenceInterval, "recurrenceInterval")
      : 1;
  const status = input.status === "paused" ? "paused" : "scheduled";
  const baseResult = applyCreateTransaction(
    snapshot,
    { ...input, status: "cleared" },
    now,
  );
  const created: TransactionRecord = {
    ...baseResult.created,
    id: `plan_mcp_${randomUUID()}`,
    status,
    recurrenceFrequency: frequency,
    recurrenceInterval: interval,
    recurrenceEndDate:
      input.recurrenceEndDate != null ? assertIsoDate(input.recurrenceEndDate) : null,
    recurrenceLimit:
      input.recurrenceLimit != null
        ? assertPositiveInt(input.recurrenceLimit, "recurrenceLimit")
        : null,
    postMode: input.postMode === "manual" ? "manual" : "auto",
  };
  return {
    created,
    nextSnapshot: {
      ...snapshot,
      transactions: [...snapshot.transactions, created],
    },
  };
}

export function applyRecordLoanRepayment(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): { nextSnapshot: LedgerSnapshot; repayment: TransactionRecord } {
  const loanId = typeof input.loanAccountId === "string" ? input.loanAccountId : "";
  const loan = snapshot.accounts.find(
    (a) => a.id === loanId && !a.isDeleted && (a.type === "loan" || a.type === "overdraft"),
  );
  if (!loan) {
    throw new WalletValidationError("loan_not_found", `Active loan "${loanId}" not found.`);
  }
  const sourceAccountId =
    typeof input.sourceAccountId === "string" && input.sourceAccountId.trim()
      ? input.sourceAccountId.trim()
      : loan.loanDetails?.repaymentSourceAccountId ?? "";
  const source = snapshot.accounts.find(
    (a) => a.id === sourceAccountId && !a.isDeleted,
  );
  if (!source) {
    throw new WalletValidationError(
      "source_account_not_found",
      "A non-deleted sourceAccountId (or saved repayment source account) is required.",
    );
  }
  if (source.id === loan.id) {
    throw new WalletValidationError(
      "same_account_repayment",
      "Repayment source account cannot be the loan itself.",
    );
  }

  const amountMinor = assertPositiveInt(input.amountMinor, "amountMinor");
  const counterMinor =
    input.counterAmountMinor !== undefined
      ? assertPositiveInt(input.counterAmountMinor, "counterAmountMinor")
      : convertMoneyMinor(
          snapshot,
          { amountMinor, currency: source.currency },
          loan.currency,
        ).amountMinor;

  const amount: Money = { amountMinor, currency: source.currency };
  const repayment: TransactionRecord = {
    id: `tx_loan_${randomUUID()}`,
    type: "loan_repayment",
    status: "cleared",
    source: "mcp",
    accountId: source.id,
    counterAccountId: loan.id,
    amount,
    baseAmount: convertMoneyMinor(snapshot, amount, snapshot.preferences.baseCurrency),
    counterAmount: { amountMinor: counterMinor, currency: loan.currency },
    originalAmount: null,
    fxRate: null,
    originalFxRate: null,
    categoryId: null,
    occurredAt: assertIsoDate(input.occurredAt, now.toISOString()),
    locationLabel: null,
    paymentMethod: null,
    name:
      typeof input.name === "string" && input.name.trim()
        ? input.name.trim()
        : `Repayment · ${loan.name}`,
    notes: typeof input.notes === "string" ? input.notes.trim() || null : null,
    importBatchId: null,
    recurrenceFrequency: null,
    recurrenceInterval: 1,
    recurrenceDaysOfWeek: null,
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: null,
    recurrenceLimit: null,
    attachments: [],
    tags: [],
    isReimbursable: false,
    isTaxDeductible: false,
    isExcludedFromReports: false,
    sourceConfidence: null,
    externalRef: null,
    originalTransactionId: null,
    postMode: null,
  };

  return {
    repayment,
    nextSnapshot: {
      ...snapshot,
      transactions: [...snapshot.transactions, repayment],
    },
  };
}

export function applyCreateAccount(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
): { nextSnapshot: LedgerSnapshot; created: Account } {
  const name = typeof input.name === "string" ? input.name.trim() : "";
  if (!name || name.length > 60) {
    throw new WalletValidationError(
      "invalid_name",
      "Account name must be 1 to 60 characters.",
    );
  }
  const type = typeof input.type === "string" ? input.type : "bank";
  if (
    !["bank", "cash", "credit_card", "investment", "loan", "overdraft", "other"].includes(
      type,
    )
  ) {
    throw new WalletValidationError("invalid_account_type", `Unsupported account type "${type}".`);
  }
  const currency = (
    typeof input.currency === "string" && input.currency.trim()
      ? input.currency.trim()
      : snapshot.preferences.baseCurrency
  ).toUpperCase();
  const openingBalanceMinor =
    input.openingBalanceMinor === undefined
      ? 0
      : typeof input.openingBalanceMinor === "number" &&
          Number.isInteger(input.openingBalanceMinor)
        ? input.openingBalanceMinor
        : (() => {
            throw new WalletValidationError(
              "invalid_amount",
              "openingBalanceMinor must be an integer in minor units.",
            );
          })();

  const isLoan = type === "loan" || type === "overdraft";
  const principalMinor = isLoan ? -Math.abs(openingBalanceMinor) : openingBalanceMinor;
  const created: Account = {
    id: `acc_mcp_${randomUUID()}`,
    name,
    type,
    currency,
    openingBalance: { amountMinor: principalMinor, currency },
    ...(type === "cash"
      ? { openingBalances: [{ amountMinor: principalMinor, currency }] }
      : {}),
    institution:
      typeof input.institution === "string" ? input.institution.trim() || null : null,
    groupName: typeof input.groupName === "string" ? input.groupName.trim() || null : null,
    loanDetails: isLoan
      ? {
          loanKind: "borrowed",
          principal: { amountMinor: Math.abs(principalMinor), currency },
          interestRatePercent:
            typeof input.interestRatePercent === "number"
              ? input.interestRatePercent
              : null,
          repaymentSourceAccountId:
            typeof input.repaymentSourceAccountId === "string"
              ? input.repaymentSourceAccountId
              : null,
          recurrenceFrequency: "monthly",
          recurrenceInterval: 1,
        }
      : null,
    includeInTotals: input.includeInTotals !== false,
    includeInReports: input.includeInReports !== false,
    includeInNetWorth: input.includeInNetWorth !== false,
    showOnHome: input.showOnHome !== false,
    isArchived: false,
    isDeleted: false,
    sortOrder: snapshot.accounts.length,
    creditLimit:
      typeof input.creditLimitMinor === "number" &&
      Number.isInteger(input.creditLimitMinor)
        ? { amountMinor: Math.abs(input.creditLimitMinor), currency }
        : null,
  };

  return {
    created,
    nextSnapshot: {
      ...snapshot,
      accounts: [...snapshot.accounts, created],
    },
  };
}

export function applyUpdateAccount(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
): { nextSnapshot: LedgerSnapshot; updated: Account } {
  const id = typeof input.id === "string" ? input.id : "";
  const index = snapshot.accounts.findIndex((a) => a.id === id && !a.isDeleted);
  if (index === -1) {
    throw new WalletValidationError("account_not_found", `Active account "${id}" not found.`);
  }
  const existing = snapshot.accounts[index];
  const updated: Account = {
    ...existing,
    ...(typeof input.name === "string" && input.name.trim()
      ? { name: input.name.trim() }
      : {}),
    ...(input.institution !== undefined
      ? {
          institution:
            typeof input.institution === "string"
              ? input.institution.trim() || null
              : null,
        }
      : {}),
    ...(typeof input.showOnHome === "boolean" ? { showOnHome: input.showOnHome } : {}),
    ...(typeof input.isArchived === "boolean" ? { isArchived: input.isArchived } : {}),
    ...(typeof input.includeInTotals === "boolean"
      ? { includeInTotals: input.includeInTotals }
      : {}),
    ...(typeof input.includeInReports === "boolean"
      ? { includeInReports: input.includeInReports }
      : {}),
    ...(typeof input.includeInNetWorth === "boolean"
      ? { includeInNetWorth: input.includeInNetWorth }
      : {}),
  };
  const accounts = [...snapshot.accounts];
  accounts[index] = updated;
  return { updated, nextSnapshot: { ...snapshot, accounts } };
}
