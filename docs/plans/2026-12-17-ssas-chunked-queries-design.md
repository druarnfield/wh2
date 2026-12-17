# Chunked SSAS queries: design

Date: 2026-12-17. Status: design agreed, not built.

## Problem

The SSAS server cancels any query that runs longer than 5 minutes. A query over many periods can exceed that even when each period alone is quick. The earlier Go tools handled this by writing the query as a template with a period placeholder and sending one query per period. That works but is tied to periods, to one period per query, and to queries that cannot be run as written in any other client.

Rule carried over from those tools: if a single period takes longer than 5 minutes, the query must be optimised. Chunking is not expected to rescue it.

## Goal

Let `xmla_execute` in our fork of the extension (`druarnfield/xmla-extension`) split one statement into several server queries on the values of a chosen column, and return the combined rows as one result.

- Any column, not only a period.
- The statement is a plain, runnable query. The extension adds the filter.
- Several values can share one server query.

## Where it lives

The extension does the mechanics for one statement: build each chunk's query, run the chunks on one connection, combine the rows, report failures. The Go tool, when it exists, decides which values to ask for and records what has been loaded. It gets resume and parallelism by passing a subset of values per call and making several calls. Nothing in this design depends on the tool.

## Interface

Four new optional named arguments on `xmla_execute`. Without `chunk_column` the function behaves exactly as it does now, and giving any of the other three without it is a bind error.

| Argument | Type | Meaning |
|---|---|---|
| `chunk_column` | `VARCHAR` | The column to split on. Either the DAX form `'Table'[Column]` (quotes optional when the table name has no spaces) or an MDX hierarchy `[Dimension].[Hierarchy]`. |
| `chunk_values` | list of any one type | The values to split on, in the order to run them. Omitted or `NULL` means discover them. An empty list is a bind error. |
| `chunk_from`, `chunk_to` | `VARCHAR` | Inclusive bounds applied to discovered values, compared as text. Either may be given alone. A bind error when `chunk_values` is given. |
| `chunk_size` | `INTEGER` | Values per server query, 1 or more. Default 1. |

Example, with made-up names:

```sql
FROM xmla_execute('secret=ssas',
    'EVALUATE SUMMARIZECOLUMNS(''Calendar''[Month Key], ''Shop''[City], "Units", [Units])',
    catalog := 'Sales',
    chunk_column := '''Calendar''[Month Key]',
    chunk_from := '202507', chunk_to := '202603');
```

`types` and `names` apply to the combined result as they do today.

DuckDB accepts only constants as table-function arguments, so a list computed in SQL is passed through a variable (`SET VARIABLE v = (...)`, then `chunk_values := getvariable('v')`).

### Value literals

How a value is written into the query depends on its type:

- **Explicit list.** A list of a numeric SQL type is written as numbers; a list of a date or timestamp type is written with the query language's date constructor; anything else is written as text. The caller chooses by the type of the list.
- **Discovered values.** The type the server reports for the column (already available from the response, see the handover) decides in the same way.

Text is escaped for the target language: a `"` is doubled in DAX, a `]` is doubled in an MDX member key.

## Building each chunk's query

The language is decided the way the extension already classifies a statement by its first keyword: `EVALUATE`, `DEFINE` and `VAR` mean DAX; `SELECT` and `WITH` mean MDX. A DAX statement needs a DAX-form `chunk_column` and an MDX statement an MDX-form one; a mismatch is a bind error.

Three routes, tried in this order.

1. **Placeholder.** If the statement contains `{{chunk}}`, each occurrence is replaced by the chunk's values and nothing else is changed. In DAX the replacement is a table constructor, `{"a", "b"}`. In MDX it is a set of members, `{[D].[H].&[a], [D].[H].&[b]}`. This is the fallback for statements the wrappers below cannot handle.

2. **DAX wrapper.** The table expression after `EVALUATE` is wrapped:

   ```
   EVALUATE CALCULATETABLE( <expression>, 'Table'[Column] IN {<values>} )
   ```

   A `DEFINE` block before `EVALUATE` is kept. `ORDER BY` and `START AT` after the expression are kept after the wrapper. Finding `EVALUATE`, `ORDER BY` and `START AT` ignores text inside strings, bracketed names, quoted table names and comments, and nested parentheses. A statement with more than one `EVALUATE` is a bind error that suggests the placeholder.

