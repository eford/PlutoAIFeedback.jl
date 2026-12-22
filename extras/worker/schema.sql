-- One row per real LLM call (cache hits in the notebook never reach the Worker).
CREATE TABLE IF NOT EXISTS calls (
  id                INTEGER PRIMARY KEY AUTOINCREMENT,
  ts                TEXT NOT NULL,
  student           TEXT NOT NULL,   -- first 12 hex of sha256(API key); the notebook shows this to the student
  exercise          TEXT NOT NULL,
  response_chars    INTEGER,
  response_hash     TEXT,            -- lets you count DISTINCT attempts per exercise
  response_text     TEXT,            -- NULL unless LOG_RESPONSES = "1"
  status            INTEGER,
  prompt_tokens     INTEGER,
  completion_tokens INTEGER,
  latency_ms        INTEGER
);
CREATE INDEX IF NOT EXISTS calls_student ON calls (student, ts);

-- Example queries (npx wrangler d1 execute class-feedback --remote --command "...")
--
-- Token use per student:
--   SELECT student, COUNT(*) calls, SUM(prompt_tokens + completion_tokens) tokens
--   FROM calls GROUP BY student ORDER BY tokens DESC;
--
-- Distinct attempts per student and exercise (effort, not correctness):
--   SELECT student, exercise, COUNT(DISTINCT response_hash) attempts
--   FROM calls WHERE status = 200 GROUP BY student, exercise;
--
-- Heavy hitters in the last day:
--   SELECT student, COUNT(*) FROM calls WHERE ts > datetime('now','-1 day') GROUP BY student ORDER BY 2 DESC;
