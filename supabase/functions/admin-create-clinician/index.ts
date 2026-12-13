// Creates a clinician sign-in. Only an administrator (auth app_metadata
// role = 'admin', the same rule as public.current_clinician_is_admin) may
// call it. Replaces the old shared PIN on the "create account" screen.
//
// The new clinician signs in with the password the admin set and finishes
// their profile (CompleteClincianReg). Clinic assignment stays in the admin
// clinic-access screen.
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders, jsonResponse } from '../_shared/cors.ts';

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function validateRequest(body: unknown): { email: string; password: string } | string {
  if (!body || typeof body !== 'object') return 'Send an email and a password.';
  const { email, password } = body as Record<string, unknown>;
  if (typeof email !== 'string' || !EMAIL.test(email.trim()) || email.length > 254) {
    return 'Enter a valid email address.';
  }
  if (typeof password !== 'string' || password.length < 8 || password.length > 72) {
    return 'The password needs 8 to 72 characters.';
  }
  return { email: email.trim().toLowerCase(), password };
}

export function isAdmin(appMetadata: Record<string, unknown> | undefined): boolean {
  const role = appMetadata?.['role'];
  return typeof role === 'string' && role.trim().toLowerCase() === 'admin';
}

function documentId(): string {
  return crypto.randomUUID().replaceAll('-', '').slice(0, 20);
}

if (import.meta.main) {
  serve(async (req) => {
    if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
    if (req.method !== 'POST') return jsonResponse({ error: 'Use POST.' }, 405);

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return jsonResponse({ error: 'Supabase function environment is incomplete.' }, 500);
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
    });
    const { data: caller, error: callerError } = await userClient.auth.getUser();
    if (callerError || !caller.user) return jsonResponse({ error: 'Sign in first.' }, 401);
    if (!isAdmin(caller.user.app_metadata)) {
      return jsonResponse({ error: 'Only an administrator can create accounts.' }, 403);
    }

    const parsed = validateRequest(await req.json().catch(() => null));
    if (typeof parsed === 'string') return jsonResponse({ error: parsed }, 400);

    const admin = createClient(supabaseUrl, serviceRoleKey);
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: parsed.email,
      password: parsed.password,
      email_confirm: true,
    });
    if (createError || !created.user) {
      const exists = /already|registered|exists/i.test(createError?.message ?? '');
      return jsonResponse(
        { error: exists ? 'An account with this email already exists.' : 'Could not create the account.' },
        exists ? 409 : 500,
      );
    }

    const userId = created.user.id;
    const { error: userRowError } = await admin.from('user').upsert({
      id: userId,
      uid: userId,
      email: parsed.email,
      role: 'clinician',
      created_time: new Date().toISOString(),
    });
    const { error: doctorError } = userRowError
      ? { error: userRowError }
      : await admin.from('doctor').insert({
          id: documentId(),
          user_Id: `user/${userId}`,
          auth_user_id: userId,
        });
    if (doctorError) {
      // Do not leave a half-made account behind.
      await admin.from('user').delete().eq('id', userId);
      await admin.auth.admin.deleteUser(userId);
      return jsonResponse({ error: 'Could not finish setting up the account.' }, 500);
    }

    console.log(JSON.stringify({
      event: 'clinician_account_created',
      created_user_id: userId,
      by_admin: caller.user.id,
    }));
    return jsonResponse({ ok: true, user_id: userId });
  });
}
