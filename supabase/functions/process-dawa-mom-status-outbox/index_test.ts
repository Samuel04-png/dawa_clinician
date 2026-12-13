import { assertEquals } from 'jsr:@std/assert@1';
import { drainOutbox, isChildHealthEvent, type JobOutcome } from './index.ts';

function queue(size: number) {
  const pending = Array.from({ length: size }, (_, i) => i);
  const claims: number[] = [];
  return {
    claims,
    claim: (limit: number) => {
      claims.push(limit);
      return Promise.resolve(pending.splice(0, limit));
    },
  };
}
const ok = (): Promise<JobOutcome> => Promise.resolve('completed');

Deno.test('drains everything pending in one run, in batches', async () => {
  const q = queue(37);
  const totals = await drainOutbox(q.claim, ok, { limit: 50, batchSize: 25 });
  assertEquals(totals.claimed, 37);
  assertEquals(totals.completed, 37);
  assertEquals(q.claims, [25, 25]);
});

Deno.test('stops at the per-run limit; the rest waits for the next run', async () => {
  const q = queue(120);
  const totals = await drainOutbox(q.claim, ok, { limit: 50, batchSize: 25 });
  assertEquals(totals.claimed, 50);
  assertEquals(q.claims, [25, 25]);
});

Deno.test('an empty queue makes one cheap claim', async () => {
  const q = queue(0);
  const totals = await drainOutbox(q.claim, ok, { limit: 50 });
  assertEquals(totals.claimed, 0);
  assertEquals(q.claims.length, 1);
});

Deno.test('stops claiming when the time budget is spent', async () => {
  let clock = 0;
  const q = queue(100);
  const slow = (): Promise<JobOutcome> => {
    clock += 1_000;
    return Promise.resolve('retrying');
  };
  const totals = await drainOutbox(q.claim, slow, {
    limit: 50,
    batchSize: 10,
    budgetMs: 15_000,
    now: () => clock,
  });
  assertEquals(totals.claimed, 20);
  assertEquals(totals.retrying, 20);
});

Deno.test('child-health events route to the child receiver', () => {
  assertEquals(isChildHealthEvent('child_immunization.upsert'), true);
  assertEquals(isChildHealthEvent('appointment.status_changed'), false);
});
