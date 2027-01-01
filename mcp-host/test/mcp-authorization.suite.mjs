import { test } from "node:test";
import assert from "node:assert/strict";

import {
  MCP_RESOURCES,
  MCP_TOOLS,
  executeToolCall,
  handleJsonRpcMessage,
  handleRestApiRequest,
} from "../lib/src/mcp-server.js";
import { knownIssue } from "./support/known-issue.mjs";
import {
  READ_TOOL_ARGS,
  REST_ROUTES,
  WRITE_TOOL_CASES,
  authFor,
  createRecordingGateway,
} from "./support/rich-wallet.mjs";

const rpc = (method, params) => ({ jsonrpc: "2.0", id: 1, method, params });

function assertUntouched(gateway, bytes, label) {
  assert.equal(gateway.saves, 0, `${label} must not save`);
  assert.equal(gateway.bytes(), bytes, `${label} must leave the wallet byte-for-byte unchanged`);
}

test("every advertised MCP tool is classified as read or write in the test matrix", async () => {
  const listed = await handleJsonRpcMessage(
    rpc("tools/list"),
    createRecordingGateway(),
    authFor("read"),
  );
  const names = listed.result.tools.map((tool) => tool.name);
  assert.deepEqual(names, MCP_TOOLS.map((tool) => tool.name));

  const classified = [...Object.keys(READ_TOOL_ARGS), ...Object.keys(WRITE_TOOL_CASES)];
  assert.deepEqual(
    names.filter((name) => !classified.includes(name)),
    [],
    "New MCP tool: add it to READ_TOOL_ARGS or WRITE_TOOL_CASES in test/support/rich-wallet.mjs so its authorization, privacy and isolation are checked.",
  );
  assert.deepEqual(
    classified.filter((name) => !names.includes(name)),
    [],
    "Remove retired tools from test/support/rich-wallet.mjs.",
  );

  for (const { name, annotations } of listed.result.tools) {
    const expected = Object.hasOwn(WRITE_TOOL_CASES, name) ? "write" : "read";
    assert.equal(MCP_TOOLS.find((tool) => tool.name === name).scope, expected, `${name} scope`);
    assert.equal(annotations.readOnlyHint, expected === "read", `${name} readOnlyHint`);
  }
});

test("REST matrix reaches every tool except list_exchange_rates", () => {
  const reached = [...REST_ROUTES.reads, ...REST_ROUTES.writes].map((r) => r.tool).filter(Boolean);
  assert.deepEqual(
    MCP_TOOLS.map((tool) => tool.name).filter((name) => !reached.includes(name)),
    ["list_exchange_rates"],
  );
});

for (const [name, { args }] of Object.entries(WRITE_TOOL_CASES)) {
  test(`read-only token cannot run ${name}`, async () => {
    const gateway = createRecordingGateway();
    const before = gateway.bytes();
    const refused = await handleJsonRpcMessage(
      rpc("tools/call", { name, arguments: args }),
      gateway,
      authFor("read"),
    );
    assert.equal(refused.result.isError, true);
    assert.equal(refused.result.structuredContent.error, "insufficient_scope");
    assert.equal(gateway.mutations, 0, "the gateway must not even be asked to save");
    assertUntouched(gateway, before, name);

    // The same arguments succeed with a write token, so scope caused the refusal.
    const allowed = await executeToolCall(gateway, authFor("write"), name, args);
    assert.equal(allowed.isError, undefined, JSON.stringify(allowed.payload));
    assert.equal(gateway.saves, 1);
    assert.notEqual(gateway.bytes(), before);
  });
}

for (const [name, args] of Object.entries(READ_TOOL_ARGS)) {
  test(`read-only token can run ${name} without saving`, async () => {
    const gateway = createRecordingGateway();
    const before = gateway.bytes();
    const answers = [];
    for (const scope of ["read", "write"]) {
      const { isError, payload } = await executeToolCall(gateway, authFor(scope), name, args);
      assert.equal(isError, undefined, JSON.stringify(payload));
      assert.equal(payload.hasCloudBackup, true);
      answers.push(payload);
    }
    assert.deepEqual(answers[0], answers[1], "scope must not change what a read returns");
    assert.equal(gateway.mutations, 0);
    assertUntouched(gateway, before, name);
  });
}

test("REST writes require a write token and change nothing without one", async () => {
  for (const route of REST_ROUTES.writes) {
    const label = `${route.method} ${route.path}`;
    const gateway = createRecordingGateway();
    const before = gateway.bytes();
    const refused = await handleRestApiRequest(route, gateway, authFor("read"));
    assert.equal(refused.status, 403, label);
    assert.equal(refused.body.error, "insufficient_scope", label);
    assert.equal(gateway.mutations, 0, label);
    assertUntouched(gateway, before, label);

    const allowed = await handleRestApiRequest(route, gateway, authFor("write"));
    assert.ok([200, 201].includes(allowed.status), `${label}: ${JSON.stringify(allowed)}`);
    assert.equal(gateway.saves, 1, label);
  }
});

test("REST reads work with a read-only token and never save", async () => {
  for (const route of REST_ROUTES.reads) {
    const gateway = createRecordingGateway();
    const before = gateway.bytes();
    const { status } = await handleRestApiRequest(route, gateway, authFor("read"));
    assert.equal(status, 200, route.path);
    assert.equal(gateway.mutations, 0, route.path);
    assertUntouched(gateway, before, route.path);
  }
});

