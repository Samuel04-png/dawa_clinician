import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { corsHeaders } from '../_shared/cors.ts';

type JsonRecord = Record<string, unknown>;
type OutboxJob = {
  id: string;
  event_id: string;
  event_type?: string;
  payload: JsonRecord;
  attempt_count: number;
};

/** Retryable forever: a missing optional endpoint is configuration, not data. */
const CHILD_HEALTH_ENDPOINT_NOT_CONFIGURED = 'CHILD_HEALTH_ENDPOINT_NOT_CONFIGURED';

/** Postnatal child and schedule events go to their own Dawa Mom receiver. */
export function isChildHealthEvent(eventType: string | undefined): boolean {
  return eventType === 'child.upsert' ||
    eventType === 'child_schedule.upsert' ||
    eventType?.startsWith('child_immunization.') === true ||
    eventType?.startsWith('child_growth.') === true;
}

/** Confidential follow-up state goes to its own Dawa Mom receiver. */
export function isFollowupEvent(eventType: string | undefined): boolean {
  return eventType?.startsWith('confidential_followup.') === true;
}

/** Per run: up to 50 events, claimed 25 at a time, within a time budget. */
export const MAX_EVENTS_PER_RUN = 50;
export const CLAIM_BATCH_SIZE = 25;
export const RUN_BUDGET_MS = 40_000;

export type JobOutcome = 'completed' | 'retrying' | 'permanently_failed';

/**
 * Claims and processes batches until the queue is empty, the run limit is
 * reached, or the time budget is spent (so one run never outlives the edge
 * function timeout). Jobs not claimed stay queued for the next run.
 */
export async function drainOutbox<J>(
  claim: (limit: number) => Promise<J[]>,
  processJob: (job: J) => Promise<JobOutcome>,
  options: { limit: number; batchSize?: number; budgetMs?: number; now?: () => number },
): Promise<Record<JobOutcome | 'claimed' | 'batches', number>> {
  const batchSize = options.batchSize ?? CLAIM_BATCH_SIZE;
  const now = options.now ?? Date.now;
  const deadline = now() + (options.budgetMs ?? RUN_BUDGET_MS);
  const totals = { claimed: 0, batches: 0, completed: 0, retrying: 0, permanently_failed: 0 };
  while (totals.claimed < options.limit && now() < deadline) {
    const want = Math.min(batchSize, options.limit - totals.claimed);
    const jobs = await claim(want);
    totals.batches += 1;
    totals.claimed += jobs.length;
    for (const job of jobs) totals[await processJob(job)] += 1;
    if (jobs.length < want) break; // Queue is empty.
  }
  return totals;
}

