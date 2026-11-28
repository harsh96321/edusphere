-- EduSphere core schema. Owner of all business data: Express API.
-- FastAPI analytics service reads via a read-only role (see bottom).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS citext;

CREATE TYPE user_role AS ENUM ('learner','instructor','author','assessor','admin');
CREATE TYPE course_status AS ENUM ('draft','published','archived');
CREATE TYPE enrollment_status AS ENUM ('pending_payment','active','completed','cancelled');
CREATE TYPE attempt_status AS ENUM ('in_progress','submitted','graded','expired','void');
CREATE TYPE submission_status AS ENUM ('submitted','under_review','graded','returned');
CREATE TYPE question_type AS ENUM ('mcq_single','mcq_multi','true_false');
CREATE TYPE lesson_type AS ENUM ('video','text','file');

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email citext NOT NULL UNIQUE,
  password_hash text NOT NULL,
  full_name text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE user_roles (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role user_role NOT NULL,
  PRIMARY KEY (user_id, role)
);
CREATE TABLE refresh_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON refresh_tokens (user_id);

CREATE TABLE courses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES users(id),
  title text NOT NULL CHECK (length(title) BETWEEN 3 AND 200),
  description text NOT NULL DEFAULT '',
  status course_status NOT NULL DEFAULT 'draft',
  price_cents integer NOT NULL DEFAULT 0 CHECK (price_cents >= 0),
  pass_mark_pct numeric(5,2) NOT NULL DEFAULT 70 CHECK (pass_mark_pct BETWEEN 0 AND 100),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON courses (status);
CREATE INDEX ON courses (owner_id);
CREATE TABLE course_staff (
  course_id uuid NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role user_role NOT NULL CHECK (role IN ('instructor','author','assessor')),
  PRIMARY KEY (course_id, user_id, role)
);

CREATE TABLE topics (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id uuid NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  title text NOT NULL,
  position integer NOT NULL CHECK (position >= 0),
  UNIQUE (course_id, position) DEFERRABLE INITIALLY DEFERRED
);
CREATE TABLE lessons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  topic_id uuid NOT NULL REFERENCES topics(id) ON DELETE CASCADE,
  course_id uuid NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  title text NOT NULL,
  type lesson_type NOT NULL,
  content_ref text,
  duration_seconds integer CHECK (duration_seconds >= 0),
  position integer NOT NULL CHECK (position >= 0),
  UNIQUE (topic_id, position) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX ON lessons (course_id);
CREATE TABLE lesson_prerequisites (
  lesson_id uuid NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
  required_lesson_id uuid NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
  PRIMARY KEY (lesson_id, required_lesson_id),
  CHECK (lesson_id <> required_lesson_id)
);

CREATE TABLE enrollments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id),
  course_id uuid NOT NULL REFERENCES courses(id),
  status enrollment_status NOT NULL DEFAULT 'active',
  enrolled_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  UNIQUE (user_id, course_id)
);
CREATE INDEX ON enrollments (course_id, status);

CREATE TABLE lesson_progress (
  enrollment_id uuid NOT NULL REFERENCES enrollments(id) ON DELETE CASCADE,
  lesson_id uuid NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
  completed_at timestamptz,
  last_position_seconds integer NOT NULL DEFAULT 0 CHECK (last_position_seconds >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (enrollment_id, lesson_id)
);

CREATE TABLE assessments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id uuid NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  title text NOT NULL,
  max_attempts integer NOT NULL DEFAULT 3 CHECK (max_attempts >= 1),
  time_limit_seconds integer CHECK (time_limit_seconds > 0),
  due_at timestamptz,
  required_lesson_id uuid REFERENCES lessons(id)
);
CREATE TABLE assessment_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assessment_id uuid NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
  version integer NOT NULL CHECK (version >= 1),
  is_published boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (assessment_id, version)
);
CREATE TABLE questions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  version_id uuid NOT NULL REFERENCES assessment_versions(id) ON DELETE CASCADE,
  type question_type NOT NULL,
  prompt text NOT NULL,
  points numeric(6,2) NOT NULL DEFAULT 1 CHECK (points > 0),
  position integer NOT NULL
);
CREATE TABLE question_options (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  question_id uuid NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  label text NOT NULL,
  is_correct boolean NOT NULL DEFAULT false
);

