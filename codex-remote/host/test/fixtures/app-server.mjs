import { createInterface } from 'node:readline';
const output = value => process.stdout.write(JSON.stringify(value) + '\n');
let initialized = false;
for await (const line of createInterface({ input: process.stdin })) {
  const message = JSON.parse(line);
  if (message.method === 'initialize') output({ id: message.id, result: { userAgent: 'fixture-only/1.0' } });
  else if (message.method === 'initialized') initialized = true;
  else if (message.method === 'thread/list' && initialized) output({ id: message.id, result: { data: [{ id: 'fixture-thread', name: 'Synthetic test thread', turns: [] }], nextCursor: null } });
  else if (message.method === 'fixture/events') {
    output({ method: 'item/agentMessage/delta', params: { threadId: 'fixture-thread', turnId: 'fixture-turn', itemId: 'fixture-item', delta: 'Fixture output' } });
    output({ id: 'fixture-approval', method: 'item/commandExecution/requestApproval', params: { threadId: 'fixture-thread', turnId: 'fixture-turn', itemId: 'fixture-command', command: 'echo fixture', kind: 'command' } });
    output({ id: message.id, result: { ok: true } });
  } else if (message.method === 'fixture/error') output({ id: message.id, error: { code: -32000, message: 'Synthetic RPC failure' } });
  else if (message.method === 'fixture/timeout') {}
  else if (message.method) output({ id: message.id, error: { code: -32601, message: 'Unsupported fixture method' } });
}
