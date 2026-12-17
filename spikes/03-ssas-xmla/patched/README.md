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

Branch `claude/linear-receive-parse` of the fork, one commit on top of upstream `c6112da`:

- `ReceiveMessage` reads one record at a time with the existing `ReceiveRecord` and appends each once. The 64 MiB limit on a message is kept.
- `ParseRowset` feeds the document to the same parser in 64 KiB slices, which is how the streaming path already feeds it.

Measured on the dev machine, with the two functions compiled on their own and given made-up input:

| Step | Input | Before | After |
|---|---|---|---|
| Receive | 40 MB message in 64 KiB records, 16 KiB reads | 45.4 s | 0.05 s |
| Receive | 40 MB message in 64 KiB records, 64 KiB reads | 11.9 s | 0.05 s |
| Parse | 106 MB rowset, 12,864 rows by 30 columns | 30.1 s | 0.26 s |

Before the fix, doubling the message size from 20 MB to 40 MB took the receive step from 1.9 s to 11.9 s.

The extension's unit tests pass with the fix: the 140 it had, plus two added for these changes.

## Not yet known

- **Whether it fixes the real query.** The rebuilt extension has not been run against an SSAS server. The measurements above use made-up input, and the size and record layout of the real response are not known.
- **The 64 MiB limit still applies.** A single `xmla_execute` result larger than that fails with "buffered N bytes without a complete DIME message". The slow query may not be far below it.
- **The default timeout is 30 seconds per network read.** A query that takes longer than that to send its first byte fails. `ssas-test` does not yet expose the extension's `timeout` option.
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
