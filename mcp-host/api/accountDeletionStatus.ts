import {
  handleAccountDeletionStatusHttp,
  type HttpReqLike,
  type HttpResLike,
} from "../src/handlers.js";

export default async function handler(req: HttpReqLike, res: HttpResLike): Promise<void> {
  await handleAccountDeletionStatusHttp(req, res);
}
