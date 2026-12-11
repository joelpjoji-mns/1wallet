import { handleMcpTokensHttp, type HttpReqLike, type HttpResLike } from "../src/handlers.js";

export default async function handler(req: HttpReqLike, res: HttpResLike): Promise<void> {
  await handleMcpTokensHttp(req, res);
}
