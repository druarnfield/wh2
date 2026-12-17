# ssas-test patched image

The `:report` image with the `xmla` extension built from our fork, `druarnfield/xmla-extension`, instead of upstream. Everything else is the same: same commands, same `ssas.env`.

Image: `ghcr.io/druarnfield/wh2-ssas-test:patched`

## Why

An MDX query returning 12,864 rows by 30 columns took 75 to 100 seconds through the extension and 11 seconds in a Windows MDX client. During the 100-second run DuckDB used 99 seconds of CPU (61 user, 37 system), so the time went in the client, not on the server or the network.

The extension's source (upstream commit `c6112da`) has two places where `xmla_execute` and `xmla_discover` do work proportional to the square of the response size:

| Where | What it did | Cost |
|---|---|---|
| `MessageStream::ReceiveMessage` (`src/xmla/transport.cpp`) | After every network read, decoded the whole message again from its first byte, copying every record already received. | Each read costs the size of everything so far. |
| `ParseRowset` (`src/xmla/rowset.cpp`) | Gave the whole document to a parser that removes the consumed part from the front of its buffer before every row. | Each row costs a move of the rest of the document. |

Table scans through `ATTACH` use a separate streaming path and are not affected.

## The fix

Branch `claude/chunked-execute` of the fork, twelve commits on top of upstream `c6112da`. The first:

- `ReceiveMessage` reads one record at a time with the existing `ReceiveRecord` and appends each once. The 64 MiB limit on a message is kept.
- `ParseRowset` feeds the document to the same parser in 64 KiB slices, which is how the streaming path already feeds it.

Measured on the dev machine, with the two functions compiled on their own and given made-up input:

| Step | Input | Before | After |
|---|---|---|---|
| Receive | 40 MB message in 64 KiB records, 16 KiB reads | 45.4 s | 0.05 s |
| Receive | 40 MB message in 64 KiB records, 64 KiB reads | 11.9 s | 0.05 s |
| Parse | 106 MB rowset, 12,864 rows by 30 columns | 30.1 s | 0.26 s |

Before the fix, doubling the message size from 20 MB to 40 MB took the receive step from 1.9 s to 11.9 s.


The second commit:

- **Response size.** The fixed 64 MiB ceiling on one response is now `max_response_mb`, default 1024. Pass it in the connection string, for example `'secret=ssas max_response_mb=4096'`.
- **Timeout.** The default wait for the server to send anything goes from 30 to 600 seconds, since for an OLAP query that wait is the time the server spends computing. Opening the connection is still bounded at 30 seconds, so a wrong port is reported quickly. `timeout=` overrides it.
- **Response shape.** With `XMLA_DEBUG_SHAPE` set to a file path, the extension appends what each response looks like: everything before the first row, then that row's tags with the values removed. See below.

The extension's unit tests passed at that commit: the 140 it had, plus five added for these changes. The size and timeout options in the DuckDB-facing code were compile-checked only.

## Result against the real server

Same MDX query, same server, 2026-12-17: 12,864 rows by 30 columns.

| Client | Time |
|---|---|
| `:report` image (upstream extension) | 74.5 s and 100.7 s on two runs |
| `:patched` image, first two commits | 13.7 s (0.9 s user CPU, 0.5 s system) |
| Windows MDX client | 11 s |

Whether the `:patched` CSV is identical to the `:report` one was not compared.

The same query rewritten in DAX (`SUMMARIZECOLUMNS` with the same group-by columns, filters and 18 measures) returned the same number of rows in about half the time on the `:patched` image. Values were not compared between the two. One thing to watch when translating: an MDX member range (`a:b`) includes whatever the model sorts between the two ends, which here was a third value, so the DAX filter has to list every value.

With types and short names on by default, `check`, `discover`, `run` and `report` all ran against the server, and the typed result matched the raw one: same row count, and the same sum in every numeric column.

## Column types and names

The third and fourth commits. The capture described below showed what the server sends ahead of the rows: a schema block listing every column in order, each with a type, except MDX measure columns, which have no type there and instead mark each value (`xsi:type="xsd:double"`). MDX attribute columns and all three columns of the DAX sample are declared as strings.

The extension now reads that:

- **Column order** follows the server's schema, and a column with no values in any row is still present. Before, columns appeared in the order a value was first seen, so a column that was empty in the early rows moved to the end.
- **Types.** Each column of an `xmla_execute` or `xmla_discover` result gets the type the server reported, converted by DuckDB's own cast, so E notation is handled. A column the server calls a string stays text, including code columns with leading zeros. `types := 'text'` returns everything as `VARCHAR`, as before.
- **Names.** `[Dim].[Hierarchy].[Level].[MEMBER_CAPTION]` becomes `Level`, `[Measures].[Name]` becomes `Name` and `Table[Column]` becomes `Column`. Names that would collide are prefixed (`Dim_Level`), then numbered. `names := 'full'` keeps the server's names.

