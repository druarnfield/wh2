# SSAS extraction: interface for a wrapping tool

For a program that embeds DuckDB and drives the `xmla` extension from our fork (`druarnfield/xmla-extension`, branch `claude/chunked-execute`). It describes what the tool calls and what it can rely on. The full argument reference is `website/docs/reference/functions.md` in the fork.

Written 2026-12-17. What has and has not been run against a real server is at the end.

## Setup, once per connection

```sql
LOAD '/path/to/xmla.duckdb_extension';   -- DuckDB must be started with unsigned extensions allowed
CREATE OR REPLACE SECRET ssas (TYPE xmla, HOST '...', PORT 12345, MECHANISM 'ntlm', USER '...', PASSWORD '...');
```

The extension loads only into the exact DuckDB version it was built for (2.0.1 today). For a named instance, `HOST` is the bare hostname and `PORT` the instance's own port.

## One extraction

The tool owns the calendar. It works out which values to load and passes them; the extension knows nothing about periods.

```sql
COPY (
  FROM xmla_execute('secret=ssas', $statement, catalog := $database,
      chunk_column   := '[Calendar].[Month Key]',     -- or 'Calendar[Month Key]' for DAX
      chunk_values   := ['202601', '202602', '202603'],
      chunk_size     := 1,
      chunk_parallel := 4,
      timeout_after  := 299,
      chunk_on_error := 'skip',
      run_id         := 'load-42')
) TO 'out.parquet';
```

Table-function arguments must be constants, so a computed list goes through a variable: `SET VARIABLE v = [...]`, then `chunk_values := getvariable('v')`.

### What the statement must look like

| Language | Rule |
|---|---|
| MDX | Put `{{chunk}}` where the set of members for the chunk column goes. The extension replaces it with `{[D].[H].&[v1], [D].[H].&[v2]}`. The automatic wrapper (no placeholder) fails on large cross joins and should not be relied on. |
| DAX | Write the query with no filter on the chunk column; the extension wraps it in `CALCULATETABLE(..., 'T'[C] IN {...})`. `{{chunk}}` also works, as a table constructor. |

A list of numbers is written as numbers, a list of dates as dates, anything else as text. For MDX, values are member keys.

## What comes back

- **Rows arrive as chunks finish, not in value order.** Sort in SQL if order matters.
- **Columns** are the server's, with short names by default (`names := 'full'` keeps the server's). Planning the statement runs chunks until one returns a result, to learn the columns.
- **Types** are fixed by that first chunk. Declared types hold. MDX measures are `DOUBLE`. MDX attribute columns are text, because the server declares them so. A later value that does not fit its column fails the statement and names the column. A tool that manages its own target types can pass `types := 'text'` and get every column as `VARCHAR`.
- **Memory** follows the chunks in flight (about `chunk_parallel` responses), not the size of the run.

## Progress and outcomes: `xmla_run_log`

```sql
SELECT * FROM xmla_run_log('load-42');
```

| Column | Type | Meaning |
|---|---|---|
| `chunk_values` | `VARCHAR[]` | The values in the chunk. |
| `status` | `VARCHAR` | `queued`, `running`, `done`, `failed`, `split`. |
| `seconds` | `DOUBLE` | How long it ran. |
| `rows` | `BIGINT` | Rows returned. |
| `error` | `VARCHAR` | Why it failed. |
| `cancel` | `VARCHAR` | For a chunk stopped at the time limit: `acknowledged` or `refused: ...`. |

- The log lives in the process. Query it from a **second connection** to the same DuckDB instance while the first is running the extraction; that is the progress feed. Each call is a fresh snapshot.
- An id that has not started yet returns no rows, so polling can begin before the extraction does.
- The newest 64 runs are kept. Reusing an id replaces the earlier run. Use a new id per attempt.
- `split` means the chunk was stopped at the time limit and replaced by two smaller chunks, which have their own rows. To find what finally happened to a value, ignore `split` rows.

### Deciding what to re-run

With `chunk_on_error := 'skip'` the statement succeeds with the rows of the chunks that worked. Afterwards:

```sql
SELECT unnest(chunk_values) AS value, error FROM xmla_run_log('load-42') WHERE status = 'failed';
```

Those values are missing from the output and are the ones to run again. Without `'skip'`, the first failure fails the whole statement and no output should be kept.

If no chunk returns a result at all, the statement fails even with `'skip'`, because there are no columns to report.

## Failure behaviour to design around

| Situation | What happens |
|---|---|
| The server reports an error for a chunk | Not retried. `failed`, with the server's message. |
| A connection drops | That chunk is retried once on a new login. |
| A chunk of several values reaches `timeout_after` | Its connection is closed, the server is asked to cancel it, and it is run again as two halves. Logged as `split`. |
| A chunk of one value reaches `timeout_after` | `failed`: "was stopped at the time limit". Chunking cannot fix this; the query has to be made cheaper. |
| The statement is cancelled, or a chunk fails without `'skip'` | Other workers stop within about a second. |

`timeout_after` is the limit on one whole query. Set it just under the server's own limit. The connection-string `timeout` is different: it only bounds how long the server may stay silent.

DuckDB's own query progress for the statement reports the share of values dealt with.

## What has been run against a real server

One Tabular database, one 30-column query, 2026-12-17.

| Piece | Status |
|---|---|
| MDX with `{{chunk}}`, explicit values | Matches the hand-written query exactly |
| MDX with `{{chunk}}`, values discovered between bounds | Works |
| DAX automatic wrapper | Matches the hand-written query |
| `timeout_after` stopping a query | Works |
| Splitting a chunk stopped at the limit | Works |
| `chunk_parallel` 3 and 4, a 24-period run | Works (earlier build, which collected all rows before returning) |
| Streaming of rows as chunks finish | Works: 24 periods, 320,202 rows, peak memory 688 MiB against 850 MiB before |
| `run_id` and `xmla_run_log`, read after the run | Works: 24 rows, all `done`, row counts add up |
| `chunk_on_error := 'skip'` | Works: failed chunk logged, statement succeeded |
| Cancel by session id | Refused by the server: an ordinary account has no permission to cancel. Expect `refused: ...` in the `cancel` column; closing the connection is what stops the query |
| Reading the log from a second connection during a run | Not yet run |
| Whether a stopped query really ends on the server | Not verifiable from an ordinary account: listing sessions is refused too. Needs a server administrator |
