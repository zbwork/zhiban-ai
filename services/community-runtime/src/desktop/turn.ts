import type { LocalTask } from './ledger.js';
import type { ZapFrame } from '../translate/sse.js';

export type ModelServiceEndpointType = 'openai-compatible' | 'anthropic-messages';

export type TurnOutcome =
  | { kind: 'completed'; turn: number | undefined }
  | { kind: 'timeout' }
  | { kind: 'aborted' }
  | { kind: 'died'; detail: string; reason?: string };

export interface DesktopTurn {
  officialCodex?: boolean;
  cliModel?: string;
  claudeRoute?: { baseURL: string; apiKey: string };
  task: LocalTask;
  workspace: string;
  prompt?: string;
  skillsDir?: string;
  presentationSkill?: boolean;
  persona: string;
  history: string;
  toolGuide?: string;
  credential: string;
  mode?: import('./policy.js').PermissionMode;
  protocol: ModelServiceEndpointType;
  signal: AbortSignal;
  onFrame?: (frame: ZapFrame) => void;
  onUsage?: (usage: Record<string, unknown>) => void;
}
