import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { Readable } from "node:stream";
import {
  handleHealthRequest,
  handleMcpHttp,
  handleMcpTokensHttp,
} from "../lib/src/handlers.js";

test("shared MCP core modules match firebase/functions/src identically", () => {
  const shared = [
    "mcp-tokens.ts",
    "wallet-snapshot.ts",
    "mcp-server.ts",
    "mcp-firestore.ts",
  ];
  for (const name of shared) {
    const fnSrc = readFileSync(resolve("..", "firebase", "functions", "src", name), "utf8");
    const hostSrc = readFileSync(resolve("src", name), "utf8");
    assert.equal(hostSrc, fnSrc, `${name} drifted from firebase/functions/src/${name}`);
  }
});

test("health handler responds with 200 JSON and CORS headers", async () => {
  const req = Readable.from([]) ;
  req.method = "GET";
  req.url = "/health";
  req.headers = {};

  const headers = {};
  let body = "";
  const res = {
    statusCode: 0,
    setHeader(k, v) {
      headers[k.toLowerCase()] = v;
    },
    end(chunk = "") {
      body += chunk;
    },
  };

  await handleHealthRequest(req, res);
  assert.equal(res.statusCode, 200);
  assert.equal(headers["access-control-allow-origin"], "*");
  const parsed = JSON.parse(body);
  assert.equal(parsed.ok, true);
  assert.equal(parsed.service, "1wallet-mcp-host");
});

test("mcpTokens CORS allowlist allows Firebase Hosting origin and blocks arbitrary origins on preflight", async () => {
  const mkRes = () => {
    const headers = {};
    let body = "";
    return {
      statusCode: 0,
      headers,
      getBody: () => body,
      setHeader(k, v) {
        headers[k.toLowerCase()] = v;
      },
      end(chunk = "") {
        body += chunk;
      },
    };
  };

  const allowedReq = Readable.from([]);
  allowedReq.method = "OPTIONS";
  allowedReq.url = "/mcpTokens";
  allowedReq.headers = { origin: "https://wallet-1a5af.web.app" };
  const allowedRes = mkRes();
  await handleMcpTokensHttp(allowedReq, allowedRes);
  assert.equal(allowedRes.statusCode, 204);
  assert.equal(allowedRes.headers["access-control-allow-origin"], "https://wallet-1a5af.web.app");

  const deniedReq = Readable.from([]);
  deniedReq.method = "OPTIONS";
  deniedReq.url = "/mcpTokens";
  deniedReq.headers = { origin: "https://evil.example.com" };
  const deniedRes = mkRes();
  await handleMcpTokensHttp(deniedReq, deniedRes);
  assert.equal(deniedRes.statusCode, 204);
  assert.equal(deniedRes.headers["access-control-allow-origin"], undefined);
});

test("mcp endpoint rejects unauthenticated calls cleanly when Firebase creds configured via emulator env", async () => {
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    const req = Readable.from([JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" })]);
    req.method = "POST";
    req.url = "/mcp";
    req.headers = {};
    const headers = {};
    let body = "";
    const res = {
      statusCode: 0,
      setHeader(k, v) {
        headers[k.toLowerCase()] = v;
      },
      end(chunk = "") {
        body += chunk;
      },
    };
    await handleMcpHttp(req, res);
    assert.equal(res.statusCode, 401);
    assert.ok(String(headers["www-authenticate"] ?? "").includes("1wallet-mcp"));
    const json = JSON.parse(body);
    assert.equal(json.error.data.reason, "missing_token");
  } finally {
    if (prev === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prev;
  }
});
