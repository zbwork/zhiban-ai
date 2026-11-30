// Harness 0.2 public SDK launches a Node entry. Keep the host's existing OS
// confinement argv as the actual worker command; never launch a default profile.
import { spawn } from 'node:child_process';
const argv = JSON.parse(process.env.ZHIBAN_DSH_LAUNCH ?? 'null');
if (!Array.isArray(argv) || !argv.length || argv.some(value => typeof value !== 'string')) {
  throw new Error('Missing host-owned DSH launch descriptor');
}
const env = { ...process.env };
delete env.ZHIBAN_DSH_LAUNCH;
if (process.platform !== 'win32') {
  // Preserve the PID used for cgroups, resource accounting and cancellation.
  process.execve(argv[0], argv, env);
} else {
  // Windows' confinement launcher owns a kill-on-close Job Object for the tree.
  const child = spawn(argv[0], argv.slice(1), { env, stdio: 'inherit', windowsHide: true });
  process.on('SIGTERM', () => child.kill());
  process.on('SIGINT', () => child.kill());
  process.on('exit', () => { if (child.exitCode === null) child.kill(); });
  child.on('error', () => process.exit(1));
  child.on('exit', code => process.exit(code ?? 1));
}
