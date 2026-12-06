# WHO Child Growth Standards: bundled LMS tables

`who_growth_lms.json` holds the L, M and S columns of the WHO Child Growth
Standards (2006) z-score **expanded tables**, converted without modification
(values rounded only to the precision WHO publishes).

| Key | WHO file | x |
| --- | --- | --- |
| `wfa` | `wfa-{boys,girls}-zscore-expanded-tables.xlsx` | age in days, 0–1856 |
| `lhfa` | `lhfa-{boys,girls}-zscore-expanded-tables.xlsx` | age in days, 0–1856 (length to 730 days, height from 731) |
| `wfl` | `wfl-{boys,girls}-zscore-expanded-table.xlsx` | length 45–110 cm (under 24 months, lying) |
| `wfh` | `wfh-{boys,girls}-zscore-expanded-tables.xlsx` | height 65–120 cm (24–60 months, standing) |
| `hcfa` | `hcfa-{boys,girls}-zscore-expanded-tables.xlsx` | age in days, 0–1856 (added 2026-12-06) |
| `bfa` | `bfa-{boys,girls}-zscore-expanded-tables.xlsx` | age in days, 0–1856; length-based to 730 days, height-based from 731 (added 2026-12-06) |

Source: https://www.who.int/tools/child-growth-standards/standards (files on
`cdn.who.int/media/docs/default-source/child-growth/child-growth-standards/indicators/`).
Downloaded 2026-11-30. SHA-256 of each source file is stored in the JSON
(`source_sha256`). The same JSON is bundled in DawaMom and DawaClinician and must
stay identical in both apps.

`test/fixtures/who_growth_reference_vectors.json` holds WHO's own published SD
values (−3, −2, 0, +2, +3) for sampled rows; the unit tests check the z-score
calculator reproduces them.

