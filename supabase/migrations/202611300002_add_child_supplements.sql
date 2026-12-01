-- Postnatal Phase 2: vitamin A and deworming as schedule data, identical to
-- DawaMom 202611300004. Recording, voiding and sync reuse the immunisation
-- RPCs and events unchanged.
--
-- CLINICAL VERIFICATION REQUIRED BEFORE RELEASE: vitamin A at 6 months then
-- every 6 months to 59 months; deworming every 6 months from 12 to 59 months.
-- Check against current Zambia Child Health Week guidance.

begin;

alter table public.child_vaccine_schedule
  add column if not exists category text not null default 'vaccine';
alter table public.child_vaccine_schedule
  drop constraint if exists child_vaccine_schedule_category_check;
alter table public.child_vaccine_schedule
  add constraint child_vaccine_schedule_category_check
  check (category in ('vaccine', 'vitamin_a', 'deworming'));

insert into public.child_vaccine_schedule (
  vaccine_code, vaccine_name, dose_number, dose_label, age_in_days,
  display_order, active, category, clinical_note
) values
  ('VITA', 'Vitamin A 100,000 IU', 1, 'Vitamin A 1', 183, 301, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 2, 'Vitamin A 2', 365, 302, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 3, 'Vitamin A 3', 548, 303, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 4, 'Vitamin A 4', 730, 304, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 5, 'Vitamin A 5', 913, 305, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 6, 'Vitamin A 6', 1096, 306, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 7, 'Vitamin A 7', 1278, 307, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 8, 'Vitamin A 8', 1461, 308, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('VITA', 'Vitamin A 200,000 IU', 9, 'Vitamin A 9', 1643, 309, true, 'vitamin_a',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 1, 'Deworming 1', 365, 401, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 2, 'Deworming 2', 548, 402, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 3, 'Deworming 3', 730, 403, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 4, 'Deworming 4', 913, 404, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 5, 'Deworming 5', 1096, 405, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 6, 'Deworming 6', 1278, 406, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 7, 'Deworming 7', 1461, 407, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.'),
  ('DEWORM', 'Albendazole or mebendazole', 8, 'Deworming 8', 1643, 408, true, 'deworming',
    'Verify dose and timing against current Zambia Child Health Week guidance.')
on conflict (vaccine_code, dose_number) do nothing;

notify pgrst, 'reload schema';

commit;
