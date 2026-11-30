// Project-owned launcher for the explicit broker-only Cordis composition.
// New Harness releases expose app-boot instead of the retired jsonrpc-demo bin.
import { resolve } from 'node:path';
import { boot, installFailLoud } from '@deepseek-ai/dsh-app-boot';

const name = 'zhiban-dsh-jsonrpc';
installFailLoud(name);
const config = process.env.DSH_CORDIS_CONFIG || process.argv[2];
if (!config) throw new Error('An explicit Cordis configuration is required');
const ctx = await boot(name, resolve(config), undefined, undefined, new URL('../../', import.meta.url).href);
let exiting = false;
async function shutdown(code) {
  if (exiting) return;
  exiting = true;
  const timer = setTimeout(() => process.exit(code), 5000);
  timer.unref();
  try { await ctx.fiber.dispose(); } finally { process.exit(code); }
}
process.stdin.on('end', () => { void shutdown(0); });
process.on('SIGTERM', () => { void shutdown(0); });
process.on('SIGINT', () => { void shutdown(130); });
