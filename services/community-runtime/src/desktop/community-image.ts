/** BYOK image transport. Credentials stay in the parent-selected route, never in workers. */
import { mkdir, readFile, writeFile, rename } from 'node:fs/promises';
import { join } from 'node:path';
import { LocalError } from './ledger.js';
import { downloadResource } from './download.js';
import { readModelFailure } from './model-error.js';

interface ImageRoute { baseURL: string; apiKey: string; headers: Record<string, string>; protocol: string }
const maxImageBytes = 12 * 1024 * 1024;
function validatePNG(bytes: Buffer): Buffer {
  if (bytes.length < 33 || bytes.length > maxImageBytes || bytes.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a') throw new LocalError('local.image_invalid');
  return bytes;
}
async function boundedJSON(response: Response, signal: AbortSignal): Promise<unknown> {
  const reader = response.body?.getReader();
  if (!reader) throw new LocalError('local.image_invalid');
  const chunks: Uint8Array[] = []; let size = 0;
  try {
    while (true) {
      signal.throwIfAborted();
      const part = await reader.read();
      if (part.done) break;
      size += part.value.length;
      if (size > 18 * 1024 * 1024) throw new LocalError('local.image_invalid');
      chunks.push(part.value);
    }
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch (error) {
    if (error instanceof LocalError) throw error;
    throw new LocalError('local.image_invalid');
  } finally { await reader.cancel().catch(() => {}); reader.releaseLock(); }
}

/** One POST per operation. Unknown outcomes require reconciliation, never a blind paid retry. */
export function communityImageGenerator(cacheRoot: string) {
  const pending = new Map<string, Promise<Buffer>>();
  return async (route: ImageRoute, body: Record<string, unknown>, parent: AbortSignal): Promise<Buffer> => {
    const operation = body['operation_id'];
    if (typeof operation !== 'string' || !/^[a-f0-9]{64}$/.test(operation)) throw new LocalError('local.media_conflict');
    if (route.protocol !== 'openai-compatible') throw new LocalError('local.image_unavailable');
    const url = new URL(route.baseURL);
    if (url.username || url.password || url.search || url.hash ||
      (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname)))) throw new LocalError('local.invalid_model_url');
    const base = route.baseURL.replace(/\/+$/, '') + (url.pathname === '/' ? '/v1' : '');
    parent.throwIfAborted();
    const existing = pending.get(operation);
    if (existing) return existing;
    const request = (async () => {
      await mkdir(cacheRoot, { recursive: true, mode: 0o700 });
      const resultPath = join(cacheRoot, operation + '.png');
      try { return validatePNG(await readFile(resultPath)); }
      catch (error) { if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error; }
      // Persist before sending so a crash/cancel never causes an automatic second charge.
      try { await writeFile(join(cacheRoot, operation + '.started'), '', { flag: 'wx', mode: 0o600 }); }
      catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'EEXIST') throw new LocalError('local.media_reconcile_required');
        throw error;
      }
      const signal = AbortSignal.any([parent, AbortSignal.timeout(360_000)]);
      const headers = new Headers(route.headers);
      for (const name of ['authorization', 'x-api-key', 'host', 'cookie', 'content-length']) headers.delete(name);
      headers.set('authorization', 'Bearer ' + route.apiKey);
      headers.set('content-type', 'application/json');
      headers.set('idempotency-key', operation);
      try {
        const response = await fetch(base + '/images/generations', {
          method: 'POST', headers, redirect: 'error', signal,
          body: JSON.stringify({ model: body['model'], prompt: body['prompt'], size: body['size'], n: 1 }),
        });
        if (!response.ok) {
          const failure = await readModelFailure(response, signal, 'provider');
          throw new LocalError(failure.code);
        }
        const payload = await boundedJSON(response, signal) as { data?: Array<{ b64_json?: unknown; url?: unknown }> };
        if (!Array.isArray(payload?.data) || payload.data.length !== 1) throw new LocalError('local.image_invalid');
        const item = payload.data[0]!;
        let bytes: Buffer;
        if (typeof item.b64_json === 'string' && /^[A-Za-z0-9+/]+={0,2}$/.test(item.b64_json)) bytes = Buffer.from(item.b64_json, 'base64');
        else if (typeof item.url === 'string') bytes = await downloadResource(item.url, maxImageBytes, signal);
        else throw new LocalError('local.image_invalid');
        validatePNG(bytes);
        signal.throwIfAborted();
        await writeFile(resultPath + '.tmp', bytes, { flag: 'wx', mode: 0o600 });
        await rename(resultPath + '.tmp', resultPath);
        return bytes;
      } catch (error) {
        if (error instanceof LocalError) throw error;
        throw new LocalError(parent.aborted ? 'local.run_cancelled' : signal.aborted ? 'model.timeout' : 'model.connection_failed');
      }
    })();
    pending.set(operation, request);
    try { return await request; } finally { pending.delete(operation); }
  };
}
