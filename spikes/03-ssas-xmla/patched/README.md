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

Branch `claude/limits-and-shape` of the fork, two commits on top of upstream `c6112da`. The first:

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

The extension's unit tests pass: the 140 it had, plus five added for these changes. The size and timeout options in the DuckDB-facing code were compile-checked only.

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

- **Whether it fixes the real query.** The rebuilt extension has not been run against an SSAS server. The measurements above use made-up input, and the size and record layout of the real response are not known.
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
