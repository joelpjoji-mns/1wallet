import { randomUUID } from "node:crypto";
import { gunzipSync, gzipSync } from "node:zlib";

export const CHUNK_SIZE = 900 * 1024;
export const FIRESTORE_BATCH_WRITE_LIMIT = 500;
export const FIRESTORE_COMMIT_BYTE_LIMIT = 9 * 1024 * 1024;
export const MAX_UNCOMPRESSED_SNAPSHOT_BYTES = 64 * 1024 * 1024;
export const MAX_CLOUD_REVISION = 2147483647;
export const MCP_DEVICE_ID = "1wallet-mcp-server";
const DANGEROUS_KEYS = new Set(["__proto__", "constructor", "prototype"]);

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
  color?: number | string | null;
  institution?: string | null;
  groupName?: string | null;
  cardLast4?: string | null;
  accountLast4?: string | null;
  loanDetails?: AccountLoanDetails | null;
  encryptedDetails?: Record<string, unknown> | null;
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
  color?: number | string | null;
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
  existingChunkIds?: string[];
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
    case "PYG":
    case "UGX":
    case "RWF":
    case "XAF":
    case "XOF":
    case "XPF":
    case "DJF":
    case "GNF":
    case "KMF":
    case "BIF":
    case "VUV":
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

function isValidCreatedAtValue(value: unknown): boolean {
  if (value instanceof Date) return Number.isFinite(value.getTime());
  if (value && typeof value === "object") {
    const maybeTs = value as {
      toMillis?: unknown;
      seconds?: unknown;
      nanoseconds?: unknown;
    };
    if (typeof maybeTs.toMillis === "function") return true;
    if (
      typeof maybeTs.seconds === "number" &&
      Number.isFinite(maybeTs.seconds) &&
      typeof maybeTs.nanoseconds === "number" &&
      Number.isFinite(maybeTs.nanoseconds)
    ) {
      return true;
    }
  }
  return false;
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
    authProvider: live.authProvider === "google" ? "google" : "google",
    updatedAt: args.updatedAt,
    lastWriterDeviceId: args.deviceId,
    cloudRevision: args.cloudRevision,
  };
  if (isValidCreatedAtValue(live.createdAt)) {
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
  let jsonBytes: Buffer;
  try {
    jsonBytes = gunzipSync(merged, {
      maxOutputLength: MAX_UNCOMPRESSED_SNAPSHOT_BYTES,
    });
  } catch (error) {
    const code =
      error && typeof error === "object" && "code" in error
        ? String((error as { code?: unknown }).code)
        : "";
    if (code === "ERR_BUFFER_TOO_LARGE") {
      throw new WalletValidationError(
        "snapshot_too_large",
        "Compressed wallet snapshot exceeds the maximum allowed uncompressed size.",
      );
    }
    throw error;
  }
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

// Flutter stores local wall-clock times with no zone. Converting them to UTC
// here would shift every record by the user's offset, so keep them verbatim.
const ZONELESS_DATE_TIME_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/;

/** Reads a zone-less time as UTC so calendar arithmetic keeps its wall clock. */
function wallClockDate(iso: string): Date {
  return new Date(ZONELESS_DATE_TIME_RE.test(iso) ? `${iso}Z` : iso);
}

function isoDate(value: unknown, fallback?: string): string {
  if (typeof value === "string") {
    if (ZONELESS_DATE_TIME_RE.test(value) && !Number.isNaN(Date.parse(value))) {
      return value;
    }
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
    if (DANGEROUS_KEYS.has(k) || knownSet.has(k)) continue;
    out[k] = v;
  }
  return out;
}

function moneyFromJson(json: unknown, fallbackCurrency = "USD"): Money {
  if (!isPlainObject(json)) {
    return { amountMinor: 0, currency: fallbackCurrency };
  }
  const rawMinor = json.amountMinor;
  let amountMinor = 0;
  if (typeof rawMinor === "number" && Number.isSafeInteger(rawMinor)) {
    amountMinor = rawMinor;
  } else if (typeof rawMinor === "string" && /^-?\d+$/.test(rawMinor)) {
    const parsed = Number(rawMinor);
    if (Number.isSafeInteger(parsed)) {
      amountMinor = parsed;
    } else {
      throw new WalletValidationError(
        "invalid_money",
        "Money.amountMinor exceeds safe integer bounds.",
      );
    }
  } else if (rawMinor != null) {
    throw new WalletValidationError(
      "invalid_money",
      "Money.amountMinor must be an integer.",
    );
  }
  return {
    amountMinor,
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
    hideInterestInLedger: bool(json.hideInterestInLedger, true),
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
  let encryptedDetails: Record<string, unknown> | null = null;
  if (isPlainObject(value.encryptedDetails)) {
    encryptedDetails = {};
    for (const [k, v] of Object.entries(value.encryptedDetails)) {
      if (DANGEROUS_KEYS.has(k)) continue;
      encryptedDetails[k] = v;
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
    color:
      typeof value.color === "number" || typeof value.color === "string"
        ? value.color
        : null,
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
    color:
      typeof value.color === "number" || typeof value.color === "string"
        ? value.color
        : null,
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
      if (DANGEROUS_KEYS.has(k)) continue;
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
  const known = [
    "syncSettings",
    "preferences",
    "accounts",
    "categories",
    "transactions",
    "captureCandidates",
    "importBatches",
    "exchangeRates",
  ];
  return {
    ...extraKeys(value, known),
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
  const known = [
    "syncSettings",
    "preferences",
    "accounts",
    "categories",
    "transactions",
    "captureCandidates",
    "importBatches",
    "exchangeRates",
  ];
  return {
    ...extraKeys(snapshot as unknown as Record<string, unknown>, known),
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
/**
 * Loan directions accepted by create_account. Flutter stores its own loans as
 * "loan"/"overdraft", which every reader treats like "borrowed"; only "lent"
 * flips the direction, so MCP accepts just the two canonical directions.
 */
export const MCP_LOAN_KINDS = ["borrowed", "lent"] as const;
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
    if (account.loanDetails?.hideInterestInLedger ?? true) return true;
  }
  if (tx.counterAccountId) {
    const counterAccount = snapshot.accounts.find((a) => a.id === tx.counterAccountId);
    if (counterAccount && counterAccount.type === "loan") {
      if (counterAccount.loanDetails?.hideInterestInLedger ?? true) return true;
    }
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

export function tryConvertMoneyMinor(
  snapshot: LedgerSnapshot,
  money: Money,
  targetCurrency: string,
): Money | null {
  const source = money.currency.toUpperCase();
  const target = targetCurrency.toUpperCase();
  if (source === target) return { amountMinor: money.amountMinor, currency: target };
  const rate = rateBetween(snapshot, source, target);
  if (rate == null || rate <= 0 || !Number.isFinite(rate)) {
    return null;
  }
  const sourceValue = money.amountMinor / 10 ** minorUnitsForCurrency(source);
  const rawConverted = sourceValue * rate * 10 ** minorUnitsForCurrency(target);
  const convertedMinor =
    (rawConverted < 0 ? -1 : 1) * Math.round(Math.abs(rawConverted));
  if (!Number.isSafeInteger(convertedMinor)) {
    return null;
  }
  return {
    amountMinor: Object.is(convertedMinor, -0) ? 0 : convertedMinor,
    currency: target,
  };
}

export function convertMoneyMinor(
  snapshot: LedgerSnapshot,
  money: Money,
  targetCurrency: string,
): Money {
  const source = money.currency.toUpperCase();
  return (
    tryConvertMoneyMinor(snapshot, money, targetCurrency) ?? {
      amountMinor: money.amountMinor,
      currency: source,
    }
  );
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
    if (
      (TRANSFER_TYPES.has(tx.type) ||
        tx.type === CARD_PAYMENT_TYPE ||
        tx.type === "loan_repayment") &&
      tx.counterAccountId === account.id
    ) {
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
  const addMoney = (
    money: Money | null | undefined,
    direction: number,
    preserveSign = false,
  ) => {
    if (!money || money.amountMinor === 0) return;
    const code = money.currency.toUpperCase();
    const delta = preserveSign
      ? money.amountMinor * direction
      : Math.abs(money.amountMinor) * direction;
    totals.set(code, (totals.get(code) ?? 0) + delta);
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
    addMoney(seed, 1, true);
  }
  if (!totals.has(baseCurrency)) totals.set(baseCurrency, 0);

  for (const tx of snapshot.transactions) {
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    if (tx.accountId === account.id) {
      if (INCOME_TYPES.has(tx.type) || tx.type === "adjustment") {
        addMoney(cashSourceTransactionMoney(tx, heldCurrencies), 1, true);
      } else if (debitsSourceAccount(tx.type)) {
        addMoney(cashSourceTransactionMoney(tx, heldCurrencies), -1);
      }
    }
    if (
      (TRANSFER_TYPES.has(tx.type) ||
        tx.type === CARD_PAYMENT_TYPE ||
        tx.type === "loan_repayment") &&
      tx.counterAccountId === account.id
    ) {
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
      const deltaMoney: Money = {
        amountMinor: sourceDelta(tx),
        currency: tx.amount.currency.toUpperCase(),
      };
      const converted =
        deltaMoney.currency === src.currency
          ? deltaMoney
          : tryConvertMoneyMinor(snapshot, deltaMoney, src.currency);
      if (converted != null) {
        balances.set(tx.accountId, {
          amountMinor: src.amountMinor + converted.amountMinor,
          currency: src.currency,
        });
      }
    }
    if (tx.counterAccountId) {
      const dst = balances.get(tx.counterAccountId);
      if (dst) {
        const counterMoney: Money = {
          amountMinor: counterDelta(tx),
          currency: (tx.counterAmount ?? tx.amount).currency.toUpperCase(),
        };
        const converted =
          counterMoney.currency === dst.currency
            ? counterMoney
            : tryConvertMoneyMinor(snapshot, counterMoney, dst.currency);
        if (converted != null) {
          balances.set(tx.counterAccountId, {
            amountMinor: dst.amountMinor + converted.amountMinor,
            currency: dst.currency,
          });
        }
      }
    }
  }

  for (const acc of snapshot.accounts) {
    if (acc.type === "cash") {
      const breakdown = cashCurrencyBalancesForAccount(snapshot, acc);
      let convertedTotal = 0;
      for (const b of breakdown) {
        const converted = tryConvertMoneyMinor(snapshot, b, acc.currency);
        if (converted != null) {
          convertedTotal += converted.amountMinor;
        }
      }
      balances.set(acc.id, {
        amountMinor: convertedTotal,
        currency: acc.currency.toUpperCase(),
      });
    }
  }

  return balances;
}

export function isLentLoan(account: Account | null | undefined): boolean {
  return account?.loanDetails?.loanKind === "lent";
}

/** What is still owed on a loan, in the loan currency, never negative. */
export function loanOutstandingMinor(
  loan: Account,
  balances: Map<string, Money>,
): number {
  const bal = balances.get(loan.id)?.amountMinor ?? loan.openingBalance.amountMinor;
  return isLentLoan(loan) ? Math.max(bal, 0) : Math.max(-bal, 0);
}

/**
 * The loan a repayment plan belongs to: the counter account of a
 * loan_repayment, or the source of a transfer out of a lent loan.
 */
export function loanForPlan(
  accountsById: Map<string, Account>,
  tx: TransactionRecord,
): Account | undefined {
  if (tx.type === "loan_repayment") {
    return tx.counterAccountId ? accountsById.get(tx.counterAccountId) : undefined;
  }
  if (TRANSFER_TYPES.has(tx.type)) {
    const source = accountsById.get(tx.accountId);
    if (isLentLoan(source)) return source;
  }
  return undefined;
}

export function isPastLoan(
  snapshot: LedgerSnapshot,
  loan: Account,
  balances?: Map<string, Money>,
): boolean {
  if (loan.isArchived) return true;
  if (loan.loanDetails?.loanKind === "lent") {
    const bal = (balances ?? accountBalanceMap(snapshot)).get(loan.id)?.amountMinor ?? 0;
    const principalMinor = Math.abs(
      loan.loanDetails?.principal?.amountMinor ?? loan.openingBalance.amountMinor,
    );
    return principalMinor > 0 && bal <= 0;
  }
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
  const lent = isLentLoan(loan);
  let total = 0;
  for (const tx of snapshot.transactions) {
    if (INACTIVE_TX_STATUSES.has(tx.status)) continue;
    if (tx.type !== "loan_repayment" && !TRANSFER_TYPES.has(tx.type)) continue;
    let money: Money;
    if (tx.counterAccountId === loan.id) {
      money = {
        amountMinor: counterDelta(tx),
        currency: (tx.counterAmount ?? tx.amount).currency.toUpperCase(),
      };
    } else if (lent && tx.accountId === loan.id) {
      money = {
        amountMinor: -sourceDelta(tx),
        currency: tx.amount.currency.toUpperCase(),
      };
    } else {
      continue;
    }
    const converted =
      money.currency === loan.currency.toUpperCase()
        ? money
        : tryConvertMoneyMinor(snapshot, money, loan.currency);
    if (converted != null) {
      total += converted.amountMinor;
    }
  }
  return total;
}

export function existingLoanEmi(
  snapshot: LedgerSnapshot,
  loanId: string,
  includeHidden = false,
): TransactionRecord | null {
  const lent = isLentLoan(snapshot.accounts.find((a) => a.id === loanId));
  const isEmiFor = (tx: TransactionRecord) =>
    (tx.type === "loan_repayment" && tx.counterAccountId === loanId) ||
    (lent && TRANSFER_TYPES.has(tx.type) && tx.accountId === loanId);
  const candidates = includeHidden
    ? snapshot.transactions.filter(
        (tx) =>
          isEmiFor(tx) &&
          (tx.status === "scheduled" || tx.status === "paused"),
      )
    : scheduledTransactions(snapshot).filter(isEmiFor);
  let earliest: TransactionRecord | null = null;
  for (const tx of candidates) {
    if (earliest === null) {
      earliest = tx;
      continue;
    }
    const txMs = Date.parse(tx.occurredAt);
    const earliestMs = Date.parse(earliest.occurredAt);
    const isEarlier =
      Number.isFinite(txMs) && Number.isFinite(earliestMs)
        ? txMs < earliestMs
        : tx.occurredAt.localeCompare(earliest.occurredAt) < 0;
    if (isEarlier) earliest = tx;
  }
  return earliest;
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
    const loan = loanForPlan(byId, tx);
    if (loan && isPastLoan(snapshot, loan, balances)) {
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
    const convertedMoney = tryConvertMoneyMinor(snapshot, raw, displayCurrency);
    if (convertedMoney == null) continue;
    const converted = convertedMoney.amountMinor;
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
    counterFormattedAmount: tx.counterAmount ? formatMoney(tx.counterAmount) : null,
    fxRate: tx.fxRate ?? computeFxRate(tx.amount, tx.counterAmount ?? null),
    occurredAt: tx.occurredAt,
    name: tx.name ?? null,
    notes: tx.notes ?? null,
    locationLabel: tx.locationLabel ?? null,
    tags: tx.tags,
    externalRef: tx.externalRef ?? null,
    originalTransactionId: tx.originalTransactionId ?? null,
    recurrenceFrequency: tx.recurrenceFrequency ?? null,
    recurrenceInterval: tx.recurrenceInterval,
    isExcludedFromReports: tx.isExcludedFromReports,
  };
}

// ---------------------------------------------------------------------------
// Validated mutations (used by write-scoped MCP tools & REST endpoints)
// ---------------------------------------------------------------------------

const ISO_CURRENCY_RE = /^[A-Z]{3}$/;
const ISO_DATE_PREFIX_RE = /^\d{4}-\d{2}-\d{2}(?:$|[T ]\d{2}:\d{2})/;
const ALLOWED_TX_STATUSES = new Set([
  "cleared",
  "pending",
  "scheduled",
  "paused",
  "void",
  "finished",
]);
const ALLOWED_CREATE_TX_TYPES = new Set([
  "expense",
  "income",
  "transfer",
  "adjustment",
  "card_payment",
]);
const ALLOWED_ACCOUNT_TYPES = new Set([
  "bank",
  "cash",
  "credit_card",
  "investment",
  "loan",
  "overdraft",
  "other",
]);
const ALLOWED_RECURRENCE_FREQUENCIES = new Set([
  "daily",
  "weekly",
  "monthly",
  "yearly",
]);
const NON_MERGEABLE_TX_TYPES = new Set([
  "transfer",
  "card_payment",
  "loan_repayment",
]);
const MAX_TAGS = 20;
const MAX_TAG_LENGTH = 40;
const MAX_NAME_LENGTH = 120;
const MAX_NOTES_LENGTH = 1000;
const MAX_LOCATION_LENGTH = 120;
const MAX_INSTITUTION_LENGTH = 80;
const MAX_MERGE_TRANSACTIONS = 50;
const ALLOWED_CREATE_TX_FIELDS = new Set([
  "type",
  "status",
  "accountId",
  "counterAccountId",
  "amountMinor",
  "counterAmountMinor",
  "currency",
  "categoryId",
  "occurredAt",
  "idempotencyKey",
  "externalRef",
  "name",
  "notes",
  "locationLabel",
  "tags",
  "isReimbursable",
  "isTaxDeductible",
  "isExcludedFromReports",
]);

function assertOptionalBoolean(
  value: unknown,
  field: string,
  fallback: boolean,
): boolean {
  if (value === undefined) return fallback;
  if (typeof value !== "boolean") {
    throw new WalletValidationError(
      "invalid_boolean",
      `${field} must be a boolean.`,
    );
  }
  return value;
}

function assertPositiveInt(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0) {
    throw new WalletValidationError(
      "invalid_amount",
      `${field} must be a positive safe integer in minor units (e.g. cents: 1250 = $12.50).`,
    );
  }
  return value;
}

function assertNonZeroInt(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value === 0) {
    throw new WalletValidationError(
      "invalid_amount",
      `${field} must be a non-zero safe integer in minor units.`,
    );
  }
  return value;
}

function assertNonNegativeInt(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) {
    throw new WalletValidationError(
      "invalid_amount",
      `${field} must be a non-negative safe integer in minor units.`,
    );
  }
  return value;
}

function assertNonEmptyId(value: unknown, field = "id"): string {
  if (typeof value !== "string" || !value.trim()) {
    throw new WalletValidationError(
      "invalid_id",
      `${field} must be a non-empty string.`,
    );
  }
  return value.trim();
}

function assertCurrencyCode(value: unknown, field = "currency"): string {
  if (typeof value !== "string") {
    throw new WalletValidationError(
      "invalid_currency",
      `${field} must be a 3-letter ISO-4217 currency code (e.g. USD, INR, GBP).`,
    );
  }
  const code = value.trim().toUpperCase();
  if (!ISO_CURRENCY_RE.test(code)) {
    throw new WalletValidationError(
      "invalid_currency",
      `${field} "${value}" is invalid. Expected a 3-letter ISO-4217 currency code (e.g. USD, INR, GBP).`,
    );
  }
  return code;
}

function assertOptionalString(
  value: unknown,
  field: string,
  maxLen: number,
): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== "string") {
    throw new WalletValidationError(
      "invalid_field",
      `${field} must be a string or null.`,
    );
  }
  const trimmed = value.trim();
  if (!trimmed) return null;
  if (trimmed.length > maxLen) {
    throw new WalletValidationError(
      "invalid_field",
      `${field} must be at most ${maxLen} characters.`,
    );
  }
  return trimmed;
}

function assertTags(value: unknown): string[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value)) {
    throw new WalletValidationError(
      "invalid_tags",
      "tags must be an array of non-empty strings.",
    );
  }
  const seen = new Set<string>();
  const out: string[] = [];
  for (const item of value) {
    if (typeof item !== "string") {
      throw new WalletValidationError(
        "invalid_tags",
        "Every tag must be a string.",
      );
    }
    const trimmed = item.trim();
    if (!trimmed) {
      throw new WalletValidationError(
        "invalid_tags",
        "Tags cannot be empty or whitespace-only.",
      );
    }
    if (trimmed.length > MAX_TAG_LENGTH) {
      throw new WalletValidationError(
        "invalid_tags",
        `Tag "${trimmed.slice(0, 16)}..." exceeds max length of ${MAX_TAG_LENGTH} characters.`,
      );
    }
    const key = trimmed.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      out.push(trimmed);
    }
  }
  if (out.length > MAX_TAGS) {
    throw new WalletValidationError(
      "invalid_tags",
      `At most ${MAX_TAGS} tags are allowed per transaction.`,
    );
  }
  return out;
}