3. **MDX wrapper.** The cube named in the outermost `FROM` is replaced by a subselect:

   ```
   FROM ( SELECT {<members>} ON 0 FROM [Cube] )
   ```

   The outermost `FROM` is found with the same care for strings, brackets, comments and parentheses. A `FROM` that is already a subselect is wrapped the same way, by nesting. If no outermost `FROM [Cube]` is found, it is a bind error that suggests the placeholder.

`chunk_column` is validated against its two shapes before use, so neither it nor the values can add query text.

The existing read-only check runs on the original statement and again on every built query.

## Discovering values

Used when `chunk_values` is omitted. One query on the same connection, before the chunks:

- DAX column: `EVALUATE VALUES('Table'[Column])`.
- MDX hierarchy: the `MDSCHEMA_MEMBERS` rowset restricted to that hierarchy, taking each member's key and leaving out the All member.

Blank values are dropped. The rest are sorted as text, ascending, then cut by `chunk_from` and `chunk_to`. If nothing is left it is an error that names the column and the bounds. Returning an empty result would need the result's columns, which are only known by running a query.

Discovery returns every value the column has, including ones with no data (future periods, for example). Each costs a query that returns nothing. `chunk_to` is how the caller avoids that.

## Execution

- **One connection.** Discovery and every chunk run on one session, one after another, in list order. Values are grouped into chunks of `chunk_size` in that order; the last chunk may be smaller.
- **At bind time, all chunks collected as parsed rows.** This is where `xmla_execute` runs today. Streaming chunk by chunk was considered and rejected for now: the result's column types must be fixed before the first row is handed to DuckDB, and a measure column's type comes from its values, which can differ between chunks (integers in one, decimals in another). Collecting first lets the existing type rules run over all chunks together. Each chunk's raw response is released once parsed, so memory held is the parsed rows, not the response text.
- **Combining.** Columns are matched by name. The column list is the first chunk's, with any column that first appears in a later chunk appended. A column's type is resolved across all chunks with the existing widening rule.
- **Cancellation.** The query's interrupt flag is checked between chunks.
- **Output.** Rows in chunk order. No column is added; the chunk column appears only if the statement selects it.

## Failures and the time limit

- The client timeout defaults to 600 seconds, longer than the server's limit, so the server's own cancellation error reaches the client. No change is needed.
- **A server error on a chunk fails the whole statement and is not retried.** The error keeps the server's message and adds the chunk's position, its values (first and last when there are many) and how long it ran: `chunk 7 of 9 (202601) failed after 300 s: <server message>`. A chunk that hits the limit is, by the rule above, a query to optimise.
- **A dropped connection is retried once** for that chunk, after opening a new session. A second failure fails the statement with the same added detail.
- **No partial result.** A caller that wants the periods that did succeed passes fewer values per call.

## Code layout

In the fork:

| File | Contents |
|---|---|
| `src/xmla/chunking.cpp`, `src/include/xmla/chunking.hpp` (new) | Pure functions, no DuckDB and no network: parse and validate `chunk_column`, render literals, group values, apply bounds, the placeholder route and the two wrappers. |
| `src/xmla/rowset.cpp` | Append one parsed rowset to another, matching columns by name and widening types. |
| `src/xmla_functions.cpp` | The new arguments, the chunk loop, the interrupt check, error decoration, the one reconnect. |
| `website/docs/reference/functions.md` | Reference for the arguments and the three routes. |

## Testing

