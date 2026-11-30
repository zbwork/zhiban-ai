import { mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { ArtifactMeta, ArtifactOwner, ArtifactStore } from './artifacts.js';

/** Revisions may share a display name; their exported snapshots must not share a path. */
export async function exportCommunityArtifacts(
  store: ArtifactStore,
  owner: Pick<ArtifactOwner, 'tenant' | 'account' | 'conversation'>,
  outputRoot: string,
  artifacts: ArtifactMeta[],
): Promise<Array<ArtifactMeta & { path: string }>> {
  return Promise.all(artifacts.map(async meta => {
    const snapshot = await store.readForConversation(owner, meta.local_artifact);
    const directory = join(outputRoot, snapshot.meta.local_artifact.artifact_id);
    await mkdir(directory, { recursive: true, mode: 0o700 });
    const path = join(directory, snapshot.meta.name);
    await writeFile(path, snapshot.bytes, { flag: 'wx', mode: 0o600 });
    return { ...snapshot.meta, path };
  }));
}