function assertIsoDate(
  value: unknown,
  fallback?: string,
  field = "occurredAt",
): string {
  if (value === undefined || value === null || value === "") {
    return fallback ?? new Date().toISOString();
  }
  if (
    typeof value !== "string" ||
    !ISO_DATE_PREFIX_RE.test(value.trim()) ||
    Number.isNaN(Date.parse(value))
  ) {
    throw new WalletValidationError(
      "invalid_date",
      `${field} must be a valid ISO-8601 date/time string (e.g. "2026-12-24T12:00:00Z").`,
    );
  }
  return isoDate(value.trim());
}

function assertActiveAccount(
  snapshot: LedgerSnapshot,
  accountIdRaw: unknown,
  role: "account" | "counter_account" | "source_account" | "loan" = "account",
): Account {
  const notFoundCode =
    role === "counter_account"
      ? "counter_account_not_found"
      : role === "source_account"
        ? "source_account_not_found"
        : role === "loan"
          ? "loan_not_found"
          : "account_not_found";
  const archivedCode =
    role === "counter_account"
      ? "counter_account_archived"
      : role === "source_account"
        ? "source_account_archived"
        : role === "loan"
          ? "loan_archived"
          : "account_archived";
  const label =
    role === "counter_account"
      ? "Counter account"
      : role === "source_account"
        ? "Source account"
        : role === "loan"
          ? "Loan account"
          : "Account";

  const id = typeof accountIdRaw === "string" ? accountIdRaw.trim() : "";
  if (!id) {
    throw new WalletValidationError(
      notFoundCode,
      `${label} ID is required.`,
    );
  }
  const account = snapshot.accounts.find((a) => a.id === id && !a.isDeleted);
  if (!account) {
    throw new WalletValidationError(
      notFoundCode,
      `Active ${label.toLowerCase()} "${id}" not found.`,
    );
  }
  if (role === "loan" && account.type !== "loan" && account.type !== "overdraft") {
    throw new WalletValidationError(
      "loan_not_found",
      `Account "${account.name}" (${account.id}) is of type "${account.type}", not a loan or overdraft account.`,
    );
  }
  if (account.isArchived) {
    throw new WalletValidationError(
      archivedCode,
      `${label} "${account.name}" (${account.id}) is archived and cannot be used for this operation.`,
    );
  }
  return account;
}

