import { test } from "node:test";
import assert from "node:assert/strict";

import {
  MCP_RESOURCES,
  executeToolCall,
  handleRestApiRequest,
  readMcpResource,
} from "../lib/src/mcp-server.js";
import {
  CANARY,
  READ_TOOL_ARGS,
  REST_ROUTES,
  WRITE_TOOL_CASES,
  authFor,
  createRecordingGateway,
  richWalletJson,
} from "./support/rich-wallet.mjs";

function assertPrivate(response, label) {
  const text = typeof response === "string" ? response : JSON.stringify(response);
  const at = text.indexOf(CANARY);
  assert.equal(at, -1, `${label} leaked: ${text.slice(Math.max(0, at - 60), at + 60)}`);
  assert.ok(!text.includes("encryptedDetails"), `${label} exposes encryptedDetails`);
  assert.ok(!text.includes("4111111111111111"), `${label} exposes an account number`);
}

test("the privacy fixture really stores canaries on every record kind", () => {
  const wallet = createRecordingGateway().wallet();
  for (const row of [...wallet.accounts, ...wallet.transactions]) {
    assert.ok(JSON.stringify(row).includes(CANARY), row.id);
  }
  for (const key of ["futureRootField", "syncSettings", "preferences", "captureCandidates", "importBatches"]) {
    assert.ok(JSON.stringify(wallet[key]).includes(CANARY), key);
  }
});

test("no read tool, resource or REST GET reveals private or unmodelled wallet data", async () => {
  const gateway = createRecordingGateway();
  const auth = authFor("write");
  for (const [name, args] of Object.entries(READ_TOOL_ARGS)) {
    const { payload } = await executeToolCall(gateway, auth, name, args);
    assert.ok(Object.keys(payload).length > 1, `${name} returned nothing to check`);
    assertPrivate(payload, name);
  }
  for (const { uri } of MCP_RESOURCES) {
    assertPrivate((await readMcpResource(gateway, auth, uri)).text, uri);
  }
  for (const route of REST_ROUTES.reads) {
    const { status, body } = await handleRestApiRequest(route, gateway, auth);
    assert.equal(status, 200, route.path);
    assertPrivate(body, route.path);
  }
});

test("reading each account, including archived and deleted ones, hides its encrypted details", async () => {
  const gateway = createRecordingGateway();
  for (const { id } of richWalletJson().accounts) {
    const { payload } = await executeToolCall(gateway, authFor("read"), "get_account_balance", {
      accountId: id,
      recentLimit: 50,
    });
    assert.equal(payload.account.id, id);
    assert.equal(payload.account.hasEncryptedDetails, true);
    assertPrivate(payload, id);
  }
});

test("write responses and their error messages never echo private data", async () => {
  for (const [name, { args }] of Object.entries(WRITE_TOOL_CASES)) {
    const { payload } = await executeToolCall(createRecordingGateway(), authFor("write"), name, args);
    assertPrivate(payload, name);
  }
  for (const [name, args] of [
    ["create_transaction", { ...WRITE_TOOL_CASES.create_transaction.args, accountId: "archived" }],
    ["update_account", { id: "deleted", name: "x" }],
    ["update_transaction", { id: "voided", status: "cleared" }],
    ["merge_transactions", { transactionIds: ["utc", "move"] }],
  ]) {
    const { isError, payload } = await executeToolCall(
      createRecordingGateway(),
      authFor("write"),
      name,
      args,
    );
    assert.equal(isError, true, name);
    assertPrivate(payload, `${name} error`);
  }
});

test("search and account matching cannot be used to probe hidden values", async () => {
  const gateway = createRecordingGateway();
  for (const search of [CANARY, "iban", "4111111111111111"]) {
    const { payload } = await executeToolCall(gateway, authFor("read"), "list_transactions", { search });
    assert.equal(payload.totalMatches, 0, search);
  }
  // Every account hides a number ending 1111; only checking declares accountLast4.
  const { payload } = await executeToolCall(gateway, authFor("read"), "match_account", {
    last4: "1111",
    includeArchived: true,
  });
  assert.deepEqual(payload.matches.map((match) => match.id), ["checking"]);
});
