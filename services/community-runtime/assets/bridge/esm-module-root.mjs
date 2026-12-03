// Preloaded with `node --import` in skill shells. ESM ignores NODE_PATH, so a skill
// script such as `import pptxgen from 'pptxgenjs'` cannot see the bundled packages.
// Only when normal resolution fails for a bare specifier, retry from the bundled
// node_modules; local packages and relative/absolute imports keep their behavior.
import { registerHooks } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.READYAGENT_MODULE_ROOT;
if (root) {
  const parentURL = pathToFileURL(join(root, '.readyagent-module-root.mjs')).href;
  const bare = (specifier) => !/^(?:[./]|[a-zA-Z][a-zA-Z0-9+.-]*:)/.test(specifier);
  registerHooks({
    resolve(specifier, context, nextResolve) {
      try { return nextResolve(specifier, context); }
      catch (error) {
        if (error?.code !== 'ERR_MODULE_NOT_FOUND' || !bare(specifier)) throw error;
        return nextResolve(specifier, { ...context, parentURL });
      }
    },
  });
}
