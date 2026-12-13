import { assertEquals } from 'jsr:@std/assert@1';
import { isAdmin, validateRequest } from './index.ts';

Deno.test('only the admin role passes', () => {
  assertEquals(isAdmin({ role: 'admin' }), true);
  assertEquals(isAdmin({ role: ' Admin ' }), true);
  assertEquals(isAdmin({ role: 'clinician' }), false);
  assertEquals(isAdmin({}), false);
  assertEquals(isAdmin(undefined), false);
});

Deno.test('validates email and password', () => {
  assertEquals(validateRequest(null), 'Send an email and a password.');
  assertEquals(validateRequest({ email: 'nope', password: 'longenough' }), 'Enter a valid email address.');
  assertEquals(validateRequest({ email: 'a@b.test', password: 'short' }), 'The password needs 8 to 72 characters.');
  assertEquals(validateRequest({ email: ' New.Nurse@Example.test ', password: 'longenough' }), {
    email: 'new.nurse@example.test',
    password: 'longenough',
  });
});
