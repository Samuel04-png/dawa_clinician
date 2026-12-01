begin;

-- Clinical schedule defaults agreed 2026-12-01 while Dr Kalisto's review is
-- pending. Sources:
--   * Malaria vaccine in Zambia: launched 27 Oct 2025 in 83 of 88 target
--     districts, remaining 5 in 2026 (no district targeting needed).
--     https://www.afro.who.int/countries/zambia/news/zambia-launches-malaria-vaccine-protect-over-half-million-children
--     https://www.gavi.org/vaccineswork/zambia-rolls-out-malaria-vaccine-and-not-moment-too-soon
--     Sources name different products (R21/Matrix-M vs RTS,S), so the label
--     stays generic: "Malaria vaccine".
--   * Birth-dose windows (OPV 0 within 14 days; BCG catch-up to 12 months):
--     WHO summary of routine immunization recommendations (Table 1, Jan 2025)
--     https://cdn.who.int/media/docs/default-source/immunization/immunization_schedules/table_1_january_2025_web_english.pdf
--   * Vitamin A 100,000 IU at 6-11 months then 200,000 IU every 6 months to 59
--     months; albendazole 200 mg under 24 months, 400 mg from 24 months, every
--     6 months from 12 months: Zambia's 6-monthly Child Health Week rounds.
--   * IPV 2 and OPV 4 stay inactive: no Zambian source confirms them.

alter table public.child_vaccine_schedule
  add column if not exists max_age_in_days integer;
alter table public.child_vaccine_schedule
  drop constraint if exists child_vaccine_schedule_max_age_check;
alter table public.child_vaccine_schedule
  add constraint child_vaccine_schedule_max_age_check check (
    max_age_in_days is null or (age_in_days is not null and max_age_in_days >= age_in_days)
  );

comment on column public.child_vaccine_schedule.max_age_in_days is
  'Oldest age (days) at which the dose may still be given. After it the dose is shown as "window passed", not overdue.';

update public.child_vaccine_schedule
set max_age_in_days = 14,
    clinical_note = 'Birth dose: give within the first 14 days (WHO Table 1, Jan 2025).'
where vaccine_code = 'OPV' and dose_number = 0;

update public.child_vaccine_schedule
set max_age_in_days = 365,
    clinical_note = 'Give at birth; catch-up allowed up to 12 months (WHO Table 1, Jan 2025).'
where vaccine_code = 'BCG' and dose_number = 1;

update public.child_vaccine_schedule
set active = true,
    vaccine_name = 'Malaria vaccine',
    dose_label = 'Malaria ' || dose_number,
    clinical_note = 'Zambia national rollout from 27 Oct 2025 (WHO AFRO, Gavi). Product varies by source; label kept generic.'
where vaccine_code = 'MALARIA' and dose_number between 1 and 4;

update public.child_vaccine_schedule
set clinical_note = 'Inactive: no Zambian source confirms IPV dose 2 at 9 months. Clinical review pending.'
where vaccine_code = 'IPV' and dose_number = 2;

update public.child_vaccine_schedule
set clinical_note = 'Inactive: OPV 4 has no defined due age in Zambian guidance found. Clinical review pending.'
where vaccine_code = 'OPV' and dose_number = 4;

update public.child_vaccine_schedule
set clinical_note = 'Child Health Week round: 100,000 IU at 6-11 months, then 200,000 IU every 6 months to 59 months.'
where vaccine_code = 'VITA';

update public.child_vaccine_schedule
set vaccine_name = case when age_in_days < 730 then 'Albendazole 200 mg' else 'Albendazole 400 mg' end,
    clinical_note = 'Child Health Week round: every 6 months from 12 to 59 months; 200 mg under 24 months, 400 mg from 24 months.'
where vaccine_code = 'DEWORM';

notify pgrst, 'reload schema';

commit;
