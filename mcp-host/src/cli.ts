import { createServer } from "node:http";
import { createInterface } from "node:readline";
import { FirestoreTokenStore, FirestoreWalletGateway } from "./mcp-firestore.js";
import { handleJsonRpcMessage } from "./mcp-server.js";
import { McpHttpError } from "./mcp-tokens.js";
import { getFirebaseAdmin } from "./firebase-app.js";
import {
  applySecurityHeaders,
  handleAccountDeletionStatusHttp,
  handleHealthRequest,
  handleMcpHttp,
  handleMcpTokensHttp,
  handleRequestAccountDeletionHttp,
} from "./handlers.js";

const mode = (process.argv[2] ?? "http").toLowerCase();
const MAX_STDIO_LINE_BYTES = 1_048_576;

async function runHttpServer(): Promise<void> {
  const host = process.env.HOST ?? "127.0.0.1";
  process.env.ALLOW_LOCAL_ORIGINS ??=
    host === "0.0.0.0" || host === "::" ? "false" : "true";
  const portRaw = process.env.PORT ?? "8787";
  const port = Number(portRaw);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    console.error(`Invalid PORT "${portRaw}". Expected an integer between 1 and 65535.`);
    process.exit(1);
  }

  const server = createServer(async (req, res) => {
    applySecurityHeaders(res);
    let pathname: string;
    try {
      pathname = new URL(req.url ?? "/", "http://localhost").pathname;
    } catch {
      res.statusCode = 400;
      res.setHeader("Content-Type", "application/json; charset=utf-8");
      res.end(JSON.stringify({ error: "invalid_url" }));
      return;
    }
    if (pathname === "/health") {
      await handleHealthRequest(req, res);
      return;
    }
    if (pathname === "/mcpTokens" || pathname.startsWith("/mcpTokens/") || pathname === "/api/mcpTokens" || pathname.startsWith("/api/mcpTokens/")) {
      await handleMcpTokensHttp(req, res);
      return;
    }
    if (pathname === "/mcp" || pathname.startsWith("/mcp/") || pathname === "/api/mcp" || pathname.startsWith("/api/mcp/")) {
      await handleMcpHttp(req, res);
      return;
    }
    if (pathname === "/requestAccountDeletion" || pathname === "/api/requestAccountDeletion") {
      await handleRequestAccountDeletionHttp(req, res);
      return;
    }
    if (pathname === "/accountDeletionStatus" || pathname === "/api/accountDeletionStatus") {
      await handleAccountDeletionStatusHttp(req, res);
      return;
    }
    res.statusCode = 404;
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    res.end(
      JSON.stringify({
        error: "not_found",
        routes: [
          "/health",
          "/mcpTokens",
          "/mcp",
          "/requestAccountDeletion",
          "/accountDeletionStatus",
        ],
      }),
    );
  });

  server.listen(port, host, () => {
    console.log(`1Wallet MCP server listening at http://${host}:${port}`);
    console.log(`  MCP endpoint:    http://${host}:${port}/mcp`);
    console.log(`  Tokens endpoint: http://${host}:${port}/mcpTokens`);
  });
}

async function runStdioServer(): Promise<void> {
  const rawToken = process.env.ONEWALLET_MCP_TOKEN?.trim();
  if (!rawToken) {
    console.error("Missing ONEWALLET_MCP_TOKEN environment variable.");
    process.exit(1);
  }
  const { db } = getFirebaseAdmin();
  const tokenStore = new FirestoreTokenStore(db);
  const walletGateway = new FirestoreWalletGateway(db);

  const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
  let queue = Promise.resolve();
  rl.on("line", (line) => {
    queue = queue.then(async () => {
      const trimmed = line.trim();
      if (!trimmed) return;
      if (Buffer.byteLength(trimmed, "utf8") > MAX_STDIO_LINE_BYTES) {
        process.stdout.write(
          `${JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32600, message: "Request exceeds maximum line size." } })}\n`,
        );
        return;
      }
      try {
        const tokenRecord = await tokenStore.authenticateBearer(`Bearer ${rawToken}`, "read");
        const message = JSON.parse(trimmed) as unknown;
        const response = await handleJsonRpcMessage(message, walletGateway, {
          token: tokenRecord,
        });
        if (response !== null) {
          process.stdout.write(`${JSON.stringify(response)}\n`);
        }
      } catch (error) {
        if (error instanceof McpHttpError) {
          process.stdout.write(
            `${JSON.stringify({
              jsonrpc: "2.0",
              id: null,
              error: {
                code: error.statusCode === 401 ? -32001 : error.statusCode === 403 ? -32003 : -32000,
                message: error.message,
              },
            })}\n`,
          );
          return;
        }
        if (error instanceof SyntaxError) {
          process.stdout.write(
            `${JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Invalid JSON payload." } })}\n`,
          );
          return;
        }
        console.error("MCP stdio error:", error instanceof Error ? error.name : "internal_error");
        process.stdout.write(
          `${JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32603, message: "Internal MCP stdio error." } })}\n`,
        );
      }
    });
  });
}

if (mode === "stdio") {
  void runStdioServer();
} else {
  void runHttpServer();
}