Without a server (the fork's hermetic unit tests):

- `chunk_column` parsing: both shapes, quoted table names, rejected input.
- Literals: text, numbers, dates, escaping in both languages.
- Grouping and bounds, including a last short chunk and bounds that leave nothing.
- Placeholder substitution in DAX and MDX.
- DAX wrapper: plain `EVALUATE`; with `DEFINE`; with `ORDER BY` and `START AT`; keywords inside strings, bracketed names and comments; two `EVALUATE`s refused.
- MDX wrapper: plain `FROM [Cube]`; with `WITH` members; with `WHERE`; `FROM` inside a string or comment; an existing subselect.
- Combining rowsets: differing column sets, a type that widens in a later chunk.
- A multi-chunk run against the fork's fake server: one login, queries in order, a server fault on chunk 2 reported with its values, a dropped connection retried once.

On the real server, before relying on it:

1. `SUMMARIZECOLUMNS` inside the DAX wrapper returns the same rows as the same query with the filter written by hand.
2. The MDX subselect returns the same rows as the same query with the members written by hand.
3. One query run chunked and unchunked: same row count, same sum in every numeric column.
4. The text of the server's 5 minute cancellation error, captured from a deliberately slow query.
5. Discovery on a period column, with and without bounds.

## Not included

- Period patterns and the fiscal calendar. A SQL macro in wh2 can produce the list and pass it as `chunk_values`.
- Parallel chunks, automatic chunk sizing, and resuming a failed run. These belong to the tool.
- Progress output during a long run.
- Chunking on more than one column, and chunking in `xmla_discover` or through `ATTACH`.
- Streaming rows before all chunks have arrived.

## Risks

- **The wrappers are unproven.** Whether `SUMMARIZECOLUMNS` is accepted inside `CALCULATETABLE` on this server version, and whether a subselect gives the same numbers as an explicit filter for every measure, can only be settled by server tests 1 and 2. If the DAX wrapper fails, the placeholder becomes the main route for DAX.
- **A subselect is not always the same as a filter.** Calculated members and measures that look outside the current selection can behave differently under a subselect. Test 2 covers one query, not all.
- **A long run is silent** until it finishes or fails, and a failure late in the run discards the earlier chunks.
- **Memory grows with the whole result**, since all chunks are held before any row is returned.
- **`EXPLAIN` and `DESCRIBE` run every chunk**, because execution is still at bind time.

## Added after the first server tests (2026-12-17)

Three things listed under "Not included" were built in the extension after all, because the tool does not exist yet and they were wanted now.

- **`timeout_after`.** A limit in seconds on one whole query, from request to last byte, enforced by closing the connection so the server abandons the query. The server sends complaints for queries that reach its limit, so the client stops one second short. Applies with or without chunking.
- **Splitting on timeout.** A chunk of several values stopped at `timeout_after` is run again as two halves on a new connection, recursively. A chunk of one value fails the statement, by the rule at the top of this document. Full automatic sizing (growing chunks toward a target time) was considered and left out: all chunks already share a login, so larger chunks save little, and each wrong guess costs a full time limit.
- **`chunk_parallel`.** Up to 16 chunks at once, each on its own session. Logins are made one at a time. Rows are returned in chunk order. The first failure stops new chunks from starting; running ones finish or reach their limit.

Also learned from the server: the MDX subselect wrapper fails on a large cross join, so MDX queries of that kind use the `{{chunk}}` placeholder; and the server can report an error inside a normal response, which the extension now raises.

## Reshaped for a wrapping tool (2026-12-17)

The caller will be a program that embeds DuckDB, not a person at a prompt. That changed four things.

- **Rows stream out as chunks finish.** The chunk loop moved from planning into the scan. Planning runs chunks until one returns a result, to learn the columns. This reverses the earlier decision to collect everything first, at the price that had been named for it: types are fixed after one chunk. A declared type holds; an undeclared one (every MDX measure) is `DOUBLE` unless the first chunk shows otherwise, and a later value that does not fit is an error. Rows are in the order chunks finish.
- **A run log replaces progress output.** `run_id` plus `xmla_run_log(run_id)`: one row per chunk, held in the process, readable from a second connection during the run.
- **`chunk_on_error := 'skip'`** replaces all-or-nothing: the statement returns what worked and the log says what to run again.
- **Cancel by session id** when a query is stopped at the time limit, from a second connection, in addition to closing the first.

Period patterns, query-file headers and a friendlier command line were dropped: the tool owns those. The contract is in `spikes/03-ssas-xmla/TOOL-INTERFACE.md`.
