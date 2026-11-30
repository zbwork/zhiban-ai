/** Repair only response-local omissions and unambiguous advertised tool names.
 * Never replay a request/tool or invent an identity. */
export function normalizeResponsesTools(response: Response, tools: unknown, input?: unknown): Response {
  if (!response.body || !response.headers.get('content-type')?.includes('text/event-stream')) return response;
  const aliases = new Map<string, { name: string; namespace: string } | null>();
  const advertised = Array.isArray(tools) ? tools : [];
  for (const tool of advertised) {
    if (tool?.type !== 'namespace' || typeof tool.name !== 'string' || !Array.isArray(tool.tools)) continue;
    for (const child of tool.tools) {
      if (child?.type !== 'function' || typeof child.name !== 'string') continue;
      const key = `${tool.name}.${child.name}`;
      aliases.set(key, aliases.has(key) ? null : { namespace: tool.name, name: child.name });
    }
  }
  for (const tool of advertised) if (typeof tool?.name === 'string' && tool.type !== 'namespace' && aliases.has(tool.name)) aliases.set(tool.name, null);
  // Code-mode models advertise functions.exec in a developer additional_tools item.
  // Some upstreams return its single free-form input as JSON function arguments.
  const declaration = Array.isArray(input)
    ? input.filter(item => item?.type === 'additional_tools' && item.role === 'developer').at(-1)
    : undefined;
  const candidates = [...advertised, ...(Array.isArray(declaration?.tools) ? declaration.tools : [])]
    .flatMap(tool => tool?.type === 'namespace' && Array.isArray(tool.tools)
      ? tool.tools.map((child: {type?: string; name?: string}) => ({...child, namespace: tool.name}))
      : [tool])
    .filter(tool => tool?.name === 'exec');
  const customExec = candidates.length > 0 && candidates.every(tool => tool.namespace === 'functions' && tool.type === 'custom');
  let responseId: string | undefined;
  let conflictingIds = false;
  const normalize = (item: unknown): boolean => {
    if (!item || typeof item !== 'object' || Array.isArray(item)) return false;
    const value = item as Record<string, unknown>;
    if (customExec && value['type'] === 'function_call' &&
        (value['name'] === 'exec' || value['name'] === 'functions.exec') &&
        (!value['namespace'] || value['namespace'] === 'functions') &&
        typeof value['arguments'] === 'string' && value['arguments']) {
      let args;
      try { args = JSON.parse(value['arguments']); } catch { /* Incomplete argument delta. */ }
      if (args && Object.keys(args).length === 1 && typeof args.input === 'string') {
        Object.assign(value, {type: 'custom_tool_call', name: 'exec', namespace: 'functions', input: args.input});
        delete value['arguments'];
        return true;
      }
    }
    if (value['type'] !== 'function_call' || value['namespace'] !== undefined && value['namespace'] !== null && value['namespace'] !== '') return false;
    const alias = aliases.get(String(value['name']));
    if (!alias) return false;
    Object.assign(value, alias);
    return true;
  };
  const rewrite = (line: string): string => {
    if (!line.startsWith('data:')) return line;
    try {
      const data = JSON.parse(line.slice(5)) as Record<string, unknown>;
      let changed = normalize(data['item']);
      const envelope = data['response'];
      if (envelope && typeof envelope === 'object' && !Array.isArray(envelope)) {
        const value = envelope as Record<string, unknown>;
        const id = value['id'];
        if (['response.created', 'response.in_progress', 'response.completed'].includes(String(data['type'])) && typeof id === 'string' && id.length > 0 && id.length <= 1024) {
          if (responseId !== undefined && responseId !== id) conflictingIds = true;
          else responseId = id;
        }
        // A pinned Codex parser requires the final ID even after tools ran.
        // Inherit only the unique ID already observed on this exact response.
        if (data['type'] === 'response.completed' && id === undefined && responseId !== undefined && !conflictingIds) {
          value['id'] = responseId;
          changed = true;
        }
      }
      const output = (data['response'] as { output?: unknown[] } | undefined)?.output;
      if (Array.isArray(output)) for (const item of output) changed = normalize(item) || changed;
      return changed ? `data: ${JSON.stringify(data)}${line.endsWith('\r') ? '\r' : ''}` : line;
    } catch { return line; }
  };
  // Preserve line endings and unmodified frames. Large lines bypass parsing;
  // buffer at most 1 MiB and use the stream's existing backpressure/cancellation.
  const decoder = new TextDecoder(), encoder = new TextEncoder();
  let pending = '', oversized = false;
  const consume = (text: string, controller: TransformStreamDefaultController<Uint8Array>) => {
    pending += text;
    let end: number;
    while ((end = pending.indexOf('\n')) >= 0) {
      const line = pending.slice(0, end); pending = pending.slice(end + 1);
      controller.enqueue(encoder.encode((oversized || line.length > 1024 * 1024 ? line : rewrite(line)) + '\n'));
      oversized = false;
    }
    if (pending.length > 1024 * 1024) { controller.enqueue(encoder.encode(pending)); pending = ''; oversized = true; }
  };
  const stream = response.body.pipeThrough(new TransformStream<Uint8Array, Uint8Array>({
    transform(chunk, controller) { consume(decoder.decode(chunk, { stream: true }), controller); },
    flush(controller) {
      consume(decoder.decode(), controller);
      if (pending) controller.enqueue(encoder.encode(oversized ? pending : rewrite(pending)));
    },
  }));
  const headers = new Headers(response.headers); headers.delete('content-length');
  return new Response(stream, { status: response.status, headers });
}
