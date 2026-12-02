/** 把 argv 包进 ulimit prelude（无任何上限时原样返回）。`exec "$@"` 保持 pid 不变、不多一层进程。 */
export function limitsPrelude(argv: string[], limits: { cpuSeconds: number; nofile: number }): string[] {
  if (process.platform === 'win32') return argv; // Desktop native Job Object owns limits before resume.
  const parts: string[] = [];
  // RLIMIT_CPU 作为看门狗的兜底：设成 2 倍，正常情况下看门狗先以可解释的错误杀掉
  if (limits.cpuSeconds > 0) parts.push(`ulimit -t ${Math.max(1, Math.floor(limits.cpuSeconds * 2))} 2>/dev/null`);
  if (limits.nofile > 0) parts.push(`ulimit -n ${Math.floor(limits.nofile)} 2>/dev/null`);
  if (parts.length === 0) return argv;
  return ['/bin/sh', '-c', `${parts.join('; ')}; exec "$@"`, 'local-limits', ...argv];
}

export function parseCpuTime(s: string): number {
  let days = 0;
  let rest = s;
  const dm = /^(\d+)-(.*)$/.exec(rest);
  if (dm) {
    days = Number(dm[1]);
    rest = dm[2]!;
  }
  const parts = rest.split(':').map(Number);
  if (parts.some((n) => !Number.isFinite(n))) return 0;
  let secs = 0;
  for (const p of parts) secs = secs * 60 + p;
  return days * 86400 + secs;
}