function computeFxRate(
  source: Money,
  destination: Money | null | undefined,
): number | null {
  if (!destination) return null;
  const srcCode = source.currency.toUpperCase();
  const dstCode = destination.currency.toUpperCase();
  if (srcCode === dstCode) return null;
  if (source.amountMinor === 0 || destination.amountMinor === 0) return null;
  const srcVal = Math.abs(source.amountMinor) / 10 ** minorUnitsForCurrency(srcCode);
  const dstVal = Math.abs(destination.amountMinor) / 10 ** minorUnitsForCurrency(dstCode);
  if (srcVal <= 0 || dstVal <= 0) return null;
  const raw = dstVal / srcVal;
  if (!Number.isFinite(raw) || raw <= 0) return null;
  return Math.round(raw * 1e12) / 1e12;
}

function assertCategoryForType(
  snapshot: LedgerSnapshot,
  categoryIdInput: unknown,
  txType: string,
): string | null {
  const isTransferLike = TRANSFER_TYPES.has(txType) || txType === CARD_PAYMENT_TYPE;
  const requiresCategory =
    !isTransferLike && txType !== "loan_repayment" && txType !== "adjustment";

  if (categoryIdInput === undefined || categoryIdInput === null) {
    if (requiresCategory) {
      throw new WalletValidationError(
        "category_required",
        `categoryId is required for "${txType}" transactions. Call list_categories to choose a valid active category.`,
      );
    }
    return null;
  }
  if (typeof categoryIdInput !== "string") {
    throw new WalletValidationError(
      "invalid_category",
      "categoryId must be a string.",
    );
  }
  const categoryId = categoryIdInput.trim();
  if (!categoryId) {
    if (requiresCategory) {
      throw new WalletValidationError(
        "category_required",
        `categoryId is required for "${txType}" transactions. Call list_categories to choose a valid active category.`,
      );
    }
    return null;
  }
  if (isTransferLike) {
    throw new WalletValidationError(
      "category_not_allowed_for_transfer",
      `Categories cannot be assigned to "${txType}" transactions.`,
    );
  }
  const cat = snapshot.categories.find((c) => c.id === categoryId);
  if (!cat) {
    throw new WalletValidationError(
      "category_not_found",
      `Category "${categoryId}" not found.`,
    );
  }
  if (cat.isArchived) {
    throw new WalletValidationError(
      "category_archived",
      `Category "${cat.name}" (${cat.id}) is archived and cannot be used.`,
    );
  }
  if (INCOME_TYPES.has(txType) && cat.kind !== "income") {
    throw new WalletValidationError(
      "category_kind_mismatch",
      `Category "${cat.name}" (${cat.id}) is an "${cat.kind}" category, which cannot be used for "${txType}" transactions (expected "income").`,
    );
  }
  if (EXPENSE_TYPES.has(txType) && cat.kind !== "expense") {
    throw new WalletValidationError(
      "category_kind_mismatch",
      `Category "${cat.name}" (${cat.id}) is an "${cat.kind}" category, which cannot be used for "${txType}" transactions (expected "expense").`,
    );
  }
  return cat.id;
}

function resolveCounterAmountMinor(
  snapshot: LedgerSnapshot,
  amountMinor: number,
  sourceCurrency: string,
  counterCurrency: string,
  explicitCounterMinor: unknown,
): number {
  if (explicitCounterMinor !== undefined && explicitCounterMinor !== null) {
    return assertPositiveInt(explicitCounterMinor, "counterAmountMinor");
  }
  const src = sourceCurrency.toUpperCase();
  const dst = counterCurrency.toUpperCase();
  if (src === dst) {
    return amountMinor;
  }
  const rate = rateBetween(snapshot, src, dst);
  if (rate == null || rate <= 0 || !Number.isFinite(rate)) {
    throw new WalletValidationError(
      "missing_fx_rate",
      `No exchange rate found between ${src} and ${dst}. Provide counterAmountMinor explicitly.`,
    );
  }
  const converted = convertMoneyMinor(
    snapshot,
    { amountMinor, currency: src },
    dst,
  ).amountMinor;
  if (!Number.isSafeInteger(converted) || converted <= 0) {
    throw new WalletValidationError(
      "invalid_amount",
      `Converted counterAmountMinor between ${src} and ${dst} must be positive. Provide counterAmountMinor explicitly.`,
    );
  }
  return converted;
}

function normalizeIdempotencyKey(
  input: Record<string, unknown>,
): string | null {
  const raw =
    input.idempotencyKey !== undefined ? input.idempotencyKey : input.externalRef;
  if (raw === undefined || raw === null) return null;
  if (typeof raw !== "string") {
    throw new WalletValidationError(
      "invalid_idempotency_key",
      "idempotencyKey / externalRef must be a non-empty string (max 128 chars).",
    );
  }
  const trimmed = raw.trim();
  if (!trimmed) return null;
  if (trimmed.length > 128) {
    throw new WalletValidationError(
      "invalid_idempotency_key",
      "idempotencyKey / externalRef must be at most 128 characters.",
    );
  }
  return trimmed;
}