CREATE TABLE attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id uuid NOT NULL REFERENCES enrollments(id),
  version_id uuid NOT NULL REFERENCES assessment_versions(id),
  attempt_no integer NOT NULL CHECK (attempt_no >= 1),
  status attempt_status NOT NULL DEFAULT 'in_progress',
  started_at timestamptz NOT NULL DEFAULT now(),
  submitted_at timestamptz,
  score numeric(6,2),
  max_score numeric(6,2),
  UNIQUE (enrollment_id, version_id, attempt_no),
  CHECK (status <> 'graded' OR score IS NOT NULL)
);
CREATE UNIQUE INDEX one_open_attempt ON attempts (enrollment_id, version_id) WHERE status = 'in_progress';
CREATE TABLE attempt_answers (
  attempt_id uuid NOT NULL REFERENCES attempts(id) ON DELETE CASCADE,
  question_id uuid NOT NULL REFERENCES questions(id),
  selected_option_ids uuid[] NOT NULL DEFAULT '{}',
  is_correct boolean,
  points_awarded numeric(6,2),
  PRIMARY KEY (attempt_id, question_id)
);

CREATE TABLE assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id uuid NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  title text NOT NULL,
  instructions text NOT NULL DEFAULT '',
  due_at timestamptz,
  max_file_bytes integer NOT NULL DEFAULT 10485760
);
CREATE TABLE rubric_criteria (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES assignments(id) ON DELETE CASCADE,
  name text NOT NULL,
  max_points numeric(6,2) NOT NULL CHECK (max_points > 0)
);
CREATE TABLE submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES assignments(id),
  enrollment_id uuid NOT NULL REFERENCES enrollments(id),
  file_key text,
  body text,
  status submission_status NOT NULL DEFAULT 'submitted',
  submitted_at timestamptz NOT NULL DEFAULT now(),
  feedback text,
  graded_by uuid REFERENCES users(id),
  graded_at timestamptz,
  UNIQUE (assignment_id, enrollment_id)
);
CREATE TABLE rubric_scores (
  submission_id uuid NOT NULL REFERENCES submissions(id) ON DELETE CASCADE,
  criterion_id uuid NOT NULL REFERENCES rubric_criteria(id),
  points numeric(6,2) NOT NULL CHECK (points >= 0),
  PRIMARY KEY (submission_id, criterion_id)
);

CREATE TABLE certificates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id uuid NOT NULL UNIQUE REFERENCES enrollments(id),
  serial text NOT NULL UNIQUE,
  issued_at timestamptz NOT NULL DEFAULT now(),
  final_score_pct numeric(5,2) NOT NULL
);

CREATE TABLE notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}',
  read_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON notifications (user_id, read_at);

CREATE TABLE idempotency_keys (
  key text NOT NULL,
  scope text NOT NULL,
  response jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (scope, key)
);
CREATE TABLE failed_jobs (
  id bigserial PRIMARY KEY,
  queue text NOT NULL,
  payload jsonb NOT NULL,
  error text NOT NULL,
  failed_at timestamptz NOT NULL DEFAULT now(),
  retried_at timestamptz
);
CREATE TABLE audit_log (
  id bigserial PRIMARY KEY,
  actor_id uuid REFERENCES users(id),
  action text NOT NULL,
  entity text NOT NULL,
  entity_id uuid,
  before jsonb,
  after jsonb,
  request_id text,
  at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON audit_log (entity, entity_id);

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'analytics_ro') THEN
    CREATE ROLE analytics_ro NOLOGIN;
  END IF;
END $$;
GRANT SELECT ON courses, topics, lessons, enrollments, lesson_progress,
  attempts, submissions, rubric_scores, certificates TO analytics_ro;
COMMIT;
