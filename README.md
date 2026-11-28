# EduSphere (foundation step)

LMS: Next.js + Express + FastAPI + PostgreSQL + Redis.

## Status
| Piece | State |
|---|---|
| PostgreSQL schema + migration | written (`db/migrations/001_init.sql`) |
| Docker Compose (postgres, redis, migrate) | written |
| Express API, FastAPI service, Next.js web | not started |

## Run
```
cp .env.example .env     # set a real password
docker compose up migrate
docker compose exec postgres psql -U edusphere -c '\dt'
```

## Service ownership
- **Express API** owns and writes all business data.
- **FastAPI analytics** reads through `analytics_ro` (read-only); grading logic is pure functions called by Express.
- **Redis** is cache and BullMQ only, never the source of truth.

## Key integrity decisions
- `UNIQUE(enrollment_id, version_id, attempt_no)` plus a partial unique index on open attempts means concurrent requests cannot exceed attempt limits; the API still checks the limit inside a transaction with `SELECT ... FOR UPDATE` on the enrollment row.
- Assessment versions are immutable once published, so regrading and audits stay reproducible.
- `certificates.enrollment_id` is UNIQUE, so double issuance is impossible.
- Correct answers live only in `question_options.is_correct` and are never serialized to learners.
- `audit_log` records grade, enrollment and certificate changes with the request ID.

## Not yet verified
The SQL has not been run against a live Postgres in this session.
