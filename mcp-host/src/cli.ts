import { createServer } from "node:http";
import { createInterface } from "node:readline";
import { FirestoreTokenStore, FirestoreWalletGateway } from "./mcp-firestore.js";
import { handleJsonRpcMessage } from "./mcp-server.js";
import { getFirebaseAdmin } from "./firebase-app.js";
import { handleHealthRequest, handleMcpHttp, handleMcpTokensHttp } from "./handlers.js";

const mode = (process.argv[2] ?? "http").toLowerCase();

async function runHttpServer(): Promise<void> {
  process.env.ALLOW_LOCAL_ORIGINS ??= "true";
  const port = Number(process.env.PORT ?? "8787");
  const host = process.env.HOST ?? "127.0.0.1";

  const server = createServer(async (req, res) => {
    const pathname = new URL(req.url ?? "/", "http://localhost").pathname;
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
    res.statusCode = 404;
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify({ error: "not_found", routes: ["/health", "/mcpTokens", "/mcp"] }));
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
  rl.on("line", async (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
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
      const msg = error instanceof Error ? error.message : "MCP stdio error";
      process.stdout.write(
        `${JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32001, message: msg } })}\n`,
      );
    }
  });
}

if (mode === "stdio") {
  void runStdioServer();
} else {
  void runHttpServer();
}