export function applyCreateTransaction(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): { nextSnapshot: LedgerSnapshot; created: TransactionRecord; duplicate: boolean } {
  const idempotencyKey = normalizeIdempotencyKey(input);

  if (typeof input.type !== "string") {
    throw new WalletValidationError(
      "invalid_type",
      'type must be one of "expense", "income", "transfer", "adjustment", "card_payment".',
    );
  }
  const type = input.type.trim();
  if (!ALLOWED_CREATE_TX_TYPES.has(type)) {
    throw new WalletValidationError(
      "invalid_type",
      'type must be one of "expense", "income", "transfer", "adjustment", "card_payment".',
    );
  }
  let status = "cleared";
  if (input.status !== undefined) {
    if (typeof input.status !== "string") {
      throw new WalletValidationError(
        "invalid_status",
        'status must be "cleared" or "pending". Use create_planned_payment for recurring plans.',
      );
    }
    status = input.status.trim();
  }
  if (status !== "cleared" && status !== "pending") {
    throw new WalletValidationError(
      "invalid_status",
      'status must be "cleared" or "pending". Use create_planned_payment for recurring plans.',
    );
  }

  const account = assertActiveAccount(snapshot, input.accountId, "account");

  const amountMinor =
    type === "adjustment"
      ? assertNonZeroInt(input.amountMinor, "amountMinor")
      : assertPositiveInt(input.amountMinor, "amountMinor");

  const currency =
    input.currency !== undefined && input.currency !== null && input.currency !== ""
      ? assertCurrencyCode(input.currency, "currency")
      : account.currency.toUpperCase();

  if (idempotencyKey) {
    const existing = snapshot.transactions.find(
      (tx) => tx.externalRef === idempotencyKey && tx.status !== "void",
    );
    if (existing) {
      if (
        existing.type !== type ||
        existing.accountId !== account.id ||
        existing.amount.amountMinor !== amountMinor ||
        existing.amount.currency.toUpperCase() !== currency
      ) {
        throw new WalletValidationError(
          "idempotency_conflict",
          `idempotencyKey "${idempotencyKey}" is already used by a different transaction (${existing.id}).`,
        );
      }
      return {
        nextSnapshot: snapshot,
        created: existing,
        duplicate: true,
      };
    }
  }

  if (account.type !== "cash" && currency !== account.currency.toUpperCase()) {
    throw new WalletValidationError(
      "currency_mismatch",
      `Currency "${currency}" does not match account "${account.name}" currency "${account.currency.toUpperCase()}".`,
    );
  }

  let counterAccountId: string | null = null;
  let counterAmount: Money | null = null;
  if (type === "transfer" || type === "card_payment") {
    const counter = assertActiveAccount(
      snapshot,
      input.counterAccountId,
      "counter_account",
    );
    if (counter.id === account.id) {
      throw new WalletValidationError(
        "same_account_transfer",
        "Source and destination accounts must be different.",
      );
    }
    if (type === "card_payment" && counter.type !== "credit_card" && counter.type !== "card") {
      throw new WalletValidationError(
        "invalid_counter_account_type",
        `card_payment destination account "${counter.name}" must be a "credit_card" or "card" account (got "${counter.type}").`,
      );
    }
    counterAccountId = counter.id;
    const resolvedCounterMinor = resolveCounterAmountMinor(
      snapshot,
      amountMinor,
      currency,
      counter.currency,
      input.counterAmountMinor,
    );
    counterAmount = {
      amountMinor: resolvedCounterMinor,
      currency: counter.currency.toUpperCase(),
    };
  } else if (
    input.counterAccountId !== undefined &&
    input.counterAccountId !== null &&
    input.counterAccountId !== ""
  ) {
    throw new WalletValidationError(
      "counter_account_not_allowed",
      `counterAccountId is only allowed for "transfer" and "card_payment" transactions, not "${type}".`,
    );
  }
  if (
    type !== "transfer" &&
    type !== "card_payment" &&
    input.counterAmountMinor !== undefined &&
    input.counterAmountMinor !== null
  ) {
    throw new WalletValidationError(
      "counter_amount_not_allowed",
      `counterAmountMinor is only allowed for "transfer" and "card_payment" transactions, not "${type}".`,
    );
  }

  const categoryId = assertCategoryForType(snapshot, input.categoryId, type);
  const name = assertOptionalString(input.name, "name", MAX_NAME_LENGTH);
  const notes = assertOptionalString(input.notes, "notes", MAX_NOTES_LENGTH);
  const locationLabel = assertOptionalString(
    input.locationLabel,
    "locationLabel",
    MAX_LOCATION_LENGTH,
  );
  const tags = assertTags(input.tags);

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
    fxRate: computeFxRate(amount, counterAmount),
    originalFxRate: null,
    categoryId,
    occurredAt: assertIsoDate(input.occurredAt, now.toISOString(), "occurredAt"),
    locationLabel,
    paymentMethod: null,
    name,
    notes,
    importBatchId: null,
    recurrenceFrequency: null,
    recurrenceInterval: 1,
    recurrenceDaysOfWeek: null,
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: null,
    recurrenceLimit: null,
    attachments: [],
    tags,
    isReimbursable: assertOptionalBoolean(input.isReimbursable, "isReimbursable", false),
    isTaxDeductible: assertOptionalBoolean(input.isTaxDeductible, "isTaxDeductible", false),
    isExcludedFromReports: assertOptionalBoolean(
      input.isExcludedFromReports,
      "isExcludedFromReports",
      false,
    ),
    sourceConfidence: null,
    externalRef: idempotencyKey,
    originalTransactionId: null,
    postMode: null,
  };

  return {
    created,
    duplicate: false,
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
  const id = assertNonEmptyId(input.id, "id");
  const index = snapshot.transactions.findIndex((t) => t.id === id);
  if (index === -1) {
    throw new WalletValidationError("transaction_not_found", `Transaction "${id}" not found.`);
  }
  const existing = snapshot.transactions[index];

  let accountId = existing.accountId;
  if (input.accountId !== undefined && input.accountId !== existing.accountId) {
    const account = assertActiveAccount(snapshot, input.accountId, "account");
    if (
      account.type !== "cash" &&
      existing.amount.currency.toUpperCase() !== account.currency.toUpperCase()
    ) {
      throw new WalletValidationError(
        "currency_mismatch",
        `Transaction currency "${existing.amount.currency.toUpperCase()}" does not match target account "${account.name}" currency "${account.currency.toUpperCase()}".`,
      );
    }
    accountId = account.id;
  }

  let counterAccountId = existing.counterAccountId ?? null;
  let counterAccountChanged = false;
  const isTwoLegged =
    TRANSFER_TYPES.has(existing.type) ||
    existing.type === CARD_PAYMENT_TYPE ||
    existing.type === "loan_repayment";
  if (input.counterAccountId !== undefined) {
    if (!isTwoLegged) {
      if (input.counterAccountId !== null && input.counterAccountId !== "") {
        throw new WalletValidationError(
          "counter_account_not_allowed",
          `counterAccountId cannot be set on "${existing.type}" transactions.`,
        );
      }
    } else {
      const counterRole =
        existing.type === "loan_repayment" ? "loan" : "counter_account";
      const counter = assertActiveAccount(
        snapshot,
        input.counterAccountId,
        counterRole,
      );
      if (counter.id === accountId) {
        throw new WalletValidationError(
          "same_account_transfer",
          "Source and destination accounts must be different.",
        );
      }
      if (
        existing.type === CARD_PAYMENT_TYPE &&
        counter.type !== "credit_card" &&
        counter.type !== "card"
      ) {
        throw new WalletValidationError(
          "invalid_counter_account_type",
          `card_payment destination account "${counter.name}" must be a "credit_card" or "card" account.`,
        );
      }
      counterAccountChanged = counter.id !== existing.counterAccountId;
      counterAccountId = counter.id;
    }
  } else if (isTwoLegged && counterAccountId === accountId) {
    throw new WalletValidationError(
      "same_account_transfer",
      "Source and destination accounts must be different.",
    );
  }

  let amount = existing.amount;
  let amountChanged = false;
  if (input.amountMinor !== undefined) {
    const minor =
      existing.type === "adjustment"
        ? assertNonZeroInt(input.amountMinor, "amountMinor")
        : assertPositiveInt(input.amountMinor, "amountMinor");
    amount = { amountMinor: minor, currency: existing.amount.currency.toUpperCase() };
    amountChanged = minor !== existing.amount.amountMinor;
  }

  let counterAmount = existing.counterAmount ?? null;
  if (!isTwoLegged && input.counterAmountMinor !== undefined && input.counterAmountMinor !== null) {
    throw new WalletValidationError(
      "counter_amount_not_allowed",
      `counterAmountMinor is only allowed for two-legged transactions (transfer, card_payment, loan_repayment), not "${existing.type}".`,
    );
  }
  if (isTwoLegged && counterAccountId) {
    const counter = snapshot.accounts.find((a) => a.id === counterAccountId);
    const counterCurrency = (
      counter?.currency ??
      existing.counterAmount?.currency ??
      amount.currency
    ).toUpperCase();
    if (
      input.counterAmountMinor !== undefined ||
      amountChanged ||
      counterAccountChanged
    ) {
      const resolvedCounterMinor = resolveCounterAmountMinor(
        snapshot,
        Math.abs(amount.amountMinor),
        amount.currency,
        counterCurrency,
        input.counterAmountMinor,
      );
      counterAmount = { amountMinor: resolvedCounterMinor, currency: counterCurrency };
    }
  }

  let categoryId = existing.categoryId ?? null;
  if (input.categoryId !== undefined) {
    categoryId = assertCategoryForType(snapshot, input.categoryId, existing.type);
  }

  let nextStatus = existing.status;
  if (input.status !== undefined) {
    if (typeof input.status !== "string" || !ALLOWED_TX_STATUSES.has(input.status)) {
      throw new WalletValidationError(
        "invalid_status",
        `Invalid status "${String(input.status)}".`,
      );
    }
    if (existing.status === "void" && input.status !== "void") {
      throw new WalletValidationError(
        "invalid_status_transition",
        "Voided transactions cannot be reopened or changed to another status.",
      );
    }
    nextStatus = input.status;
  }

  const amountUnchanged =
    amount.amountMinor === existing.amount.amountMinor &&
    amount.currency.toUpperCase() === existing.amount.currency.toUpperCase() &&
    existing.baseAmount.currency.toUpperCase() ===
      snapshot.preferences.baseCurrency.toUpperCase();
  const baseAmount = amountUnchanged
    ? existing.baseAmount
    : convertMoneyMinor(snapshot, amount, snapshot.preferences.baseCurrency);
  const updated: TransactionRecord = {
    ...existing,
    accountId,
    counterAccountId,
    amount,
    baseAmount,
    counterAmount,
    fxRate: isTwoLegged
      ? computeFxRate(amount, counterAmount)
      : existing.fxRate ?? null,
    categoryId,
    status: nextStatus,
    occurredAt:
      input.occurredAt !== undefined
        ? assertIsoDate(input.occurredAt, existing.occurredAt, "occurredAt")
        : existing.occurredAt,
    name:
      input.name !== undefined
        ? assertOptionalString(input.name, "name", MAX_NAME_LENGTH)
        : existing.name ?? null,
    notes:
      input.notes !== undefined
        ? assertOptionalString(input.notes, "notes", MAX_NOTES_LENGTH)
        : existing.notes ?? null,
    locationLabel:
      input.locationLabel !== undefined
        ? assertOptionalString(input.locationLabel, "locationLabel", MAX_LOCATION_LENGTH)
        : existing.locationLabel ?? null,
    tags: input.tags !== undefined ? assertTags(input.tags) : existing.tags,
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
  idRaw: unknown,
): { nextSnapshot: LedgerSnapshot; deleted: TransactionRecord } {
  const id = assertNonEmptyId(idRaw, "id");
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

export interface DismissCaptureCandidateResult {
  id: string;
  status: "dismissed" | "already_dismissed" | "not_pending" | "not_found";
  previousStatus: string | null;
  pairedCandidateId: string | null;
}

export function applyDismissCaptureCandidates(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
): {
  nextSnapshot: LedgerSnapshot;
  results: DismissCaptureCandidateResult[];
  dismissedCount: number;
  alreadyDismissedCount: number;
} {
  if (!Array.isArray(input.candidateIds) || input.candidateIds.length === 0) {
    throw new WalletValidationError(
      "invalid_candidate_ids",
      "candidateIds must be a non-empty array of capture candidate IDs.",
    );
  }
  if (input.candidateIds.length > 200) {
    throw new WalletValidationError(
      "too_many_candidates",
      "dismiss_capture_candidates accepts at most 200 candidate IDs per call.",
    );
  }
  const requestedIds: string[] = [];
  const seen = new Set<string>();
  for (const raw of input.candidateIds) {
    const id = assertNonEmptyId(raw, "candidateIds[]");
    if (!seen.has(id)) {
      seen.add(id);
      requestedIds.push(id);
    }
  }
  const byId = new Map<string, Extra>();
  for (const candidate of snapshot.captureCandidates) {
    if (typeof candidate.id === "string") byId.set(candidate.id, candidate);
  }
  // Expand to paired candidates, mirroring the app: rejecting one leg of a
  // paired transfer rejects both.
  const targetIds = new Set<string>();
  for (const id of requestedIds) {
    targetIds.add(id);
    const paired = byId.get(id)?.pairedCandidateId;
    if (typeof paired === "string" && paired) targetIds.add(paired);
  }
  const dismissedIds = new Set<string>();
  const results: DismissCaptureCandidateResult[] = [];
  for (const id of targetIds) {
    const candidate = byId.get(id);
    if (!candidate) {
      // Only report not_found for IDs the caller actually asked for; a
      // dangling pairedCandidateId is not the caller's error.
      if (seen.has(id)) {
        results.push({ id, status: "not_found", previousStatus: null, pairedCandidateId: null });
      }
      continue;
    }
    const previousStatus =
      typeof candidate.status === "string" && candidate.status
        ? candidate.status.toLowerCase()
        : "pending";
    const pairedCandidateId =
      typeof candidate.pairedCandidateId === "string" && candidate.pairedCandidateId
        ? candidate.pairedCandidateId
        : null;
    if (previousStatus === "rejected") {
      results.push({ id, status: "already_dismissed", previousStatus, pairedCandidateId });
    } else if (previousStatus === "pending") {
      dismissedIds.add(id);
      results.push({ id, status: "dismissed", previousStatus, pairedCandidateId });
    } else {
      // Approved (or any other terminal) candidates are never touched.
      results.push({ id, status: "not_pending", previousStatus, pairedCandidateId });
    }
  }
  // Match the app exactly: dismissal is only the status change to
  // "rejected" (the app model has no dismissedAt/reason fields to preserve).
  const captureCandidates =
    dismissedIds.size === 0
      ? snapshot.captureCandidates
      : snapshot.captureCandidates.map((candidate) =>
          typeof candidate.id === "string" && dismissedIds.has(candidate.id)
            ? { ...candidate, status: "rejected" }
            : candidate,
        );
  return {
    nextSnapshot: { ...snapshot, captureCandidates },
    results,
    dismissedCount: results.filter((r) => r.status === "dismissed").length,
    alreadyDismissedCount: results.filter((r) => r.status === "already_dismissed").length,
  };
}

export function applyMergeTransactions(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
): { nextSnapshot: LedgerSnapshot; merged: TransactionRecord; mergedIds: string[] } {
  if (!Array.isArray(input.transactionIds)) {
    throw new WalletValidationError(
      "invalid_merge_ids",
      "transactionIds must be an array of at least 2 transaction IDs.",
    );
  }
  if (input.transactionIds.length > MAX_MERGE_TRANSACTIONS) {
    throw new WalletValidationError(
      "too_many_transactions",
      `merge_transactions accepts at most ${MAX_MERGE_TRANSACTIONS} transaction IDs per call.`,
    );
  }
  const seen = new Set<string>();
  const ids: string[] = [];
  for (const raw of input.transactionIds) {
    const id = assertNonEmptyId(raw, "transactionIds[]");
    if (seen.has(id)) {
      throw new WalletValidationError(
        "duplicate_transaction_ids",
        `Duplicate transaction ID "${id}" provided to merge_transactions.`,
      );
    }
    seen.add(id);
    ids.push(id);
  }
  if (ids.length < 2) {
    throw new WalletValidationError(
      "insufficient_transactions",
      "At least 2 distinct transactions are required to merge.",
    );
  }

  const byId = new Map(snapshot.transactions.map((t) => [t.id, t]));
  const targets: TransactionRecord[] = [];
  for (const id of ids) {
    const found = byId.get(id);
    if (!found) {
      throw new WalletValidationError(
        "transaction_not_found",
        `Transaction "${id}" not found.`,
      );
    }
    targets.push(found);
  }

  for (const tx of targets) {
    if (NON_MERGEABLE_TX_TYPES.has(tx.type)) {
      throw new WalletValidationError(
        "merge_type_not_allowed",
        `Transaction "${tx.id}" has type "${tx.type}", which cannot be merged.`,
      );
    }
    if (INACTIVE_TX_STATUSES.has(tx.status)) {
      throw new WalletValidationError(
        "merge_status_not_allowed",
        `Transaction "${tx.id}" has status "${tx.status}" and cannot be merged.`,
      );
    }
  }

  const firstAccountId = targets[0].accountId;
  if (!targets.every((t) => t.accountId === firstAccountId)) {
    throw new WalletValidationError(
      "merge_account_mismatch",
      "All transactions must belong to the same account to be merged.",
    );
  }
  assertActiveAccount(snapshot, firstAccountId, "account");

  const firstCurrency = targets[0].amount.currency.toUpperCase();
  if (!targets.every((t) => t.amount.currency.toUpperCase() === firstCurrency)) {
    throw new WalletValidationError(
      "merge_currency_mismatch",
      "All transactions must share the same currency to be merged.",
    );
  }

  targets.sort((a, b) => b.occurredAt.localeCompare(a.occurredAt));
  const latestTx = targets[0];

  const targetBaseCurrency = targets[0].baseAmount.currency.toUpperCase();
  for (const t of targets) {
    if (t.baseAmount.currency.toUpperCase() !== targetBaseCurrency) {
      throw new WalletValidationError(
        "mixed_base_currency",
        "Cannot merge transactions with different base currencies.",
      );
    }
  }
  const firstType = targets[0].type;
  const allSameType = targets.every((t) => t.type === firstType);

  let netDeltaMinor = 0;
  let netBaseDeltaMinor = 0;
  for (const t of targets) {
    const delta = sourceDelta(t);
    netDeltaMinor += delta;
    netBaseDeltaMinor +=
      delta >= 0 ? Math.abs(t.baseAmount.amountMinor) : -Math.abs(t.baseAmount.amountMinor);
  }

  const totalAmountMinor = allSameType
    ? targets.reduce((sum, t) => sum + t.amount.amountMinor, 0)
    : Math.abs(netDeltaMinor);
  if (!Number.isSafeInteger(totalAmountMinor)) {
    throw new WalletValidationError(
      "amount_overflow",
      "Merged transaction amount exceeds safe integer range.",
    );
  }
  if (totalAmountMinor === 0) {
    throw new WalletValidationError(
      "merge_zero_amount",
      "Merged transactions net to zero. Delete them individually or adjust amounts instead.",
    );
  }

  const mergedType = allSameType
    ? firstType
    : netDeltaMinor >= 0
      ? "income"
      : "expense";

  const baseSignDrifted =
    !allSameType &&
    ((netDeltaMinor > 0 && netBaseDeltaMinor < 0) ||
      (netDeltaMinor < 0 && netBaseDeltaMinor > 0));
  const totalBaseAmountMinor = baseSignDrifted
    ? convertMoneyMinor(
        snapshot,
        { amountMinor: totalAmountMinor, currency: targets[0].amount.currency },
        targetBaseCurrency,
      ).amountMinor
    : allSameType
      ? firstType === "adjustment"
        ? targets.reduce(
            (sum, t) =>
              sum +
              (t.amount.amountMinor >= 0
                ? Math.abs(t.baseAmount.amountMinor)
                : -Math.abs(t.baseAmount.amountMinor)),
            0,
          )
        : targets.reduce((sum, t) => sum + t.baseAmount.amountMinor, 0)
      : Math.abs(netBaseDeltaMinor);
  if (!Number.isSafeInteger(totalBaseAmountMinor)) {
    throw new WalletValidationError(
      "amount_overflow",
      "Merged base amount exceeds safe integer range.",
    );
  }

  let effectiveCategoryId: string | null = null;
  if (input.categoryId !== undefined) {
    effectiveCategoryId = assertCategoryForType(snapshot, input.categoryId, mergedType);
  } else {
    const firstCat = targets[0].categoryId ?? null;
    if (firstCat && targets.every((t) => (t.categoryId ?? null) === firstCat)) {
      const cat = snapshot.categories.find((c) => c.id === firstCat);
      if (cat && !cat.isArchived) {
        const compatible =
          (INCOME_TYPES.has(mergedType) && cat.kind === "income") ||
          (EXPENSE_TYPES.has(mergedType) && cat.kind === "expense") ||
          mergedType === "adjustment";
        if (compatible) {
          effectiveCategoryId = cat.id;
        }
      }
    }
    if (!effectiveCategoryId) {
      throw new WalletValidationError(
        "category_required",
        `Merged "${mergedType}" transaction requires a valid active categoryId. Provide categoryId explicitly.`,
      );
    }
  }

  const explicitName = assertOptionalString(input.name, "name", MAX_NAME_LENGTH);
  const effectiveName =
    explicitName ??
    targets.find((t) => t.name && t.name.trim().length > 0)?.name ??
    "Merged transaction";

  const explicitNotes = assertOptionalString(input.notes, "notes", MAX_NOTES_LENGTH);
  const effectiveNotes =
    explicitNotes ??
    `Merged from ${targets.length} transactions:\n${targets
      .map(
        (t) =>
          `• ${t.name ?? "Transaction"}: ${formatMoney(t.amount)} (${t.occurredAt.slice(0, 10)})`,
      )
      .join("\n")}`;

  const mergedTags: string[] = [];
  const tagSeen = new Set<string>();
  for (const t of targets) {
    for (const tag of t.tags) {
      const key = tag.trim().toLowerCase();
      if (key && !tagSeen.has(key) && mergedTags.length < MAX_TAGS) {
        tagSeen.add(key);
        mergedTags.push(tag.trim());
      }
    }
  }

  const uniqueNonNull = (values: Array<string | null | undefined>): string | null => {
    const set = new Set<string>();
    for (const v of values) {
      if (typeof v === "string" && v.trim()) set.add(v);
    }
    return set.size === 1 ? Array.from(set)[0] : null;
  };

  const merged: TransactionRecord = {
    id: `tx_mcp_${randomUUID()}`,
    type: mergedType,
    status: targets.some((t) => t.status === "cleared") ? "cleared" : latestTx.status,
    source: "mcp",
    accountId: firstAccountId,
    counterAccountId: null,
    amount: { amountMinor: totalAmountMinor, currency: firstCurrency },
    baseAmount: {
      amountMinor: totalBaseAmountMinor,
      currency: latestTx.baseAmount.currency.toUpperCase(),
    },
    counterAmount: null,
    originalAmount: null,
    fxRate: null,
    originalFxRate: null,
    categoryId: effectiveCategoryId,
    occurredAt: latestTx.occurredAt,
    locationLabel: latestTx.locationLabel ?? null,
    paymentMethod: null,
    name: effectiveName,
    notes: effectiveNotes,
    importBatchId: null,
    recurrenceFrequency: null,
    recurrenceInterval: 1,
    recurrenceDaysOfWeek: null,
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: null,
    recurrenceLimit: null,
    attachments: targets.flatMap((t) => t.attachments),
    tags: mergedTags,
    isReimbursable: targets.some((t) => t.isReimbursable),
    isTaxDeductible: targets.some((t) => t.isTaxDeductible),
    isExcludedFromReports: targets.every((t) => t.isExcludedFromReports),
    sourceConfidence: null,
    externalRef: uniqueNonNull(targets.map((t) => t.externalRef)),
    originalTransactionId: uniqueNonNull(targets.map((t) => t.originalTransactionId)),
    postMode: null,
  };

  const remaining = snapshot.transactions.filter((t) => !seen.has(t.id));
  return {
    merged,
    mergedIds: ids,
    nextSnapshot: {
      ...snapshot,
      transactions: [merged, ...remaining],
    },
  };
}

export function applyCreatePlannedPayment(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): { nextSnapshot: LedgerSnapshot; created: TransactionRecord } {
  if (input.recurrenceFrequency !== undefined && typeof input.recurrenceFrequency !== "string") {
    throw new WalletValidationError(
      "invalid_frequency",
      'recurrenceFrequency must be "daily", "weekly", "monthly", or "yearly".',
    );
  }
  const frequency =
    typeof input.recurrenceFrequency === "string"
      ? input.recurrenceFrequency.trim()
      : "monthly";
  if (!ALLOWED_RECURRENCE_FREQUENCIES.has(frequency)) {
    throw new WalletValidationError(
      "invalid_frequency",
      'recurrenceFrequency must be "daily", "weekly", "monthly", or "yearly".',
    );
  }
  const interval =
    input.recurrenceInterval !== undefined
      ? assertPositiveInt(input.recurrenceInterval, "recurrenceInterval")
      : 1;
  if (
    input.status !== undefined &&
    input.status !== "scheduled" &&
    input.status !== "paused"
  ) {
    throw new WalletValidationError(
      "invalid_status",
      'Planned payment status must be "scheduled" or "paused".',
    );
  }
  if (
    input.postMode !== undefined &&
    input.postMode !== "auto" &&
    input.postMode !== "manual"
  ) {
    throw new WalletValidationError(
      "invalid_post_mode",
      'postMode must be "auto" or "manual".',
    );
  }
  const status = input.status === "paused" ? "paused" : "scheduled";
  const baseResult = applyCreateTransaction(
    snapshot,
    { ...input, status: "cleared" },
    now,
  );
  if (baseResult.duplicate) {
    throw new WalletValidationError(
      "duplicate_idempotency_key",
      "idempotencyKey/externalRef already matches an existing transaction and cannot be used to clone a planned payment.",
    );
  }
  const created: TransactionRecord = {
    ...baseResult.created,
    id: `plan_mcp_${randomUUID()}`,
    status,
    recurrenceFrequency: frequency,
    recurrenceInterval: interval,
    recurrenceEndDate:
      input.recurrenceEndDate != null
        ? assertIsoDate(input.recurrenceEndDate, undefined, "recurrenceEndDate")
        : null,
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
  const loan = assertActiveAccount(snapshot, input.loanAccountId, "loan");
  const sourceAccountId =
    typeof input.sourceAccountId === "string" && input.sourceAccountId.trim()
      ? input.sourceAccountId.trim()
      : loan.loanDetails?.repaymentSourceAccountId ?? "";
  const source = assertActiveAccount(snapshot, sourceAccountId, "source_account");
  if (source.id === loan.id) {
    throw new WalletValidationError(
      "same_account_repayment",
      "Repayment source account cannot be the loan itself.",
    );
  }

  const amountMinor = assertPositiveInt(input.amountMinor, "amountMinor");
  const counterMinor = resolveCounterAmountMinor(
    snapshot,
    amountMinor,
    source.currency,
    loan.currency,
    input.counterAmountMinor,
  );

  const name =
    assertOptionalString(input.name, "name", MAX_NAME_LENGTH) ??
    `Repayment · ${loan.name}`;
  const notes = assertOptionalString(input.notes, "notes", MAX_NOTES_LENGTH);

  const amount: Money = { amountMinor, currency: source.currency.toUpperCase() };
  const counterAmount: Money = {
    amountMinor: counterMinor,
    currency: loan.currency.toUpperCase(),
  };
  // A lent loan is a receivable: the borrower's repayment moves money out of
  // the loan into the receiving account, so it is a transfer from the loan.
  const lent = isLentLoan(loan);
  const recordAmount = lent ? counterAmount : amount;
  const recordCounterAmount = lent ? amount : counterAmount;
  const repayment: TransactionRecord = {
    id: `tx_loan_${randomUUID()}`,
    type: lent ? "transfer" : "loan_repayment",
    status: "cleared",
    source: "mcp",
    accountId: lent ? loan.id : source.id,
    counterAccountId: lent ? source.id : loan.id,
    amount: recordAmount,
    baseAmount: convertMoneyMinor(
      snapshot,
      recordAmount,
      snapshot.preferences.baseCurrency,
    ),
    counterAmount: recordCounterAmount,
    originalAmount: null,
    fxRate: computeFxRate(recordAmount, recordCounterAmount),
    originalFxRate: null,
    categoryId: null,
    occurredAt: assertIsoDate(input.occurredAt, now.toISOString(), "occurredAt"),
    locationLabel: null,
    paymentMethod: null,
    name,
    notes,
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
  if (typeof input.type !== "string") {
    throw new WalletValidationError(
      "invalid_account_type",
      `Account type is required and must be one of: ${Array.from(ALLOWED_ACCOUNT_TYPES).join(", ")}.`,
    );
  }
  const type = input.type.trim();
  if (!ALLOWED_ACCOUNT_TYPES.has(type)) {
    throw new WalletValidationError("invalid_account_type", `Unsupported account type "${type}".`);
  }
  const currency =
    input.currency !== undefined && input.currency !== null && input.currency !== ""
      ? assertCurrencyCode(input.currency, "currency")
      : snapshot.preferences.baseCurrency.toUpperCase();
  const openingBalanceMinor =
    input.openingBalanceMinor === undefined
      ? 0
      : typeof input.openingBalanceMinor === "number" &&
          Number.isSafeInteger(input.openingBalanceMinor)
        ? input.openingBalanceMinor
        : (() => {
            throw new WalletValidationError(
              "invalid_amount",
              "openingBalanceMinor must be a safe integer in minor units.",
            );
          })();

  let creditLimit: Money | null = null;
  if (input.creditLimitMinor !== undefined && input.creditLimitMinor !== null) {
    creditLimit = {
      amountMinor: assertNonNegativeInt(input.creditLimitMinor, "creditLimitMinor"),
      currency,
    };
  }

  let interestRatePercent: number | null = null;
  if (input.interestRatePercent !== undefined && input.interestRatePercent !== null) {
    if (
      typeof input.interestRatePercent !== "number" ||
      !Number.isFinite(input.interestRatePercent) ||
      input.interestRatePercent < 0 ||
      input.interestRatePercent > 100
    ) {
      throw new WalletValidationError(
        "invalid_interest_rate",
        "interestRatePercent must be a finite number between 0 and 100.",
      );
    }
    interestRatePercent = input.interestRatePercent;
  }

  let repaymentSourceAccountId: string | null = null;
  if (
    input.repaymentSourceAccountId !== undefined &&
    input.repaymentSourceAccountId !== null &&
    input.repaymentSourceAccountId !== ""
  ) {
    const src = assertActiveAccount(
      snapshot,
      input.repaymentSourceAccountId,
      "source_account",
    );
    repaymentSourceAccountId = src.id;
  }

  const isLoan = type === "loan" || type === "overdraft";
  const rawLoanKind =
    input.loanKind === undefined || input.loanKind === null
      ? "borrowed"
      : (assertOptionalString(input.loanKind, "loanKind", 20) ?? "borrowed").toLowerCase();
  if (isLoan && !(MCP_LOAN_KINDS as readonly string[]).includes(rawLoanKind)) {
    throw new WalletValidationError(
      "invalid_loan_kind",
      'loanKind must be "borrowed" or "lent".',
    );
  }
  const principalMinor = isLoan
    ? rawLoanKind === "lent"
      ? Math.abs(openingBalanceMinor)
      : -Math.abs(openingBalanceMinor)
    : openingBalanceMinor;
  const created: Account = {
    id: `acc_mcp_${randomUUID()}`,
    name,
    type,
    currency,
    openingBalance: { amountMinor: principalMinor, currency },
    ...(type === "cash"
      ? { openingBalances: [{ amountMinor: principalMinor, currency }] }
      : {}),
    institution: assertOptionalString(
      input.institution,
      "institution",
      MAX_INSTITUTION_LENGTH,
    ),
    groupName: assertOptionalString(input.groupName, "groupName", 60),
    loanDetails: isLoan
      ? {
          loanKind: rawLoanKind,
          principal: { amountMinor: Math.abs(principalMinor), currency },
          interestRatePercent,
          repaymentSourceAccountId,
          recurrenceFrequency: "monthly",
          recurrenceInterval: 1,
        }
      : null,
    includeInTotals: assertOptionalBoolean(input.includeInTotals, "includeInTotals", true),
    includeInReports: assertOptionalBoolean(input.includeInReports, "includeInReports", true),
    includeInNetWorth: assertOptionalBoolean(
      input.includeInNetWorth,
      "includeInNetWorth",
      true,
    ),
    showOnHome: assertOptionalBoolean(input.showOnHome, "showOnHome", true),
    isArchived: false,
    isDeleted: false,
    sortOrder: snapshot.accounts.length,
    creditLimit,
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
  const id = assertNonEmptyId(input.id, "id");
  const index = snapshot.accounts.findIndex((a) => a.id === id && !a.isDeleted);
  if (index === -1) {
    throw new WalletValidationError("account_not_found", `Active account "${id}" not found.`);
  }
  const existing = snapshot.accounts[index];

  let nextName = existing.name;
  if (input.name !== undefined) {
    const trimmed = typeof input.name === "string" ? input.name.trim() : "";
    if (!trimmed || trimmed.length > 60) {
      throw new WalletValidationError(
        "invalid_name",
        "Account name must be 1 to 60 characters.",
      );
    }
    nextName = trimmed;
  }

  const updated: Account = {
    ...existing,
    name: nextName,
    ...(input.institution !== undefined
      ? {
          institution: assertOptionalString(
            input.institution,
            "institution",
            MAX_INSTITUTION_LENGTH,
          ),
        }
      : {}),
    ...(input.showOnHome !== undefined
      ? { showOnHome: assertOptionalBoolean(input.showOnHome, "showOnHome", existing.showOnHome) }
      : {}),
    ...(input.isArchived !== undefined
      ? { isArchived: assertOptionalBoolean(input.isArchived, "isArchived", existing.isArchived) }
      : {}),
    ...(input.includeInTotals !== undefined
      ? {
          includeInTotals: assertOptionalBoolean(
            input.includeInTotals,
            "includeInTotals",
            existing.includeInTotals,
          ),
        }
      : {}),
    ...(input.includeInReports !== undefined
      ? {
          includeInReports: assertOptionalBoolean(
            input.includeInReports,
            "includeInReports",
            existing.includeInReports,
          ),
        }
      : {}),
    ...(input.includeInNetWorth !== undefined
      ? {
          includeInNetWorth: assertOptionalBoolean(
            input.includeInNetWorth,
            "includeInNetWorth",
            existing.includeInNetWorth,
          ),
        }
      : {}),
  };
  const accounts = [...snapshot.accounts];
  accounts[index] = updated;
  const transactions =
    !existing.isArchived && updated.isArchived
      ? snapshot.transactions.map((tx) =>
          tx.status === "scheduled" &&
          (tx.accountId === updated.id || tx.counterAccountId === updated.id)
            ? { ...tx, status: "paused" }
            : tx,
        )
      : snapshot.transactions;
  return { updated, nextSnapshot: { ...snapshot, accounts, transactions } };
}

/** Mirrors Flutter `_recurrenceAnchorDay`: the plan's explicit day of month, else its own day. */
function recurrenceAnchorDay(plan: TransactionRecord): number {
  const day = plan.recurrenceDaysOfMonth?.[0];
  if (typeof day === "number") {
    if (day === -1 || day >= 32) return 31;
    if (day >= 1) return Math.trunc(day);
  }
  return wallClockDate(plan.occurredAt).getUTCDate();
}

/**
 * Mirrors Flutter `anchoredRecurrenceDaysOfMonth`: once a monthly/yearly
 * plan's cursor moves, persist a 29th-31st anchor so a short month's clamp
 * does not stick (31 -> Feb 28 -> Mar 31, not Mar 28).
 */
function anchoredRecurrenceDaysOfMonth(plan: TransactionRecord): number[] | null | undefined {
  const days = plan.recurrenceDaysOfMonth;
  if (days && days.length > 0) return days;
  const frequency = (plan.recurrenceFrequency ?? "monthly").toLowerCase();
  const day = wallClockDate(plan.occurredAt).getUTCDate();
  if ((frequency === "monthly" || frequency === "yearly") && day >= 29) return [day];
  return days;
}

function advanceRecurrenceIsoDate(
  iso: string,
  frequency: string | null | undefined,
  interval: number,
  anchorDay?: number,
): string {
  const base = wallClockDate(iso);
  if (!Number.isFinite(base.getTime())) {
    return new Date().toISOString();
  }
  const step = Math.max(1, Math.trunc(interval || 1));
  const next = new Date(base.getTime());
  switch (frequency) {
    case "daily":
      next.setUTCDate(next.getUTCDate() + step);
      break;
    case "weekly":
      next.setUTCDate(next.getUTCDate() + 7 * step);
      break;
    case "yearly": {
      const targetDay = anchorDay ?? next.getUTCDate();
      next.setUTCDate(1);
      next.setUTCFullYear(next.getUTCFullYear() + step);
      const lastDay = new Date(
        Date.UTC(next.getUTCFullYear(), next.getUTCMonth() + 1, 0),
      ).getUTCDate();
      next.setUTCDate(Math.min(targetDay, lastDay));
      break;
    }
    case "monthly":
    default: {
      const targetDay = anchorDay ?? next.getUTCDate();
      next.setUTCDate(1);
      next.setUTCMonth(next.getUTCMonth() + step);
      const lastDay = new Date(
        Date.UTC(next.getUTCFullYear(), next.getUTCMonth() + 1, 0),
      ).getUTCDate();
      next.setUTCDate(Math.min(targetDay, lastDay));
      break;
    }
  }
  const result = next.toISOString();
  return ZONELESS_DATE_TIME_RE.test(iso) ? result.slice(0, -1) : result;
}

export function applyRecordPlannedPaymentOccurrence(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): {
  nextSnapshot: LedgerSnapshot;
  occurrence: TransactionRecord;
  plan: TransactionRecord;
  duplicate: boolean;
} {
  const planId = assertNonEmptyId(input.planId, "planId");
  const planIndex = snapshot.transactions.findIndex((tx) => tx.id === planId);
  if (planIndex === -1) {
    throw new WalletValidationError(
      "plan_not_found",
      `Planned payment "${planId}" not found.`,
    );
  }
  const plan = snapshot.transactions[planIndex];
  if (plan.status !== "scheduled" && plan.status !== "paused") {
    throw new WalletValidationError(
      "not_a_planned_payment",
      `Transaction "${planId}" has status "${plan.status}" and is not an active planned payment.`,
    );
  }

  const occurredAt = assertIsoDate(
    input.occurredAt,
    plan.occurredAt || now.toISOString(),
    "occurredAt",
  );
  const cycleDay = occurredAt.slice(0, 10);
  const idempotencyKey =
    normalizeIdempotencyKey(input) ?? `plan:${plan.id}:${cycleDay}`;

  const amountMinor =
    input.amountMinor !== undefined && input.amountMinor !== null
      ? assertPositiveInt(input.amountMinor, "amountMinor")
      : plan.amount.amountMinor;

  const existing = snapshot.transactions.find(
    (tx) => tx.externalRef === idempotencyKey && tx.status !== "void",
  );
  if (existing) {
    if (
      existing.originalTransactionId !== plan.id ||
      existing.type !== plan.type ||
      existing.accountId !== plan.accountId ||
      existing.amount.amountMinor !== amountMinor
    ) {
      throw new WalletValidationError(
        "idempotency_conflict",
        `idempotencyKey "${idempotencyKey}" is already used by a different transaction (${existing.id}).`,
      );
    }
    return {
      nextSnapshot: snapshot,
      occurrence: existing,
      plan,
      duplicate: true,
    };
  }

  const sourceAccount = assertActiveAccount(snapshot, plan.accountId, "account");
  const isTwoLegged =
    TRANSFER_TYPES.has(plan.type) ||
    plan.type === CARD_PAYMENT_TYPE ||
    plan.type === "loan_repayment";
  let counterAccount: Account | null = null;
  if (plan.counterAccountId) {
    const counterRole = plan.type === "loan_repayment" ? "loan" : "counter_account";
    counterAccount = assertActiveAccount(snapshot, plan.counterAccountId, counterRole);
    if (counterAccount.id === sourceAccount.id) {
      throw new WalletValidationError(
        "same_account_transfer",
        "Source and destination accounts must be different.",
      );
    }
  }
  assertCategoryForType(snapshot, plan.categoryId, plan.type);

  const hasCounterOverride =
    input.counterAmountMinor !== undefined && input.counterAmountMinor !== null;
  const counterCurrency = (
    counterAccount?.currency ??
    plan.counterAmount?.currency ??
    plan.amount.currency
  ).toUpperCase();
  const sameCurrency = plan.amount.currency.toUpperCase() === counterCurrency;

  if (
    hasCounterOverride &&
    (!isTwoLegged || !counterAccount || (plan.counterAmount == null && sameCurrency))
  ) {
    throw new WalletValidationError(
      "counter_amount_not_allowed",
      `counterAmountMinor is not allowed for this planned payment ("${plan.type}").`,
    );
  }

  const amountOverridden =
    input.amountMinor !== undefined &&
    input.amountMinor !== null &&
    amountMinor !== plan.amount.amountMinor;
  if (isTwoLegged && !sameCurrency && amountOverridden && !hasCounterOverride) {
    throw new WalletValidationError(
      "counter_amount_required",
      "amountMinor was overridden on a cross-currency planned payment. Provide counterAmountMinor explicitly so fxRate stays accurate.",
    );
  }

  const amount: Money = { amountMinor, currency: plan.amount.currency };
  let counterAmount: Money | null = null;
  if (isTwoLegged && counterAccount) {
    if (hasCounterOverride) {
      counterAmount = {
        amountMinor: assertPositiveInt(input.counterAmountMinor, "counterAmountMinor"),
        currency: counterCurrency,
      };
    } else if (plan.counterAmount != null) {
      counterAmount = {
        amountMinor:
          sameCurrency && amountOverridden
            ? amountMinor
            : plan.counterAmount.amountMinor,
        currency: plan.counterAmount.currency,
      };
    } else if (!sameCurrency) {
      throw new WalletValidationError(
        "missing_counter_amount",
        `Cross-currency plan (${plan.amount.currency} -> ${counterCurrency}) requires counterAmountMinor.`,
      );
    }
  }

  const occurrence: TransactionRecord = {
    id: `tx_plan_${randomUUID()}`,
    type: plan.type,
    status: "cleared",
    source: "mcp",
    accountId: plan.accountId,
    counterAccountId: plan.counterAccountId ?? null,
    amount,
    baseAmount: convertMoneyMinor(
      snapshot,
      amount,
      snapshot.preferences.baseCurrency,
    ),
    counterAmount,
    originalAmount: null,
    fxRate: computeFxRate(amount, counterAmount),
    originalFxRate: null,
    categoryId: plan.categoryId ?? null,
    occurredAt,
    locationLabel: plan.locationLabel ?? null,
    paymentMethod: plan.paymentMethod ?? null,
    name:
      input.name !== undefined
        ? assertOptionalString(input.name, "name", MAX_NAME_LENGTH)
        : plan.name ?? null,
    notes:
      input.notes !== undefined
        ? assertOptionalString(input.notes, "notes", MAX_NOTES_LENGTH)
        : plan.notes ?? null,
    importBatchId: null,
    recurrenceFrequency: null,
    recurrenceInterval: 1,
    recurrenceDaysOfWeek: null,
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: null,
    recurrenceLimit: null,
    attachments: [],
    tags: [...plan.tags],
    isReimbursable: plan.isReimbursable,
    isTaxDeductible: plan.isTaxDeductible,
    isExcludedFromReports: plan.isExcludedFromReports,
    sourceConfidence: null,
    externalRef: idempotencyKey,
    originalTransactionId: plan.id,
    postMode: null,
  };

  const advanceSchedule = assertOptionalBoolean(
    input.advanceSchedule,
    "advanceSchedule",
    true,
  );
  let updatedPlan = plan;
  if (advanceSchedule) {
    const nextDue = advanceRecurrenceIsoDate(
      plan.occurredAt,
      plan.recurrenceFrequency,
      plan.recurrenceInterval,
      recurrenceAnchorDay(plan),
    );
    const pastEndDate =
      plan.recurrenceEndDate != null &&
      Date.parse(nextDue) > Date.parse(plan.recurrenceEndDate);
    const priorOccurrences =
      snapshot.transactions.filter(
        (tx) =>
          tx.originalTransactionId === plan.id &&
          !INACTIVE_TX_STATUSES.has(tx.status),
      ).length + 1;
    const hitLimit =
      plan.recurrenceLimit != null && priorOccurrences >= plan.recurrenceLimit;

    updatedPlan = {
      ...plan,
      occurredAt: pastEndDate || hitLimit ? plan.occurredAt : nextDue,
      status: pastEndDate || hitLimit ? "finished" : plan.status,
      ...(pastEndDate || hitLimit ||
      anchoredRecurrenceDaysOfMonth(plan) === plan.recurrenceDaysOfMonth
        ? {}
        : { recurrenceDaysOfMonth: anchoredRecurrenceDaysOfMonth(plan) }),
    };
  }

  const nextTransactions = [...snapshot.transactions];
  nextTransactions[planIndex] = updatedPlan;
  nextTransactions.push(occurrence);

  return {
    nextSnapshot: { ...snapshot, transactions: nextTransactions },
    occurrence,
    plan: updatedPlan,
    duplicate: false,
  };
}

export interface BulkCreateItemResult {
  index: number;
  status: "created" | "duplicate" | "error";
  transaction?: TransactionRecord;
  error?: string;
  message?: string;
}

export function applyCreateTransactionsBulk(
  snapshot: LedgerSnapshot,
  input: Record<string, unknown>,
  now: Date = new Date(),
): {
  nextSnapshot: LedgerSnapshot;
  results: BulkCreateItemResult[];
  createdCount: number;
  duplicateCount: number;
  errorCount: number;
} {
  if (!Array.isArray(input.items) || input.items.length === 0) {
    throw new WalletValidationError(
      "invalid_items",
      "items must be a non-empty array of transaction objects (1 to 100 items).",
    );
  }
  if (input.items.length > 100) {
    throw new WalletValidationError(
      "too_many_items",
      "create_transactions accepts at most 100 items per batch.",
    );
  }
  const atomic = assertOptionalBoolean(input.atomic, "atomic", false);
  let working = snapshot;
  const results: BulkCreateItemResult[] = [];
  let createdCount = 0;
  let duplicateCount = 0;
  let errorCount = 0;

  for (let i = 0; i < input.items.length; i++) {
    const rawItem = input.items[i];
    if (!rawItem || typeof rawItem !== "object" || Array.isArray(rawItem)) {
      const err = new WalletValidationError(
        "invalid_item",
        `items[${i}] must be a transaction object.`,
      );
      if (atomic) throw err;
      errorCount++;
      results.push({ index: i, status: "error", error: err.code, message: err.message });
      continue;
    }
    const itemRecord = rawItem as Record<string, unknown>;
    const unknownKeys = Object.keys(itemRecord).filter(
      (k) => DANGEROUS_KEYS.has(k) || !ALLOWED_CREATE_TX_FIELDS.has(k),
    );
    if (unknownKeys.length > 0) {
      const err = new WalletValidationError(
        "unknown_fields",
        `Unknown or disallowed field(s) in items[${i}]: ${unknownKeys.join(", ")}.`,
      );
      if (atomic) throw err;
      errorCount++;
      results.push({ index: i, status: "error", error: err.code, message: err.message });
      continue;
    }
    try {
      const { nextSnapshot, created, duplicate } = applyCreateTransaction(
        working,
        itemRecord,
        now,
      );
      working = nextSnapshot;
      if (duplicate) {
        duplicateCount++;
        results.push({ index: i, status: "duplicate", transaction: created });
      } else {
        createdCount++;
        results.push({ index: i, status: "created", transaction: created });
      }
    } catch (error) {
      if (atomic) throw error;
      if (error instanceof WalletValidationError) {
        errorCount++;
        results.push({
          index: i,
          status: "error",
          error: error.code,
          message: error.message,
        });
      } else {
        throw error;
      }
    }
  }

  return {
    nextSnapshot: working,
    results,
    createdCount,
    duplicateCount,
    errorCount,
  };
}
