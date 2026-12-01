import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";
import { corsHeaders } from "../_shared/cors.ts";

type JsonRecord = Record<string, unknown>;
type ChildEvent = {
  event_id?: unknown;
  event_type?: unknown;
  type?: unknown;
  record?: unknown;
  payload?: unknown;
};

class PayloadError extends Error {}

const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/**
 * Receives children that mothers enter in Dawa Mom (postnatal baby mode).
 * Same shared-secret contract as `sync-dawa-mom-risk-alert`; idempotency and
 * stale-event protection live in `apply_dawa_mom_child`.
 */
export async function handleRequest(req: Request): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405, { Allow: "POST" });
  }

  const expectedSecret = Deno.env.get("DAWA_CLINICIAN_SYNC_SECRET") ??
    Deno.env.get("DAWA_SYNC_SECRET") ?? "";
  const providedSecret = req.headers.get("x-dawa-sync-secret") ?? "";
  if (!expectedSecret) {
    return jsonResponse({ error: "Sync secret is not configured." }, 500);
  }
  if (!timingSafeEqual(providedSecret, expectedSecret)) {
    return jsonResponse({ error: "Unauthorized." }, 401);
  }

  let body: ChildEvent;
  try {
    body = await req.json() as ChildEvent;
  } catch {
    return jsonResponse({ error: "Invalid JSON payload." }, 400);
  }

  let params: JsonRecord;
  try {
    params = buildRpcParams(body);
  } catch (error) {
    if (error instanceof PayloadError) {
      return jsonResponse({
        code: "INVALID_CHILD_PAYLOAD",
        error: error.message,
        retryable: false,
      }, 400);
    }
    throw error;
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ error: "Supabase service credentials are missing." }, 500);
  }
  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data, error } = await supabase.rpc("apply_dawa_mom_child", params);
  if (error) return mapRpcError(error);
  return jsonResponse(isRecord(data) ? data : {});
}

if (import.meta.main) {
  serve(handleRequest);
}

export function buildRpcParams(body: ChildEvent): JsonRecord {
  const eventId = requiredUuid(body.event_id, "event_id");
  const record = isRecord(body.record)
    ? body.record
    : isRecord(body.payload)
    ? body.payload
    : null;
  if (!record) throw new PayloadError("record is required.");

  const rawEventType = text(body.event_type)?.toLowerCase() ?? null;
  const eventType = rawEventType ??
    (text(body.type)?.toUpperCase() === "DELETE" ? "child.archived" : "child.upsert");
  if (eventType !== "child.upsert" && eventType !== "child.archived") {
    throw new PayloadError("Unsupported child event type.");
  }

  const sourceChildId = requiredUuid(record.source_child_id, "source_child_id");
  const safe: JsonRecord = {
    source_child_id: sourceChildId,
    source_updated_at: timestamp(record.source_updated_at),
    source_deleted_at: timestamp(record.source_deleted_at),
  };
  if (eventType === "child.upsert") {
    safe.source_mother_id = requiredUuid(record.source_mother_id, "source_mother_id");
    const name = text(record.name)?.slice(0, 80);
    const sex = text(record.sex)?.toLowerCase();
    const dateOfBirth = date(record.date_of_birth);
    if (!name) throw new PayloadError("name is required.");
    if (sex !== "female" && sex !== "male") throw new PayloadError("sex is invalid.");
    if (!dateOfBirth) throw new PayloadError("date_of_birth is invalid.");
    safe.name = name;
    safe.sex = sex;
    safe.date_of_birth = dateOfBirth;
    safe.birth_weight_kg = range(record.birth_weight_kg, 0.3, 7, "birth_weight_kg");
    safe.birth_length_cm = range(record.birth_length_cm, 20, 65, "birth_length_cm");
    safe.place_of_birth = text(record.place_of_birth)?.slice(0, 120) ?? null;
    const healthId = text(record.child_health_id)?.toUpperCase() ?? null;
    safe.child_health_id =
      healthId && /^DWC-[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$/.test(healthId) ? healthId : null;
  }

  return { p_event_id: eventId, p_event_type: eventType, p_record: safe };
}

function mapRpcError(error: { code?: string; message?: string }): Response {
  const code = text(error.code) ?? "";
  const message = text(error.message) ?? "";
  if (message.includes("Mapped patient was not found")) {
    return jsonResponse({
      code: "PATIENT_NOT_SYNCED",
      error: "The mapped Dawa Clinician patient is not available yet.",
      retryable: true,
    }, 409);
  }
  if (code === "22023" || code === "22P02") {
    return jsonResponse({
      code: "INVALID_CHILD_PAYLOAD",
      error: "The child payload does not satisfy the sync contract.",
      retryable: false,
    }, 400);
  }
  console.error("[sync-dawa-mom-child] Child delivery failed.");
  return jsonResponse({
    code: "CHILD_DELIVERY_FAILED",
    error: "The child could not be delivered right now.",
    retryable: true,
  }, 500);
}

function isRecord(value: unknown): value is JsonRecord {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function text(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  const candidate = String(value).trim();
  return candidate.length === 0 ? null : candidate;
}

function requiredUuid(value: unknown, field: string): string {
  const candidate = text(value);
  if (!candidate || !uuidPattern.test(candidate)) {
    throw new PayloadError(`${field} must be a UUID.`);
  }
  return candidate.toLowerCase();
}

function date(value: unknown): string | null {
  const candidate = text(value);
  if (!candidate || !/^\d{4}-\d{2}-\d{2}$/.test(candidate)) return null;
  const parsed = new Date(`${candidate}T00:00:00Z`);
  return !Number.isNaN(parsed.getTime()) &&
      parsed.toISOString().slice(0, 10) === candidate
    ? candidate
    : null;
}

function timestamp(value: unknown): string | null {
  const candidate = text(value);
  if (!candidate) return null;
  const parsed = new Date(candidate);
  return Number.isNaN(parsed.getTime()) ? null : parsed.toISOString();
}

function range(value: unknown, min: number, max: number, field: string): number | null {
  if (value === null || value === undefined || value === "") return null;
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed < min || parsed > max) {
    throw new PayloadError(`${field} is out of range.`);
  }
  return parsed;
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
      "Access-Control-Allow-Headers":
        "authorization, x-client-info, apikey, content-type, x-dawa-sync-secret",
      "Content-Type": "application/json",
      ...extraHeaders,
    },
  });
}