Both are the default from the fourth commit, so `run` saves typed, short-named CSVs with no extra arguments. The `report` command still profiles the raw result: it passes `types := 'text', names := 'full'` when the loaded extension accepts them.

The parser side has unit tests (152 pass, seven of them new).

Run against the real server on 2026-12-17 with both options asked for explicitly (third commit), the 30-column MDX result came back as 12 `VARCHAR` attribute columns and 18 `DOUBLE` measure columns, all 30 with short names and no collisions. The values were not compared with the untyped CSV, and `xmla_discover` and a DAX query were not tried with the options. The fourth commit, which makes them the default, has not been run against the server; that includes `check`, `discover` and `report`, which now get typed `xmla_discover` results.

## Chunked queries

The fifth to ninth commits (branch `claude/chunked-execute`). `xmla_execute` can split one statement into several server queries on the values of a column, to stay under a server's query time limit. Arguments: `chunk_column`, `chunk_values`, `chunk_from`, `chunk_to`, `chunk_size`. Design and plan: `docs/plans/2026-12-17-ssas-chunked-queries-design.md` and `-plan.md`. Reference: `website/docs/reference/functions.md` in the fork.

The statement building and the chunk loop have unit tests. The DuckDB side was compile-checked only.

First run against the server, 2026-12-17, MDX route only:

- A small query under the subselect wrapper returned its row.
- The 30-column test query returned nothing, chunked or with the same subselect written by hand. The capture showed why: the server had answered with an error inside a normal response ("cannot operate on a set with more than 4,294,967,296 tuples"). The same query with the member written on the axis runs. So the MDX wrapper cannot be relied on for a large cross join; the `{{chunk}}` placeholder is the route for those.
- That exposed a bug in the extension, upstream included: an error sent inside a response, with no SOAP fault, was read as an empty result. The tenth commit fixes it, so such a query now fails with the server's message. 173 unit tests pass.

- With the `{{chunk}}` placeholder in the MDX query, one chunk matched the hand-written query: 12,864 rows on both sides and the same sum in every numeric column.
- The DAX wrapper (`SUMMARIZECOLUMNS` inside `CALCULATETABLE`) also matched its hand-written query.

- MDX with the placeholder, values discovered between two bounds: three periods came back from one statement, one query per period on one login.

Not yet run: DAX discovery, `chunk_size` above 1, a dropped connection, and a query that hits the server's time limit (so the text of that error is still unknown).

### Time limit, splitting and parallel chunks

The eleventh commit adds three things, none yet run against the server:

- `timeout_after := 299` stops any one query after that many seconds by closing its connection. This is a limit on the whole query; the existing `timeout` only limits how long the server may stay silent.
- A chunk of several values stopped at that limit is run again as two halves. A chunk of one value fails the statement: that query has to be made cheaper.
- `chunk_parallel := N` runs N chunks at once, each on its own login, and returns rows in chunk order.

179 unit tests pass, also under the thread sanitizer. The real socket deadline and several real logins at once are not covered by those tests.

Against the server, 2026-12-17: three periods asked for as one chunk with `timeout_after := 20` came back complete in 82 seconds, including typing the password. One period takes about 13 seconds, so the three-period query was stopped at the limit and its halves run, which is the splitting working over a real connection. 
Same day:

- `chunk_parallel := 3` over the same three periods returned the same rows in 20.6 seconds, including the password prompt and container start. Three logins in one process worked.
- A single period with `timeout_after := 5` failed after 5 seconds with `chunk <value> was stopped at the time limit after 5 s`, as designed.


A 24-period backfill, same day: the 30-column MDX query with the placeholder, periods discovered between two bounds, `chunk_parallel := 4`, `timeout_after := 299`.

| Measure | Result |
|---|---|
| Periods returned | 24 of 24 |
| Rows | about 320,000 |
| Total time | 1 min 50 s, including the password prompt and container start |
| Peak CPU of the container | 153% of one core |
| Peak memory of the container | 850 MiB |
| Result as Parquet | 17 MB |

No chunk hit the limit and no login failed. One period alone takes about 13 seconds, so run one after another the same job would be around five minutes; that comparison is an estimate, not a measurement. The memory peak is mostly the four responses being decrypted and parsed at once, each about 100 MB of XML, on top of the rows already collected.

Not yet checked: on the server, that a query stopped at the limit really ends; the load this puts on the server; and more than four workers.

### Built for a wrapping tool

The twelfth commit reshapes chunked runs for a caller that is a program.