test("a read route cannot be turned into a write by changing the method", async () => {
  const known = new Set(REST_ROUTES.writes.map((r) => `${r.method} ${r.path}`));
  for (const { path } of REST_ROUTES.reads) {
    for (const method of ["POST", "PUT", "PATCH", "DELETE"]) {
      if (known.has(`${method} ${path}`)) continue;
      const gateway = createRecordingGateway();
      const before = gateway.bytes();
      const { status } = await handleRestApiRequest(
        { method, path, query: {}, body: {} },
        gateway,
        authFor("read"),
      );
      assert.ok(status === 404 || status === 403, `${method} ${path} returned ${status}`);
      assertUntouched(gateway, before, `${method} ${path}`);
    }
  }
});

test("unknown tools, resources and routes are refused without touching the wallet", async () => {
  const gateway = createRecordingGateway();
  const before = gateway.bytes();
  for (const name of ["drop_wallet", "CREATE_TRANSACTION", " create_transaction", "constructor", "__proto__"]) {
    const response = await handleJsonRpcMessage(
      rpc("tools/call", { name, arguments: {} }),
      gateway,
      authFor("write"),
    );
    assert.equal(response.error?.code, -32602, name);
  }
  const unnamed = await handleJsonRpcMessage(rpc("tools/call", {}), gateway, authFor("write"));
  assert.equal(unnamed.error.code, -32602);
  const resource = await handleJsonRpcMessage(
    rpc("resources/read", { uri: "1wallet://encrypted" }),
    gateway,
    authFor("write"),
  );
  assert.equal(resource.error.code, -32002);
  const route = await handleRestApiRequest(
    { method: "GET", path: "/v1/encrypted", query: {}, body: undefined },
    gateway,
    authFor("write"),
  );
  assert.equal(route.status, 404);
  assert.equal(gateway.mutations, 0);
  assertUntouched(gateway, before, "unknown target");
});

test("every resource is readable with a read-only token and never saves", async () => {
  const gateway = createRecordingGateway();
  const before = gateway.bytes();
  for (const { uri } of MCP_RESOURCES) {
    const response = await handleJsonRpcMessage(
      rpc("resources/read", { uri }),
      gateway,
      authFor("read"),
    );
    assert.equal(JSON.parse(response.result.contents[0].text).hasCloudBackup, true, uri);
  }
  assert.equal(gateway.mutations, 0);
  assertUntouched(gateway, before, "resources");
});

const validArgs = (name) => READ_TOOL_ARGS[name] ?? WRITE_TOOL_CASES[name].args;

// create_planned_payment breaks its own published schema; see the known issues below.
const SCHEMA_EXCEPTIONS = new Set(["create_planned_payment.recurrenceFrequency"]);

test("every tool enforces its published schema: unknown, missing, mistyped and out-of-enum arguments", async () => {
  for (const { name, inputSchema } of MCP_TOOLS) {
    assert.equal(inputSchema.additionalProperties, false, `${name} must reject unknown fields`);
    const attempts = [["unknown field", { ...validArgs(name), surprise: 1 }, "unknown_fields"]];
    for (const field of inputSchema.required ?? []) {
      if (!SCHEMA_EXCEPTIONS.has(`${name}.${field}`)) {
        const args = { ...validArgs(name) };
        delete args[field];
        attempts.push([`missing ${field}`, args]);
      }
      attempts.push([`mistyped ${field}`, { ...validArgs(name), [field]: { bad: true } }]);
    }
    for (const [field, schema] of Object.entries(inputSchema.properties ?? {})) {
      if (schema.enum) {
        attempts.push([`bad enum ${field}`, { ...validArgs(name), ...(field === "loanKind" ? { type: "loan" } : {}), [field]: "not-a-value" }]);
      }
      if (schema.type === "boolean") {
        attempts.push([`mistyped ${field}`, { ...validArgs(name), [field]: "true" }]);
      }
    }
    for (const [label, args, code] of attempts) {
      const gateway = createRecordingGateway();
      const before = gateway.bytes();
      const { isError, payload } = await executeToolCall(gateway, authFor("write"), name, args);
      assert.equal(isError, true, `${name}: ${label} was accepted`);
      assert.equal(typeof payload.error, "string", `${name}: ${label}`);
      if (code) assert.equal(payload.error, code, `${name}: ${label}`);
      assertUntouched(gateway, before, `${name}: ${label}`);
    }
  }
});

knownIssue(
  "create_planned_payment requires recurrenceFrequency",
  "wallet-snapshot.ts applyCreatePlannedPayment defaults a missing frequency to monthly although the schema requires it",
  async () => {
    const args = { ...WRITE_TOOL_CASES.create_planned_payment.args };
    delete args.recurrenceFrequency;
    const { isError } = await executeToolCall(
      createRecordingGateway(),
      authFor("write"),
      "create_planned_payment",
      args,
    );
    assert.equal(isError, true);
  },
);

knownIssue(
  "create_planned_payment rejects the adjustment type its schema does not list",
  "wallet-snapshot.ts applyCreatePlannedPayment reuses the create_transaction type list",
  async () => {
    const { isError } = await executeToolCall(
      createRecordingGateway(),
      authFor("write"),
      "create_planned_payment",
      { ...WRITE_TOOL_CASES.create_planned_payment.args, type: "adjustment" },
    );
    assert.equal(isError, true);
  },
);