export async function handleRequest(req: Request): Promise<Response> {
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed.' }, 405, { Allow: 'POST' });
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const callbackUrl = Deno.env.get('DAWA_MOM_STATUS_CALLBACK_URL');
  const callbackSecret = Deno.env.get('DAWA_MOM_SYNC_SECRET');
  // Optional: while unset, only child-health events wait in the queue.
  const childHealthUrl = Deno.env.get('DAWA_MOM_CHILD_HEALTH_URL');
  // Optional: holds only confidential follow-up events while unset.
  const followupUrl = Deno.env.get('DAWA_MOM_FOLLOWUP_URL');
  if (!supabaseUrl || !serviceRoleKey || !callbackUrl || !callbackSecret) {
    return jsonResponse({ error: 'Status worker is not configured.' }, 500);
  }
  if (!isAuthorizedWorker(req, serviceRoleKey)) {
    return jsonResponse({ error: 'Unauthorized.' }, 401);
  }

  let requestedLimit = MAX_EVENTS_PER_RUN;
  try {
    const body = await req.json();
    const parsed = Number(body?.limit);
    if (Number.isFinite(parsed)) requestedLimit = Math.round(parsed);
  } catch {
    // Empty requests use the safe default.
  }
  const limit = Math.max(1, Math.min(requestedLimit, MAX_EVENTS_PER_RUN));
  const workerId = `dawa-clinician-${crypto.randomUUID()}`;
  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let claimFailed = false;
  const claim = async (batch: number): Promise<OutboxJob[]> => {
    const { data, error } = await supabase.rpc('claim_dawa_mom_status_events', {
      p_limit: batch,
      p_worker_id: workerId,
    });
    if (error) {
      claimFailed = true;
      return [];
    }
    return (data ?? []) as OutboxJob[];
  };

  const processJob = async (job: OutboxJob): Promise<JobOutcome> => {
    let success = false;
    let retryable = true;
    let errorCode: string | null = 'UPSTREAM_UNREACHABLE';
    const childEvent = isChildHealthEvent(job.event_type);
    const followupEvent = isFollowupEvent(job.event_type);
    const targetUrl = followupEvent
      ? followupUrl
      : childEvent
      ? childHealthUrl
      : callbackUrl;
    try {
      if (!targetUrl) {
        errorCode = CHILD_HEALTH_ENDPOINT_NOT_CONFIGURED;
        throw new Error('not configured');
      }
      const upstream = await fetch(targetUrl, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-dawa-sync-secret': callbackSecret,
        },
        body: JSON.stringify(job.payload),
      });
      let upstreamPayload: JsonRecord = {};
      try {
        const parsed = await upstream.json();
        if (isRecord(parsed)) upstreamPayload = parsed;
      } catch {
        // A safe HTTP-derived code is sufficient.
      }
      success = upstream.ok;
      errorCode = success
        ? null
        : (text(upstreamPayload.code) ?? `HTTP_${upstream.status}`).slice(0, 120);
      retryable = upstreamPayload.retryable === true || upstream.status === 408 ||
        upstream.status === 429 || upstream.status >= 500;
    } catch {
      // Keep the generic retryable network failure.
    }

    const configurationGap = errorCode === CHILD_HEALTH_ENDPOINT_NOT_CONFIGURED;
    const permanent = !success && !configurationGap &&
      (!retryable || job.attempt_count >= 8);
    const retryAt = success || permanent
      ? null
      : new Date(Date.now() + retryDelayMs(job.attempt_count)).toISOString();
    const { error: completeError } = await supabase.rpc(
      'complete_dawa_mom_status_event',
      {
        p_job_id: job.id,
        p_worker_id: workerId,
        p_success: success,
        p_error_code: errorCode,
        p_retry_at: retryAt,
        p_permanent: permanent,
      },
    );

    if (completeError) {
      console.error('[process-dawa-mom-status-outbox] Could not complete a job.');
      return 'retrying';
    }
    return success ? 'completed' : permanent ? 'permanently_failed' : 'retrying';
    };

  const totals = await drainOutbox(claim, processJob, { limit });
  if (claimFailed && totals.claimed === 0) {
    console.error('[process-dawa-mom-status-outbox] Could not claim jobs.');
    return jsonResponse({ error: 'Status jobs could not be claimed.' }, 500);
  }

  return jsonResponse({
    claimed: totals.claimed,
    batches: totals.batches,
    completed: totals.completed,
    retrying: totals.retrying,
    permanently_failed: totals.permanently_failed,
  });
}

if (import.meta.main) {
  serve(handleRequest);
}

function isAuthorizedWorker(req: Request, serviceRoleKey: string): boolean {
  const workerSecret = Deno.env.get('DAWA_CLINICIAN_WORKER_SECRET');
  const providedWorkerSecret = req.headers.get('x-dawa-worker-secret') ?? '';
  if (workerSecret && timingSafeEqual(providedWorkerSecret, workerSecret)) return true;
  const authorization = req.headers.get('Authorization') ?? '';
  const bearer = authorization.startsWith('Bearer ')
    ? authorization.slice('Bearer '.length)
    : '';
  return timingSafeEqual(bearer, serviceRoleKey);
}

function retryDelayMs(attemptCount: number): number {
  const exponent = Math.max(0, Math.min(attemptCount - 1, 6));
  const base = 60_000 * 2 ** exponent;
  return Math.min(base + Math.floor(Math.random() * 30_000), 60 * 60 * 1000);
}

function isRecord(value: unknown): value is JsonRecord {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function text(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  const candidate = String(value).trim();
  return candidate.length === 0 ? null : candidate;
}

function timingSafeEqual(left: string, right: string): boolean {
  const encoder = new TextEncoder();
  const leftBytes = encoder.encode(left);
  const rightBytes = encoder.encode(right);
  const length = Math.max(leftBytes.length, rightBytes.length);
  let difference = leftBytes.length ^ rightBytes.length;
  for (let index = 0; index < length; index++) {
    difference |= (leftBytes[index] ?? 0) ^ (rightBytes[index] ?? 0);
  }
  return difference === 0;
}

function jsonResponse(
  body: JsonRecord,
  status = 200,
  extraHeaders: HeadersInit = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Access-Control-Allow-Headers':
        'authorization, x-client-info, apikey, content-type, x-dawa-worker-secret',
      'Content-Type': 'application/json',
      ...extraHeaders,
    },
  });
}