- Rows are handed to DuckDB as each chunk finishes, so memory follows the chunks in flight and not the whole run. Rows are no longer in value order.
- `run_id` names a run; `xmla_run_log(run_id)` returns one row per chunk (values, status, seconds, rows, error) and can be read from a second connection while the run is going.
- `chunk_on_error := 'skip'` records a failed chunk and carries on.
- A query stopped at `timeout_after` is also cancelled by session id from another connection.
- A failure or a cancelled statement stops the other workers within about a second.

191 unit tests pass, also under the thread sanitizer. The interface a tool should code against is in `../TOOL-INTERFACE.md`.

The same 24-period backfill on this build, 2026-12-17, with `run_id` set and the log read afterwards in the same process:

| Measure | Collect-all build | Streaming build |
|---|---|---|
| Periods returned | 24 of 24 | 24 of 24 |
| Rows | about 320,000 | 320,202 |
| Total time, including the password prompt | 1 min 50 s | 2 min 1 s |
| Peak CPU of the container | 153% | 170% |
| Peak memory of the container | 850 MiB | 688 MiB |

`xmla_run_log` returned 24 rows, all `done`, each with its own time (10 to 19 seconds) and row count (about 7,500 to 17,200), and the row counts add up to the total. So streaming, `run_id` and the log work over a real connection.

Memory fell by about a fifth, not by the multiple hoped for. What is left is mostly the four responses in flight, each held as XML while it is unsealed and parsed; the rows already delivered were the smaller part. The two total times include typing a password, so the 11 second difference is not evidence that streaming is slower.

Skip and cancel, same day: two values in one run with `timeout_after := 5` and `chunk_on_error := 'skip'`, one a period with no data and one a real period that needs about 13 seconds.

- The statement succeeded with 0 rows. Skip works.
- The log showed the empty period as `done` in 0.09 seconds with 0 rows, and the real one as `failed` after 5.09 seconds with the time-limit message.
- The cancel was **refused**: the server said the account does not have permission to perform a cancel operation. So for an ordinary account, closing the connection is the only way this stops a query. Whether the server then ends the query promptly is still not verified, and cannot be from this account: listing sessions was refused as well (no permission to call the Discover method for that rowset). A server administrator would have to look.

Still not run: reading the log from a second connection during a run.

## Capturing what the server sends

This records the envelope, any schema block, and the first row's tag names and attributes. It holds column and measure names but no values.

```bash
docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" \
  -e XMLA_DEBUG_SHAPE=/out/shape.xml -e SSAS_SHOW_ROWS=0 \
  -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test:patched run /queries
```

The file is appended to, one block per query, so delete `out/shape.xml` before a fresh capture. It is what decides how column types and names can be built into the extension: whether the server sends a schema block that lists each column with a type, and whether each cell carries its own type.

## Not yet known

- **Whether attribute columns that hold numbers or dates can be typed.** The server declares them as strings in an MDX result, so `types := 'server'` leaves them as text. Those still need a cast in SQL.
- **Memory use is still several times the response size.** `xmla_execute` holds the whole response while it is unsealed and parsed, so raising `max_response_mb` raises memory use with it.
- `ssas-test` passes the connection as `secret=ssas`, so `timeout` and `max_response_mb` can only be changed through the `sql` and `shell` commands for now.
- The fix has not been offered to the extension's authors.

## Use

```bash
docker pull ghcr.io/druarnfield/wh2-ssas-test:patched

docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" \
  -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test:patched run /queries
```

Compare the `Run Time` line and the saved CSV with the same query under the `:report` image.

## Moving to a newer fork commit

Change `XMLA_REF` in the Dockerfile to the new commit's full id and push; the workflow rebuilds and republishes `:patched`.

The Dockerfile builds in two steps so this is quick. The first step does a full build at a fixed base commit, which is where nearly all the time goes (DuckDB's own core), and GitHub Actions caches it. The second step moves to `XMLA_REF` and recompiles only the extension files that changed. The cache is dropped if it goes unused for about a week, and the next build after that is slow again. Changing `XMLA_BASE_REF`, `DUCKDB_TAG` or anything above them in the Dockerfile also forces the slow step.

For changes to the protocol code (`src/xmla/`), no image is needed to check them: the fork's unit tests compile without DuckDB in under a minute. From the fork's root:

```bash
g++ -O2 -std=c++17 -w -Isrc/include -Itest/cpp test/cpp/*.cpp $(ls src/xmla/*.cpp | grep -v gss_context) -o /tmp/xmla_test && /tmp/xmla_test
```

## If it proves out

Point `../container/Dockerfile` at the fork so every image carries the fix, and delete this folder.
