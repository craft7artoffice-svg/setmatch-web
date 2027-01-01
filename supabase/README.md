# Supabase (database, login, storage)

- Project: `setmatch` (ref nhybxfclbyobqlanftot), region eu-central-1 (Frankfurt).
- The live database is the source of truth. Migrations applied so far: core_schema_part1, core_schema_part2,
  seed_reference, storage_private_buckets, tighten_function_execute, policy_helpers_for_anon.
  The files in `migrations/` are the readable versions of the schema (the seed file is the generator's first draft;
  the applied seed has cleaned option lists).
- All protection is in the database: row level security on every table, guard triggers, private storage buckets.
  The publishable key in `assets/app.js` is public by design.
