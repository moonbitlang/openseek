# trajectory_service — Shared Live Trajectory & Job Query Service

Shared runtime-agnostic service library consumed by both live HTTP hosts:

- **CLI `inspect`** (`moonbitlang/inspect`) for lock-free directory inspection,
- **OpenSeek Desktop** (`desktop/backend/engine`) for locked in-process loopback serving.

## Responsibilities

- `cache.mbt` — Bounded LRU incremental `.jsonl` parse cache (`ParsedSessionCache`), FNV-1a file stamp fingerprinting (`files_token`), lane prompt helper (`first_prompt_of`), and session envelope reader (`session_envelope_json`).
- `run.mbt` — Built `Trajectory` response cache (`TrajectoryCache`, `TrajectoryEntry`), shared live HTTP run serializer (`serve_trajectory`), run-root resolution (`resolve_root_session_id`), `?lazy=1` / `?expand=` viewer pruning serialization, and `?turn=` subtree slicing.
- `routes.mbt` — Shared `/api/*` request router (`TrajectoryRoute`, `parse_api_route`, `parse_open_job_query`, percent-lossy query parsing, and `cursor`/`offset` job paging parameter resolution).
- `jobs.mbt` — Safe job component validation (`valid_job_component`), UUID stem resolution (`job_storage_name`), UTF-8-aligned 64 KiB `.out` paging (`read_output_window`), generation disambiguation (`find_job_hits`), and lightweight `JobMetadata` extraction (`read_session_job_metadata`).
